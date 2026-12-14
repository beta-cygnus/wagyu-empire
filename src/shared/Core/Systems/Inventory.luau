--!strict
-- Inventory (G4, layer L4): cold storage of cut lots and the dry-aging racks.
--
-- Slice `state.inventory`:
--   lots  { ["<cutId>:<quality>"] = kg }      quality 1..5, kg > KG_EPSILON, stored to the gram
--   racks { [rackId] = Rack }                 dry-aging racks in use (count <= aging.racks)
--   pedigree { ["<cutId>:<quality>"] = mult }  kg-weighted Market.pedigreeMult of the lot (absent = 1)
--
-- Wholesale selling needs Market (L5), so the sell commands live in Processing (L6):
-- `Processing.SellCuts`, `Processing.SellAll`, `Processing.SellAged`. This module owns the data and the
-- mutation API every other system uses (add / remove / takeRack), plus the contract reservation helper
-- that keeps Retail and "sell all" from eating meat an accepted contract still needs.
--
-- Capacity counts lots AND racks (aged meat sits in the same cold room).

local Util = require("../Util")
local Mods = require("../Mods")
local Ids = require("../Ids")
local Requirements = require("../Requirements")
local CutsConfig = require("../../Config/Cuts")
local TuningConfig = require("../../Config/ProcessingTuning")

export type Rack = {
	id: string,
	cutId: string,
	quality: number,
	startKg: number, -- kg placed on the rack
	kg: number, -- current kg (startKg × (1 − WEIGHT_LOSS × progress))
	progress: number, -- 0..1 maturity
	pedigree: number?, -- pedigree of the meat (absent = 1)
}

export type InventoryState = {
	lots: { [string]: number },
	racks: { [string]: Rack },
	pedigree: { [string]: number },
}

-- States loaded by init whose lots must still be trimmed to capacity. Modifiers (inventory.capacityKg) are
-- only computed after every init hook, so the trim runs at the first derive/step after the load.
local pendingCapacityCheck: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any

local Inventory: any = {
	name = "Inventory",
}

-- Config helpers ---------------------------------------------------------------------------------------

local function tuning(ctx: any?): any
	if ctx ~= nil and type(ctx.config) == "table" and type(ctx.config.ProcessingTuning) == "table" then
		return ctx.config.ProcessingTuning
	end
	return TuningConfig
end

local function cuts(ctx: any?): any
	if ctx ~= nil and type(ctx.config) == "table" and type(ctx.config.Cuts) == "table" then
		return ctx.config.Cuts
	end
	return CutsConfig
end

local function roundTo(x: number, decimals: number): number
	local m = 10 ^ decimals
	return math.floor(x * m + 0.5) / m
end

local function slice(state: any): InventoryState
	local inv = state.inventory
	if type(inv) ~= "table" then
		inv = { lots = {}, racks = {} }
		state.inventory = inv
	end
	if type(inv.lots) ~= "table" then
		inv.lots = {}
	end
	if type(inv.racks) ~= "table" then
		inv.racks = {}
	end
	if type(inv.pedigree) ~= "table" then
		inv.pedigree = {}
	end
	return inv :: InventoryState
end

local function validQuality(q: any): boolean
	return Util.isInt(q) and q >= 1 and q <= 5
end

-- Keys and reads -------------------------------------------------------------------------------------------

function Inventory.key(cutId: string, quality: number): string
	return cutId .. ":" .. tostring(quality)
end

-- Inverse of key(); nil when malformed.
function Inventory.parseKey(key: string): (string?, number?)
	if type(key) ~= "string" then
		return nil, nil
	end
	local cutId, q = string.match(key, "^([%w_%-%.]+):(%d)$")
	if cutId == nil or q == nil then
		return nil, nil
	end
	return cutId, tonumber(q)
end

function Inventory.amount(state: any, cutId: string, quality: number): number
	local inv = state.inventory
	if type(inv) ~= "table" or type(inv.lots) ~= "table" then
		return 0
	end
	local v = inv.lots[Inventory.key(cutId, quality)]
	if type(v) == "number" then
		return v
	end
	return 0
end

-- Total kg of one cut across all qualities (lots only).
function Inventory.cutTotal(state: any, cutId: string): number
	local total = 0
	for q = 1, 5 do
		total += Inventory.amount(state, cutId, q)
	end
	return total
end

function Inventory.lotsKg(state: any): number
	local inv = state.inventory
	if type(inv) ~= "table" or type(inv.lots) ~= "table" then
		return 0
	end
	local total = 0
	for _, kg in inv.lots do
		if type(kg) == "number" then
			total += kg
		end
	end
	return total
