--!strict
-- Market (G3, layer L5): the price game.
--
-- * Price indices per channel ("auction", "cuts") are a PURE function of time: seeded value noise (slow trend +
--   faster wobble + ripple, mean-reverting around 1, clamped ≈ 0.7..1.4) times the multipliers of scheduled
--   market events. Every server and every client computes the same numbers with no networking.
-- * Scheduled events (Market.eventsAt): hourly Auction Festival, Weekend Export Boom, seeded Market Gluts and
--   Gourmet Fairs.
-- * Personal saturation: each sale adds load that decays with a half-life; heavy dumping lowers your own price.
-- * Selling whole animals (Market.SellCow / Market.SellAllFinished), auto-sell policy (Market.SetPolicy) and
--   auto-sell in step when Mods "auto.sell" > 0.
-- * Offline sales (round D, balance lane BH; round E, ORCH decision 2026-12-13): in every offline sub-step
--   (ctx.offline: offline catch-up AND a purchased time skip, sim:fastForward) finished cows are sold under the
--   same policy even without a Sales Agent, one per AUTO_INTERVAL of simulated time, unless the player turned
--   policy.offlineSell (or policy.enabled) off. A time skip is exactly the same amount of real time away: a paid
--   skip never leaves the buyer worse off than waiting. Offline price rule (both paths): a sale is priced at the
--   market of the step's own ctx.now (catch-up: the moment of the absence it simulates; time skip: the present
--   market, frozen, so a skip cannot reach future festival prices). Idling is respected (GAME_FRAME §2).
-- * Offline restock (round G, ORCH decision B): policy.offlineRestock (default true, next to offlineSell) is the
--   player's switch. Market owns the switch and flags every offline auto-sale with payload.restock = true while it
--   is on; the herd system (G1, Herd.onEvent "Market.CowSold") buys the replacement calf (same breed and star row
--   at list price if the wallet covers it after the sale, else the best affordable lower row, else nothing).
--   The sale is paid (Wallet.earn) before the event is emitted, so the wallet already holds the proceeds.
-- * Market.quoteCuts / Market.recordSale for the butchery (G4).
--
-- Pure: no Roblox API, no clock, no global randomness. Time = ctx.now, randomness = ctx.rng (via Grading).

local Types = require("../Types")
local Mods = require("../Mods")
local Wallet = require("../Wallet")
local Stats = require("../Stats")
local Unlocks = require("../Unlocks")
local Herd = require("./Herd")
local Reputation = require("./Reputation")
local Grading = require("../Lib/Grading")
local MarketTuningModule = require("../../Config/MarketTuning")
local GradesModule = require("../../Config/Grades")

type State = Types.State
type Ctx = Types.Ctx
type GradeResult = Grading.GradeResult

export type Policy = {
	enabled: boolean, -- auto-sell allowed at all (only acts while Mods "auto.sell" > 0)
	minQuality: number, -- 1..5: only auto-sell when the worst-case estimated quality reaches this
	holdForEvent: boolean, -- wait out gluts / wait for a festival starting soon (≤ HOLD_WINDOW)
	offlineSell: boolean, -- while away (ctx.offline) sell finished cows under this policy even without auto.sell
	offlineRestock: boolean, -- while away, refill the pen of each animal sold offline (G1 buys; payload.restock)
}

export type Saturation = { load: number, t: number } -- kg-equivalent load at unix time t (decays from there)

export type SaleRecord = {
	cowId: string,
	name: string,
	breedId: string,
	stars: number,
	label: string,
	bms: number,
	total: number,
	at: number,
	auto: boolean,
}

