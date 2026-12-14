--!strict
-- Contracts (G4, layer L6): restaurants, hotels and exporters place orders for specific cuts at a minimum
-- quality. Accept up to `contracts.slots`, deliver from cold storage (partial deliveries allowed) before the
-- deadline, and earn yen at a premium over wholesale plus reputation, with streak bonuses per buyer.
-- Failing costs a little reputation (never yen) and pays a fair share for what was already delivered.
--
-- Gate: `sys.contracts` (granted by G5 with the Sales Office). Buyer flags `buyer.<id>` are granted here
-- from `Buyers[].unlock` (checked in init, after Unlocks.Granted / Reputation.TierUp, and once per second).
--
-- Slice `state.contracts`:
--   offers     { [offerId] = Contract }   open offers on the board (expiresIn counts down)
--   active     { [contractId] = Contract } accepted orders (remaining counts down); id == the offer's id
--   buyers     { [buyerId] = BuyerRecord }
--   refill     seconds until the next offer while the board is not full
--   primed     the board has been filled once this run
--   autoTimer  seconds until the next auto-delivery pass
--   unlockTimer seconds until the next buyer-unlock check
--   history    { HistoryEntry } newest last, <= HISTORY_MAX

local Util = require("../Util")
local Mods = require("../Mods")
local Unlocks = require("../Unlocks")
local Stats = require("../Stats")
local Wallet = require("../Wallet")
local Ids = require("../Ids")
local Requirements = require("../Requirements")
local Rewards = require("../Lib/Rewards")
local Reputation = require("./Reputation")
local Market = require("./Market")
local Inventory = require("./Inventory")
local BuyersConfig = require("../../Config/Buyers")
local CutsConfig = require("../../Config/Cuts")
local TuningConfig = require("../../Config/ProcessingTuning")
local MarketTuningConfig = require("../../Config/MarketTuning")
local GradesConfig = require("../../Config/Grades")

export type Line = { cutId: string, minQuality: number, kg: number, delivered: number }

export type Contract = {
	id: string,
	buyerId: string,
	lines: { Line },
	yen: number, -- base reward (before contracts.rewardMult and streak)
	rep: number, -- base reputation (before streak)
	deadline: number, -- seconds allowed once accepted
	expiresIn: number?, -- offers only: seconds left on the board
	remaining: number?, -- active only: seconds left to deliver
	acceptedAt: number?, -- active only: ctx.now at acceptance (display)
	pedigreeKg: number?, -- active only: Σ kg × lot pedigree delivered so far (absent = everything at ×1)
}

export type BuyerRecord = { streak: number, completed: number, failed: number, bestStreak: number }

export type HistoryEntry = {
	id: string,
	buyerId: string,
	ok: boolean,
	yen: number,
	rep: number,
	reason: string, -- "completed" | "expired" | "abandoned"
	at: number,
}

export type ContractsState = {
	offers: { [string]: Contract },
	active: { [string]: Contract },
	buyers: { [string]: BuyerRecord },
	refill: number,
	primed: boolean,
	autoTimer: number,
	unlockTimer: number,
	history: { HistoryEntry },
}

local Contracts: any = {
	name = "Contracts",
}

-- Helpers ---------------------------------------------------------------------------------------------------------

local function tuning(ctx: any?): any
	if ctx ~= nil and type(ctx.config) == "table" and type(ctx.config.ProcessingTuning) == "table" then
		return ctx.config.ProcessingTuning
	end
	return TuningConfig
end

local function buyersCfg(ctx: any?): any
	if ctx ~= nil and type(ctx.config) == "table" and type(ctx.config.Buyers) == "table" then
		return ctx.config.Buyers
	end
	return BuyersConfig
end

local function cutsCfg(ctx: any?): any
	if ctx ~= nil and type(ctx.config) == "table" and type(ctx.config.Cuts) == "table" then
		return ctx.config.Cuts
	end
	return CutsConfig
end

local function roundTo(x: number, decimals: number): number
	local m = 10 ^ decimals
	return math.floor(x * m + 0.5) / m
end

local function slice(state: any): ContractsState
	local c = state.contracts
	if type(c) ~= "table" then
		c = {}
		state.contracts = c
	end
	return c :: ContractsState
end

local function validQuality(q: any): boolean
	return Util.isInt(q) and q >= 1 and q <= 5
end

local function countKeys(t: { [string]: any }): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

local function buyerRecord(c: ContractsState, buyerId: string): BuyerRecord
	local rec = c.buyers[buyerId]
	if rec == nil then
		rec = { streak = 0, completed = 0, failed = 0, bestStreak = 0 }
		c.buyers[buyerId] = rec
	end
	return rec
end

local function totals(contract: Contract): (number, number)
	local kg, delivered = 0, 0
	for _, line in contract.lines do
		kg += line.kg
		delivered += math.min(line.delivered, line.kg)
	end
	return kg, delivered