end

function Inventory.racksKg(state: any): number
	local inv = state.inventory
	if type(inv) ~= "table" or type(inv.racks) ~= "table" then
		return 0
	end
	local total = 0
	for _, rack in inv.racks do
		if type(rack) == "table" and type(rack.kg) == "number" then
			total += rack.kg
		end
	end
	return total
end

function Inventory.totalKg(state: any): number
	return Inventory.lotsKg(state) + Inventory.racksKg(state)
end

function Inventory.capacityKg(state: any): number
	local t = TuningConfig.INVENTORY
	local cap = Mods.get(state, "inventory.capacityKg", t.BASE_CAPACITY_KG)
	if not Util.isFiniteNumber(cap) then
		return t.BASE_CAPACITY_KG
	end
	return math.clamp(math.floor(cap), 0, t.MAX_CAPACITY_KG)
end

function Inventory.freeKg(state: any): number
	return math.max(0, Inventory.capacityKg(state) - Inventory.totalKg(state))
end

-- Pedigree ------------------------------------------------------------------------------------------------------

-- Clamps a pedigree multiplier into the legitimate range (non-numbers count as 1).
function Inventory.clampPedigree(x: any): number
	local t = TuningConfig.INVENTORY
	if not Util.isFiniteNumber(x) then
		return 1
	end
	return math.clamp(x, t.PEDIGREE_MIN, t.PEDIGREE_MAX)
end

-- Pedigree multiplier of a lot (1 when the lot carries none).
function Inventory.pedigree(state: any, cutId: string, quality: number): number
	local inv = state.inventory
	if type(inv) ~= "table" or type(inv.pedigree) ~= "table" then
		return 1
	end
	local v = inv.pedigree[Inventory.key(cutId, quality)]
	if v == nil then
		return 1
	end
	return Inventory.clampPedigree(v)
end

-- Mutations ----------------------------------------------------------------------------------------------------

-- Stores up to `kg` (limited by free capacity). Returns the kg actually stored (0 on invalid input).
-- `pedigree` (optional, default 1): Market.pedigreeMult of the source carcass; merged kg-weighted into the lot.
function Inventory.add(state: any, cutId: string, quality: number, kg: number, ctx: any, pedigree: number?): number
	if type(cutId) ~= "string" or cuts(ctx).byId[cutId] == nil then
		return 0
	end
	if not validQuality(quality) or not Util.isFiniteNumber(kg) or kg <= 0 then
		return 0
	end
	local t = tuning(ctx).INVENTORY
	local inv = slice(state)
	local free = Inventory.freeKg(state)
	local stored = roundTo(math.min(kg, free), t.KG_DECIMALS)
	if stored > free then
		stored = math.max(0, stored - 10 ^ -t.KG_DECIMALS)
	end
	if stored < t.KG_EPSILON then
		return 0
	end
	local key = Inventory.key(cutId, quality)
	local before = inv.lots[key] or 0
	local p = Inventory.clampPedigree(if pedigree == nil then 1 else pedigree)
	local merged = (before * Inventory.pedigree(state, cutId, quality) + stored * p) / (before + stored)
	inv.lots[key] = roundTo(before + stored, t.KG_DECIMALS)
	if math.abs(merged - 1) < 1e-9 then
		inv.pedigree[key] = nil
	else
		inv.pedigree[key] = Inventory.clampPedigree(merged)
	end
	return stored
end

-- Removes exactly `kg` from a lot. False (and no change) when the lot holds less (within KG_EPSILON).
function Inventory.remove(state: any, cutId: string, quality: number, kg: number): boolean
	if type(cutId) ~= "string" or not validQuality(quality) then
		return false
	end
	if not Util.isFiniteNumber(kg) or kg <= 0 then
		return false
	end
	local t = TuningConfig.INVENTORY
	local inv = slice(state)
	local key = Inventory.key(cutId, quality)
	local have = inv.lots[key]
	if type(have) ~= "number" or have + t.KG_EPSILON < kg then
		return false
	end
	local left = have - kg
	if left < t.KG_EPSILON then
		inv.lots[key] = nil
		inv.pedigree[key] = nil
	else
		inv.lots[key] = left
	end
	return true
end

-- Contract reservations ------------------------------------------------------------------------------------------

