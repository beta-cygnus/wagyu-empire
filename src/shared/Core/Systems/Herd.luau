--!strict
-- Herd (G1, layer L3): cows, pen capacity, the calf market, feed plans (paid continuously),
-- care actions, growth via Lib/Cattle, and feed / care automation.
-- Slice: state.herd (HerdState). Interface summary: design/specs/G1_Herd.md.

local Types = require("../Types")
local Mods = require("../Mods")
local Wallet = require("../Wallet")
local Unlocks = require("../Unlocks")
local Stats = require("../Stats")
local Ids = require("../Ids")
local Requirements = require("../Requirements")
local Util = require("../Util")
local Genetics = require("../Lib/Genetics")
local Cattle = require("../Lib/Cattle")
local Balance = require("../../Config/Balance")
local CattleTuningModule = require("../../Config/CattleTuning") -- fallback for helpers called without a config

type State = Types.State
type Ctx = Types.Ctx
type Cow = Cattle.Cow
type Genes = Cattle.Genes

export type CalfOffer = {
	id: string,
	breedId: string,
	sex: "F" | "M",
	genes: Genes,
	stars: number,
	price: number, -- list price in yen (see Herd.offerPrice for the starter rescue)
	name: string,
	starter: boolean?, -- the always-present cheap starter-grade offer
}

-- Herd.projectOffer: the calf of an offer raised on reference care (see CattleTuning "Calf-offer projection").
export type OfferProjection = {
	finished: boolean, -- false when it would not finish within CattleTuning.PROJECTION_MAX_SECONDS
	finishSeconds: number, -- seconds from purchase to finished (the limit when not finished)
	feedBill: number, -- yen of feed eaten on the way (un-rounded)
	feedPerMin: number, -- yen per minute of its first feed plan (as a fresh calf)
	cow: Cattle.Cow, -- the projected finished animal (a private copy; quote it, never add it to a herd)
}

export type HerdState = {
	cows: { [string]: Cow },
	offers: { [string]: CalfOffer },
	offersIn: number, -- seconds until the next automatic offer refresh (counts down by dt: progresses in time skips)
	offersAt: number, -- display mirror: ctx.now + offersIn, rewritten every step / refresh (unix seconds)
	rerolls: number, -- paid rerolls since the last automatic refresh
	feedCarry: number, -- fractional yen of feed eaten but not yet charged (0 <= x < 1)
	checkIn: number, -- seconds until the next unlock check (counts down by dt)
	autoFeedIn: number, -- seconds until the next auto-feed pass (counts down by dt)
	lastNow: number, -- ctx.now of the previous step; detects a frozen clock (sim:fastForward), 0 = unknown
}

-- TIMERS (K broadcast: ctx.now does not advance during sim:fastForward)
--   Simulation timers count down by dt in step, so time skips progress them:
--     offersIn (free offer refresh), checkIn (unlock check throttle), autoFeedIn (auto-feed throttle).
--   Care cooldowns cow.care[actionId] stay unix "ready at" times (replicated; the screens compare them with
--     App.State.serverNow()). Manual care is gated on the real clock, but whenever step sees the clock frozen
--     (dt simulated while ctx.now advanced less than dt, i.e. a fast-forward), every ready time is pulled
--     forward by the skipped seconds, so cooldowns and automated care progress through a time skip.
--     Offline catch-up advances ctx.now itself (never faster than wall time), so nothing is shifted there.

local Herd = {}
Herd.name = "Herd"

local PROCESSING = "processing"
local MAX_NAME_LEN = 40

-- helpers ------------------------------------------------------------------------------------------

local function finite(x: any): boolean
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

local function clamp(x: number, lo: number, hi: number): number
	if x ~= x then
		return lo
	end
	return math.max(lo, math.min(hi, x))
end

local function isId(x: any): boolean
	return type(x) == "string" and #x > 0 and #x <= 64 and string.match(x, "^[%w_%-:%.]+$") ~= nil
end

local function sortedKeys(dict: { [string]: any }): { string }
	local keys = {}
	for k in dict do
		table.insert(keys, k)
	end
	table.sort(keys)
	return keys
end

local function slice(state: State): HerdState
	return state.herd :: HerdState
end

local function copyGenes(g: Genes): Genes
	return {
		marbling = g.marbling,
		growth = g.growth,
		frame = g.frame,
		temperament = g.temperament,
		vitality = g.vitality,
	}
end

local function newSlice(): HerdState
	return {
		cows = {},
		offers = {},
		offersIn = 0,
		offersAt = 0,
		rerolls = 0,
		feedCarry = 0,
		checkIn = 0,
		autoFeedIn = 0,
		lastNow = 0,
	}
end

-- public queries -----------------------------------------------------------------------------------

function Herd.getCow(state: State, cowId: string): Cow?
	local herd = state.herd
	if type(herd) ~= "table" or type(cowId) ~= "string" then
		return nil
	end
	return (herd :: HerdState).cows[cowId]
end

function Herd.count(state: State): number
	local herd = state.herd
	if type(herd) ~= "table" then
		return 0
	end
	local n = 0
	for _ in (herd :: HerdState).cows do
		n += 1
	end
	return n
end

function Herd.capacity(state: State): number
	local base = (Balance :: any).BASE_PEN_CAPACITY or 2
	return math.max(0, math.floor(Mods.get(state, "herd.capacity", base) + 1e-9))
end

function Herd.hasSpace(state: State, n: number?): boolean
	local need = if finite(n) then math.max(0, n :: number) else 1
	return Herd.count(state) + need <= Herd.capacity(state)
end

--- True when the player may put cows on this feed.
function Herd.feedUnlocked(state: State, feed: any, config: any): boolean
	if feed == nil then
		return false
	end
	if feed.id == config.Feeds.FREE_ID then
		return true
	end
	return Unlocks.has(state, "feed." .. feed.id)
end

--- True when this care action's requirement is met.
function Herd.careUnlocked(state: State, action: any): boolean
	return Requirements.met(state, action.unlock)
end

function Herd.careAllUnlocked(state: State, config: any): boolean
	return Unlocks.has(state, config.CattleTuning.CARE_ALL_FLAG)
end

--- Cooldown in seconds of a care action after "care.cooldownMult".
function Herd.careCooldown(state: State, action: any, config: any): number
	local mult = Mods.get(state, "care.cooldownMult", 1)
	mult = math.max(config.CattleTuning.MIN_COOLDOWN_MULT, if finite(mult) then mult else 1)
	local r = state.monetization and state.monetization.ranch
	if action.id == "brush" and r and r.equipped == "brush" then
		mult = math.max(config.CattleTuning.MIN_COOLDOWN_MULT, mult * 0.7)
	end
	return action.cooldown * mult
end

--- A multiplier modifier (base 1) floored at CattleTuning.MOD_FLOORS[key] (0 when not listed), so stacked
--- negative pct sources (perks, research, facilities, staff, boosts) can never zero or invert it.
function Herd.mult(state: State, key: string, config: any): number
	local v = Mods.get(state, key, 1)
	if not finite(v) then
		v = 1
	end
	local floors = config.CattleTuning.MOD_FLOORS
	local lo = if type(floors) == "table" and finite(floors[key]) then floors[key] else 0
	return math.max(lo, v)
end

--- Shared per-step environment for every cow (modifiers + crowding). env.feed is filled per cow.
function Herd.environment(state: State, config: any): Cattle.Env
	local comfort = Mods.get(state, "cattle.comfort", 0)
	return {
		feed = config.Feeds.byId[config.Feeds.FREE_ID],
		growthMult = Herd.mult(state, "cattle.growthRate", config),
		marblingMult = Herd.mult(state, "cattle.marblingRate", config),
		stressGainMult = Herd.mult(state, "cattle.stressGain", config),
		stressDecayMult = Herd.mult(state, "cattle.stressDecay", config),
		healthRegenMult = Herd.mult(state, "cattle.healthRegen", config),
		comfortBonus = if finite(comfort) then clamp(comfort, 0, 100) else 0,
		crowd = Cattle.crowdFactor(Herd.count(state), Herd.capacity(state), config),
		feedCostMult = Herd.mult(state, "feed.costMult", config),
	}
end