end

local function pushHistory(c: ContractsState, entry: HistoryEntry, ctx: any)
	table.insert(c.history, entry)
	while #c.history > tuning(ctx).CONTRACTS.HISTORY_MAX do
		table.remove(c.history, 1)
	end
end

-- Exported reads ---------------------------------------------------------------------------------------------------

function Contracts.slots(state: any): number
	local t = TuningConfig.CONTRACTS
	local n = Mods.get(state, "contracts.slots", t.BASE_SLOTS)
	if not Util.isFiniteNumber(n) then
		return t.BASE_SLOTS
	end
	return math.clamp(math.floor(n), 1, t.MAX_SLOTS)
end

function Contracts.rewardMult(state: any): number
	local m = Mods.get(state, "contracts.rewardMult", 1)
	if not Util.isFiniteNumber(m) or m < 0 then
		return 1
	end
	return m
end

function Contracts.refillSeconds(state: any): number
	local t = TuningConfig.CONTRACTS
	local m = Mods.get(state, "contracts.refreshMult", 1)
	if not Util.isFiniteNumber(m) then
		m = 1
	end
	return t.REFILL_SECONDS / math.max(t.MIN_REFRESH_MULT, m)
end

function Contracts.streakMult(state: any, buyerId: string): number
	local t = TuningConfig.CONTRACTS
	local c = state.contracts
	local streak = 0
	if type(c) == "table" and type(c.buyers) == "table" and type(c.buyers[buyerId]) == "table" then
		streak = tonumber(c.buyers[buyerId].streak) or 0
	end
	return 1 + t.STREAK_STEP * math.clamp(streak, 0, t.STREAK_CAP)
end

-- kg-weighted pedigree of the meat delivered so far (1 before any delivery). Pedigree meat (G3 request)
-- pays its premium in contracts too, so delivering a 5-star carcass never pays a 1-star price.
function Contracts.pedigreeMult(contract: Contract): number
	if type(contract) ~= "table" or contract.pedigreeKg == nil or type(contract.lines) ~= "table" then
		return 1
	end
	local delivered = 0
	for _, line in contract.lines do
		delivered += math.min(line.delivered, line.kg)
	end
	if delivered <= 0 or not Util.isFiniteNumber(contract.pedigreeKg) then
		return 1
	end
	return Inventory.clampPedigree(contract.pedigreeKg / delivered)
end

-- What completing this contract would pay right now: (yen, rep).
function Contracts.payout(state: any, contract: Contract): (number, number)
	local streakMult = Contracts.streakMult(state, contract.buyerId)
	local yen = math.floor(
		contract.yen * Contracts.rewardMult(state) * streakMult * Contracts.pedigreeMult(contract) + 0.5
	)
	local rep = math.floor(contract.rep * streakMult + 0.5)
	return yen, rep
end

-- Highest grade quality reached this run (0 = none yet), read from the run stats `cows.graded.<label>`.
function Contracts.bestQuality(state: any): number
	local best = 0
	local run = state.runStats
	if type(run) ~= "table" then
		return 0
	end
	for key, value in run do
		if type(key) == "string" and type(value) == "number" and value > 0 then
			local digit = string.match(key, "^cows%.graded%.%a(%d)$")
			local q = if digit ~= nil then tonumber(digit) else nil
			if q ~= nil and q > best then
				best = q
			end
		end
	end
	return math.clamp(best, 0, 5)
end

-- Kg the inventory could deliver to a contract right now (all lines, qualifying stock).
function Contracts.deliverableKg(state: any, contract: Contract): number
	local total = 0
	for _, line in contract.lines do
		local need = line.kg - line.delivered
		if need > 0 then
			local have = 0
			for q = line.minQuality, 5 do
				have += Inventory.amount(state, line.cutId, q)
			end
			total += math.min(need, have)
		end
	end
	return total
end

-- Buyer unlocks --------------------------------------------------------------------------------------------------------

local function grantBuyers(state: any, ctx: any)
	if not Unlocks.has(state, "sys.contracts") then
		return
	end
	for _, buyer in buyersCfg(ctx).list do
		local flag = "buyer." .. buyer.id
		if not Unlocks.has(state, flag) and Requirements.met(state, buyer.unlock) then
			Unlocks.grant(state, flag, ctx)
		end
	end
end

function Contracts.unlockedBuyers(state: any, ctx: any): { any }
	local out = {}
	for _, buyer in buyersCfg(ctx).list do
		if Unlocks.has(state, "buyer." .. buyer.id) then
			table.insert(out, buyer)
		end
	end
	return out
end

-- Offer generation (deterministic: config order + ctx.rng) ------------------------------------------------------------

