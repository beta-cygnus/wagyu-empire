--!strict
-- MarketTuning (G3): price base, market channels (deterministic price indices), scheduled market events,
-- personal saturation, reputation from sales and auto-sell pacing. Pure data; read through
-- ctx.config.MarketTuning at runtime.
--
-- Price indices are a pure function of time (see Market.indexAt): every server, and every client charting
-- locally, sees the same market. Change SEED and every channel's shape changes everywhere at once.

export type ChannelEntry = {
	id: string, -- "auction" | "cuts"
	name: string,
	icon: string,
	desc: string,
	seed: number, -- per-channel salt mixed with SEED
	-- index = 1 + Σ amp * (2 * valueNoise(t / period) - 1), clamped to [min, max]
	trendAmp: number,
	trendPeriod: number, -- seconds; the slow trend
	wobbleAmp: number,
	wobblePeriod: number, -- seconds; the faster wobble
	rippleAmp: number,
	ripplePeriod: number, -- seconds; tick-to-tick texture
	min: number,
	max: number,
}

export type EventEffect = {
	auction: number?, -- multiplier on the auction index while active
	cuts: number?, -- multiplier on the cuts index while active
	rep: number?, -- multiplier on reputation earned from auction sales while active
}

export type EventDef = {
	id: string,
	name: string,
	desc: string,
	icon: string,
	-- "periodic": occurrence k starts at offset + k * period and lasts duration (all in unix seconds).
	-- "random": time is cut into slots of `slot` seconds; each slot holds one occurrence with probability
	--           `chance` (seeded hash, identical on every server), starting at a seeded point that keeps the
	--           whole occurrence inside its slot.
	kind: "periodic" | "random",
	period: number?,
	offset: number?,
	slot: number?,
	chance: number?,
	salt: number?,
	duration: number,
	effect: EventEffect,
}

local DAY = 86400

local CHANNELS: { ChannelEntry } = {
	{
		id = "auction",
		name = "Live Auction",
		icon = "🔨",
		desc = "Whole animals sold under the hammer at the Mizuho cattle market.",
		seed = 1013,
		trendAmp = 0.2,
		trendPeriod = 7200,
		wobbleAmp = 0.1,
		wobblePeriod = 600,
		rippleAmp = 0.035,
		ripplePeriod = 90,
		min = 0.7,
		max = 1.4,
	},
	{
		id = "cuts",
		name = "Wholesale Cuts",
		icon = "🥩",
		desc = "Boxed cuts sold to wholesalers from your cold storage.",
		seed = 2027,
		trendAmp = 0.16,
		trendPeriod = 10800,
		wobbleAmp = 0.09,
		wobblePeriod = 900,
		rippleAmp = 0.03,
		ripplePeriod = 120,
		min = 0.7,
		max = 1.4,
	},
}

local EVENTS: { EventDef } = {
	{
		id = "auction_festival",
		name = "Auction Festival",
		desc = "Lanterns up at the market hall: buyers bid higher and every sale spreads your name further.",
		icon = "🏮",
		kind = "periodic",
		period = 3600,
		offset = 0, -- the first 10 minutes of every UTC hour
		duration = 600,
		effect = { auction = 1.25, rep = 1.5 },
	},
	{
		id = "export_boom",
		name = "Weekend Export Boom",
		desc = "Overseas importers are buying all weekend: boxed cuts fetch a premium and auctions run warm.",
		icon = "🚢",
		kind = "periodic",
		period = 7 * DAY,
		offset = 2 * DAY, -- unix day 0 was a Thursday, so +2 days = Saturday 00:00 UTC
		duration = 2 * DAY, -- Saturday and Sunday (UTC)
		effect = { auction = 1.08, cuts = 1.2 },
	},
	{
		id = "market_glut",
		name = "Market Glut",
		desc = "Too many animals came to market at once. Prices sag until the pens clear; patient ranchers wait it out.",
		icon = "📉",
		kind = "random",
		slot = 3 * 3600,
		chance = 0.4,
		salt = 71,
		duration = 1200,
		effect = { auction = 0.82 },
	},
	{
		id = "gourmet_fair",
		name = "Gourmet Fair",
		desc = "Chefs from the city are in town hunting for premium cuts.",
		icon = "🍴",
		kind = "random",
		slot = 4 * 3600,
		chance = 0.5,
		salt = 137,
		duration = 900,
		effect = { cuts = 1.3 },
	},
}

local function index<T>(list: { T }): { [string]: T }
	local out: { [string]: T } = {}
	for _, entry in list do
		out[(entry :: any).id] = entry
	end
	return out