--- Best stage-appropriate unlocked feed for this cow within its rarity budget.
--- With checkWallet, only feeds whose cost the wallet covers for AUTO_FEED_RESERVE_MINUTES qualify.
function Herd.bestFeed(state: State, cow: Cow, config: any, checkWallet: boolean): any
	local feeds = config.Feeds
	local tun = config.CattleTuning
	local costMult = Herd.mult(state, "feed.costMult", config)
	local budget = Cattle.starRow(cow.stars, config).feedBudget
	local balance = Wallet.balance(state)
	local best = feeds.byId[feeds.FREE_ID]
	local bestScore = Cattle.feedScore(best, cow.stage, config)
	local bestCost = 0
	for _, feed in feeds.list do
		if feed.id == feeds.FREE_ID or not Herd.feedUnlocked(state, feed, config) then
			continue
		end
		if feed.costPerKgMin > budget then
			continue
		end
		local perMin = Cattle.feedCostPerMin(cow, feed, costMult)
		if checkWallet and balance < perMin * tun.AUTO_FEED_RESERVE_MINUTES then
			continue
		end
		local score = Cattle.feedScore(feed, cow.stage, config)
		if score > bestScore + 1e-9 or (math.abs(score - bestScore) <= 1e-9 and perMin < bestCost) then
			best, bestScore, bestCost = feed, score, perMin
		end
	end
	return best
end

--- The ration a finished, unpinned animal waits on (CattleTuning.MAINTENANCE_FEED; pasture if not unlocked).
function Herd.maintenanceFeed(state: State, config: any): any
	local feeds = config.Feeds
	local id = config.CattleTuning.MAINTENANCE_FEED
	local feed = if type(id) == "string" then feeds.byId[id] else nil
	if feed ~= nil and Herd.feedUnlocked(state, feed, config) then
		return feed
	end
	return feeds.byId[feeds.FREE_ID]
end

--- True when this animal waits on the maintenance ration: finished, feed plan not pinned by the player,
--- not at the butchery. It keeps its condition and costs only the maintenance feed (balance lane BH).
function Herd.onMaintenance(cow: Cow): boolean
	return cow.stage == "finished" and cow.feedPinned ~= true and cow.lock ~= PROCESSING
end

--- The Feeds entry this animal's plan calls for right now (before the wallet check).
local function plannedFeed(state: State, cow: Cow, config: any): any
	if Herd.onMaintenance(cow) then
		return Herd.maintenanceFeed(state, config)
	end
	local feeds = config.Feeds
	return feeds.byId[cow.feedId] or feeds.byId[feeds.FREE_ID]
end

-- names ---------------------------------------------------------------------------------------------

local function pickName(state: State, ctx: Ctx, exclude: string?): string
	local names = ctx.config.Names
	local herd = slice(state)
	local used: { [string]: boolean } = {}
	for _, cow in herd.cows do
		used[cow.name] = true
	end
	for _, offer in herd.offers do
		used[offer.name] = true
	end
	local fresh: { string } = {}
	local fallback: { string } = {}
	for _, entry in names.list do
		if entry.name ~= exclude then
			table.insert(fallback, entry.name)
			if not used[entry.name] then
				table.insert(fresh, entry.name)
			end
		end
	end
	if #fresh > 0 then
		return ctx.rng:pick(fresh)
	elseif #fallback > 0 then
		return ctx.rng:pick(fallback)
	end
	return names.FALLBACK
end

-- unlocks -------------------------------------------------------------------------------------------

local function checkUnlocks(state: State, ctx: Ctx)
	local config = ctx.config
	for _, feed in config.Feeds.list do
		if feed.id ~= config.Feeds.FREE_ID then
			local flag = "feed." .. feed.id
			if not Unlocks.has(state, flag) and Requirements.met(state, feed.unlock) then
				Unlocks.grant(state, flag, ctx)
			end
		end
	end
	local tun = config.CattleTuning
	if not Unlocks.has(state, tun.CARE_ALL_FLAG) and Requirements.met(state, tun.CARE_ALL_UNLOCK) then
		Unlocks.grant(state, tun.CARE_ALL_FLAG, ctx)
	end
end
Herd.checkUnlocks = checkUnlocks

-- calf market ---------------------------------------------------------------------------------------

--- Breeds the calf market may offer: flag "breed.<id>" or no unlock requirement at all.
function Herd.availableBreeds(state: State, config: any): { any }
	local out = {}
	local breeds = config.Breeds
	if breeds == nil or breeds.list == nil then
		return out
	end
	for _, breed in breeds.list do
		if breed.unlock == nil or Unlocks.has(state, "breed." .. breed.id) then
			table.insert(out, breed)
		end
	end
	return out
end

local function repTier(state: State, config: any): number
	local n = #config.CalfOffers.list
	return math.floor(clamp(Stats.getRun(state, "rep.tier"), 1, n))
end

--- Un-rounded calf price for these genes before "calf.priceMult" (starter discount included).
function Herd.calfBasePrice(breed: any, genes: Genes, stars: number, starter: boolean, config: any): number
	local base = Cattle.starRow(stars, config).calfPrice
	local breedMult = if finite(breed.priceMult) and breed.priceMult > 0 then breed.priceMult else 1
	local score = clamp(Genetics.score(genes, config.BreedingTuning), 0, 100)
	local price = base * breedMult * (0.85 + 0.3 * score / 100)
	if starter then
		price *= config.CalfOffers.STARTER_DISCOUNT
	end
	return price
end

--- Calf list price for these genes (starter discount included; the rescue is Herd.offerPrice).
function Herd.calfPrice(state: State, breed: any, genes: Genes, stars: number, starter: boolean, config: any): number
	local price = Herd.calfBasePrice(breed, genes, stars, starter, config) * Herd.mult(state, "calf.priceMult", config)
	return math.max(config.CalfOffers.MIN_PRICE, math.floor(price + 0.5))
end

--- True when g is a complete gene set of integers in 0..100 (what Genetics produces).
local function genesValid(g: any): boolean
	if type(g) ~= "table" then
		return false
	end
	for _, trait in Cattle.TRAITS do
		local v = g[trait]
		if not finite(v) or v < 0 or v > 100 or v ~= math.floor(v) then
			return false
		end
	end
	return true
end