-- Kg of `cutId` still owed to accepted contracts, and the lowest quality any of those lines accepts
-- (6 when nothing is owed). Reads the Contracts slice as data (allowed: everyone may read any slice).
function Inventory.reservation(state: any, cutId: string): (number, number)
	local contracts = state.contracts
	if type(contracts) ~= "table" or type(contracts.active) ~= "table" then
		return 0, 6
	end
	local reserved = 0
	local minQ = 6
	for _, contract in contracts.active do
		if type(contract) == "table" and type(contract.lines) == "table" then
			for _, line in contract.lines do
				if type(line) == "table" and line.cutId == cutId then
					local owed = (tonumber(line.kg) or 0) - (tonumber(line.delivered) or 0)
					if owed > 0 then
						reserved += owed
						local q = tonumber(line.minQuality) or 1
						if q < minQ then
							minQ = q
						end
					end
				end
			end
		end
	end
	return reserved, minQ
end

-- Kg of a lot that may leave storage (retail, sell-all) without leaving accepted contracts short.
-- Qualities below every owed line's minimum are free; qualifying stock is free only above the reserve.
function Inventory.sellableKg(state: any, cutId: string, quality: number): number
	local have = Inventory.amount(state, cutId, quality)
	if have <= 0 then
		return 0
	end
	local reserved, minQ = Inventory.reservation(state, cutId)
	if reserved <= 0 or quality < minQ then
		return have
	end
	local qualifying = 0
	for q = minQ, 5 do
		qualifying += Inventory.amount(state, cutId, q)
	end
	return math.clamp(qualifying - reserved, 0, have)
end

-- Dry-aging -------------------------------------------------------------------------------------------------------

function Inventory.agingUnlocked(state: any): boolean
	return Requirements.met(state, TuningConfig.AGING.unlock)
end

function Inventory.rackCount(state: any): number
	local a = TuningConfig.AGING
	local n = Mods.get(state, "aging.racks", a.BASE_RACKS)
	if not Util.isFiniteNumber(n) then
		return a.BASE_RACKS
	end
	return math.clamp(math.floor(n), 0, a.MAX_RACKS)
end

function Inventory.rackMaxKg(state: any): number
	local a = TuningConfig.AGING
	local m = Mods.get(state, "aging.rackKg", 1)
	if not Util.isFiniteNumber(m) or m <= 0 then
		m = 1
	end
	return math.floor(a.RACK_MAX_KG * m * 10 + 0.5) / 10
end

function Inventory.racksInUse(state: any): number
	local inv = state.inventory
	if type(inv) ~= "table" or type(inv.racks) ~= "table" then
		return 0
	end
	local n = 0
	for _ in inv.racks do
		n += 1
	end
	return n
end

function Inventory.getRack(state: any, rackId: string): Rack?
	local inv = state.inventory
	if type(inv) ~= "table" or type(inv.racks) ~= "table" or type(rackId) ~= "string" then
		return nil
	end
	local rack = inv.racks[rackId]
	if type(rack) == "table" then
		return rack :: Rack
	end
	return nil
end

-- Value multiplier per kg of an aging rack right now: 1 + MAX_BONUS × aging.bonus × progress.
function Inventory.rackValueMult(state: any, rack: Rack): number
	local a = TuningConfig.AGING
	local bonus = Mods.get(state, "aging.bonus", 1)
	if not Util.isFiniteNumber(bonus) or bonus < 0 then
		bonus = 1
	end
	return 1 + a.MAX_BONUS * bonus * math.clamp(rack.progress, 0, 1)
end

-- Seconds until a rack reaches full maturity at the current aging.speed.
function Inventory.rackSecondsLeft(state: any, rack: Rack): number
	local speed = Mods.get(state, "aging.speed", 1)
	if not Util.isFiniteNumber(speed) or speed <= 0 then
		speed = 1
	end
	return math.max(0, (1 - rack.progress) * TuningConfig.AGING.FULL_SECONDS / speed)
end

-- Removes a rack and returns it (the caller pays for it). nil when missing.
function Inventory.takeRack(state: any, rackId: string): Rack?
	local rack = Inventory.getRack(state, rackId)
	if rack == nil then
		return nil
	end
	slice(state).racks[rackId] = nil
	return rack
end

-- Init / sanitize -------------------------------------------------------------------------------------------------