end

local MarketTuning = {
	-- TECH_FRAME §3.7 shape: `list` = the market channels.
	list = CHANNELS,
	byId = index(CHANNELS),
	EVENTS = EVENTS,
	eventsById = index(EVENTS),

	SEED = 20261213, -- global market seed (identical on every server)

	-- Auction price per kg of CARCASS at quality 1, yield B, BMS premium 1, breed ×1, index 1.
	-- Anchor (G1 weights): a tier-1 1★ animal finishes at 0.95 × (380 + 3.2 × frame) × sizeMult ≈ 400–485 kg live
	-- (≈ 270 kg carcass). At index 1: C2 ≈ ¥2.1k, B2 ≈ ¥2.4k, C3 ≈ ¥3.3k, B3 ≈ ¥4.0k
	-- (GAME_FRAME §9 "first sale ≈ ¥2,500–4,000, grade around B2–B3"; the live index swings it ±30 %).
	BASE_PRICE_PER_KG = 5.6,

	-- Pedigree premium by the animal's stars (1..5): the rarity value ladder (G2/G1 agreement: calf prices sit on
	-- the same ladder, Breeds.priceMult stays 1.0..2.6 in-tier flavour). With the heavier frames, better grades
	-- and breed priceMult of higher tiers this reaches GAME_FRAME §9: 1★ ≈ ¥3k, 2★ ≈ ¥15k, 3★ ≈ ¥100k,
	-- 4★ ≈ ¥700k, 5★ ≈ ¥6M for a well-raised animal. Market.pedigreeMult = breed priceMult × this.
	STAR_PREMIUM = { 1, 3, 10, 30, 65 },

	-- Wholesale cuts (Market.quoteCuts): carcass-kg base × CUTS_VALUE_ADD × cut priceMult × quality mult.
	-- GAME_FRAME §9: wholesale cuts ≈ ×1.25 over auction.
	CUTS_VALUE_ADD = 1.25,
	-- quoteCuts carries no breed, stars, BMS or yield: G4 stores Market.pedigreeMult (breed × STAR_PREMIUM) on each
	-- lot and multiplies it onto the quote, so the pedigree is applied exactly once.

	-- Event multipliers on a channel are multiplied together, then clamped to this range.
	EVENT_MULT_MIN = 0.5,
	EVENT_MULT_MAX = 2.0,

	-- How far ahead derived.market.upcoming looks, and how many entries it keeps.
	UPCOMING_HORIZON = 6 * 3600,
	UPCOMING_MAX = 5,
	-- derived.market.trend compares the index now with the index TREND_LOOKBACK seconds ago.
	TREND_LOOKBACK = 60,

	-- Personal saturation (per channel). Each sale adds its carcass kg (× Mods "market.saturationMult") to a
	-- load that decays with HALF_LIFE seconds. factor = max(MIN_FACTOR, 1 - DEPTH * load / (load + softKg)),
	-- softKg = SOFT_KG_BASE + SOFT_KG_PER_PEN * Herd.capacity(state). Pacing sales beats dumping.
	SATURATION = {
		HALF_LIFE = 300,
		SOFT_KG_BASE = 400,
		SOFT_KG_PER_PEN = 120,
		DEPTH = 0.35,
		MIN_FACTOR = 0.65,
		-- loads below this are dropped from the save to keep the state small
		FORGET_BELOW = 0.5,
		-- a loaded save's load is clamped to this (far past MIN_FACTOR: about 1,000 finished cows at once), so a
		-- corrupted value cannot pin the factor at the floor for hours
		MAX_LOAD = 500000,
	},

	-- Reputation per auction sale = Reputation.saleValue (G6a ReputationTiers.SALE_REP) × active events' effect.rep,
	-- credited once by Market through Reputation.add (which applies "reputation.gain").

	-- Auto-sell (runs in step when Mods "auto.sell" > 0). Every AUTO_INTERVAL seconds it may sell up to
	-- max(1, floor(auto.sell)) eligible finished cows. HOLD_WINDOW: with holdForEvent on, a finished cow is held
	-- while a favourable auction event starts within this many seconds, or while an active glut ends within it.
	AUTO_INTERVAL = 2,
	HOLD_WINDOW = 900,

	-- Sale history kept in state.market.history (newest first).
	HISTORY_CAP = 20,
	-- Cows quoted in derived.market.quotes (finisher + finished stages, id order).
	QUOTES_CAP = 40,

	-- Selling is allowed from this stage on (calves cannot be sent to auction).
	SELLABLE_STAGES = { grower = true, finisher = true, finished = true },
}

return MarketTuning