export type MarketState = {
	policy: Policy,
	sat: { [string]: Saturation }, -- by channel id
	history: { SaleRecord }, -- newest first, ≤ HISTORY_CAP
	autoTimer: number, -- seconds accumulated toward the next auto-sell check
	-- (round D's `clock` field is retired in round E: offline sales are paced by simulated dt; init drops it)
}

export type EventEffect = { auction: number, cuts: number, rep: number }

export type MarketEvent = {
	id: string,
	name: string,
	desc: string,
	description: string, -- same text as desc
	icon: string,
	startsAt: number, -- unix seconds
	endsAt: number, -- unix seconds (exclusive)
	effect: EventEffect, -- every field present; 1 = no effect
}

export type PriceLine = { label: string, value: number }

type PriceFactor = { label: string, mult: number, always: boolean }

export type Price = {
	total: number, -- whole yen
	pricePerKg: number, -- total / carcassKg
	carcassKg: number,
	lines: { PriceLine }, -- first line = base; the values sum exactly to total
	index: number, -- auction index used
	saturation: number, -- personal saturation factor used
}

export type CowQuote = {
	estimate: Grading.Estimate,
	pricePerKg: number,
	total: number,
	lines: { PriceLine },
	grade: GradeResult, -- the central estimated grade the quote is priced on
}

local Market: any = { name = "Market" }

local TWO32 = 4294967296

-- ── small helpers ────────────────────────────────────────────────────────────────────────────────

local function finite(v: any, default: number): number
	if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
		return v
	end
	return default
end

local function clamp(x: number, lo: number, hi: number): number
	if x < lo then
		return lo
	elseif x > hi then
		return hi
	end
	return x
end

local function round(x: number, decimals: number): number
	local m = 10 ^ decimals
	return math.floor(x * m + 0.5) / m
end

local function tuningOf(config: any): any
	if type(config) == "table" then
		if type(config.MarketTuning) == "table" then
			return config.MarketTuning
		end
		if type(config.EVENTS) == "table" and type(config.byId) == "table" then
			return config -- MarketTuning passed directly
		end
	end
	return MarketTuningModule
end

local function gradesOf(config: any): any
	if type(config) == "table" and type(config.Grades) == "table" then
		return config.Grades
	end
	return GradesModule
end

local function ctxConfig(ctx: any): any
	return if type(ctx) == "table" then ctx.config else nil
end

local function ctxNow(ctx: any): number
	return finite(if type(ctx) == "table" then ctx.now else nil, 0)
end

local function fmtMult(m: number): string
	local s = string.format("%.2f", m)
	s = (string.gsub(s, "0+$", ""))
	s = (string.gsub(s, "%.$", ""))
	return s
end

-- ── deterministic hashing / value noise ─────────────────────────────────────────────────────────

-- (a * b) mod 2^32 for 0 <= a, b < 2^32 without losing precision in doubles.
local function mul32(a: number, b: number): number
	local alo = a % 65536
	local ahi = (a - alo) / 65536
	return (((ahi * b) % 65536) * 65536 + alo * b) % TWO32
end

-- Uniform [0, 1) from an integer lattice point and a seed (murmur3 fmix32).
local function hash01(i: number, seed: number): number
	local h = (mul32(math.floor(i) % TWO32, 0x9E3779B1) + mul32(math.floor(seed) % TWO32, 0x85EBCA77)) % TWO32
	h = bit32.bxor(h, bit32.rshift(h, 16))
	h = mul32(h, 0x85EBCA6B)
	h = bit32.bxor(h, bit32.rshift(h, 13))
	h = mul32(h, 0xC2B2AE35)
	h = bit32.bxor(h, bit32.rshift(h, 16))
	return h / TWO32
end
Market._hash01 = hash01

-- Smooth value noise in [0, 1].
local function noise(t: number, period: number, seed: number): number
	local p = if period > 0 then period else 1
	local x = t / p
	local i = math.floor(x)
	local f = x - i
	local a = hash01(i, seed)
	local b = hash01(i + 1, seed)
	local s = f * f * (3 - 2 * f)
	return a + (b - a) * s
end

-- ── events (pure functions of time) ─────────────────────────────────────────────────────────────

local function effectOf(def: any): EventEffect
	local e = if type(def.effect) == "table" then def.effect else {}
	return {
		auction = finite(e.auction, 1),
		cuts = finite(e.cuts, 1),
		rep = finite(e.rep, 1),
	}
end

local function makeEvent(def: any, start: number): MarketEvent
	return {
		id = def.id,
		name = def.name,
		desc = def.desc,
		description = def.desc,
		icon = def.icon,
		startsAt = start,
		endsAt = start + def.duration,
		effect = effectOf(def),
	}
end

-- Start of the occurrence inside random slot k, or nil when the slot is empty.
local function slotStart(def: any, k: number, seed: number): number?
	local slot = finite(def.slot, 0)
	if slot <= 0 then
		return nil
	end
	local salt = finite(def.salt, 0)
	if hash01(k, seed + salt) >= finite(def.chance, 0) then
		return nil
	end
	local room = math.max(0, slot - def.duration)
	return k * slot + math.floor(hash01(k, seed + salt + 7919) * room)
end

-- Start of the occurrence of `def` covering t, or nil.
local function activeStart(def: any, t: number, seed: number): number?
	if def.kind == "periodic" then
		local period = finite(def.period, 0)
		if period <= 0 then
			return nil
		end
		local offset = finite(def.offset, 0)
		local k = math.floor((t - offset) / period)
		local start = offset + k * period
		if t >= start and t < start + def.duration then
			return start
		end
		return nil
	elseif def.kind == "random" then
		local slot = finite(def.slot, 0)
		if slot <= 0 then
			return nil
		end
		local k = math.floor(t / slot)
		local start = slotStart(def, k, seed)
		if start and t >= start and t < start + def.duration then
			return start
		end
	end
	return nil
end

-- Scheduled market events active at unix time t, in config order.
function Market.eventsAt(t: number, config: any): { MarketEvent }
	local tuning = tuningOf(config)
	local now = finite(t, 0)
	local out: { MarketEvent } = {}
	for _, def in tuning.EVENTS do
		local start = activeStart(def, now, tuning.SEED)
		if start then
			table.insert(out, makeEvent(def, start))
		end
	end
	return out
end

-- Event occurrences starting in (t, t + horizon], sorted by start time (then id).
function Market.upcomingEvents(t: number, horizon: number, config: any): { MarketEvent }
	local tuning = tuningOf(config)
	local now = finite(t, 0)
	local h = clamp(finite(horizon, 0), 0, 30 * 86400)
	local out: { MarketEvent } = {}
	for _, def in tuning.EVENTS do
		if def.kind == "periodic" then
			local period = finite(def.period, 0)
			if period > 0 then
				local offset = finite(def.offset, 0)
				local k = math.floor((now - offset) / period) + 1
				for _ = 1, 16 do
					local start = offset + k * period
					if start > now + h then
						break
					end
					if start > now then
						table.insert(out, makeEvent(def, start))
					end
					k += 1
				end
			end
		elseif def.kind == "random" then
			local slot = finite(def.slot, 0)
			if slot > 0 then
				local k0 = math.floor(now / slot)
				local k1 = math.min(math.floor((now + h) / slot), k0 + 64)
				for k = k0, k1 do
					local start = slotStart(def, k, tuning.SEED)
					if start and start > now and start <= now + h then
						table.insert(out, makeEvent(def, start))
					end
				end
			end
		end
	end
	table.sort(out, function(a: MarketEvent, b: MarketEvent): boolean
		if a.startsAt ~= b.startsAt then
			return a.startsAt < b.startsAt
		end
		return a.id < b.id
	end)
	return out
end

-- Product of active event multipliers for a channel ("auction" | "cuts" | "rep"), clamped.
function Market.eventMult(channel: string, t: number, config: any): number
	local tuning = tuningOf(config)
	local mult = 1
	for _, ev in Market.eventsAt(t, config) do
		mult *= finite((ev.effect :: any)[channel], 1)
	end
	return clamp(mult, finite(tuning.EVENT_MULT_MIN, 0.5), finite(tuning.EVENT_MULT_MAX, 2))
end

-- ── indices ─────────────────────────────────────────────────────────────────────────────────────

-- Index without event effects (the smooth noise curve), rounded to 4 decimals. Unknown channel -> 1.
function Market.baseIndexAt(channel: string, t: number, config: any): number
	local tuning = tuningOf(config)
	local ch = tuning.byId[channel]
	if not ch then
		return 1
	end
	local now = finite(t, 0)
	local seed = tuning.SEED + ch.seed * 101
	local v = 1
		+ ch.trendAmp * (2 * noise(now, ch.trendPeriod, seed + 1) - 1)
		+ ch.wobbleAmp * (2 * noise(now, ch.wobblePeriod, seed + 2) - 1)
		+ ch.rippleAmp * (2 * noise(now, ch.ripplePeriod, seed + 3) - 1)
	return round(clamp(v, ch.min, ch.max), 4)
end

-- GAME_FRAME §5: PURE function of time. Smooth index × active event multipliers for that channel.
function Market.indexAt(channel: string, t: number, config: any): number
	local tuning = tuningOf(config)
	if not tuning.byId[channel] then
		return 1
	end
	return round(Market.baseIndexAt(channel, t, config) * Market.eventMult(channel, t, config), 4)
end

-- GAME_FRAME §5: current price multiplier for a channel ("auction" | "cuts").
function Market.index(state: State, channel: string, ctx: Ctx): number
	return Market.indexAt(channel, ctxNow(ctx), ctxConfig(ctx))
end

-- ── saturation ──────────────────────────────────────────────────────────────────────────────────

-- Decayed personal load (kg-equivalent) on a channel at unix time `now`.
function Market.load(state: State, channel: string, now: number, config: any): number
	local m = (state :: any).market
	if type(m) ~= "table" or type(m.sat) ~= "table" then
		return 0
	end
	local e = m.sat[channel]
	if type(e) ~= "table" then
		return 0
	end
	local tuning = tuningOf(config)
	local halfLife = math.max(1, finite(tuning.SATURATION.HALF_LIFE, 300))
	local age = math.max(0, finite(now, 0) - finite(e.t, 0))
	return math.max(0, finite(e.load, 0)) * 0.5 ^ (age / halfLife)
end

-- Load at which the saturation penalty is half of DEPTH (grows with herd capacity).
function Market.softKg(state: State, config: any): number
	local S = tuningOf(config).SATURATION
	local cap = finite(Herd.capacity(state), 0)
	return math.max(1, S.SOFT_KG_BASE + S.SOFT_KG_PER_PEN * math.max(0, cap))
end

-- Personal saturation factor (MIN_FACTOR..1) for a channel right now.
function Market.saturation(state: State, channel: string, ctx: Ctx): number
	local config = ctxConfig(ctx)
	local S = tuningOf(config).SATURATION
	local load = Market.load(state, channel, ctxNow(ctx), config)
	if load <= 0 then
		return 1
	end
	local soft = Market.softKg(state, config)
	return round(math.max(S.MIN_FACTOR, 1 - S.DEPTH * load / (load + soft)), 4)
end

-- GAME_FRAME §5: feeds saturation. kg = carcass kg (auction) or kg of cuts sold (cuts).
-- Applies Mods "market.saturationMult". Unknown channels and invalid kg are ignored.
function Market.recordSale(state: State, channel: string, kg: number, ctx: Ctx)
	local m = (state :: any).market
	if type(m) ~= "table" or type(channel) ~= "string" then
		return
	end
	local config = ctxConfig(ctx)
	local tuning = tuningOf(config)
	if not tuning.byId[channel] then
		return
	end
	local amount = finite(kg, 0)
	if amount <= 0 then
		return
	end
	if type(m.sat) ~= "table" then
		m.sat = {}
	end
	local now = ctxNow(ctx)
	local mult = math.max(0, finite(Mods.get(state, "market.saturationMult", 1), 1))
	local current = Market.load(state, channel, now, config)
	m.sat[channel] = { load = round(current + amount * mult, 2), t = now }
end

-- ── pricing ─────────────────────────────────────────────────────────────────────────────────────

-- Pedigree value multiplier of an animal: Breeds.byId[breedId].priceMult (G2) × STAR_PREMIUM[stars].
-- The auction applies both factors (as separate breakdown lines in priceCow); other channels that sell an
-- animal's meat (butchery lots) can carry this product so a 5★ carcass is not priced like a 1★ one.
-- Unknown breed counts ×1; stars are clamped to 1..5.
function Market.pedigreeMult(cow: any, config: any): number
	local tuning = tuningOf(config)
	local breedMult = 1
	local breeds = if type(config) == "table" then config.Breeds else nil
	local breedId = if type(cow) == "table" then cow.breedId else nil
	local breed = if type(breeds) == "table" and type(breeds.byId) == "table" and type(breedId) == "string"
		then breeds.byId[breedId]
		else nil
	if type(breed) == "table" then
		breedMult = math.max(0, finite(breed.priceMult, 1))
	end
	local stars = clamp(math.floor(finite(if type(cow) == "table" then cow.stars else nil, 1)), 1, 5)
	local starMult = math.max(0, finite(tuning.STAR_PREMIUM and tuning.STAR_PREMIUM[stars], 1))
	return breedMult * starMult
end

-- Price a whole animal for a given grade at the current market (no rng). Lines explain every factor.
function Market.priceCow(state: State, cow: any, grade: GradeResult, ctx: Ctx): Price
	local config = ctxConfig(ctx)
	local tuning = tuningOf(config)
	local grades = gradesOf(config)

	local carcass = math.max(0, finite(grade.carcassKg, 0))
	local basePerKg = finite(tuning.BASE_PRICE_PER_KG, 0)
	local base = carcass * basePerKg
	local q = clamp(math.floor(finite(grade.quality, 1)), 1, 5)
	local bms = clamp(math.floor(finite(grade.bms, 1)), 1, 12)

	local factors: { PriceFactor } = {}

	local qEntry = grades.byQuality and grades.byQuality[q]
	local qName = if qEntry then ` {qEntry.name}` else ""
	table.insert(factors, { label = `Quality {q}{qName}`, mult = finite(grades.QUALITY_MULT[q], 1), always = true })
	table.insert(
		factors,
		{ label = `Yield {grade.yield}`, mult = finite(grades.YIELD_MULT[grade.yield], 1), always = true }
	)

	local paidBms = math.min(bms, grades.MAX_BMS_FOR_QUALITY[q])
	local bmsEntry = grades.BMS[paidBms]
	table.insert(factors, {
		label = `BMS {paidBms} premium`,
		mult = if bmsEntry then finite(bmsEntry.priceMult, 1) else 1,
		always = false,
	})

	local breeds = if type(config) == "table" then config.Breeds else nil
	local breed = if breeds and breeds.byId then breeds.byId[cow.breedId] else nil
	if breed then
		table.insert(factors, { label = `{breed.name} breed`, mult = finite(breed.priceMult, 1), always = false })
	end

	local stars = clamp(math.floor(finite(cow.stars, 1)), 1, 5)
	table.insert(factors, {
		label = `{stars}-star pedigree`,
		mult = finite(tuning.STAR_PREMIUM[stars], 1),
		always = false,
	})

	local idx = Market.index(state, "auction", ctx)
	local idxLabel = "Auction index"
	local active = Market.eventsAt(ctxNow(ctx), config)
	local names = {}
	for _, ev in active do
		if ev.effect.auction ~= 1 then
			table.insert(names, ev.name)
		end
	end
	if #names > 0 then
		idxLabel ..= ` ({table.concat(names, ", ")})`
	end
	table.insert(factors, { label = idxLabel, mult = idx, always = true })

	local sellMods = math.max(0, finite(Mods.get(state, "market.sellPrice", 1), 1))
		* math.max(0, finite(Mods.get(state, "market.auctionPrice", 1), 1))
	table.insert(factors, { label = "Sale bonuses", mult = sellMods, always = false })

	local sat = Market.saturation(state, "auction", ctx)
	table.insert(factors, { label = "Your recent sales (saturation)", mult = sat, always = false })

	local lines: { PriceLine } = {}
	local running = base
	local shown = math.floor(running + 0.5)
	table.insert(lines, {
		label = `Carcass {string.format("%.1f", carcass)} kg × ¥{fmtMult(basePerKg)}/kg`,
		value = shown,
	})
	for _, f in factors do
		if f.always or math.abs(f.mult - 1) > 1e-9 then
			running *= f.mult
			local nextShown = math.floor(running + 0.5)
			table.insert(lines, { label = `{f.label} ×{fmtMult(f.mult)}`, value = nextShown - shown })
			shown = nextShown
		end
	end
	local total = math.max(0, shown)
	if total ~= shown then
		-- only possible with a negative running value, which the clamps above prevent; keep lines consistent
		table.insert(lines, { label = "Minimum price", value = total - shown })
	end

	return {
		total = total,
		pricePerKg = if carcass > 0 then round(total / carcass, 1) else 0,
		carcassKg = carcass,
		lines = lines,
		index = idx,
		saturation = sat,
	}
end

-- GAME_FRAME §5: what selling now would pay, priced on the central deterministic estimate (no rng).
function Market.quoteCow(state: State, cow: any, ctx: Ctx): CowQuote
	local est = Grading.estimate(cow, state, ctx)
	local price = Market.priceCow(state, cow, est.grade, ctx)
	return {
		estimate = est,
		pricePerKg = price.pricePerKg,
		total = price.total,
		lines = price.lines,
		grade = est.grade,
	}
end

-- GAME_FRAME §5: yen for `kg` of a cut at `quality` sold wholesale right now. 0 for an unknown cut or
-- non-positive kg. = kg × BASE_PRICE_PER_KG × CUTS_VALUE_ADD × cut.priceMult × QUALITY_MULT[quality]
--   × index("cuts") × Mods market.sellPrice × market.cutPrice × saturation("cuts"), rounded to whole yen.
function Market.quoteCuts(state: State, cutId: string, quality: number, kg: number, ctx: Ctx): number
	local config = ctxConfig(ctx)
	local tuning = tuningOf(config)
	local grades = gradesOf(config)
	local cuts = if type(config) == "table" then config.Cuts else nil
	local cut = if type(cuts) == "table" and type(cuts.byId) == "table" and type(cutId) == "string"
		then cuts.byId[cutId]
		else nil
	if not cut then
		return 0
	end
	local amount = finite(kg, 0)
	if amount <= 0 then
		return 0
	end
	local q = clamp(math.floor(finite(quality, 1)), 1, 5)
	local price = amount
		* finite(tuning.BASE_PRICE_PER_KG, 0)
		* finite(tuning.CUTS_VALUE_ADD, 1)
		* math.max(0, finite(cut.priceMult, 1))
		* finite(grades.QUALITY_MULT[q], 1)
		* Market.index(state, "cuts", ctx)
		* math.max(0, finite(Mods.get(state, "market.sellPrice", 1), 1))
		* math.max(0, finite(Mods.get(state, "market.cutPrice", 1), 1))
		* Market.saturation(state, "cuts", ctx)
	return math.max(0, math.floor(price + 0.5))
end

-- ── auto-sell decisions ─────────────────────────────────────────────────────────────────────────

-- Why a hold-for-event policy would wait right now (nil = do not wait).
-- Waits while an active glut ends within HOLD_WINDOW, or while no favourable auction event is active and
-- one starts within HOLD_WINDOW. Never waits while a favourable auction event is running.
function Market.holdReason(t: number, config: any): string?
	local tuning = tuningOf(config)
	local window = math.max(0, finite(tuning.HOLD_WINDOW, 0))
	local now = finite(t, 0)
	local active = Market.eventsAt(now, config)
	local mult = 1
	for _, ev in active do
		mult *= ev.effect.auction
	end
	if mult > 1 then
		return nil
	end
	if mult < 1 then
		for _, ev in active do
			if ev.effect.auction < 1 and ev.endsAt - now <= window then
				return `Waiting out the {ev.name}`
			end
		end
	end
	for _, ev in Market.upcomingEvents(now, window, config) do
		if ev.effect.auction > 1 then
			return `Holding for the {ev.name}`
		end
	end
	return nil
end

local function policyOf(state: State): Policy
	local m = (state :: any).market
	if type(m) == "table" and type(m.policy) == "table" then
		return m.policy
	end
	return { enabled = true, minQuality = 1, holdForEvent = false, offlineSell = true, offlineRestock = true }
end

-- Whether the butchery's auto-queue (G4 Processing) would take this finished cow, so auto-sell leaves it
-- alone (the player's butchery policy wins). Reads state.processing as data (no require; Processing is L6):
-- true when Mods "auto.process" > 0, processing.auto.enabled == true, "sys.processing" is unlocked and
-- Grading.estimate(cow).bmsMax >= processing.auto.minBms (minBms <= 0 = every finished cow).
function Market.butcheryClaims(state: State, cow: any, ctx: Ctx): boolean
	local policy = policyOf(state)
	if ctx.offline and policy.enabled and policy.offlineSell ~= false then return false end
	local p = (state :: any).processing
	if type(p) ~= "table" or type(p.auto) ~= "table" or p.auto.enabled ~= true then
		return false
	end
	if finite(Mods.get(state, "auto.process", 0), 0) <= 0 then
		return false
	end
	if not Unlocks.has(state, "sys.processing") then
		return false
	end
	local minBms = finite(p.auto.minBms, 0)
	if minBms <= 0 then
		return true
	end
	local est = Grading.estimate(cow, state, ctx)
	return est.bmsMax >= minBms
end

-- Whether auto-sell may take this cow now, ignoring the event hold. Returns (ok, reasonCode).
-- reasonCode: "ok" | "notFinished" | "locked" | "keep" | "belowMinQuality" | "butchery".
function Market.autoSellEligible(state: State, cow: any, ctx: Ctx): (boolean, string)
	if type(cow) ~= "table" or cow.stage ~= "finished" then
		return false, "notFinished"
	end
	if cow.lock ~= nil then
		return false, "locked"
	end
	if cow.keep == true then
		return false, "keep"
	end
	local policy = policyOf(state)
	local minQ = clamp(math.floor(finite(policy.minQuality, 1)), 1, 5)
	if minQ > 1 then
		local est = Grading.estimate(cow, state, ctx)
		if est.qualityMin < minQ then
			return false, "belowMinQuality"
		end
	end
	if Market.butcheryClaims(state, cow, ctx) then
		return false, "butchery"
	end
	return true, "ok"
end

-- ── selling ─────────────────────────────────────────────────────────────────────────────────────

local function sortedCowIds(state: State): { string }
	local herd = (state :: any).herd
	local ids: { string } = {}
	if type(herd) == "table" and type(herd.cows) == "table" then
		for id in herd.cows do
			if type(id) == "string" then
				table.insert(ids, id)
			end
		end
	end
	table.sort(ids)
	return ids
end

local function cowsTable(state: State): { [string]: any }
	local herd = (state :: any).herd
	if type(herd) == "table" and type(herd.cows) == "table" then
		return herd.cows
	end
	return {}
end

-- Reputation for an auction sale, credited exactly once, here (seam agreed with G6a, design/requests/G3.md).
-- Amount = Reputation's own formula (Reputation.saleValue, ReputationTiers.SALE_REP) × the active market events'
-- rep multiplier (Auction Festival ×1.5); Reputation.add applies "reputation.gain". The CowSold payload always
-- carries the result as a numeric `rep`, the signal for Reputation.onEvent not to credit the sale again.
-- Returns (points added, event multiplier used).
local function awardRep(state: State, grade: GradeResult, total: number, ctx: Ctx): (number, number)
	local config = ctxConfig(ctx)
	local base = finite(Reputation.saleValue(grade, total, "auction", config), 0)
	local repMult = Market.eventMult("rep", ctxNow(ctx), config)
	if base <= 0 then
		return 0, repMult
	end
	return finite(Reputation.add(state, base * repMult, "sale", ctx), 0), repMult
end

-- Grades, removes, pays and records one animal. Caller has validated that the cow exists, is unlocked and
-- is in a sellable stage. Returns the Market.CowSold payload (also emitted).
local function sellOne(state: State, cow: any, ctx: Ctx, auto: boolean): { [string]: any }
	local config = ctxConfig(ctx)
	local tuning = tuningOf(config)
	local m = (state :: any).market

	local grade = Grading.evaluate(cow, state, ctx)
	local price = Market.priceCow(state, cow, grade, ctx)
	local total = price.total

	local priorBest = Stats.get(state, "best.sale")
	local priorBms = Stats.get(state, "best.bms")
	local labelKey = "cows.graded." .. grade.label
	local firstOfLabel = Stats.get(state, labelKey) <= 0

	local summary = {
		id = cow.id,
		name = cow.name,
		breedId = cow.breedId,
		stars = cow.stars,
		sex = cow.sex,
		gen = cow.gen,
	}

	local removed = Herd.removeCow(state, cow.id, "sold", ctx)
	if removed == nil then
		-- Validated above, so this is an integration fault: throw so the kernel rolls the command back.
		error(`Market: Herd.removeCow refused {tostring(cow.id)}`)
	end

	local paid = 0
	if total > 0 then
		paid = Wallet.earn(state, total, "auction", ctx)
	end

	local rep, repMult = awardRep(state, grade, total, ctx)

	Market.recordSale(state, "auction", grade.carcassKg, ctx)

	Stats.inc(state, "cows.sold", 1)
	Stats.inc(state, labelKey, 1)
	Stats.max(state, "best.bms", grade.bms)
	Stats.max(state, "best.sale", total)
	Stats.max(state, "best.stars", finite(cow.stars, 1))
	if paid > 0 then
		Stats.inc(state, "sales.auction.yen", paid)
	end

	if type(m) == "table" then
		if type(m.history) ~= "table" then
			m.history = {}
		end
		table.insert(m.history, 1, {
			cowId = cow.id,
			name = cow.name,
			breedId = cow.breedId,
			stars = finite(cow.stars, 1),
			label = grade.label,
			bms = grade.bms,
			total = total,
			at = ctxNow(ctx),
			auto = auto,
		})
		local cap = math.max(1, math.floor(finite(tuning.HISTORY_CAP, 20)))
		while #m.history > cap do
			table.remove(m.history)
		end
	end

	-- Offline restock signal (round G, ORCH B): an animal auto-sold while away (catch-up or time skip) with the
	-- player's policy.offlineRestock on asks the herd system to refill its pen (G1 Herd.onEvent buys the calf).
	local offline = type(ctx) == "table" and ctx.offline == true
	local restock = offline and auto and policyOf(state).offlineRestock ~= false

	local eventNames = {}
	for _, ev in Market.eventsAt(ctxNow(ctx), config) do
		table.insert(eventNames, ev.name)
	end

	local payload = {
		cowId = cow.id,
		cow = summary,
		grade = grade,
		total = total,
		lines = price.lines,
		personalBest = total > priorBest,
		channel = "auction",
		auto = auto,
		-- G3 additions
		offline = offline, -- sold during offline catch-up / a time skip
		restock = restock, -- round G: refill this animal's pen (offline auto-sale and policy.offlineRestock on)
		pricePerKg = price.pricePerKg,
		rep = rep, -- reputation credited for this sale; always numeric => Reputation.onEvent does not credit it again
		repMult = repMult, -- market event reputation multiplier that applied (1 = none)
		index = price.index,
		saturation = price.saturation,
		events = eventNames,
		bestBms = grade.bms > priorBms,
		firstOfLabel = firstOfLabel,
		explain = Grading.explain(grade, (gradesOf(config))),
	}
	if type(ctx) == "table" and type(ctx.emit) == "function" then
		ctx.emit("Market.CowSold", payload)
	end
	return payload
end

-- ── slice life-cycle ────────────────────────────────────────────────────────────────────────────

local function sortedKeysOf(dict: { [any]: any }): { string }
	local keys: { string } = {}
	for k in dict do
		if type(k) == "string" then
			table.insert(keys, k)
		end
	end
	table.sort(keys)
	return keys
end

local function defaultPolicy(): Policy
	return { enabled = true, minQuality = 1, holdForEvent = false, offlineSell = true, offlineRestock = true }
end

function Market.init(state: State, ctx: Ctx)
	local s: any = state
	local m = s.market
	if type(m) ~= "table" then
		m = {}
		s.market = m
	end
	if type(m.policy) ~= "table" then
		m.policy = defaultPolicy()
	end
	local p = m.policy
	if type(p.enabled) ~= "boolean" then
		p.enabled = true
	end
	if type(p.holdForEvent) ~= "boolean" then
		p.holdForEvent = false
	end
	if type(p.offlineSell) ~= "boolean" then
		p.offlineSell = true
	end
	-- Round G: saves written before offlineRestock existed (schema 1) get the default, on.
	if type(p.offlineRestock) ~= "boolean" then
		p.offlineRestock = true
	end
	p.minQuality = clamp(math.floor(finite(p.minQuality, 1)), 1, 5)

	if type(m.sat) ~= "table" then
		m.sat = {}
	end
	-- Loaded values are untrusted (verifier round C): drop unreadable entries, clamp the load to
	-- SATURATION.MAX_LOAD and a time stamp from the future (corruption, or a server hop onto a slower clock)
	-- to now, so the penalty always decays from here instead of freezing until that clock is reached.
	local tuning = tuningOf(ctxConfig(ctx))
	local now = finite(if type(ctx) == "table" then ctx.now else nil, 0)
	local maxLoad = math.max(1, finite(tuning.SATURATION.MAX_LOAD, 500000))
	for _, key in sortedKeysOf(m.sat) do
		local e = m.sat[key]
		if not tuning.byId[key] or type(e) ~= "table" or finite(e.load, -1) < 0 or finite(e.t, -1) < 0 then
			m.sat[key] = nil
		else
			if e.load > maxLoad then
				e.load = maxLoad
			end
			if now > 0 and e.t > now then
				e.t = now
			end
		end
	end
	for key in m.sat do
		if type(key) ~= "string" then
			m.sat[key] = nil
		end
	end

	-- History is display-only: keep the readable entries, in order, as a proper array.
	local history = {}
	if type(m.history) == "table" then
		for _, entry in ipairs(m.history) do
			if type(entry) == "table" then
				table.insert(history, entry)
			end
		end
	end
	local cap = math.max(1, math.floor(finite(tuning.HISTORY_CAP, 20)))
	while #history > cap do
		table.remove(history)
	end
	m.history = history

	-- A stored timer never holds more than one interval (a corrupted 1e12 would otherwise grant that many checks).
	local interval = math.max(0.1, finite(tuning.AUTO_INTERVAL, 2))
	m.autoTimer = clamp(finite(m.autoTimer, 0), 0, interval)

	-- Round D stored the last step's clock to pace offline sales by real time; round E paces them by simulated dt
	-- (a time skip counts like real time away), so a saved `clock` is dead data: drop it.
	m.clock = nil
end

function Market.step(state: State, dt: number, ctx: Ctx)
	local m = (state :: any).market
	if type(m) ~= "table" then
		return
	end
	local config = ctxConfig(ctx)
	local tuning = tuningOf(config)
	local now = ctxNow(ctx)

	-- Saturation decay. Market.load decays lazily by the clock (now - e.t), which covers online play and
	-- offline catch-up. During a time skip (sim:fastForward) ctx.now does not advance, so the simulated time
	-- the clock did not cover (dt - clock age) is decayed here as well; otherwise a skip full of auto-sales
	-- would pile up load that never fades. Online steps (dt == clock age) write nothing. Fully decayed
	-- entries are forgotten to keep the save small.
	if type(m.sat) == "table" then
		local S = tuning.SATURATION
		local forget = finite(S.FORGET_BELOW, 0.5)
		local halfLife = math.max(1, finite(S.HALF_LIFE, 300))
		local simulated = math.max(0, finite(dt, 0))
		for _, ch in tuning.list do
			local e = m.sat[ch.id]
			if e ~= nil then
				local load = Market.load(state, ch.id, now, config)
				if type(e) == "table" then
					local extra = simulated - math.max(0, now - finite(e.t, 0))
					if extra > 1e-3 then
						load *= 0.5 ^ (extra / halfLife)
						if load >= forget then
							e.load = round(load, 2)
							e.t = now
						end
					end
				end
				if load < forget then
					m.sat[ch.id] = nil
				end
			end
		end
	end

	local simulatedDt = math.max(0, finite(dt, 0))

	-- Auto-sell: online it needs Mods "auto.sell" > 0 (Sales Agents). In every offline sub-step (ctx.offline:
	-- catch-up and purchased time skips alike, ORCH 2026-12-13) finished cows are also sold without staff when
	-- policy.offlineSell is on, one per AUTO_INTERVAL of simulated time. The abuse limits stay elsewhere: the
	-- daily skip cap (G8 Monetization) and the offline price rule (priced at the step's ctx.now, see header).
	local strength = finite(Mods.get(state, "auto.sell", 0), 0)
	local policy = m.policy
	local offline = type(ctx) == "table" and ctx.offline == true
	local offlineSell = strength <= 0 and offline and type(policy) == "table" and policy.offlineSell ~= false
	if type(policy) ~= "table" or not policy.enabled or (strength <= 0 and not offlineSell) then
		m.autoTimer = 0
		return
	end

	local interval = math.max(0.1, finite(tuning.AUTO_INTERVAL, 2))
	m.autoTimer = math.max(0, finite(m.autoTimer, 0)) + simulatedDt
	if m.autoTimer < interval then
		return
	end
	local checks = math.floor(m.autoTimer / interval)
	m.autoTimer = math.max(0, m.autoTimer - checks * interval)

	if policy.holdForEvent and Market.holdReason(now, config) ~= nil then
		return
	end

	local budget = checks * (if strength > 0 then math.max(1, math.floor(strength)) else 1)
	local cows = cowsTable(state)
	for _, id in sortedCowIds(state) do
		if budget <= 0 then
			break
		end
		local cow = cows[id]
		if cow ~= nil and Market.autoSellEligible(state, cow, ctx) then
			sellOne(state, cow, ctx, true)
			budget -= 1
		end
	end
end

-- Compact quote shape published in derived.market.quotes / offerQuotes (display only).
local function compactQuote(q: CowQuote): { [string]: any }
	return {
		total = q.total,
		pricePerKg = q.pricePerKg,
		label = q.estimate.label,
		labelMin = q.estimate.labelMin,
		labelMax = q.estimate.labelMax,
		bmsMin = q.estimate.bmsMin,
		bmsMax = q.estimate.bmsMax,
		quality = q.grade.quality,
		limiting = q.grade.limiting,
	}
end

-- Calf-offer projections (Herd.projectOffer raises a private copy of the calf to finish: expensive), cached per
-- offer table (weak keys: dropped with the offer) and refreshed every CattleTuning.PROJECTION_REFRESH s of ctx.now,
-- the same cadence as G1's own cache. The quote on top is recomputed every derive (index, saturation move).
local offerProjections: { [any]: { at: number, value: any } } = setmetatable({}, { __mode = "k" }) :: any

local function offerProjection(state: State, offer: any, config: any, now: number): any
	local tun = if type(config) == "table" then config.CattleTuning else nil
	local refresh = math.max(1, finite(if type(tun) == "table" then tun.PROJECTION_REFRESH else nil, 15))
	local hit = offerProjections[offer]
	if hit ~= nil and math.abs(now - hit.at) < refresh then
		return hit.value
	end
	local ok, p = pcall(Herd.projectOffer, state, offer, config)
	local value = if ok and type(p) == "table" and type(p.cow) == "table" then p else nil
	offerProjections[offer] = { at = now, value = value }
	return value
end

-- G1 round D (for BH): expected auction value of each calf offer = Market.quoteCow on Herd.projectOffer's
-- finished copy at today's market. Offers without a projection are skipped. Entry = compact quote + `finishes`.
local function deriveOfferQuotes(state: State, ctx: Ctx, config: any, now: number): { [string]: any }
	local out: { [string]: any } = {}
	local herd = (state :: any).herd
	if type(herd) ~= "table" or type(herd.offers) ~= "table" or type(config) ~= "table" then
		return out
	end
	for _, id in sortedKeysOf(herd.offers) do
		local offer = herd.offers[id]
		if type(offer) == "table" then
			local p = offerProjection(state, offer, config, now)
			if p ~= nil then
				local ok, q = pcall(Market.quoteCow, state, p.cow, ctx)
				if ok and type(q) == "table" then
					local entry = compactQuote(q)
					entry.finishes = p.finished == true
					out[id] = entry
				end
			end
		end
	end
	return out
end

function Market.derive(state: State, ctx: Ctx)
	local s: any = state
	if type(s.derived) ~= "table" then
		return
	end
	local config = ctxConfig(ctx)
	local tuning = tuningOf(config)
	local now = ctxNow(ctx)
	local lookback = math.max(1, finite(tuning.TREND_LOOKBACK, 60))

	local index, baseIndex, trend, saturation, load = {}, {}, {}, {}, {}
	for _, ch in tuning.list do
		local nowIdx = Market.indexAt(ch.id, now, config)
		local before = Market.indexAt(ch.id, now - lookback, config)
		index[ch.id] = nowIdx
		baseIndex[ch.id] = Market.baseIndexAt(ch.id, now, config)
		trend[ch.id] = if nowIdx > before + 0.0005 then 1 elseif nowIdx < before - 0.0005 then -1 else 0
		saturation[ch.id] = Market.saturation(state, ch.id, ctx)
		load[ch.id] = round(Market.load(state, ch.id, now, config), 1)
	end

	local upcomingAll = Market.upcomingEvents(now, finite(tuning.UPCOMING_HORIZON, 21600), config)
	local upcoming = {}
	local maxUp = math.max(0, math.floor(finite(tuning.UPCOMING_MAX, 5)))
	for i = 1, math.min(#upcomingAll, maxUp) do
		upcoming[i] = upcomingAll[i]
	end

	local policy = policyOf(state)
	local strength = finite(Mods.get(state, "auto.sell", 0), 0)
	local hold = if policy.holdForEvent then Market.holdReason(now, config) else nil

	local quotes = {}
	local cap = math.max(0, math.floor(finite(tuning.QUOTES_CAP, 40)))
	local n = 0
	local cows = cowsTable(state)
	for _, id in sortedCowIds(state) do
		if n >= cap then
			break
		end
		local cow = cows[id]
		if type(cow) == "table" and (cow.stage == "finisher" or cow.stage == "finished") then
			local ok, q = pcall(Market.quoteCow, state, cow, ctx)
			if ok and type(q) == "table" then
				n += 1
				quotes[id] = compactQuote(q)
			end
		end
	end

	s.derived.market = {
		now = now,
		index = index,
		baseIndex = baseIndex,
		trend = trend,
		events = Market.eventsAt(now, config),
		upcoming = upcoming,
		saturation = saturation,
		load = load,
		softKg = round(Market.softKg(state, config), 1),
		autoSell = {
			active = strength > 0,
			strength = strength,
			enabled = policy.enabled,
			minQuality = policy.minQuality,
			holdForEvent = policy.holdForEvent,
			offlineSell = policy.offlineSell ~= false,
			offlineRestock = policy.offlineRestock ~= false,
			holding = hold ~= nil,
			holdReason = hold or "",
		},
		quotes = quotes,
		offerQuotes = deriveOfferQuotes(state, ctx, config, now),
	}
end

function Market.onPrestige(state: State, ctx: Ctx)
	local m = (state :: any).market
	if type(m) ~= "table" then
		return
	end
	m.sat = {}
	m.history = {}
	m.autoTimer = 0
	-- policy is a player preference and survives the Legacy reset
end

-- ── commands ────────────────────────────────────────────────────────────────────────────────────

local function stageSellable(cow: any, ctx: Ctx): boolean
	local stages = tuningOf(ctxConfig(ctx)).SELLABLE_STAGES
	return type(stages) == "table" and type(cow.stage) == "string" and stages[cow.stage] == true
end

local commands = {}

-- Market.SellCow { cowId: string } -> (true, CowSoldPayload)
-- Errors: BadArgs (args / cowId invalid), NotFound (no such cow), Busy (cow.lock set), NotReady (calf stage).
function commands.SellCow(state: State, args: any, ctx: Ctx): (boolean, any)
	if type(args) ~= "table" then
		return false, "BadArgs"
	end
	local cowId = args.cowId
	if type(cowId) ~= "string" or #cowId == 0 or #cowId > 64 then
		return false, "BadArgs"
	end
	local cow: any = Herd.getCow(state, cowId)
	if cow == nil then
		return false, "NotFound"
	end
	if cow.lock ~= nil then
		return false, "Busy"
	end
	if not stageSellable(cow, ctx) then
		return false, "NotReady"
	end
	return true, sellOne(state, cow, ctx, false)
end

-- Market.SellAllFinished {} -> (true, { count, total, sales = { { cowId, name, label, total } } })
-- Sells every finished, unlocked cow that is not flagged keep, in id order (each sale saturates the next).
-- Errors: NotReady (nothing to sell).
function commands.SellAllFinished(state: State, args: any, ctx: Ctx): (boolean, any)
	if args ~= nil and type(args) ~= "table" then
		return false, "BadArgs"
	end
	local cows = cowsTable(state)
	local targets: { any } = {}
	for _, id in sortedCowIds(state) do
		local cow = cows[id]
		if type(cow) == "table" and cow.stage == "finished" and cow.lock == nil and cow.keep ~= true then
			table.insert(targets, cow)
		end
	end
	if #targets == 0 then
		return false, "NotReady"
	end
	local total = 0
	local sales = {}
	for _, cow in targets do
		local p = sellOne(state, cow, ctx, false)
		total += p.total
		table.insert(sales, { cowId = p.cowId, name = p.cow.name, label = p.grade.label, total = p.total })
	end
	return true, { count = #sales, total = total, sales = sales }
end

-- Market.SetPolicy { enabled: boolean?, minQuality: integer 1..5?, holdForEvent: boolean?, offlineSell: boolean?,
--   offlineRestock: boolean? }
-- -> (true, Policy). At least one field required. Errors: BadArgs.
function commands.SetPolicy(state: State, args: any, ctx: Ctx): (boolean, any)
	if type(args) ~= "table" then
		return false, "BadArgs"
	end
	local enabled = args.enabled
	local minQuality = args.minQuality
	local holdForEvent = args.holdForEvent
	local offlineSell = args.offlineSell
	if offlineSell ~= nil and type(offlineSell) ~= "boolean" then
		return false, "BadArgs"
	end
	local offlineRestock = args.offlineRestock
	if offlineRestock ~= nil and type(offlineRestock) ~= "boolean" then
		return false, "BadArgs"
	end
	if enabled ~= nil and type(enabled) ~= "boolean" then
		return false, "BadArgs"
	end
	if holdForEvent ~= nil and type(holdForEvent) ~= "boolean" then
		return false, "BadArgs"
	end
	if minQuality ~= nil then
		if
			type(minQuality) ~= "number"
			or minQuality ~= minQuality
			or minQuality % 1 ~= 0
			or minQuality < 1
			or minQuality > 5
		then
			return false, "BadArgs"
		end
	end
	if enabled == nil and minQuality == nil and holdForEvent == nil and offlineSell == nil and offlineRestock == nil then
		return false, "BadArgs"
	end
	local m = (state :: any).market
	if type(m) ~= "table" or type(m.policy) ~= "table" then
		return false, "Internal"
	end
	local p = m.policy
	if enabled ~= nil then
		p.enabled = enabled
	end
	if minQuality ~= nil then
		p.minQuality = minQuality
	end
	if holdForEvent ~= nil then
		p.holdForEvent = holdForEvent
	end
	if offlineSell ~= nil then
		p.offlineSell = offlineSell
	end
	if offlineRestock ~= nil then
		p.offlineRestock = offlineRestock
	end
	return true,
		{
			enabled = p.enabled,
			minQuality = p.minQuality,
			holdForEvent = p.holdForEvent,
			offlineSell = p.offlineSell ~= false,
			offlineRestock = p.offlineRestock ~= false,
		}
end

Market.commands = commands

return Market
