--!strict
-- Cattle (G1, layer L2): the pure per-animal model. No state, no Roblox API, no randomness.
-- `config` is always the Config aggregator (ctx.config): CattleTuning, Feeds, CareActions, Breeds.
--
-- MODEL (all updates are exact for constant inputs over a step, so any dt in (0, 10] gives the same result)
--
--   Target weight   T = (TARGET_WEIGHT_BASE + TARGET_WEIGHT_PER_FRAME * frame) * breed.sizeMult
--   Growth          s = sqrt(1 - weight / T) falls linearly:  ds/dt = -r
--                   r = (S0 - SF) / cycleSeconds(stars) * feedGrowth * stageFit * geneGrowth
--                       * cattle.growthRate * (1 - 0.3 stress/100) * (0.7 + 0.3 health/100)
--                   with S0 = sqrt(1 - START_FRACTION), SF = sqrt(1 - FINISH_FRACTION).
--                   weight = T * (1 - s^2). Progress p = (S0 - s) / (S0 - SF) in 0..1.
--   Stages          by weight fraction: calf < 0.50 <= grower < 0.75 <= finisher < 0.95 <= finished
--   Marbling        cap = 12 + 0.88 * genes.marbling.  While growing, per unit of progress:
--                     m = cap - (cap - m) * exp(-MARBLING_K * k * stageMult * dp)
--                   while finished (held), per second:
--                     m = cap - (cap - m) * exp(-MARBLING_K * HOLD_MARBLING_RATE / cycle * k * dt)
--                   k = feedMarbling * stageFit * cattle.marblingRate * (1 - 0.5 stress/100) * (0.8 + 0.2 health/100)
--   Comfort         decays with a 45 s half-life; care adds to it; "cattle.comfort" adds a flat bonus.
--   Stress          approaches Seq = 60 * (1 - 0.75 comfort/100) * crowd * temperamentFactor * cattle.stressGain
--                   at rate 1/40 s (times cattle.stressDecay while falling).
--   Health          approaches Heq = 100 - 0.45 * stress * (1.3 - 0.6 vitality/100) at 1/90 s
--                   (times cattle.healthRegen while rising).
--   Fat / Calm      running averages toward feed.fatQuality / (100 - stress), time constants 0.2 / 0.3 cycle.
--   Maintenance     env.maintenance on a finished animal (Herd: finished, feed plan not pinned): it keeps its
--                   condition, so fat, weight and marbling do not change; comfort, stress, health, calm and age do.

export type Genes = { marbling: number, growth: number, frame: number, temperament: number, vitality: number }
export type Stage = "calf" | "grower" | "finisher" | "finished"
export type Cow = {
	id: string,
	name: string,
	breedId: string,
	sex: "F" | "M",
	genes: Genes,
	stars: number,
	gen: number,
	sireName: string?,
	damName: string?,
	age: number,
	weight: number,
	marbling: number,
	stress: number,
	health: number,
	fat: number,
	calm: number,
	stage: Stage,
	feedId: string,
	lock: string?,
	keep: boolean?,
	-- G1 additions
	comfort: number, -- 0..100 recent-care meter
	care: { [string]: number }, -- actionId -> unix time the action is ready again
	feedPinned: boolean?, -- player chose this feed; auto-feed leaves it alone
	unfed: boolean?, -- true while the wallet cannot pay its feed plan (it grazes pasture)
	finishedAge: number?, -- age (s) at which it finished
	price: number?, -- yen paid for it (0 for born / gifted)
}

export type Env = {
	feed: any, -- the Feeds entry actually eaten this step
	growthMult: number, -- "cattle.growthRate"
	marblingMult: number, -- "cattle.marblingRate"
	stressGainMult: number, -- "cattle.stressGain"
	stressDecayMult: number, -- "cattle.stressDecay"
	healthRegenMult: number, -- "cattle.healthRegen"
	comfortBonus: number, -- "cattle.comfort" (flat points)
	crowd: number, -- crowding multiplier >= 1
	feedCostMult: number, -- "feed.costMult"
	maintenance: boolean?, -- finished animal waiting on the maintenance ration (condition held, no hold gains)
}

local Genetics = require("./Genetics")

local Cattle = {}