function Inventory.init(state: any, ctx: any)
	local inv = slice(state)
	local cfgCuts = cuts(ctx)
	local t = tuning(ctx)
	for key, kg in inv.lots do
		local cutId, q = Inventory.parseKey(key)
		local ok = cutId ~= nil
			and q ~= nil
			and cfgCuts.byId[cutId] ~= nil
			and validQuality(q)
			and Util.isFiniteNumber(kg)
			and kg >= t.INVENTORY.KG_EPSILON
		if ok then
			-- values are kept exactly (a reload must not change the future); only the absolute cap applies here
			inv.lots[key] = math.min(kg, t.INVENTORY.MAX_CAPACITY_KG)
		else
			inv.lots[key] = nil
		end
	end
	for key, mult in inv.pedigree do
		if inv.lots[key] == nil or not Util.isFiniteNumber(mult) or math.abs(mult - 1) < 1e-9 then
			inv.pedigree[key] = nil
		else
			inv.pedigree[key] = Inventory.clampPedigree(mult)
		end
	end
	local maxRackKg = t.AGING.RACK_MAX_KG * (t.AGING.MAX_RACK_KG_MULT or 3)
	for rackId, rack in inv.racks do
		local ok = type(rack) == "table"
			and type(rack.cutId) == "string"
			and cfgCuts.byId[rack.cutId] ~= nil
			and validQuality(rack.quality)
			and Util.isFiniteNumber(rack.kg)
			and rack.kg > 0
			and Util.isFiniteNumber(rack.startKg)
			and rack.startKg > 0
			and Util.isFiniteNumber(rack.progress)
		if ok then
			rack.id = rackId
			rack.progress = math.clamp(rack.progress, 0, 1)
			rack.startKg = math.min(rack.startKg, maxRackKg)
			rack.kg = math.min(rack.kg, rack.startKg)
			if rack.pedigree ~= nil then
				rack.pedigree = Inventory.clampPedigree(rack.pedigree)
			end
		else
			inv.racks[rackId] = nil
		end
	end
	-- never more racks than the hard cap (the last ids in sorted order are dropped)
	local rackIds = Util.sortedKeys(inv.racks)
	for i = t.AGING.MAX_RACKS + 1, #rackIds do
		inv.racks[rackIds[i]] = nil
	end
	pendingCapacityCheck[state] = true
end

-- Trims stored meat so cold storage holds no more than its capacity (RT4: a corrupted save kept 1e9 kg).
-- Racks over the capacity are dropped (last ids in sorted order first); then the largest lots are cut down first, so a single
-- absurd lot is trimmed and ordinary lots stay. Capacity never shrinks during a run, so in play this never
-- removes anything; it runs once after each load (modifiers are ready by then). Returns the kg removed.
function Inventory.enforceCapacity(state: any): number
	local inv = slice(state)
	local capacity = Inventory.capacityKg(state)
	local excess = Inventory.totalKg(state) - capacity
	if excess <= TuningConfig.INVENTORY.KG_EPSILON then
		return 0
	end
	local removed = 0
	local rackIds = Util.sortedKeys(inv.racks)
	for i = #rackIds, 1, -1 do
		if Inventory.racksKg(state) <= capacity then
			break
		end
		local rack = inv.racks[rackIds[i]]
		removed += rack.kg
		excess -= rack.kg
		inv.racks[rackIds[i]] = nil
	end
	if excess > TuningConfig.INVENTORY.KG_EPSILON then
		local keys = Util.sortedKeys(inv.lots)
		table.sort(keys, function(a, b)
			if inv.lots[a] ~= inv.lots[b] then
				return inv.lots[a] > inv.lots[b]
			end
			return a < b
		end)
		for _, key in keys do
			if excess <= TuningConfig.INVENTORY.KG_EPSILON then
				break
			end
			local have = inv.lots[key]
			local cut = math.min(have, math.ceil(excess * 1000) / 1000)
			local left = roundTo(have - cut, TuningConfig.INVENTORY.KG_DECIMALS)
			if left < TuningConfig.INVENTORY.KG_EPSILON then
				inv.lots[key] = nil
				inv.pedigree[key] = nil
			else
				inv.lots[key] = left
			end
			removed += have - left
			excess -= have - left
		end
	end
	return removed
end

local function checkPendingCapacity(state: any)
	if pendingCapacityCheck[state] then
		pendingCapacityCheck[state] = nil
		Inventory.enforceCapacity(state)
	end
end

-- Step: dry-aging progress (analytic, stable for any dt) ------------------------------------------------------------

function Inventory.step(state: any, dt: number, ctx: any)
	checkPendingCapacity(state)
	local inv = state.inventory
	if type(inv) ~= "table" or type(inv.racks) ~= "table" or next(inv.racks) == nil then
		return
	end
	local a = tuning(ctx).AGING
	local speed = Mods.get(state, "aging.speed", 1)
	if not Util.isFiniteNumber(speed) or speed <= 0 then
		speed = 1
	end
	local delta = dt * speed / a.FULL_SECONDS
	for _, rack in inv.racks do
		if rack.progress < 1 then
			rack.progress = math.min(1, rack.progress + delta)
			rack.kg = roundTo(rack.startKg * (1 - a.WEIGHT_LOSS * rack.progress), 3)
		end
	end