local function generateOffer(state: any, c: ContractsState, ctx: any): Contract?
	local t = tuning(ctx)
	local ct = t.CONTRACTS
	local unlocked = Contracts.unlockedBuyers(state, ctx)
	if #unlocked == 0 then
		return nil
	end
	local busy: { [string]: boolean } = {}
	for _, o in c.offers do
		busy[o.buyerId] = true
	end
	for _, a in c.active do
		busy[a.buyerId] = true
	end
	local pool = {}
	for _, buyer in unlocked do
		if not busy[buyer.id] then
			table.insert(pool, buyer)
		end
	end
	if #pool == 0 then
		pool = unlocked
	end
	local buyer = ctx.rng:weighted(pool, function(b: any): number
		return math.max(0.01, b.weight) * (1 + 0.25 * (b.tier - 1))
	end)

	-- cuts: distinct picks from the buyer's preferences
	local prefs = {}
	for _, cutId in buyer.prefers do
		if cutsCfg(ctx).byId[cutId] ~= nil then
			table.insert(prefs, cutId)
		end
	end
	if #prefs == 0 then
		return nil
	end
	local nLines = ctx.rng:int(1, math.max(1, math.min(buyer.maxLines, #prefs)))

	-- Mods "contracts.quality" (flat, base 0; G6a reputation tiers give 0..5): better-known ranches get
	-- richer orders. It raises the reward, the order size and (every QUALITY_BUMP_EVERY points) the asked
	-- quality by one step. At 0 it changes nothing and draws no extra rng.
	local qualityMod = Mods.get(state, "contracts.quality", 0)
	if not Util.isFiniteNumber(qualityMod) or qualityMod < 0 then
		qualityMod = 0
	end
	qualityMod = math.min(qualityMod, ct.MAX_QUALITY_MOD)

	-- quality: within the buyer's taste, never more than one step above the best this ranch has graded
	local q = ctx.rng:int(buyer.minQuality, buyer.maxQuality)
	q = math.min(buyer.maxQuality, q + math.floor(qualityMod / math.max(1, ct.QUALITY_BUMP_EVERY)))
	local cap = math.max(1, Contracts.bestQuality(state) + 1)
	q = math.clamp(math.max(buyer.minQuality, math.min(q, cap)), 1, 5)

	-- volume scales with the operation (cold storage size), capped to fit
	local capacity = Inventory.capacityKg(state)
	local scale = math.clamp(math.sqrt(capacity / t.INVENTORY.BASE_CAPACITY_KG), 1, ct.STAGE_SCALE_MAX)
		* (1 + ct.QUALITY_SIZE_STEP * qualityMod)
	local lines: { Line } = {}
	local totalKg = 0
	for _ = 1, nLines do
		local idx = ctx.rng:int(1, #prefs)
		local cutId = table.remove(prefs, idx) :: string
		local kg = ctx.rng:range(buyer.kgMin, buyer.kgMax) * scale
		table.insert(lines, { cutId = cutId, minQuality = q, kg = kg, delivered = 0 })
		totalKg += kg
	end
	local maxTotal = math.max(ct.KG_STEP * nLines, capacity * ct.MAX_SHARE_OF_CAPACITY)
	local shrink = if totalKg > maxTotal then maxTotal / totalKg else 1
	for _, line in lines do
		line.kg = math.max(ct.KG_STEP, math.floor(line.kg * shrink / ct.KG_STEP + 0.5) * ct.KG_STEP)
	end

	-- reward: wholesale value at the minimum quality × the buyer's premium
	local wholesale = 0
	for _, line in lines do
		local v = Market.quoteCuts(state, line.cutId, line.minQuality, line.kg, ctx)
		if type(v) == "number" and Util.isFiniteNumber(v) and v > 0 then
			wholesale += v
		end
	end
	local yen =math.max(1, math.floor(wholesale * buyer.payMult * (1 + ct.QUALITY_PAY_STEP * qualityMod) + 0.5))
	local rep = math.max(
		1,
		math.floor(buyer.rep * (1 + 0.35 * (q - buyer.minQuality)) * (1 + 0.25 * (nLines - 1)) + 0.5)
	)
	local deadline = math.floor(buyer.patience * (1 + ct.EXTRA_TIME_PER_LINE * (nLines - 1)) + 0.5)

	local id = Ids.next(state, "ct")
	local offer: Contract = {
		id = id,
		buyerId = buyer.id,
		lines = lines,
		yen = yen,
		rep = rep,
		deadline = deadline,
		expiresIn = ct.OFFER_LIFETIME,
	}
	c.offers[id] = offer
	ctx.emit("Contracts.Offered", { offerId = id, buyerId = buyer.id, buyerName = buyer.name })
	return offer
end

-- Delivery, completion, failure -----------------------------------------------------------------------------------------

-- Moves qualifying stock into the contract. lineIdx / quality optional filters. Returns kg delivered.
local function deliver(state: any, contract: Contract, lineIdx: number?, quality: number?, ctx: any): number
	local eps = tuning(ctx).CONTRACTS.DELIVER_EPSILON
	local total = 0
	for i, line in contract.lines do
		if lineIdx == nil or lineIdx == i then
			local need = line.kg - line.delivered
			if need > eps then
				local qFrom, qTo = line.minQuality, 5
				if quality ~= nil then
					qFrom, qTo = quality, quality
				end
				if qFrom >= line.minQuality then
					for q = qFrom, qTo do
						if need <= eps then
							break
						end
						local have = Inventory.amount(state, line.cutId, q)
						local take = roundTo(math.min(need, have), 3)
						local pedigree = Inventory.pedigree(state, line.cutId, q)
						if take > 0 and Inventory.remove(state, line.cutId, q, take) then
							if contract.pedigreeKg ~= nil or math.abs(pedigree - 1) > 1e-9 then
								if contract.pedigreeKg == nil then
									local before = 0
									for _, l in contract.lines do
										before += math.min(l.delivered, l.kg)
									end
									contract.pedigreeKg = before
								end
								contract.pedigreeKg = (contract.pedigreeKg :: number) + take * pedigree
							end
							line.delivered = roundTo(line.delivered + take, 3)
							need -= take
							total += take
						end
					end
				end
				if line.kg - line.delivered <= eps then
					line.delivered = line.kg
				end
			end
		end
	end
	return total
end

local function isComplete(contract: Contract): boolean
	for _, line in contract.lines do
		if line.delivered < line.kg then
			return false
		end
	end
	return true
end

local function complete(state: any, c: ContractsState, contract: Contract, ctx: any, auto: boolean): (number, number)
	local buyer = buyersCfg(ctx).byId[contract.buyerId]
	local yen, rep = Contracts.payout(state, contract)
	local paid = if yen > 0 then Wallet.earn(state, yen, "contract", ctx) else 0
	local repGained = 0
	if rep > 0 then
		local granted = Rewards.grant(state, { rep = rep }, "contract", ctx)
		if type(granted) == "table" and type(granted.rep) == "number" then
			repGained = granted.rep
		end
	end
	local rec = buyerRecord(c, contract.buyerId)
	rec.streak += 1
	rec.completed += 1
	rec.bestStreak = math.max(rec.bestStreak, rec.streak)
	c.active[contract.id] = nil
	local kg = totals(contract)
	Stats.inc(state, "contracts.completed", 1)
	Stats.inc(state, "sales.contracts.yen", paid)
	Stats.inc(state, "sales.contracts.kg", kg)
	Stats.max(state, "contracts.bestStreak", rec.streak)
	pushHistory(c, {
		id = contract.id,
		buyerId = contract.buyerId,
		ok = true,
		yen = paid,
		rep = repGained,
		reason = "completed",
		at = ctx.now,
	}, ctx)
	ctx.emit("Contracts.Completed", {
		contractId = contract.id,
		buyerId = contract.buyerId,
		buyerName = if buyer ~= nil then buyer.name else contract.buyerId,
		yen = paid,
		rep = repGained,
		streak = rec.streak,
		auto = auto,
	})
	return paid, repGained
end

local function fail(state: any, c: ContractsState, contract: Contract, reason: string, ctx: any): (number, number)
	local ct = tuning(ctx).CONTRACTS
	local buyer = buyersCfg(ctx).byId[contract.buyerId]
	local kg, delivered = totals(contract)
	local fraction = if kg > 0 then math.clamp(delivered / kg, 0, 1) else 0
	local partial = math.floor(contract.yen * fraction * ct.PARTIAL_PAY * Contracts.pedigreeMult(contract) + 0.5)
	local paid = if partial > 0 then Wallet.earn(state, partial, "contract_partial", ctx) else 0
	local penalty = math.max(1, math.ceil(contract.rep * ct.FAIL_REP_FRACTION))
	local repLost = 0
	-- Reputation penalty (requested from G6a): prefer an exported Reputation.penalize(state, amount, reason, ctx)
	-- if G6a adds one, else Reputation.add with a negative amount. Either may clamp (tiers are never lost) and
	-- either may still ignore it; the pcall keeps a G6a error from voiding the failure bookkeeping.
	local penalize = (Reputation :: any)["penalize"]
	local ok, added
	if type(penalize) == "function" then
		ok, added = pcall(penalize, state, penalty, "contract_failed", ctx)
		if ok and type(added) == "number" and added > 0 then
			added = -added -- penalize may report the loss as a positive number
		end
	else
		ok, added = pcall(Reputation.add, state, -penalty, "contract_failed", ctx)
	end
	if ok and type(added) == "number" and added < 0 then
		repLost = -added
	end
	local rec = buyerRecord(c, contract.buyerId)
	rec.streak = 0
	rec.failed += 1
	c.active[contract.id] = nil
	Stats.inc(state, "contracts.failed", 1)
	if paid > 0 then
		Stats.inc(state, "sales.contracts.yen", paid)
	end
	pushHistory(c, {
		id = contract.id,
		buyerId = contract.buyerId,
		ok = false,
		yen = paid,
		rep = -repLost,
		reason = reason,
		at = ctx.now,
	}, ctx)
	ctx.emit("Contracts.Failed", {
		contractId = contract.id,
		buyerId = contract.buyerId,
		buyerName = if buyer ~= nil then buyer.name else contract.buyerId,
		reason = reason,
		partialYen = paid,
		repLost = repLost,
	})
	return paid, repLost
end

-- Sanitizing --------------------------------------------------------------------------------------------------------------

-- Wholesale yen per kg of a cut at a quality from config alone (no market index, mods or saturation).
local function configUnitPrice(cutId: string, quality: number, ctx: any): number
	local config = if ctx ~= nil and type(ctx.config) == "table" then ctx.config else nil
	local mt = if config ~= nil and type(config.MarketTuning) == "table" then config.MarketTuning else MarketTuningConfig
	local grades = if config ~= nil and type(config.Grades) == "table" then config.Grades else GradesConfig
	local cut = cutsCfg(ctx).byId[cutId]
	if cut == nil then
		return 0
	end
	local qm = if type(grades.QUALITY_MULT) == "table" then tonumber(grades.QUALITY_MULT[quality]) else nil
	return (tonumber(mt.BASE_PRICE_PER_KG) or 0) * (tonumber(mt.CUTS_VALUE_ADD) or 1) * cut.priceMult * (qm or 1)
end

-- Bounds every stored number of a loaded offer/contract to what generateOffer can produce for its buyer
-- (RT4: a corrupted base reward of 1e12 was paid). Mods are not computed during init, so the yen ceiling is
-- the config wholesale value × the buyer's premium × the largest contracts.quality boost × LOAD_YEN_SLACK.
local function boundContract(contract: Contract, buyer: any, ctx: any)
	local ct = tuning(ctx).CONTRACTS
	local maxLines = math.max(1, math.floor(tonumber(buyer.maxLines) or 1))
	while #contract.lines > maxLines do
		table.remove(contract.lines)
	end
	local maxKg = math.ceil(
		(tonumber(buyer.kgMax) or ct.KG_STEP) * ct.STAGE_SCALE_MAX * (1 + ct.QUALITY_SIZE_STEP * ct.MAX_QUALITY_MOD) / ct.KG_STEP
	) * ct.KG_STEP
	local value = 0
	for _, line in contract.lines do
		line.kg = math.clamp(line.kg, ct.KG_STEP, maxKg)
		line.delivered = math.clamp(line.delivered, 0, line.kg)
		value += configUnitPrice(line.cutId, line.minQuality, ctx) * line.kg
	end
	local maxYen = math.max(
		1,
		math.ceil(value * (tonumber(buyer.payMult) or 1) * (1 + ct.QUALITY_PAY_STEP * ct.MAX_QUALITY_MOD) * (ct.LOAD_YEN_SLACK or 20))
	)
	contract.yen = math.min(contract.yen, maxYen)
	local maxRep = math.max(
		1,
		math.ceil(
			(tonumber(buyer.rep) or 1)
				* (1 + 0.35 * (5 - (tonumber(buyer.minQuality) or 1)))
				* (1 + 0.25 * (maxLines - 1))
		)
	)
	contract.rep = math.min(contract.rep, maxRep)
	local maxDeadline = math.max(1, math.ceil((tonumber(buyer.patience) or 1) * (1 + ct.EXTRA_TIME_PER_LINE * (maxLines - 1))))
	contract.deadline = math.clamp(math.floor(contract.deadline + 0.5), 1, maxDeadline)
	if contract.pedigreeKg ~= nil then
		local delivered = 0
		for _, line in contract.lines do
			delivered += line.delivered
		end
		local inv = tuning(ctx).INVENTORY
		if not Util.isFiniteNumber(contract.pedigreeKg) or delivered <= 0 then
			contract.pedigreeKg = nil
		else
			contract.pedigreeKg = math.clamp(contract.pedigreeKg, delivered * inv.PEDIGREE_MIN, delivered * inv.PEDIGREE_MAX)
		end
	end
end

local function validContract(contract: any, ctx: any): boolean
	if type(contract) ~= "table" or type(contract.buyerId) ~= "string" then
		return false
	end
	local buyer = buyersCfg(ctx).byId[contract.buyerId]
	if buyer == nil then
		return false
	end
	if not Util.isFiniteNumber(contract.yen) or not Util.isFiniteNumber(contract.rep) then
		return false
	end
	if not Util.isFiniteNumber(contract.deadline) or type(contract.lines) ~= "table" or #contract.lines == 0 then
		return false
	end
	for _, line in contract.lines do
		if type(line) ~= "table" or type(line.cutId) ~= "string" or cutsCfg(ctx).byId[line.cutId] == nil then
			return false
		end
		if not validQuality(line.minQuality) or not Util.isFiniteNumber(line.kg) or line.kg <= 0 then
			return false
		end
		if not Util.isFiniteNumber(line.delivered) then
			line.delivered = 0
		end
		line.delivered = math.clamp(line.delivered, 0, line.kg)
	end
	contract.yen = math.max(0, math.floor(contract.yen))
	contract.rep = math.max(0, math.floor(contract.rep))
	boundContract(contract, buyer, ctx)
	return true
end

-- System lifecycle ------------------------------------------------------------------------------------------------------------

function Contracts.init(state: any, ctx: any)
	local c = slice(state)
	if type(c.offers) ~= "table" then
		c.offers = {}
	end
	if type(c.active) ~= "table" then
		c.active = {}
	end
	if type(c.buyers) ~= "table" then
		c.buyers = {}
	end
	if type(c.history) ~= "table" then
		c.history = {}
	end
	if not Util.isFiniteNumber(c.refill) then
		c.refill = 0
	end
	if type(c.primed) ~= "boolean" then
		c.primed = false
	end
	if not Util.isFiniteNumber(c.autoTimer) then
		c.autoTimer = 0
	end
	if not Util.isFiniteNumber(c.unlockTimer) then
		c.unlockTimer = 0
	end
	-- timers are bounded so a corrupted value cannot freeze the board or auto-delivery
	local ctn = tuning(ctx).CONTRACTS
	c.refill = math.clamp(c.refill, 0, ctn.REFILL_SECONDS / ctn.MIN_REFRESH_MULT)
	c.autoTimer = math.clamp(c.autoTimer, 0, ctn.AUTO_INTERVAL)
	c.unlockTimer = math.clamp(c.unlockTimer, 0, ctn.UNLOCK_CHECK_SECONDS)
	for id, contract in c.active do
		if validContract(contract, ctx) then
			contract.id = id
			if not Util.isFiniteNumber(contract.remaining) then
				contract.remaining = contract.deadline
			end
			contract.remaining = math.min(contract.remaining, contract.deadline)
			contract.expiresIn = nil
		else
			c.active[id] = nil
		end
	end
	for id, offer in c.offers do
		-- an id both on the board and accepted is the accepted contract (never two copies)
		if c.active[id] == nil and validContract(offer, ctx) then
			offer.id = id
			if not Util.isFiniteNumber(offer.expiresIn) then
				offer.expiresIn = ctn.OFFER_LIFETIME
			end
			offer.expiresIn = math.min(offer.expiresIn, ctn.OFFER_LIFETIME)
			offer.remaining = nil
			offer.acceptedAt = nil
			offer.pedigreeKg = nil
			for _, line in offer.lines do
				line.delivered = 0
			end
		else
			c.offers[id] = nil
		end
	end
	-- counts are bounded by the hard caps (extra entries in sorted id order are dropped)
	local activeIds = Util.sortedKeys(c.active)
	for i = ctn.MAX_SLOTS + 1, #activeIds do
		c.active[activeIds[i]] = nil
	end
	local offerIds = Util.sortedKeys(c.offers)
	for i = ctn.BOARD_SIZE + 1, #offerIds do
		c.offers[offerIds[i]] = nil
	end
	for buyerId, rec in c.buyers do
		if type(rec) ~= "table" or buyersCfg(ctx).byId[buyerId] == nil then
			c.buyers[buyerId] = nil
		else
			for _, field in { "streak", "completed", "failed", "bestStreak" } do
				if not Util.isInt(rec[field]) or rec[field] < 0 then
					rec[field] = 0
				end
			end
		end
	end
	while #c.history > tuning(ctx).CONTRACTS.HISTORY_MAX do
		table.remove(c.history, 1)
	end
	grantBuyers(state, ctx)
end

function Contracts.step(state: any, dt: number, ctx: any)
	if not Unlocks.has(state, "sys.contracts") then
		return
	end
	local c = slice(state)
	local ct = tuning(ctx).CONTRACTS

	c.unlockTimer -= dt
	if c.unlockTimer <= 0 then
		c.unlockTimer = ct.UNLOCK_CHECK_SECONDS
		grantBuyers(state, ctx)
	end

	-- offers age off the board
	local expiredNow = false
	for _, id in Util.sortedKeys(c.offers) do
		local offer = c.offers[id]
		offer.expiresIn = (offer.expiresIn or 0) - dt
		if offer.expiresIn <= 0 then
			c.offers[id] = nil
			expiredNow = true
			ctx.emit("Contracts.OfferExpired", { offerId = id, buyerId = offer.buyerId })
		end
	end

	-- auto-delivery happens before deadlines are checked, so stock arriving this step still counts
	if Mods.get(state, "auto.deliver", 0) > 0 and next(c.active) ~= nil then
		c.autoTimer -= dt
		if c.autoTimer <= 0 then
			c.autoTimer = ct.AUTO_INTERVAL
			for _, id in Util.sortedKeys(c.active) do
				local contract = c.active[id]
				if contract ~= nil then
					local kg = deliver(state, contract, nil, nil, ctx)
					if kg > 0 then
						local total, done = totals(contract)
						ctx.emit("Contracts.Delivered", {
							contractId = id,
							kg = roundTo(kg, 1),
							progress = if total > 0 then done / total else 1,
							auto = true,
						})
					end
					if isComplete(contract) then
						complete(state, c, contract, ctx, true)
					end
				end
			end
		end
	end

	-- deadlines
	for _, id in Util.sortedKeys(c.active) do
		local contract = c.active[id]
		if contract ~= nil then
			contract.remaining = (contract.remaining or contract.deadline) - dt
			if contract.remaining <= 0 then
				fail(state, c, contract, "expired", ctx)
			end
		end
	end

	-- refill the board
	local board = countKeys(c.offers)
	if not c.primed then
		c.primed = true
		for _ = board + 1, ct.BOARD_SIZE do
			if generateOffer(state, c, ctx) == nil then
				break
			end
		end
		c.refill = Contracts.refillSeconds(state)
	elseif board == 0 and expiredNow then
		-- the whole board timed out at once (offers posted together expire together): post one offer right
		-- away so the board never sits empty. Only expiry triggers this; declining is not a free re-roll.
		generateOffer(state, c, ctx)
		c.refill = Contracts.refillSeconds(state)
	elseif board < ct.BOARD_SIZE then
		c.refill -= dt
		if c.refill <= 0 then
			generateOffer(state, c, ctx)
			c.refill = Contracts.refillSeconds(state)
		end
	else
		c.refill = Contracts.refillSeconds(state)
	end
end

function Contracts.onEvent(state: any, name: string, payload: any, ctx: any)
	if name == "Reputation.TierUp" then
		grantBuyers(state, ctx)
	elseif name == "Unlocks.Granted" and type(payload) == "table" and payload.flag == "sys.contracts" then
		grantBuyers(state, ctx)
	end
end

function Contracts.onPrestige(state: any, ctx: any)
	local c = slice(state)
	c.offers = {}
	c.active = {}
	c.buyers = {}
	c.history = {}
	c.refill = 0
	c.primed = false
	c.autoTimer = 0
	c.unlockTimer = 0
end

-- Commands ----------------------------------------------------------------------------------------------------------------------

local commands: { [string]: (any, any, any) -> (boolean, any, any?) } = {}

-- Contracts.Accept { offerId: string } -> { contractId, deadline }
commands.Accept = function(state: any, args: any, ctx: any): (boolean, any, any?)
	if type(args) ~= "table" or not Util.isString(args.offerId) then
		return false, "BadArgs"
	end
	if not Unlocks.has(state, "sys.contracts") then
		return false, "Locked"
	end
	local c = slice(state)
	local offer = c.offers[args.offerId]
	if offer == nil then
		return false, "NotFound"
	end
	if countKeys(c.active) >= Contracts.slots(state) then
		return false, "Full", "Every contract slot is busy."
	end
	c.offers[offer.id] = nil
	offer.expiresIn = nil
	offer.remaining = offer.deadline
	offer.acceptedAt = ctx.now
	c.active[offer.id] = offer
	local buyer = buyersCfg(ctx).byId[offer.buyerId]
	ctx.emit("Contracts.Accepted", {
		contractId = offer.id,
		buyerId = offer.buyerId,
		buyerName = if buyer ~= nil then buyer.name else offer.buyerId,
		deadline = offer.deadline,
	})
	return true, { contractId = offer.id, deadline = offer.deadline }
end

-- Contracts.Decline { offerId: string } -> {}
commands.Decline = function(state: any, args: any, ctx: any): (boolean, any, any?)
	if type(args) ~= "table" or not Util.isString(args.offerId) then
		return false, "BadArgs"
	end
	if not Unlocks.has(state, "sys.contracts") then
		return false, "Locked"
	end
	local c = slice(state)
	if c.offers[args.offerId] == nil then
		return false, "NotFound"
	end
	c.offers[args.offerId] = nil
	return true, {}
end

-- Contracts.Deliver { contractId: string, line: int? (1-based), quality: int 1..5? }
--   -> { kg, completed, progress, yen?, rep? }
commands.Deliver = function(state: any, args: any, ctx: any): (boolean, any, any?)
	if type(args) ~= "table" or not Util.isString(args.contractId) then
		return false, "BadArgs"
	end
	if args.quality ~= nil and not validQuality(args.quality) then
		return false, "BadArgs"
	end
	if args.line ~= nil and not Util.isInt(args.line) then
		return false, "BadArgs"
	end
	if not Unlocks.has(state, "sys.contracts") then
		return false, "Locked"
	end
	local c = slice(state)
	local contract = c.active[args.contractId]
	if contract == nil then
		return false, "NotFound"
	end
	if args.line ~= nil and (args.line < 1 or args.line > #contract.lines) then
		return false, "BadArgs"
	end
	if args.line ~= nil and args.quality ~= nil and args.quality < contract.lines[args.line].minQuality then
		return false, "Invalid", "That quality is below what the buyer accepts."
	end
	-- dry run: is there anything to deliver?
	local possible = 0
	for i, line in contract.lines do
		if args.line == nil or args.line == i then
			local need = line.kg - line.delivered
			if need > 0 then
				if args.quality ~= nil then
					if args.quality >= line.minQuality then
						possible += math.min(need, Inventory.amount(state, line.cutId, args.quality))
					end
				else
					for q = line.minQuality, 5 do
						possible += Inventory.amount(state, line.cutId, q)
					end
				end
			end
		end
	end
	if possible <= 0 then
		return false, "NotReady", "No qualifying cuts in cold storage."
	end
	local kg = deliver(state, contract, args.line, args.quality, ctx)
	local total, done = totals(contract)
	local progress = if total > 0 then done / total else 1
	ctx.emit("Contracts.Delivered", {
		contractId = contract.id,
		kg = roundTo(kg, 1),
		progress = progress,
		auto = false,
	})
	if isComplete(contract) then
		local yen, rep = complete(state, c, contract, ctx, false)
		return true, { kg = roundTo(kg, 3), completed = true, progress = 1, yen = yen, rep = rep }
	end
	return true, { kg = roundTo(kg, 3), completed = false, progress = progress }
end

-- Contracts.Abandon { contractId: string } -> { partialYen, repLost }
commands.Abandon = function(state: any, args: any, ctx: any): (boolean, any, any?)
	if type(args) ~= "table" or not Util.isString(args.contractId) then
		return false, "BadArgs"
	end
	if not Unlocks.has(state, "sys.contracts") then
		return false, "Locked"
	end
	local c = slice(state)
	local contract = c.active[args.contractId]
	if contract == nil then
		return false, "NotFound"
	end
	local paid, repLost = fail(state, c, contract, "abandoned", ctx)
	return true, { partialYen = paid, repLost = repLost }
end

Contracts.commands = commands

-- Derived (display only) ---------------------------------------------------------------------------------------------------------

function Contracts.derive(state: any, ctx: any)
	if type(state.derived) ~= "table" then
		return
	end
	local c = slice(state)
	if type(c.offers) ~= "table" or type(c.active) ~= "table" then
		return
	end
	local offers: { [string]: any } = {}
	for id, offer in c.offers do
		local yen, rep = Contracts.payout(state, offer)
		offers[id] = {
			payout = yen,
			rep = rep,
			canFill = Contracts.deliverableKg(state, offer) >= totals(offer) - 0.01,
			streakMult = Contracts.streakMult(state, offer.buyerId),
		}
	end
	local active: { [string]: any } = {}
	for id, contract in c.active do
		local yen, rep = Contracts.payout(state, contract)
		local total, done = totals(contract)
		active[id] = {
			payout = yen,
			rep = rep,
			progress = if total > 0 then done / total else 1,
			deliverableKg = roundTo(Contracts.deliverableKg(state, contract), 1),
			secondsLeft = math.max(0, math.ceil(contract.remaining or 0)),
		}
	end
	local buyers: { [string]: any } = {}
	for _, buyer in buyersCfg(ctx).list do
		local rec = c.buyers[buyer.id]
		buyers[buyer.id] = {
			unlocked = Unlocks.has(state, "buyer." .. buyer.id),
			streak = if rec ~= nil then rec.streak else 0,
			completed = if rec ~= nil then rec.completed else 0,
			missing = Requirements.missing(state, buyer.unlock),
		}
	end
	state.derived.contracts = {
		unlocked = Unlocks.has(state, "sys.contracts"),
		slots = Contracts.slots(state),
		activeCount = countKeys(c.active),
		boardSize = tuning(ctx).CONTRACTS.BOARD_SIZE,
		refillIn = math.max(0, math.ceil(c.refill)),
		rewardMult = roundTo(Contracts.rewardMult(state), 3),
		autoActive = Mods.get(state, "auto.deliver", 0) > 0,
		bestQuality = Contracts.bestQuality(state),
		offers = offers,
		active = active,
		buyers = buyers,
		-- Round F (MAINT analyzer): lifetime records for the Contracts screen's ledger. These are the GAME_FRAME
		-- section 8 stats (whole-ranch totals), distinct from the per-buyer relation counters in `buyers`.
		records = {
			completed = Stats.get(state, "contracts.completed"),
			failed = Stats.get(state, "contracts.failed"),
			bestStreak = Stats.get(state, "contracts.bestStreak"),
			kgDelivered = roundTo(Stats.get(state, "sales.contracts.kg"), 1),
			yenEarned = math.floor(Stats.get(state, "sales.contracts.yen") + 0.5),
		},
	}
end

return Contracts