local LN2 = math.log(2)
local STAGE_INDEX = { calf = 1, grower = 2, finisher = 3, finished = 4 }
Cattle.STAGES = { "calf", "grower", "finisher", "finished" } :: { Stage }
Cattle.TRAITS = { "marbling", "growth", "frame", "temperament", "vitality" }
Cattle.NEUTRAL_GENE = 50 -- what a missing or impossible gene value loads as (Cattle.repair)

local function clamp(x: number, lo: number, hi: number): number
	if x ~= x then
		return lo
	end
	if x < lo then
		return lo
	end
	if x > hi then
		return hi
	end
	return x
end

local function finite(x: any): boolean
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

local function num(x: any, default: number): number
	if finite(x) then
		return x :: number
	end
	return default
end

--- Neutral environment (no modifiers, empty pens) for previews and tests.
function Cattle.defaultEnv(config: any): Env
	local feeds = config.Feeds
	return {
		feed = feeds.byId[feeds.FREE_ID],
		growthMult = 1,
		marblingMult = 1,
		stressGainMult = 1,
		stressDecayMult = 1,
		healthRegenMult = 1,
		comfortBonus = 0,
		crowd = 1,
		feedCostMult = 1,
	}
end

--- Stars clamped to 1..5 integer.
function Cattle.clampStars(stars: any): number
	return math.floor(clamp(num(stars, 1), 1, 5))
end

--- Per-rarity tuning row (cycle time, calf price, auto-feed budget).
function Cattle.starRow(stars: number, config: any): any
	local tun = config.CattleTuning
	return tun.byStars[Cattle.clampStars(stars)]
end

--- Reference cycle (calf -> finished) in seconds for this animal's rarity.
function Cattle.cycleSeconds(cow: Cow, config: any): number
	return Cattle.starRow(cow.stars, config).cycleSeconds
end

--- kg live weight this animal finishes at (target weight is approached, finishing at FINISH_FRACTION of it).
function Cattle.targetWeight(cow: Cow, config: any): number
	local tun = config.CattleTuning
	local sizeMult = 1
	local breeds = config.Breeds
	if breeds and breeds.byId then
		local breed = breeds.byId[cow.breedId]
		if breed and finite(breed.sizeMult) and breed.sizeMult > 0 then
			sizeMult = breed.sizeMult
		end
	end
	local frame = clamp(num(cow.genes and cow.genes.frame, 50), 0, 100)
	return (tun.TARGET_WEIGHT_BASE + tun.TARGET_WEIGHT_PER_FRAME * frame) * sizeMult
end

--- Genetic marbling ceiling (0..100).
function Cattle.marblingCap(cow: Cow, config: any): number
	local tun = config.CattleTuning
	local g = clamp(num(cow.genes and cow.genes.marbling, 50), 0, 100)
	return clamp(tun.MARBLING_CAP_BASE + tun.MARBLING_CAP_PER_GENE * g, 0, 100)
end

local function sBounds(tun: any): (number, number)
	return math.sqrt(1 - tun.START_FRACTION), math.sqrt(1 - tun.FINISH_FRACTION)
end

local function sOf(cow: Cow, target: number): number
	if not (target > 0) then
		return 0
	end
	return math.sqrt(clamp(1 - num(cow.weight, 0) / target, 0, 1))
end

--- Stage for a weight fraction (weight / target).
function Cattle.stageForFraction(fraction: number, config: any): Stage
	local tun = config.CattleTuning
	if fraction >= tun.FINISH_FRACTION then
		return "finished"
	elseif fraction >= tun.FINISHER_FRACTION then
		return "finisher"
	elseif fraction >= tun.GROWER_FRACTION then
		return "grower"
	end
	return "calf"
end

--- 0..1 toward "finished" (1 when finished).
function Cattle.finishProgress(cow: Cow, config: any): number
	if cow.stage == "finished" then
		return 1
	end
	local tun = config.CattleTuning
	local s0, sf = sBounds(tun)
	local s = sOf(cow, Cattle.targetWeight(cow, config))
	return clamp((s0 - s) / (s0 - sf), 0, 0.999)
end

--- Stage fit of a feed (missing entries count as 1).
function Cattle.stageFit(feed: any, stage: Stage): number
	local fit = feed and feed.stageFit
	if type(fit) == "table" and finite(fit[stage]) then
		return fit[stage]
	end
	return 1