--- Repairs one saved calf offer in place; returns false when it must be dropped. The offer must show
--- exactly what BuyCalf will sell: valid genes, stars recomputed from them, a known breed and sex, and a
--- price inside [MIN_PRICE or the lowest modded price, MAX_PRICE_RATIO x the un-modified price]
--- (outside it the price is recomputed with today's modifiers, never kept at a corrupted value).
local function repairOffer(state: State, id: string, offer: any, config: any): boolean
	if type(offer) ~= "table" or not isId(id) or not genesValid(offer.genes) then
		return false
	end
	local breed = config.Breeds and config.Breeds.byId and config.Breeds.byId[offer.breedId]
	if breed == nil or (offer.sex ~= "F" and offer.sex ~= "M") then
		return false
	end
	-- locked content is never sold: same rule as the offer roll (Herd.availableBreeds), round F RT_Gates
	if breed.unlock ~= nil and not Unlocks.has(state, "breed." .. breed.id) then
		return false
	end
	offer.id = id
	offer.genes = copyGenes(offer.genes)
	offer.stars = Cattle.clampStars(Genetics.stars(offer.genes, config.BreedingTuning))
	offer.starter = if offer.starter == true then true else nil
	if type(offer.name) ~= "string" or #offer.name == 0 or #offer.name > MAX_NAME_LEN then
		offer.name = config.Names.FALLBACK
	end
	local cfg = config.CalfOffers
	local base = Herd.calfBasePrice(breed, offer.genes, offer.stars, offer.starter == true, config)
	local floors = config.CattleTuning.MOD_FLOORS
	local floorMult = if type(floors) == "table" and finite(floors["calf.priceMult"]) then floors["calf.priceMult"] else 0
	local lo = math.max(cfg.MIN_PRICE, math.floor(base * floorMult + 0.5))
	local hi = math.max(lo, math.floor(base * cfg.MAX_PRICE_RATIO + 0.5))
	if not finite(offer.price) or offer.price < lo or offer.price > hi or offer.price ~= math.floor(offer.price) then
		offer.price = Herd.calfPrice(state, breed, offer.genes, offer.stars, offer.starter == true, config)
	end
	return true
end

local function makeOffer(state: State, ctx: Ctx, breed: any, quality: number, starter: boolean): CalfOffer
	local config = ctx.config
	local genes = Genetics.random(breed, clamp(quality, 0, 1), ctx.rng, config.BreedingTuning)
	local stars = Cattle.clampStars(Genetics.stars(genes, config.BreedingTuning))
	local sex: "F" | "M" = if ctx.rng:chance(config.CalfOffers.FEMALE_CHANCE) then "F" else "M"
	local offer: CalfOffer = {
		id = Ids.next(state, "o"),
		breedId = breed.id,
		sex = sex,
		genes = copyGenes(genes),
		stars = stars,
		price = Herd.calfPrice(state, breed, genes, stars, starter, config),
		name = pickName(state, ctx, nil),
		starter = if starter then true else nil,
	}
	return offer
end

local function hasStarter(herd: HerdState): boolean
	for _, offer in herd.offers do
		if offer.starter then
			return true
		end
	end
	return false
end

local function ensureStarter(state: State, ctx: Ctx)
	local herd = slice(state)
	if hasStarter(herd) then
		return
	end
	local breeds = Herd.availableBreeds(state, ctx.config)
	if #breeds == 0 then
		return
	end
	local cheapest = breeds[1]
	for _, breed in breeds do
		if (breed.tier or 1) < (cheapest.tier or 1) then
			cheapest = breed
		end
	end
	local offer = makeOffer(state, ctx, cheapest, ctx.config.CalfOffers.STARTER_QUALITY, true)
	herd.offers[offer.id] = offer
end

function Herd.offerSlots(state: State, config: any): number
	local cfg = config.CalfOffers
	local v = Mods.get(state, "calf.offerSlots", cfg.BASE_SLOTS)
	if not finite(v) then
		v = cfg.BASE_SLOTS
	end
	return math.floor(clamp(v + 1e-9, 1, cfg.MAX_SLOTS))
end

--- Replaces every regular offer (the starter stays unless missing). Returns false when no breed is available.
local function refreshOffers(state: State, ctx: Ctx, paid: boolean): boolean
	local config = ctx.config
	local herd = slice(state)
	local breeds = Herd.availableBreeds(state, config)
	if not paid then
		herd.offersIn = config.CalfOffers.REFRESH_SECONDS
		herd.offersAt = ctx.now + herd.offersIn
		herd.rerolls = 0
	end
	if #breeds == 0 then
		herd.offersIn = 1 -- no breed available yet (e.g. Breeding grants its flags later): retry soon
		herd.offersAt = ctx.now + 1
		return false
	end
	for _, id in sortedKeys(herd.offers) do
		if not herd.offers[id].starter then
			herd.offers[id] = nil
		end
	end
	local cfg = config.CalfOffers
	local row = cfg.list[repTier(state, config)]
	local bonus = Mods.get(state, "calf.qualityBonus", 0)
	if not finite(bonus) then
		bonus = 0
	end
	local slots = Herd.offerSlots(state, config)
	for _ = 1, slots do
		local breed = ctx.rng:weighted(breeds, function(b: any): number
			return 1 + row.tierBias * math.max(0, (b.tier or 1) - 1)
		end)
		local q = row.quality + ctx.rng:range(-cfg.QUALITY_SPREAD, cfg.QUALITY_SPREAD) + bonus
		local offer = makeOffer(state, ctx, breed, q, false)
		herd.offers[offer.id] = offer
	end
	ensureStarter(state, ctx)
	ctx.emit("Herd.OffersRefreshed", { paid = paid, count = slots })
	return true
end

--- Yen the player has parked where it can be taken back at will: the research queue refunds the paid
--- price on cancel (read-only look at G9's slice; TECH_FRAME: everyone may read any slice).
function Herd.parkedYen(state: State): number
	local research = (state :: any).research
	local total = 0
	if type(research) == "table" and type(research.queue) == "table" then
		for _, item in research.queue do
			if type(item) == "table" and finite(item.paid) and item.paid > 0 then
				total += item.paid
			end
		end
	end
	return total
end

--- Calves waiting in Breeding's nursery (they can be claimed into the empty pen, so the player is not stuck).
local function nurseryCount(state: State): number
	local breeding = (state :: any).breeding
	local n = 0
	if type(breeding) == "table" and type(breeding.nursery) == "table" then
		for _ in breeding.nursery do
			n += 1
		end
	end
	return n
end

--- True when the player holds meat that turns into yen without buying anything: cut lots in cold storage,
--- dry-aging racks, butchery jobs in progress or butchery output waiting for space (read-only looks at G4's
--- slices state.inventory / state.processing; TECH_FRAME: everyone may read any slice). Herd (L3) may not
--- require Market (L5) to price that stock, so ANY stock counts. That cannot soft-lock anybody: selling the
--- last of it empties storage, and if the yen still do not cover the starter the rescue applies again.
function Herd.stockHeld(state: State): boolean
	local s = state :: any
	local function anyKg(map: any): boolean
		if type(map) ~= "table" then
			return false
		end
		for _, kg in map do
			if finite(kg) and kg > 0.001 then -- ProcessingTuning.KG_EPSILON: smaller lots are deleted
				return true
			end
		end
		return false
	end
	local inventory = s.inventory
	if type(inventory) == "table" then
		if anyKg(inventory.lots) then
			return true
		end
		if type(inventory.racks) == "table" and next(inventory.racks) ~= nil then
			return true
		end
	end
	local processing = s.processing
	if type(processing) == "table" then
		if type(processing.jobs) == "table" and next(processing.jobs) ~= nil then
			return true
		end
		if anyKg(processing.output) then
			return true
		end
	end
	return false
end

--- True while the starter rescue applies: the player owns at most CattleTuning.RESCUE_MAX_ANIMALS animals
--- (pens + nursery), none of them sellable (finished and unlocked), holds no meat (Herd.stockHeld), and
--- cannot afford the starter even counting yen parked in refundable research. Nobody can soft-lock, even
--- with one slow pasture-fed animal. `config` is optional (defaults to the shipped CattleTuning).
function Herd.rescueActive(state: State, offer: CalfOffer, config: any?): boolean
	if offer.starter ~= true then
		return false
	end
	if Herd.stockHeld(state) then
		return false -- wealth sits in cold storage or on the butchery line (round F, RT_Money)
	end
	local tun = if config ~= nil and config.CattleTuning ~= nil then config.CattleTuning else CattleTuningModule
	local maxAnimals = if finite(tun.RESCUE_MAX_ANIMALS) then math.max(0, tun.RESCUE_MAX_ANIMALS) else 0
	if Herd.count(state) + nurseryCount(state) > maxAnimals then
		return false
	end
	if Wallet.balance(state) + Herd.parkedYen(state) >= offer.price then
		return false
	end
	local herd = state.herd
	if type(herd) == "table" then
		for _, cow in (herd :: HerdState).cows do
			if cow.stage == "finished" and cow.lock == nil then
				return false -- it can be sold: the player is not stuck
			end
		end
	end
	return true
end

--- What buying this offer costs right now: 0 for the starter while the rescue applies, else the list price.
function Herd.offerPrice(state: State, offer: CalfOffer, config: any?): number
	if Herd.rescueActive(state, offer, config) then
		return 0
	end
	return offer.price
end

--- Raises a private copy of the offer's calf on reference care with the best unlocked stage feed within its
--- budget and today's modifiers (CattleTuning "Calf-offer projection"). nil for an offer that cannot be sold.
--- Pure with respect to state (reads only). Market (G3) can quote `projection.cow` for an expected sale value.
function Herd.projectOffer(state: State, offer: CalfOffer, config: any): OfferProjection?
	local breeds = config.Breeds
	local breed = breeds and breeds.byId and breeds.byId[offer.breedId]
	if breed == nil or not genesValid(offer.genes) then
		return nil
	end
	local tun = config.CattleTuning
	local cow = Cattle.newCow({
		id = "projection",
		name = if type(offer.name) == "string" then offer.name else config.Names.FALLBACK,
		breedId = offer.breedId,
		sex = if offer.sex == "M" then "M" else "F",
		genes = copyGenes(offer.genes),
		gen = 0,
	}, config)
	local env = Herd.environment(state, config)
	env.crowd = Cattle.crowdFactor(Herd.count(state) + 1, Herd.capacity(state), config)
	local stepSeconds = math.max(1, tun.PROJECTION_STEP)
	local limit = math.max(stepSeconds, tun.PROJECTION_MAX_SECONDS)
	local t, bill = 0, 0
	local firstPerMin: number? = nil
	local finished = false
	while not finished and t < limit do
		local feed = Herd.bestFeed(state, cow, config, false)
		env.feed = feed
		cow.comfort = math.max(cow.comfort, tun.REFERENCE_COMFORT)
		local before = Cattle.feedCostPerMin(cow, feed, env.feedCostMult)
		if firstPerMin == nil then
			firstPerMin = before
		end
		local age0 = cow.age
		finished = Cattle.simulate(cow, stepSeconds, env, config)
		local used = if finished and finite(cow.finishedAge) then math.max(0, (cow.finishedAge :: number) - age0) else stepSeconds
		local after = Cattle.feedCostPerMin(cow, feed, env.feedCostMult)
		bill += (before + after) / 2 * used / 60
		t += used
	end
	return {
		finished = finished,
		finishSeconds = t,
		feedBill = bill,
		feedPerMin = firstPerMin or 0,
		cow = cow,
	}
end

-- Projections cached per offer table (weak keys: dropped with the offer); refreshed every PROJECTION_REFRESH s.
local projectionCache: { [any]: { at: number, value: OfferProjection? } } = setmetatable({}, { __mode = "k" }) :: any

local function cachedProjection(state: State, offer: CalfOffer, config: any, now: number): OfferProjection?
	local hit = projectionCache[offer]
	local refresh = config.CattleTuning.PROJECTION_REFRESH
	if hit ~= nil and math.abs(now - hit.at) < refresh then
		return hit.value
	end
	local value = Herd.projectOffer(state, offer, config)
	projectionCache[offer] = { at = now, value = value }
	return value
end

--- Price of the next paid reroll.
function Herd.rerollCost(state: State, config: any): number
	local cfg = config.CalfOffers
	local herd = slice(state)
	local total, n = 0, 0
	for _, offer in herd.offers do
		if not offer.starter then
			total += offer.price
			n += 1
		end
	end
	local base = if n > 0 then math.max(cfg.REROLL_MIN, cfg.REROLL_FRACTION * total / n) else cfg.REROLL_MIN
	return math.floor(base * (1 + cfg.REROLL_GROWTH * herd.rerolls) + 0.5)
end

-- herd membership -----------------------------------------------------------------------------------

function Herd.addCow(state: State, cow: Cow, ctx: Ctx): boolean
	local herd = slice(state)
	if type(cow) ~= "table" or not isId(cow.id) or herd.cows[cow.id] ~= nil then
		return false
	end
	if not Herd.hasSpace(state, 1) then
		return false
	end
	Cattle.repair(cow, ctx.config)
	herd.cows[cow.id] = cow
	return true
end

function Herd.removeCow(state: State, cowId: string, reason: string, ctx: Ctx): Cow?
	local herd = slice(state)
	local cow = herd.cows[cowId]
	if cow == nil then
		return nil
	end
	herd.cows[cowId] = nil
	ctx.emit("Herd.CowRemoved", { cowId = cowId, name = cow.name, reason = reason })
	return cow
end

function Herd.setLock(state: State, cowId: string, lock: string?): boolean
	local cow = Herd.getCow(state, cowId)
	if cow == nil then
		return false
	end
	cow.lock = lock
	return true
end

function Herd.createCalf(
	state: State,
	params: {
		breedId: string,
		genes: Genes,
		sex: ("F" | "M")?,
		gen: number?,
		sireName: string?,
		damName: string?,
		name: string?,
	},
	ctx: Ctx
): Cow?
	if type(params) ~= "table" or type(params.breedId) ~= "string" or type(params.genes) ~= "table" then
		return nil
	end
	if not Herd.hasSpace(state, 1) then
		return nil
	end
	local config = ctx.config
	local name = params.name
	if type(name) ~= "string" or #name == 0 or #name > MAX_NAME_LEN then
		name = pickName(state, ctx, nil)
	end
	local wanted: any = params.sex
	local sex: "F" | "M" = if wanted == "F" then "F"
		elseif wanted == "M" then "M"
		elseif ctx.rng:chance(config.CalfOffers.FEMALE_CHANCE) then "F"
		else "M"
	local cow = Cattle.newCow({
		id = Ids.next(state, "c"),
		name = name :: string,
		breedId = params.breedId,
		sex = sex,
		genes = params.genes,
		gen = params.gen,
		sireName = params.sireName,
		damName = params.damName,
	}, config)
	cow.feedId = Herd.bestFeed(state, cow, config, false).id
	slice(state).cows[cow.id] = cow
	-- "cows.born" is bumped by Breeding at birth (a calf may wait in its nursery before createCalf runs).
	Stats.max(state, "best.stars", cow.stars)
	ctx.emit("Herd.CalfBorn", { cowId = cow.id, name = cow.name, breedId = cow.breedId, stars = cow.stars })
	return cow
end

-- offline restock (round G, ORCH decision B) --------------------------------------------------------

--- Rolls genes of `breed` aiming at star row `row`: starts at the rep-tier offer quality and bisects the
--- quality (0..1) for up to CalfOffers.RESTOCK_ROLLS draws. Returns the first roll in that row, else the
--- best roll below it (nil when every roll landed above the row), and its stars.
local function rollGenesForRow(state: State, ctx: Ctx, breed: any, row: number): (Genes?, number)
	local config = ctx.config
	local cfg = config.CalfOffers
	local tierRow = cfg.list[repTier(state, config)]
	local bonus = Mods.get(state, "calf.qualityBonus", 0)
	local center = (if tierRow then tierRow.quality else 0.5) + (if finite(bonus) then bonus else 0)
	local q = clamp(center, 0, 1)
	local lo = clamp(center - cfg.QUALITY_SPREAD, 0, 1)
	local hi = clamp(center + cfg.QUALITY_SPREAD, 0, 1)
	local rolls = math.max(1, math.floor(if finite(cfg.RESTOCK_ROLLS) then cfg.RESTOCK_ROLLS else 6))
	local best: Genes? = nil
	local bestStars = 0
	for _ = 1, rolls do
		local g = Genetics.random(breed, q, ctx.rng, config.BreedingTuning)
		local s = Cattle.clampStars(Genetics.stars(g, config.BreedingTuning))
		if s == row then
			return copyGenes(g), s
		elseif s < row then
			if s > bestStars then
				best, bestStars = copyGenes(g), s
			end
			lo = q
		else
			hi = q
		end
		q = (lo + hi) / 2
	end
	return best, bestStars
end

--- Refills one pen while the player is away (Herd.onEvent "Market.CowSold" with payload.restock): a calf of
--- `breedId` in star row `stars` at the normal list price (Herd.calfPrice, not the starter rescue), else the
--- best lower row that fits, else nothing. A calf fits when the wallet covers its price AND its price plus
--- its projected feed bill (Herd.projectOffer) is at most the expected sale of its row: `budget` (the caller
--- passes CalfOffers.RESTOCK_MAX_SHARE x the sale that freed the pen) scaled by the rows' CattleTuning
--- calfPrice. So a restock never buys a calf that would not pay for itself; math.huge = no value check.
--- Needs a free pen and a breed the calf market may offer (Herd.availableBreeds rule). Bumps cows.bought
--- (a paid purchase) and best.stars, emits Herd.CalfBought with restock = true. Returns the animal or nil.
---
--- Legibility (round H, ORCH): every decision bumps a run stat so the Offline.Summary stats deltas can explain
--- the pens afterwards (Herd.RESTOCK_STATS): a bought refill counts in "restock.bought" and its price in
--- "restock.spent" (besides cows.bought and Wallet.spend's yen.spent); a declined refill counts in
--- "restock.declined" and in exactly one reason key "restock.declined.<reason>": unprofitable (an affordable
--- calf would not pay for itself), wallet (no row the wallet covers), noPen (no free pen) or noBreed (the
--- breed is not unlocked, or no calf of a fitting row came up). Pure counters: no restock rule reads them.
Herd.RESTOCK_STATS = table.freeze({
	bought = "restock.bought",
	spent = "restock.spent",
	declined = "restock.declined",
	unprofitable = "restock.declined.unprofitable",
	wallet = "restock.declined.wallet",
	noPen = "restock.declined.noPen",
	noBreed = "restock.declined.noBreed",
})

local function declineRestock(state: State, reason: string): nil
	Stats.inc(state, Herd.RESTOCK_STATS.declined, 1)
	Stats.inc(state, Herd.RESTOCK_STATS[reason], 1)
	return nil
end

function Herd.restock(state: State, breedId: string, stars: number, budget: number, ctx: Ctx): Cow?
	local config = ctx.config
	local herd = state.herd
	if type(herd) ~= "table" or type(breedId) ~= "string" then
		return nil
	end
	if not Herd.hasSpace(state, 1) then
		return declineRestock(state, "noPen")
	end
	local breeds = config.Breeds
	local breed = breeds and breeds.byId and breeds.byId[breedId]
	if breed == nil or (breed.unlock ~= nil and not Unlocks.has(state, "breed." .. breed.id)) then
		return declineRestock(state, "noBreed")
	end
	local wallet = Wallet.balance(state)
	if wallet < config.CalfOffers.MIN_PRICE then
		return declineRestock(state, "wallet")
	end
	if finite(budget) and budget <= 0 then
		return declineRestock(state, "unprofitable")
	end
	local row = Cattle.clampStars(stars)
	local soldRowPrice = math.max(1, Cattle.starRow(row, config).calfPrice)
	-- why the rows below were refused: an affordable calf that would not pay for itself outranks "wallet"
	local sawUnprofitable, sawUnaffordable = false, false
	while row >= 1 do
		local genes, got = rollGenesForRow(state, ctx, breed, row)
		if genes ~= nil then
			local price = Herd.calfPrice(state, breed, genes, got, false, config)
			local sex: "F" | "M" = if ctx.rng:chance(config.CalfOffers.FEMALE_CHANCE) then "F" else "M"
			-- expected sale of this row: the sale that freed the pen, scaled by the rows' list prices
			local value = math.huge
			local bill = 0
			if finite(budget) then
				value = budget * Cattle.starRow(got, config).calfPrice / soldRowPrice
				local projection = Herd.projectOffer(state, {
					id = "restock",
					breedId = breed.id,
					sex = sex,
					genes = genes,
					stars = got,
					price = price,
					name = config.Names.FALLBACK,
				}, config)
				bill = if projection ~= nil then projection.feedBill else 0
			end
			if price <= wallet and price + bill <= value then
				local cow = Cattle.newCow({
					id = Ids.next(state, "c"),
					name = pickName(state, ctx, nil),
					breedId = breed.id,
					sex = sex,
					genes = genes,
					gen = 0,
				}, config)
				cow.price = price
				-- add first (refuses a taken id or a full pen), then pay; a failed payment takes the calf back
				if not Herd.addCow(state, cow, ctx) then
					return declineRestock(state, "noPen")
				end
				if not Wallet.spend(state, price, "calf", ctx) then
					slice(state).cows[cow.id] = nil
					return declineRestock(state, "wallet")
				end
				cow.feedId = Herd.bestFeed(state, cow, config, true).id
				Stats.inc(state, "cows.bought", 1)
				Stats.inc(state, Herd.RESTOCK_STATS.bought, 1)
				Stats.inc(state, Herd.RESTOCK_STATS.spent, price)
				Stats.max(state, "best.stars", cow.stars)
				ctx.emit("Herd.CalfBought", {
					cowId = cow.id,
					name = cow.name,
					breedId = cow.breedId,
					stars = cow.stars,
					price = price,
					restock = true,
				})
				return cow
			end
			if price <= wallet then
				sawUnprofitable = true
			else
				sawUnaffordable = true
			end
			row = math.min(row, got) - 1
		else
			row -= 1
		end
	end
	if sawUnprofitable then
		return declineRestock(state, "unprofitable")
	elseif sawUnaffordable then
		return declineRestock(state, "wallet")
	end
	return declineRestock(state, "noBreed")
end

-- care ----------------------------------------------------------------------------------------------

local function carePower(state: State, config: any): number
	local r = state.monetization and state.monetization.ranch
	return Herd.mult(state, "care.power", config) * (if r and r.equipped == "kit" then 1.15 else 1)
end

-- Applies every ready, unlocked action to one cow. Returns the action ids performed.
local function careCow(state: State, cow: Cow, now: number, power: number, grace: number, config: any): { string }
	local done: { string } = {}
	for _, action in config.CareActions.list do
		if not Herd.careUnlocked(state, action) then
			continue
		end
		local readyAt = cow.care[action.id] or 0
		if now >= readyAt + grace then
			Cattle.applyCare(cow, action, power)
			cow.care[action.id] = now + Herd.careCooldown(state, action, config)
			table.insert(done, action.id)
		end
	end
	return done
end

export type CareEffect = {
	comfort: number, -- comfort points added now (1 dp)
	stress: number, -- stress change now (negative = calmer, 1 dp)
	health: number, -- health change now (1 dp)
	calm: number, -- calm change now (1 dp)
	stressTarget: number, -- change of the stress level it settles towards right after the care (1 dp)
	etaSeconds: number, -- seconds sooner it finishes, measured after CareActions.PREVIEW_SECONDS (whole s, >= 0)
	marbling: number, -- marbling points gained over that window (2 dp)
	seconds: number, -- the preview window (CareActions.PREVIEW_SECONDS)
}

--- What one care action does for THIS animal right now, as numbers for the tutorial and cow screens (round G,
--- ORCH decision D). Raises two private copies (one cared for now at today's care.power, one not) on its
--- current feed and pen for CareActions.PREVIEW_SECONDS and returns the difference. Reads only; ignores the
--- cooldown (a preview of the effect, not of availability). nil for an unknown animal / action, or an animal
--- at the butchery.
function Herd.careEffect(state: State, cowId: string, actionId: string, config: any): CareEffect?
	local cow = Herd.getCow(state, cowId)
	local actions = config.CareActions
	local action = if type(actionId) == "string" then actions.byId[actionId] else nil
	if cow == nil or action == nil or cow.lock == PROCESSING then
		return nil
	end
	local feeds = config.Feeds
	local env = Herd.environment(state, config)
	env.feed = if cow.unfed then feeds.byId[feeds.FREE_ID] else plannedFeed(state, cow, config)
	env.maintenance = Herd.onMaintenance(cow)
	local plain = Util.deepCopy(cow) :: Cow
	local cared = Util.deepCopy(cow) :: Cow
	Cattle.applyCare(cared, action, carePower(state, config))
	local function r1(x: number): number
		return math.floor(x * 10 + 0.5) / 10
	end
	local effect: CareEffect = {
		comfort = r1(cared.comfort - plain.comfort),
		stress = r1(cared.stress - plain.stress),
		health = r1(cared.health - plain.health),
		calm = r1(cared.calm - plain.calm),
		stressTarget = r1(Cattle.stressEquilibrium(cared, env, config) - Cattle.stressEquilibrium(plain, env, config)),
		etaSeconds = 0,
		marbling = 0,
		seconds = 0,
	}
	local horizon = math.max(0, if finite(actions.PREVIEW_SECONDS) then actions.PREVIEW_SECONDS else 60)
	local stepSeconds = math.max(1, if finite(actions.PREVIEW_STEP) then actions.PREVIEW_STEP else 5)
	local t = 0
	while t < horizon do
		local d = math.min(stepSeconds, horizon - t)
		Cattle.simulate(plain, d, env, config)
		Cattle.simulate(cared, d, env, config)
		t += d
	end
	local etaPlain = Cattle.etaSeconds(plain, env, config)
	local etaCared = Cattle.etaSeconds(cared, env, config)
	if etaPlain >= 0 and etaCared >= 0 then
		effect.etaSeconds = math.max(0, math.floor(etaPlain - etaCared + 0.5))
	end
	effect.marbling = math.floor((cared.marbling - plain.marbling) * 100 + 0.5) / 100
	effect.seconds = horizon
	return effect
end

-- lifecycle -----------------------------------------------------------------------------------------

-- Locks some system still explains and releases after a load: Breeding.init clears a "pregnant" lock
-- whose gestation job is gone. Any other lock string in a save ("processing" is never set on a herd cow:
-- Processing removes the animal) would leave the cow unsellable and unreleasable forever, so it is dropped.
local PERSISTENT_LOCKS: { [string]: boolean } = { pregnant = true }
Herd.PERSISTENT_LOCKS = PERSISTENT_LOCKS

function Herd.init(state: State, ctx: Ctx)
	local config = ctx.config
	local fresh = type(state.herd) ~= "table"
	if fresh then
		state.herd = newSlice()
	end
	local herd = state.herd :: any
	-- saves from before the countdown timers: carry the remaining refresh time over from offersAt
	if herd.offersIn == nil and finite(herd.offersAt) and finite(ctx.now) then
		herd.offersIn = clamp(herd.offersAt - ctx.now, 0, config.CalfOffers.REFRESH_SECONDS)
	end
	herd.checkAt = nil -- replaced by checkIn
	herd.autoFeedAt = nil -- replaced by autoFeedIn
	local defaults = newSlice() :: any
	for key, value in defaults do
		if herd[key] == nil or type(herd[key]) ~= type(value) then
			herd[key] = value
		end
	end
	for _, key in { "offersIn", "offersAt", "rerolls", "feedCarry", "checkIn", "autoFeedIn", "lastNow" } do
		if not finite(herd[key]) then
			herd[key] = 0
		end
	end
	herd.rerolls = math.max(0, math.floor(herd.rerolls))
	herd.feedCarry = clamp(herd.feedCarry, 0, 1)
	herd.offersIn = clamp(herd.offersIn, 0, config.CalfOffers.REFRESH_SECONDS)
	herd.checkIn = clamp(herd.checkIn, 0, 1)
	herd.autoFeedIn = clamp(herd.autoFeedIn, 0, config.CattleTuning.AUTO_FEED_INTERVAL)
	if finite(ctx.now) then
		herd.offersAt = ctx.now + herd.offersIn
		-- a step marker from a clock ahead of this server would pull care cooldowns forward on the next step
		if herd.lastNow > ctx.now then
			herd.lastNow = ctx.now
		end
	end
	if type(herd.cows) ~= "table" then
		herd.cows = {}
	end
	if type(herd.offers) ~= "table" then
		herd.offers = {}
	end
	-- repair cows (old / partial / damaged saves)
	for _, id in sortedKeys(herd.cows) do
		local cow = herd.cows[id]
		if type(cow) ~= "table" or not isId(id) then
			herd.cows[id] = nil
		elseif isId(cow.id) and cow.id ~= id and type(herd.cows[cow.id]) == "table" then
			-- the same animal stored under a second key: the copy is not a second cow
			herd.cows[id] = nil
		else
			cow.id = id
			Cattle.repair(cow, config)
			if cow.lock ~= nil and not PERSISTENT_LOCKS[cow.lock] then
				cow.lock = nil
			end
			-- care ready-times written by a server whose clock ran ahead must not lock an action for longer
			-- than one cooldown on this clock; actions that no longer exist are forgotten. The bound uses
			-- max(1, care.cooldownMult) so a legitimate ready-time is never shortened (modifiers may be
			-- partial while systems are still initialising).
			if finite(ctx.now) then
				local cdMult = Mods.get(state, "care.cooldownMult", 1)
				cdMult = if finite(cdMult) then math.max(1, cdMult) else 1
				for _, actionId in sortedKeys(cow.care) do
					local action = config.CareActions.byId[actionId]
					if action == nil then
						cow.care[actionId] = nil
					else
						cow.care[actionId] = math.min(cow.care[actionId], ctx.now + action.cooldown * cdMult)
					end
				end
			end
		end
	end
	-- repair or drop damaged offers (they must sell exactly what they show)
	for _, id in sortedKeys(herd.offers) do
		if not repairOffer(state, id, herd.offers[id], config) then
			herd.offers[id] = nil
		end
	end
	checkUnlocks(state, ctx)
	-- A brand-new slice (or a refresh already due) gets a full board. A loaded board is kept as it is, even
	-- when every regular offer was bought: the refresh timer and the paid-reroll counter stand, and no rng
	-- is drawn, so a rejoin neither refreshes the offers early nor changes the future of the run.
	if fresh or herd.offersIn <= 0 then
		refreshOffers(state, ctx, false)
	else
		ensureStarter(state, ctx)
	end
end

local commands: any = {}

local function restockOnline(state: State, ctx: Ctx, r: any)
	if not Herd.hasSpace(state, 1) then return end
	local offers = slice(state).offers
	local best, cost = nil, math.huge
	for _, id in sortedKeys(offers) do
		local offer = offers[id]
		if r.breeds[offer.breedId] then
			local price = Herd.offerPrice(state, offer, ctx.config)
			if price > 0 and price < cost then best, cost = id, price end
		end
	end
	if best and cost <= r.remaining and Wallet.balance(state) - cost >= r.reserve then
		local ok, result = commands.BuyCalf(state, { offerId = best }, ctx)
		if ok then
			r.remaining -= result.price
			if r.remaining <= 0 then r.enabled.auto_buy = false end
		end
	end
end

function Herd.step(state: State, dt: number, ctx: Ctx)
	local config = ctx.config
	local herd = slice(state)
	local now = ctx.now
	local tun = config.CattleTuning

	-- frozen clock (sim:fastForward keeps ctx.now fixed): pull care ready-times forward by the skipped time
	local skipped = 0
	if herd.lastNow > 0 then
		local rate = (ctx :: any).careClockRate
		if ctx.offline and finite(rate) then
			-- Rebase remaining cooldowns onto this substep's wall clock, including the excess beyond the cap.
			skipped = dt * rate - (now - herd.lastNow)
		else
			skipped = clamp(dt - (now - herd.lastNow), 0, dt)
		end
	end
	herd.lastNow = now
	if skipped ~= 0 then
		for _, cow in herd.cows do
			for actionId, readyAt in cow.care do
				cow.care[actionId] = readyAt - skipped
			end
		end
	end

	-- countdown timers (progress by dt, also during time skips)
	herd.checkIn -= dt
	if herd.checkIn <= 0 then
		checkUnlocks(state, ctx)
		herd.checkIn = 1
	end
	herd.offersIn -= dt
	if herd.offersIn <= 0 then
		refreshOffers(state, ctx, false)
	elseif not hasStarter(herd) then
		ensureStarter(state, ctx)
	end
	herd.offersAt = now + math.max(0, herd.offersIn)

	local feeds = config.Feeds
	local pasture = feeds.byId[feeds.FREE_ID]
	local env = Herd.environment(state, config)

	-- Auto-feed: online it needs Mods "auto.feed" > 0 (Ranch Hands, perks). While the player is away (ctx.offline:
	-- catch-up and purchased time skips; round G, ORCH decision B) unpinned animals follow the same stage-by-stage
	-- choice without staff, just as Market sells offline without a Sales Agent: otherwise a calf restocked while
	-- away would stay on calf feed through its finishing stage and sell below what it cost.
	herd.autoFeedIn = math.max(0, herd.autoFeedIn - dt)
	if (Mods.get(state, "auto.feed", 0) > 0 or ctx.offline == true) and herd.autoFeedIn <= 0 then
		herd.autoFeedIn = tun.AUTO_FEED_INTERVAL
		for _, id in sortedKeys(herd.cows) do
			local cow = herd.cows[id]
			if not cow.feedPinned and cow.lock ~= PROCESSING then
				cow.feedId = Herd.bestFeed(state, cow, config, true).id
			end
		end
	end

	-- auto.care is a strength: staff ~0.1 per Groomer, perks / passes 0.35-0.5 ("basic"); 1 = ideal manual care
	local autoCareRaw = Mods.get(state, "auto.care", 0)
	local autoCare = if finite(autoCareRaw) then clamp(autoCareRaw, 0, 1) else 0
	-- while away the herd gets at least the basic care strength (CareActions.OFFLINE_STRENGTH, round G)
	local offlineCare = config.CareActions.OFFLINE_STRENGTH
	if ctx.offline == true and finite(offlineCare) then
		autoCare = math.max(autoCare, clamp(offlineCare, 0, 1))
	end
	local m: any = state.monetization
	local r = m and m.ranch
	local online = not ctx.offline and r and m.passes
	if online and r.enabled.auto_buy and m.passes.auto_buy and Mods.get(state, "auto.buy", 0) > 0 and now >= (r.nextBuy or 0) then
		r.nextBuy = now + 8
		restockOnline(state, ctx, r)
	end
	local power = carePower(state, config)

	for _, id in sortedKeys(herd.cows) do
		local cow = herd.cows[id]
		if cow.lock == PROCESSING then
			continue -- at the butchery: not fed, not growing
		end

		-- feed: paid continuously; unpaid => grazes pasture this step. A finished animal whose plan is not
		-- pinned waits on the cheap maintenance ration and keeps its condition (env.maintenance).
		local resting = Herd.onMaintenance(cow)
		local feed = plannedFeed(state, cow, config)
		local eaten = feed
		if feed.costPerKgMin > 0 then
			local cost = Cattle.feedCostPerMin(cow, feed, env.feedCostMult) * dt / 60
			local carry = herd.feedCarry + cost
			if Wallet.balance(state) >= carry then
				local whole = math.floor(carry)
				if whole > 0 then
					if Wallet.spend(state, whole, "feed", ctx) then
						carry -= whole
						Stats.inc(state, "feed.yen", whole)
						herd.feedCarry = clamp(carry, 0, 1)
					else
						eaten = pasture
					end
				else
					herd.feedCarry = clamp(carry, 0, 1)
				end
			else
				eaten = pasture
			end
		end
		cow.unfed = if eaten ~= feed then true else nil
		env.feed = eaten
		env.maintenance = resting

		if online and r.enabled.auto_brush and m.passes.auto_brush and Mods.get(state, "auto.brush", 0) > 0 and not cow.lock and cow.stage ~= "finished"
			and (cow.care.brush or 0) <= now then
			local brush = config.CareActions.byId.brush
			if brush and Herd.careUnlocked(state, brush) then
				Cattle.applyCare(cow, brush, power)
				cow.care.brush = now + Herd.careCooldown(state, brush, config)
				ctx.emit("Herd.Cared", { cowId = id, actionId = "brush", actionIds = { "brush" }, auto = true })
			end
		end
		-- automated care (strength = fraction of ideal manual care)
		if autoCare > 0 then
			local done = careCow(state, cow, now, power * autoCare, tun.AUTO_CARE_GRACE, config)
			if #done > 0 and not ctx.offline then
				ctx.emit("Herd.Cared", { cowId = id, actionId = done[1], actionIds = done, auto = true })
			end
		end

		if Cattle.simulate(cow, dt, env, config) then
			Stats.inc(state, "cows.finished", 1)
			ctx.emit("Herd.CowFinished", { cowId = id, name = cow.name })
		end
	end
end

function Herd.derive(state: State, ctx: Ctx)
	if type(state.derived) ~= "table" or type(state.herd) ~= "table" then
		return
	end
	local config = ctx.config
	local herd = slice(state)
	local feeds = config.Feeds
	local env = Herd.environment(state, config)
	local now = if finite(ctx.now) then ctx.now else 0
	local careAllOn = Herd.careAllUnlocked(state, config)
	local cows: { [string]: any } = {}
	local totalCost = 0
	local careReady = 0
	for id, cow in herd.cows do
		local feed = plannedFeed(state, cow, config)
		local resting = Herd.onMaintenance(cow)
		local perMin = if cow.lock == PROCESSING then 0 else Cattle.feedCostPerMin(cow, feed, env.feedCostMult)
		totalCost += perMin
		env.feed = if cow.unfed then feeds.byId[feeds.FREE_ID] else feed
		env.maintenance = resting
		local eta = Cattle.etaSeconds(cow, env, config)
		cows[id] = {
			eta = if eta < 0 then -1 else math.ceil(eta),
			limit = Cattle.limitingFactor(cow, env, config),
			fallback = cow.unfed == true,
			maintenance = resting,
			feedCostPerMin = math.floor(perMin + 0.5),
			progress = math.floor(Cattle.finishProgress(cow, config) * 1000 + 0.5) / 1000,
		}
		if cow.lock ~= PROCESSING then
			for _, action in config.CareActions.list do
				if now >= (cow.care[action.id] or 0) and Herd.careUnlocked(state, action) then
					careReady += 1
					break
				end
			end
		end
	end
	env.maintenance = nil
	-- calf offers: what each one costs now and what raising it takes (reference care, best stage feed)
	local offers: { [string]: any } = {}
	for id, offer in herd.offers do
		local entry: { [string]: any } = { price = Herd.offerPrice(state, offer, config) }
		local p = cachedProjection(state, offer, config, now)
		if p ~= nil then
			entry.finishSeconds = math.ceil(p.finishSeconds)
			entry.finishes = p.finished
			entry.feedBill = math.floor(p.feedBill + 0.5)
			entry.feedPerMin = math.floor(p.feedPerMin + 0.5)
			entry.weight = math.floor(p.cow.weight + 0.5)
			entry.marbling = math.floor(p.cow.marbling * 10 + 0.5) / 10
		end
		offers[id] = entry
	end
	local order = sortedKeys(herd.offers)
	table.sort(order, function(a: string, b: string): boolean
		local oa, ob = herd.offers[a], herd.offers[b]
		if (oa.starter == true) ~= (ob.starter == true) then
			return oa.starter == true
		end
		if oa.price ~= ob.price then
			return oa.price < ob.price
		end
		return a < b
	end)
	local starterFree = false
	for _, offer in herd.offers do
		if offer.starter and Herd.offerPrice(state, offer, config) == 0 then
			starterFree = true
		end
	end
	local capacity = Herd.capacity(state)
	local count = Herd.count(state)
	state.derived.herd = {
		capacity = capacity,
		count = count,
		free = math.max(0, capacity - count),
		feedCostPerMin = math.floor(totalCost + 0.5),
		offerOrder = order,
		offerSlots = Herd.offerSlots(state, config),
		offersRefreshIn = math.max(0, math.ceil(herd.offersIn)),
		rerollCost = Herd.rerollCost(state, config),
		starterFree = starterFree,
		careAllUnlocked = careAllOn,
		careAllReady = careAllOn and careReady > 0,
		careReady = careReady,
		offers = offers,
		autoFeed = Mods.get(state, "auto.feed", 0) > 0,
		autoCare = clamp(Mods.get(state, "auto.care", 0), 0, 1),
		cows = cows,
	}
end

local UNLOCK_EVENTS = {
	["Unlocks.Granted"] = true,
	["Reputation.TierUp"] = true,
	["Market.CowSold"] = true,
	["Processing.CowProcessed"] = true,
	["Kernel.PrestigeDone"] = true,
}

function Herd.onEvent(state: State, name: string, payload: any, ctx: Ctx)
	if type(state.herd) ~= "table" then
		return
	end
	if UNLOCK_EVENTS[name] then
		checkUnlocks(state, ctx)
	end
	-- Offline restock (round G, ORCH decision B): Market flags an animal it auto-sold while the player was away
	-- (catch-up or a purchased time skip) under policy.offlineSell with payload.restock when the player's
	-- policy.offlineRestock is on (G3 owns the switch; saves without it default to on). The sale is already
	-- paid, so the wallet holds the proceeds; the replacement costs at most RESTOCK_MAX_SHARE of that sale.
	if name == "Market.CowSold" and ctx.offline == true and type(payload) == "table" and payload.restock == true then
		local sold = payload.cow
		if type(sold) == "table" and type(sold.breedId) == "string" then
			local total = if finite(payload.total) then math.max(0, payload.total) else 0
			local share = ctx.config.CalfOffers.RESTOCK_MAX_SHARE
			share = if finite(share) then clamp(share, 0, 1) else 0.6
			Herd.restock(state, sold.breedId, if finite(sold.stars) then sold.stars else 1, total * share, ctx)
		end
	end
end

function Herd.onPrestige(state: State, _ctx: Ctx)
	state.herd = newSlice()
end

-- commands ------------------------------------------------------------------------------------------



-- Herd.BuyCalf { offerId } -> { cowId, price }
function commands.BuyCalf(state: State, args: any, ctx: Ctx): (boolean, any)
	if type(args) ~= "table" or not isId(args.offerId) then
		return false, "BadArgs"
	end
	local config = ctx.config
	local herd = slice(state)
	local offer = herd.offers[args.offerId]
	if offer == nil then
		return false, "NotFound"
	end
	local breed = config.Breeds and config.Breeds.byId and config.Breeds.byId[offer.breedId]
	if breed == nil then
		return false, "NotFound"
	end
	if not Herd.hasSpace(state, 1) then
		return false, "Full"
	end
	local price = Herd.offerPrice(state, offer, config)
	if price > 0 and not Wallet.canAfford(state, price) then
		return false, "InsufficientFunds"
	end
	-- mutate
	if price > 0 and not Wallet.spend(state, price, "calf", ctx) then
		return false, "InsufficientFunds"
	end
	local cow = Cattle.newCow({
		id = Ids.next(state, "c"),
		name = offer.name,
		breedId = offer.breedId,
		sex = offer.sex,
		genes = copyGenes(offer.genes),
		gen = 0,
	}, config)
	-- defence in depth: the animal sold must be exactly the one the offer showed
	if cow.stars ~= offer.stars then
		return false, "Invalid"
	end
	cow.price = price
	herd.offers[offer.id] = nil
	cow.feedId = Herd.bestFeed(state, cow, config, false).id
	-- never overwrite an existing cow (id collision): the command fails and the kernel rolls back the spend
	if not Herd.addCow(state, cow, ctx) then
		return false, "Invalid"
	end
	-- a free rescue calf is not a purchase: it must not feed cows.bought (achievements, dailies, tutorial)
	if price > 0 then
		Stats.inc(state, "cows.bought", 1)
	end
	Stats.max(state, "best.stars", cow.stars)
	if offer.starter then
		ensureStarter(state, ctx)
	end
	ctx.emit("Herd.CalfBought", {
		cowId = cow.id,
		name = cow.name,
		breedId = cow.breedId,
		stars = cow.stars,
		price = price,
	})
	return true, { cowId = cow.id, price = price }
end

-- Herd.RerollOffers {} -> { cost }
function commands.RerollOffers(state: State, _args: any, ctx: Ctx): (boolean, any)
	if #Herd.availableBreeds(state, ctx.config) == 0 then
		return false, "Locked"
	end
	local cost = Herd.rerollCost(state, ctx.config)
	if not Wallet.canAfford(state, cost) then
		return false, "InsufficientFunds"
	end
	if not Wallet.spend(state, cost, "calfReroll", ctx) then
		return false, "InsufficientFunds"
	end
	refreshOffers(state, ctx, true)
	slice(state).rerolls += 1
	return true, { cost = cost }
end

-- Herd.SetFeed { feedId = <id> | "auto", cowId = <id> } or { feedId, all = true } -> { count }
function commands.SetFeed(state: State, args: any, ctx: Ctx): (boolean, any)
	if type(args) ~= "table" or not isId(args.feedId) then
		return false, "BadArgs"
	end
	local config = ctx.config
	local herd = slice(state)
	local auto = args.feedId == "auto"
	if not auto then
		local feed = config.Feeds.byId[args.feedId]
		if feed == nil then
			return false, "NotFound"
		end
		if not Herd.feedUnlocked(state, feed, config) then
			return false, "Locked"
		end
	end
	local targets: { Cow } = {}
	if args.all == true then
		for _, id in sortedKeys(herd.cows) do
			local cow = herd.cows[id]
			if cow.lock ~= PROCESSING then
				table.insert(targets, cow)
			end
		end
		if #targets == 0 then
			return false, "NotFound"
		end
	elseif args.all == nil or args.all == false then
		if not isId(args.cowId) then
			return false, "BadArgs"
		end
		local cow = herd.cows[args.cowId]
		if cow == nil then
			return false, "NotFound"
		end
		if cow.lock == PROCESSING then
			return false, "Busy"
		end
		table.insert(targets, cow)
	else
		return false, "BadArgs"
	end
	for _, cow in targets do
		if auto then
			cow.feedPinned = nil
			cow.feedId = Herd.bestFeed(state, cow, config, true).id
		else
			cow.feedPinned = true
			cow.feedId = args.feedId
		end
	end
	ctx.emit("Herd.FeedChanged", { feedId = args.feedId, count = #targets })
	return true, { count = #targets }
end

-- Herd.Care { cowId, actionId } -> { cowId, actionId, readyAt }
function commands.Care(state: State, args: any, ctx: Ctx): (boolean, any)
	if type(args) ~= "table" or not isId(args.cowId) or not isId(args.actionId) then
		return false, "BadArgs"
	end
	local config = ctx.config
	local cow = Herd.getCow(state, args.cowId)
	if cow == nil then
		return false, "NotFound"
	end
	local action = config.CareActions.byId[args.actionId]
	if action == nil then
		return false, "NotFound"
	end
	if cow.lock == PROCESSING then
		return false, "Busy"
	end
	if not Herd.careUnlocked(state, action) then
		return false, "Locked"
	end
	local readyAt = cow.care[action.id] or 0
	if ctx.now < readyAt then
		return false, "Cooldown" -- the ready time is replicated in cow.care[actionId]
	end
	Cattle.applyCare(cow, action, carePower(state, config))
	local nextReady = ctx.now + Herd.careCooldown(state, action, config)
	cow.care[action.id] = nextReady
	Stats.inc(state, "care.actions", 1)
	Stats.inc(state, "care." .. action.id, 1)
	ctx.emit("Herd.Cared", { cowId = cow.id, actionId = action.id, actionIds = { action.id }, auto = false })
	return true, { cowId = cow.id, actionId = action.id, readyAt = nextReady }
end

-- Herd.CareAll {} -> { count, cows }
function commands.CareAll(state: State, _args: any, ctx: Ctx): (boolean, any)
	local config = ctx.config
	if not Herd.careAllUnlocked(state, config) then
		return false, "Locked"
	end
	local herd = slice(state)
	local now = ctx.now
	-- validate first: is anything ready?
	local ready = false
	for _, cow in herd.cows do
		if cow.lock ~= PROCESSING then
			for _, action in config.CareActions.list do
				if Herd.careUnlocked(state, action) and now >= (cow.care[action.id] or 0) then
					ready = true
					break
				end
			end
		end
		if ready then
			break
		end
	end
	if not ready then
		return false, "Cooldown"
	end
	local power = carePower(state, config)
	local count, cowsCared = 0, 0
	for _, id in sortedKeys(herd.cows) do
		local cow = herd.cows[id]
		if cow.lock == PROCESSING then
			continue
		end
		local done = careCow(state, cow, now, power, 0, config)
		if #done > 0 then
			cowsCared += 1
			count += #done
			for _, actionId in done do
				Stats.inc(state, "care." .. actionId, 1)
			end
			ctx.emit("Herd.Cared", { cowId = id, actionId = done[1], actionIds = done, auto = false })
		end
	end
	Stats.inc(state, "care.actions", count)
	return true, { count = count, cows = cowsCared }
end

-- Herd.RerollName { cowId } -> { name }
function commands.RerollName(state: State, args: any, ctx: Ctx): (boolean, any)
	if type(args) ~= "table" or not isId(args.cowId) then
		return false, "BadArgs"
	end
	local cow = Herd.getCow(state, args.cowId)
	if cow == nil then
		return false, "NotFound"
	end
	local name = pickName(state, ctx, cow.name)
	cow.name = name
	ctx.emit("Herd.CowRenamed", { cowId = cow.id, name = name })
	return true, { name = name }
end

-- Herd.Release { cowId } -> { cowId }
function commands.Release(state: State, args: any, ctx: Ctx): (boolean, any)
	if type(args) ~= "table" or not isId(args.cowId) then
		return false, "BadArgs"
	end
	local cow = Herd.getCow(state, args.cowId)
	if cow == nil then
		return false, "NotFound"
	end
	if cow.lock ~= nil then
		return false, "Locked"
	end
	Herd.removeCow(state, cow.id, "released", ctx)
	return true, { cowId = cow.id }
end

-- Herd.SetKeep { cowId, keep: boolean } -> { keep }
function commands.SetKeep(state: State, args: any, _ctx: Ctx): (boolean, any)
	if type(args) ~= "table" or not isId(args.cowId) or type(args.keep) ~= "boolean" then
		return false, "BadArgs"
	end
	local cow = Herd.getCow(state, args.cowId)
	if cow == nil then
		return false, "NotFound"
	end
	cow.keep = if args.keep then true else nil
	return true, { keep = args.keep }
end

Herd.commands = commands

return Herd