end

-- Commands ------------------------------------------------------------------------------------------------------------

local commands: { [string]: (any, any, any) -> (boolean, any, any?) } = {}

-- Inventory.StartAging { cutId: string, quality: int 1..5, kg: number }  -> { rackId }
-- Moves kg from a lot onto a free dry-aging rack.
commands.StartAging = function(state: any, args: any, ctx: any): (boolean, any, any?)
	if type(args) ~= "table" then
		return false, "BadArgs"
	end
	local cutId = args.cutId
	local quality = args.quality
	local kg = args.kg
	if not Util.isString(cutId) or not validQuality(quality) or not Util.isFiniteNumber(kg) then
		return false, "BadArgs"
	end
	local cut = cuts(ctx).byId[cutId]
	if cut == nil then
		return false, "NotFound"
	end
	if not Inventory.agingUnlocked(state) then
		return false, "Locked", "Requires the Cold Storage building."
	end
	if not cut.agingable then
		return false, "Invalid", "This cut does not benefit from dry-aging."
	end
	local a = tuning(ctx).AGING
	kg = roundTo(kg, 1)
	if kg < a.RACK_MIN_KG then
		return false, "BadArgs"
	end
	if kg > Inventory.rackMaxKg(state) then
		return false, "Limit", "A rack holds at most " .. tostring(Inventory.rackMaxKg(state)) .. " kg."
	end
	local have = Inventory.amount(state, cutId, quality)
	if have <= 0 then
		return false, "NotFound"
	end
	if kg > have + tuning(ctx).INVENTORY.KG_EPSILON then
		return false, "Invalid", "Not enough of that cut in storage."
	end
	if Inventory.racksInUse(state) >= Inventory.rackCount(state) then
		return false, "Full", "Every aging rack is in use."
	end
	kg = math.min(kg, have)
	-- validated; mutate (the rack keeps the lot's pedigree)
	local pedigree = Inventory.pedigree(state, cutId, quality)
	Inventory.remove(state, cutId, quality, kg)
	local rackId = Ids.next(state, "rk")
	slice(state).racks[rackId] = {
		id = rackId,
		cutId = cutId,
		quality = quality,
		startKg = kg,
		kg = kg,
		progress = 0,
		pedigree = if math.abs(pedigree - 1) < 1e-9 then nil else pedigree,
	}
	ctx.emit("Inventory.AgingStarted", { rackId = rackId, cutId = cutId, quality = quality, kg = kg })
	return true, { rackId = rackId }
end

Inventory.commands = commands

-- Derived (display only) ------------------------------------------------------------------------------------------------

function Inventory.derive(state: any, ctx: any)
	checkPendingCapacity(state)
	if type(state.derived) ~= "table" then
		return
	end
	local inv = slice(state)
	local capacity = Inventory.capacityKg(state)
	local lotsKg = Inventory.lotsKg(state)
	local racksKg = Inventory.racksKg(state)
	local total = lotsKg + racksKg
	local byCut: { [string]: number } = {}
	for key, kg in inv.lots do
		local cutId = Inventory.parseKey(key)
		if cutId ~= nil then
			byCut[cutId] = roundTo((byCut[cutId] or 0) + kg, 1)
		end
	end
	local racks: { [string]: any } = {}
	for rackId, rack in inv.racks do
		racks[rackId] = {
			valueMult = roundTo(Inventory.rackValueMult(state, rack), 3),
			secondsLeft = math.ceil(Inventory.rackSecondsLeft(state, rack)),
		}
	end
	state.derived.inventory = {
		capacityKg = capacity,
		totalKg = roundTo(total, 1),
		lotsKg = roundTo(lotsKg, 1),
		racksKg = roundTo(racksKg, 1),
		freeKg = roundTo(math.max(0, capacity - total), 1),
		fill = if capacity > 0 then math.clamp(total / capacity, 0, 1) else 1,
		byCut = byCut,
		agingUnlocked = Inventory.agingUnlocked(state),
		rackCount = Inventory.rackCount(state),
		racksInUse = Inventory.racksInUse(state),
		rackMaxKg = Inventory.rackMaxKg(state),
		racks = racks,
	}
end

-- Prestige: storage empties for the new run ----------------------------------------------------------------------------

function Inventory.onPrestige(state: any, ctx: any)
	local inv = slice(state)
	inv.lots = {}
	inv.racks = {}
	inv.pedigree = {}
end

return Inventory