end

--- Effective (growth, marbling) multipliers of a feed at a stage.
function Cattle.feedFactors(feed: any, stage: Stage): (number, number)
	local fit = Cattle.stageFit(feed, stage)
	return num(feed and feed.growth, 0) * fit, num(feed and feed.marbling, 0) * fit
end

--- How good a feed is for a stage (used by auto-feed and the UI's "recommended" tag).
function Cattle.feedScore(feed: any, stage: Stage, config: any): number
	local tun = config.CattleTuning
	local g, m = Cattle.feedFactors(feed, stage)
	return g * tun.FEED_GROWTH_WEIGHT[stage] + m * tun.FEED_MARBLING_WEIGHT[stage]
end

--- Yen per minute this cow costs on this feed.
function Cattle.feedCostPerMin(cow: Cow, feed: any, costMult: number): number
	return math.max(0, num(feed and feed.costPerKgMin, 0)) * math.max(0, cow.weight) * math.max(0, costMult)
end

--- Growth-gene multiplier (0.8 .. 1.2).
function Cattle.geneGrowth(cow: Cow, config: any): number
	local tun = config.CattleTuning
	return tun.GROWTH_GENE_MIN + tun.GROWTH_GENE_SPAN * clamp(num(cow.genes.growth, 50), 0, 100) / 100
end

--- Welfare multiplier on growth from stress and health.
function Cattle.welfareGrowth(cow: Cow, config: any): number
	local tun = config.CattleTuning
	return (1 - tun.STRESS_GROWTH_PENALTY * cow.stress / 100)
		* (tun.HEALTH_GROWTH_FLOOR + (1 - tun.HEALTH_GROWTH_FLOOR) * cow.health / 100)
end

--- Rate at which s = sqrt(1 - w/T) falls, per second, on the given environment.
function Cattle.growthRate(cow: Cow, env: Env, config: any): number
	local tun = config.CattleTuning
	local s0, sf = sBounds(tun)
	local g = Cattle.feedFactors(env.feed, cow.stage)
	local r = (s0 - sf) / Cattle.cycleSeconds(cow, config) * g * Cattle.geneGrowth(cow, config)
		* math.max(0, env.growthMult) * Cattle.welfareGrowth(cow, config)
	return math.max(0, r)
end

--- Marbling speed factor k (before stage multiplier and MARBLING_K).
function Cattle.marblingFactor(cow: Cow, env: Env, config: any): number
	local tun = config.CattleTuning
	local _, m = Cattle.feedFactors(env.feed, cow.stage)
	return math.max(
		0,
		m
			* math.max(0, env.marblingMult)
			* (1 - tun.STRESS_MARBLING_PENALTY * cow.stress / 100)
			* (tun.HEALTH_MARBLING_FLOOR + (1 - tun.HEALTH_MARBLING_FLOOR) * cow.health / 100)
	)
end

--- Effective comfort including the flat "cattle.comfort" bonus.
function Cattle.effectiveComfort(cow: Cow, env: Env): number
	return clamp(cow.comfort + env.comfortBonus, 0, 100)
end

--- Stress the animal drifts toward under the current conditions.
function Cattle.stressEquilibrium(cow: Cow, env: Env, config: any): number
	local tun = config.CattleTuning
	local comfort = Cattle.effectiveComfort(cow, env)
	local temperament = tun.TEMPERAMENT_MAX - tun.TEMPERAMENT_SPAN * clamp(num(cow.genes.temperament, 50), 0, 100) / 100
	local seq = tun.STRESS_NEGLECT * (1 - tun.COMFORT_RELIEF * comfort / 100) * math.max(1, env.crowd) * temperament
		* math.max(0, env.stressGainMult)
	return clamp(seq, 0, 100)
end

--- Health the animal drifts toward at a given stress.
function Cattle.healthEquilibrium(cow: Cow, config: any): number
	local tun = config.CattleTuning
	local vit = tun.VITALITY_MAX - tun.VITALITY_SPAN * clamp(num(cow.genes.vitality, 50), 0, 100) / 100
	return clamp(100 - tun.HEALTH_STRESS * cow.stress * vit, 0, 100)
end

--- Crowding multiplier from pen occupancy (count / capacity).
function Cattle.crowdFactor(count: number, capacity: number, config: any): number
	local tun = config.CattleTuning
	if capacity <= 0 then
		return 1 + tun.CROWD_STRESS
	end
	local occ = count / capacity
	return 1 + tun.CROWD_STRESS * clamp((occ - tun.CROWD_FREE) / (1 - tun.CROWD_FREE), 0, 1)
end

--- Builds a fresh calf. Stars are cached from Genetics.stars; the feed defaults to pasture
--- (Herd picks a real feed plan right after creating it).
function Cattle.newCow(
	params: {
		id: string,
		name: string,
		breedId: string,
		sex: "F" | "M",
		genes: Genes,
		gen: number?,
		sireName: string?,
		damName: string?,
	},
	config: any
): Cow
	local tun = config.CattleTuning
	local genes: Genes = {
		marbling = clamp(num(params.genes.marbling, 0), 0, 100),
		growth = clamp(num(params.genes.growth, 0), 0, 100),
		frame = clamp(num(params.genes.frame, 0), 0, 100),
		temperament = clamp(num(params.genes.temperament, 0), 0, 100),
		vitality = clamp(num(params.genes.vitality, 0), 0, 100),
	}
	local cow: Cow = {
		id = params.id,
		name = params.name,
		breedId = params.breedId,
		sex = if params.sex == "M" then "M" else "F",
		genes = genes,
		stars = Cattle.clampStars(Genetics.stars(genes, config.BreedingTuning)),
		gen = math.max(0, math.floor(num(params.gen, 0))),
		sireName = params.sireName,
		damName = params.damName,
		age = 0,
		weight = 0,
		marbling = 0,
		stress = tun.START_STRESS,
		health = clamp(tun.START_HEALTH_BASE + 0.15 * genes.vitality, 0, 100),
		fat = tun.START_FAT,
		calm = clamp(tun.START_CALM_BASE + 0.2 * genes.temperament, 0, 100),
		stage = "calf",
		feedId = config.Feeds.FREE_ID,
		lock = nil,
		keep = nil,
		comfort = 0,
		care = {},
		feedPinned = nil,
		unfed = nil,
		finishedAge = nil,
		price = 0,
	}
	cow.weight = Cattle.targetWeight(cow, config) * tun.START_FRACTION
	return cow
end

--- Repairs a cow loaded from an old or damaged save in place: fills missing G1 fields and clamps
--- every number into range. Returns the same cow.
function Cattle.repair(cow: any, config: any): Cow
	local tun = config.CattleTuning
	if type(cow.genes) ~= "table" then
		cow.genes = {}
	end
	-- A gene outside 0..100 (or not a number) is impossible, not "very good": it falls back to the neutral
	-- Cattle.NEUTRAL_GENE, never to the top of the range (round F, RT_Saves "corrupted genes (1e308)").
	local genesRepaired = false
	for _, trait in Cattle.TRAITS do
		local v = cow.genes[trait]
		if not finite(v) or v < 0 or v > 100 then
			cow.genes[trait] = Cattle.NEUTRAL_GENE
			genesRepaired = true
		end
	end
	if type(cow.name) ~= "string" or cow.name == "" then
		cow.name = config.Names.FALLBACK
	end
	if type(cow.breedId) ~= "string" then
		cow.breedId = ""
	end
	if cow.sex ~= "F" and cow.sex ~= "M" then
		cow.sex = "F"
	end
	if not finite(cow.stars) then
		cow.stars = Genetics.stars(cow.genes, config.BreedingTuning)
	elseif genesRepaired then
		-- repaired genes never raise the saved rating
		cow.stars = math.min(cow.stars, Genetics.stars(cow.genes, config.BreedingTuning))
	end
	cow.stars = Cattle.clampStars(cow.stars)
	cow.gen = math.max(0, math.floor(num(cow.gen, 0)))
	cow.age = math.max(0, num(cow.age, 0))
	local target = Cattle.targetWeight(cow, config)
	cow.weight = clamp(num(cow.weight, target * tun.START_FRACTION), 1, target)
	cow.marbling = clamp(num(cow.marbling, 0), 0, 100)
	cow.stress = clamp(num(cow.stress, tun.START_STRESS), 0, 100)
	cow.health = clamp(num(cow.health, tun.START_HEALTH_BASE), 0, 100)
	cow.fat = clamp(num(cow.fat, tun.START_FAT), 0, 100)
	cow.calm = clamp(num(cow.calm, tun.START_CALM_BASE), 0, 100)
	cow.comfort = clamp(num(cow.comfort, 0), 0, 100)
	if STAGE_INDEX[cow.stage] == nil then
		cow.stage = Cattle.stageForFraction(cow.weight / target, config)
	end
	if type(cow.feedId) ~= "string" or config.Feeds.byId[cow.feedId] == nil then
		cow.feedId = config.Feeds.FREE_ID
	end
	if type(cow.care) ~= "table" then
		cow.care = {}
	else
		for actionId, readyAt in cow.care do
			if type(actionId) ~= "string" or not finite(readyAt) then
				cow.care[actionId] = nil
			end
		end
	end
	if cow.lock ~= nil and type(cow.lock) ~= "string" then
		cow.lock = nil
	end
	if cow.keep ~= true then
		cow.keep = nil
	end
	if cow.feedPinned ~= true then
		cow.feedPinned = nil
	end
	if cow.unfed ~= true then
		cow.unfed = nil
	end
	if cow.finishedAge ~= nil and not finite(cow.finishedAge) then
		cow.finishedAge = nil
	end
	cow.price = math.max(0, math.floor(num(cow.price, 0)))
	return cow :: Cow
end

--- Applies one care action's instant effects at the given power (care.power x automation strength).
function Cattle.applyCare(cow: Cow, action: any, power: number)
	local p = math.max(0, num(power, 0))
	cow.comfort = clamp(cow.comfort + num(action.comfort, 0) * p, 0, 100)
	cow.stress = clamp(cow.stress - num(action.stress, 0) * p, 0, 100)
	cow.health = clamp(cow.health + num(action.health, 0) * p, 0, 100)
	cow.calm = clamp(cow.calm + num(action.calm, 0) * p, 0, 100)
end

local function approachMarbling(m: number, cap: number, exponent: number): number
	if m >= cap or exponent <= 0 then
		return m
	end
	return cap - (cap - m) * math.exp(-exponent)
end

--- Advances one animal by dt seconds on `env` (env.feed = what it actually eats).
--- Returns true when the animal finished during this call.
function Cattle.simulate(cow: Cow, dt: number, env: Env, config: any): boolean
	if dt <= 0 then
		return false
	end
	local tun = config.CattleTuning
	local cycle = Cattle.cycleSeconds(cow, config)

	-- welfare -------------------------------------------------------------------------------------
	cow.comfort = clamp(cow.comfort * math.exp(-dt * LN2 / tun.COMFORT_HALFLIFE), 0, 100)
	local seq = Cattle.stressEquilibrium(cow, env, config)
	local srate = tun.STRESS_RATE * (if cow.stress > seq then math.max(0, env.stressDecayMult) else 1)
	cow.stress = clamp(seq + (cow.stress - seq) * math.exp(-srate * dt), 0, 100)

	local heq = Cattle.healthEquilibrium(cow, config)
	local hrate = tun.HEALTH_RATE * (if cow.health < heq then math.max(0, env.healthRegenMult) else 1)
	cow.health = clamp(heq + (cow.health - heq) * math.exp(-hrate * dt), 0, 100)

	local calmTau = math.max(1, tun.CALM_TAU_FRACTION * cycle)
	cow.calm = clamp((100 - cow.stress) + (cow.calm - (100 - cow.stress)) * math.exp(-dt / calmTau), 0, 100)

	-- a finished animal on the maintenance ration keeps its condition (no fat drift, no hold gains)
	local resting = cow.stage == "finished" and env.maintenance == true
	if not resting then
		local fatTarget = clamp(num(env.feed and env.feed.fatQuality, 0), 0, 100)
		local fatTau = math.max(1, tun.FAT_TAU_FRACTION * cycle)
		cow.fat = clamp(fatTarget + (cow.fat - fatTarget) * math.exp(-dt / fatTau), 0, 100)
	end

	-- growth and marbling ------------------------------------------------------------------------
	local target = Cattle.targetWeight(cow, config)
	local s0, sf = sBounds(tun)
	local span = s0 - sf
	local s = sOf(cow, target)
	local r = Cattle.growthRate(cow, env, config)
	local k = Cattle.marblingFactor(cow, env, config)
	local cap = Cattle.marblingCap(cow, config)
	local finishedNow = false
	local holdTime = dt

	if cow.stage ~= "finished" then
		local need = math.max(0, s - sf)
		local ds = r * dt
		local used = dt
		if ds >= need then
			ds = need
			used = if r > 0 then need / r else dt
			finishedNow = true
		end
		-- marbling per unit of progress, at the stage of the step's midpoint
		local mid = s - ds / 2
		local midStage = Cattle.stageForFraction(1 - mid * mid, config)
		local stageMult = tun.MARBLING_STAGE_MULT[midStage] or 1
		local dp = if span > 0 then ds / span else 0
		cow.marbling = clamp(approachMarbling(cow.marbling, cap, tun.MARBLING_K * k * stageMult * dp), 0, 100)
		s -= ds
		cow.weight = target * (1 - s * s)
		if finishedNow then
			cow.stage = "finished"
			cow.weight = target * tun.FINISH_FRACTION
			cow.finishedAge = cow.age + used
			holdTime = dt - used
		else
			local stage = Cattle.stageForFraction(cow.weight / target, config)
			if stage == "finished" then
				stage = "finisher" -- only the finishing branch above may finish an animal
			end
			if STAGE_INDEX[stage] > STAGE_INDEX[cow.stage] then
				cow.stage = stage
			end
			holdTime = 0
		end
	end

	if cow.stage == "finished" and holdTime > 0 and not resting then
		local sHold = math.max(0, sOf(cow, target) - r * tun.HOLD_GROWTH_RATE * holdTime)
		cow.weight = target * (1 - sHold * sHold)
		local rate = tun.MARBLING_K * tun.HOLD_MARBLING_RATE / cycle
		cow.marbling = clamp(approachMarbling(cow.marbling, cap, rate * k * holdTime), 0, 100)
	end

	cow.age += dt
	return finishedNow
end

--- Seconds until this animal finishes on `env` at its current welfare (0 when finished, -1 when it
--- is not growing at all).
function Cattle.etaSeconds(cow: Cow, env: Env, config: any): number
	if cow.stage == "finished" then
		return 0
	end
	local tun = config.CattleTuning
	local _, sf = sBounds(tun)
	local s = sOf(cow, Cattle.targetWeight(cow, config))
	local r = Cattle.growthRate(cow, env, config)
	if r <= 0 then
		return -1
	end
	return math.max(0, (s - sf) / r)
end

--- The single most important thing holding this animal back right now (code into CattleTuning.LIMITS):
--- locked | hungry | health | stress | feed_stage | comfort | feed_quality | genes | maintenance | ready | none
function Cattle.limitingFactor(cow: Cow, env: Env, config: any): string
	local tun = config.CattleTuning
	if cow.lock ~= nil then
		return "locked"
	end
	if cow.unfed then
		return "hungry"
	end
	if cow.health < tun.LOW_HEALTH then
		return "health"
	end
	if cow.stress > tun.HIGH_STRESS then
		return "stress"
	end
	local feed = env.feed
	if cow.stage ~= "finished" and Cattle.stageFit(feed, cow.stage) < tun.POOR_FIT then
		return "feed_stage"
	end
	if Cattle.effectiveComfort(cow, env) < tun.LOW_COMFORT then
		return "comfort"
	end
	local cap = Cattle.marblingCap(cow, config)
	if cow.stage == "finished" then
		if env.maintenance == true then
			return "maintenance"
		end
		if cow.marbling >= tun.CAP_NEAR * cap then
			return "ready"
		end
		if num(feed and feed.marbling, 0) < tun.CHEAP_FINISH_MARBLING then
			return "feed_quality"
		end
		return "ready"
	end
	if cow.stage == "finisher" then
		if cow.marbling >= tun.CAP_NEAR * cap then
			return "genes"
		end
		if num(feed and feed.marbling, 0) < tun.CHEAP_FINISH_MARBLING then
			return "feed_quality"
		end
	end
	return "none"
end

return Cattle
