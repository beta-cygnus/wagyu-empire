--!strict
-- CattleTuning (G1): every constant of the animal model (see Core/Lib/Cattle.luau for the formulas).
--
-- `list` holds one row per star rarity (id "star1".."star5"):
--   cycleSeconds : reference growth time calf -> finished on the reference ration (growth 1.0), genes.growth 50,
--                  no modifiers and neutral welfare. Attentive play (stress ~18, health ~92) runs at ~0.92 of
--                  that speed, which lands on GAME_FRAME §9: 1★ 3 min, 2★ 5, 3★ 8, 4★ 12, 5★ 15.
--   calfPrice    : market price of a calf of this rarity with breed priceMult 1 and genes score 50.
--                  Round D (balance lane BH): tuned so auction value / calf price RISES with rarity
--                  (≈ 2.6 / 3.1 / 3.3 / 3.4 / 3.5 for a well-raised animal, tools/balance/probe_value.luau),
--                  i.e. the calf is ≈ 28-38 % of the sale value and better calves are the better investment.
--   feedBudget   : the most expensive feed (base costPerKgMin) the auto-feeder will buy for this rarity.

export type StarRow = {
	id: string,
	stars: number,
	cycleSeconds: number,
	calfPrice: number,
	feedBudget: number,
}

export type LimitInfo = { title: string, hint: string, icon: string }

local CattleTuning = {}

CattleTuning.list = {
	{ id = "star1", stars = 1, cycleSeconds = 165, calfPrice = 1000, feedBudget = 1.0 },
	{ id = "star2", stars = 2, cycleSeconds = 275, calfPrice = 6500, feedBudget = 5 },
	{ id = "star3", stars = 3, cycleSeconds = 440, calfPrice = 23000, feedBudget = 10 },
	{ id = "star4", stars = 4, cycleSeconds = 660, calfPrice = 115000, feedBudget = 70 },
	{ id = "star5", stars = 5, cycleSeconds = 825, calfPrice = 380000, feedBudget = 320 },
} :: { StarRow }

CattleTuning.byId = {} :: { [string]: StarRow }
CattleTuning.byStars = {} :: { [number]: StarRow }
for _, row in CattleTuning.list do
	CattleTuning.byId[row.id] = row
	CattleTuning.byStars[row.stars] = row
end

-- Weight -------------------------------------------------------------------------------------------
-- targetWeight = (TARGET_WEIGHT_BASE + TARGET_WEIGHT_PER_FRAME * genes.frame) * (breed.sizeMult or 1)
CattleTuning.TARGET_WEIGHT_BASE = 380
CattleTuning.TARGET_WEIGHT_PER_FRAME = 3.2
CattleTuning.START_FRACTION = 0.30 -- a new calf weighs 30 % of its target
CattleTuning.FINISH_FRACTION = 0.95 -- finished at 95 % of target
CattleTuning.GROWER_FRACTION = 0.50 -- stage grower from 50 % of target
CattleTuning.FINISHER_FRACTION = 0.75 -- stage finisher from 75 % of target
-- growth gene multiplier = GROWTH_GENE_MIN + GROWTH_GENE_SPAN * genes.growth / 100   (0.8 .. 1.2)
CattleTuning.GROWTH_GENE_MIN = 0.8
CattleTuning.GROWTH_GENE_SPAN = 0.4
CattleTuning.STRESS_GROWTH_PENALTY = 0.30 -- growth * (1 - 0.30 * stress/100)
CattleTuning.HEALTH_GROWTH_FLOOR = 0.70 -- growth * (0.70 + 0.30 * health/100)
CattleTuning.HOLD_GROWTH_RATE = 0.5 -- finished animals keep filling out toward 100 % at half speed

-- Marbling -----------------------------------------------------------------------------------------
-- cap = MARBLING_CAP_BASE + MARBLING_CAP_PER_GENE * genes.marbling   (12 .. 100)
CattleTuning.MARBLING_CAP_BASE = 12
CattleTuning.MARBLING_CAP_PER_GENE = 0.88
-- While growing: d(marbling) = (cap - marbling) * (1 - exp(-MARBLING_K * k * stageMult * dProgress))
-- (progress 0..1 is the finish progress, so growth boosts do not cost marbling).
CattleTuning.MARBLING_K = 3.4
CattleTuning.MARBLING_STAGE_MULT = { calf = 0.05, grower = 0.30, finisher = 1.0, finished = 1.0 }
-- While held after finishing: time based, rate MARBLING_K * HOLD_MARBLING_RATE per reference cycle,
-- approaching the cap exponentially (clearly diminishing returns).
CattleTuning.HOLD_MARBLING_RATE = 0.30
CattleTuning.STRESS_MARBLING_PENALTY = 0.5 -- marbling * (1 - 0.5 * stress/100)
CattleTuning.HEALTH_MARBLING_FLOOR = 0.8 -- marbling * (0.8 + 0.2 * health/100)

-- Welfare ------------------------------------------------------------------------------------------
CattleTuning.COMFORT_HALFLIFE = 45 -- seconds
-- stress equilibrium = STRESS_NEGLECT * (1 - COMFORT_RELIEF * comfort/100) * crowd * temperamentFactor * stressGain
CattleTuning.STRESS_NEGLECT = 60
CattleTuning.COMFORT_RELIEF = 0.75
CattleTuning.STRESS_RATE = 1 / 40 -- per second, exponential approach to equilibrium
-- temperament factor = TEMPERAMENT_MAX - TEMPERAMENT_SPAN * genes.temperament / 100   (1.25 .. 0.75)
CattleTuning.TEMPERAMENT_MAX = 1.25
CattleTuning.TEMPERAMENT_SPAN = 0.5
-- crowd = 1 + CROWD_STRESS * clamp((occupancy - CROWD_FREE) / (1 - CROWD_FREE), 0, 1)
CattleTuning.CROWD_STRESS = 0.2
CattleTuning.CROWD_FREE = 0.5
-- health equilibrium = 100 - HEALTH_STRESS * stress * (VITALITY_MAX - VITALITY_SPAN * genes.vitality/100)
CattleTuning.HEALTH_STRESS = 0.45
CattleTuning.VITALITY_MAX = 1.3
CattleTuning.VITALITY_SPAN = 0.6
CattleTuning.HEALTH_RATE = 1 / 90
-- running averages, time constants as a fraction of the reference cycle
CattleTuning.FAT_TAU_FRACTION = 0.2
CattleTuning.CALM_TAU_FRACTION = 0.3

-- New animals --------------------------------------------------------------------------------------
CattleTuning.START_STRESS = 30 -- the trip to a new ranch is a little stressful
CattleTuning.START_FAT = 30
CattleTuning.START_CALM_BASE = 40 -- + 0.2 * temperament
CattleTuning.START_HEALTH_BASE = 85 -- + 0.15 * vitality

-- Feed automation ----------------------------------------------------------------------------------
-- score = stageFit * (growth * FEED_GROWTH_WEIGHT[stage] + marbling * FEED_MARBLING_WEIGHT[stage])
CattleTuning.FEED_GROWTH_WEIGHT = { calf = 1, grower = 1, finisher = 0.5, finished = 0.1 }
CattleTuning.FEED_MARBLING_WEIGHT = { calf = 0.1, grower = 0.4, finisher = 1, finished = 1 }
CattleTuning.AUTO_FEED_RESERVE_MINUTES = 3 -- only pick a feed if the wallet covers 3 min of it for this cow
CattleTuning.AUTO_FEED_INTERVAL = 5 -- seconds between auto-feed passes
CattleTuning.POOR_FIT = 0.8 -- stageFit below this is reported as "feed_stage"

-- Maintenance ration (round D) -----------------------------------------------------------------------
-- A finished animal whose feed plan is NOT pinned by the player waits on this cheap ration instead of its
-- stage feed: it is charged MAINTENANCE_FEED's price, keeps its condition (fat, weight and marbling do not
-- change; stress, health and calm still do) and shows the limit code "maintenance". Pinning a feed
-- (Herd.SetFeed with a cowId) holds it on that feed at full price to keep building marbling.
CattleTuning.MAINTENANCE_FEED = "hay"

-- Calf-offer projection (round D: derived.herd.offers) ----------------------------------------------
-- Herd.projectOffer raises a copy of the calf on reference care (comfort held at REFERENCE_COMFORT before
-- every PROJECTION_STEP seconds, the best unlocked stage feed within its budget, today's modifiers) until it
-- finishes or PROJECTION_MAX_SECONDS pass. Results are cached per offer for PROJECTION_REFRESH seconds.
CattleTuning.REFERENCE_COMFORT = 85 -- what ideal manual care keeps comfort at
CattleTuning.PROJECTION_STEP = 10
CattleTuning.PROJECTION_MAX_SECONDS = 3600
CattleTuning.PROJECTION_REFRESH = 15

-- Starter rescue (round D) ---------------------------------------------------------------------------
-- The starter offer is free while the player owns at most RESCUE_MAX_ANIMALS animals (pens + Breeding's
-- nursery), none of them sellable (finished and not locked), and wallet + refundable research yen is below
-- the starter's price. With one slow pasture-fed animal and no yen the player still gets a second calf.
CattleTuning.RESCUE_MAX_ANIMALS = 1

-- Care automation ----------------------------------------------------------------------------------
CattleTuning.AUTO_CARE_GRACE = 8 -- automated care waits this long after an action is ready (room for the player)
CattleTuning.MIN_COOLDOWN_MULT = 0.2

-- Modifier floors -----------------------------------------------------------------------------------
-- Herd.mult(state, key, config) never returns less than these, however many negative pct sources stack
-- (Legacy perks, research, facilities, staff, boosts). Keys not listed are floored at 0.
CattleTuning.MOD_FLOORS = {
	["cattle.growthRate"] = 0.1,
	["cattle.marblingRate"] = 0.1,
	["cattle.stressGain"] = 0.25, -- care and temperament must always matter
	["cattle.stressDecay"] = 0.25,
	["cattle.healthRegen"] = 0.25,
	["feed.costMult"] = 0.25, -- feed is never (nearly) free: the feed share of sale value must survive
	["calf.priceMult"] = 0.25,
	["care.power"] = 0.1,
} :: { [string]: number }

-- Herd-wide care ------------------------------------------------------------------------------------
CattleTuning.CARE_ALL_FLAG = "herd.careAll"
CattleTuning.CARE_ALL_UNLOCK = { run = { ["facility.barn"] = 1 } }
CattleTuning.CARE_ALL_HINT = "Build the Barn to care for the whole herd at once"

-- Limiting-factor codes (Cattle.limitingFactor) with player-facing text ---------------------------
CattleTuning.LOW_HEALTH = 50
CattleTuning.HIGH_STRESS = 45
CattleTuning.LOW_COMFORT = 25
CattleTuning.CHEAP_FINISH_MARBLING = 1.0 -- finisher on a feed with marbling < this => "feed_quality"
CattleTuning.CAP_NEAR = 0.95 -- marbling >= 95 % of the genetic cap => "genes"
CattleTuning.LIMITS = {
	locked = { icon = "🔒", title = "Busy", hint = "This animal is away or reserved right now." },
	hungry = { icon = "🍂", title = "On pasture", hint = "Out of money for its feed plan, so it is grazing. Earn some yen to resume." },
	health = { icon = "💊", title = "Poor health", hint = "Lower its stress and give it fresh bedding or a check-up." },
	stress = { icon = "😣", title = "Stressed", hint = "Brush, massage or play music. Stress slows growth and marbling." },
	feed_stage = { icon = "🥣", title = "Wrong feed for its age", hint = "This feed suits a different stage. Switch the feed plan." },
	comfort = { icon = "🤲", title = "Wants attention", hint = "A little care keeps stress away." },
	feed_quality = { icon = "🌾", title = "Plain feed", hint = "A richer finishing ration would build more marbling." },
	genes = { icon = "🧬", title = "At its genetic limit", hint = "Marbling is near what its genes allow. Better bloodlines go further." },
	ready = { icon = "✅", title = "Ready", hint = "Finished! Send it to auction, or keep it on its feed a little longer for a touch more marbling." },
	maintenance = { icon = "💤", title = "Ready, resting on hay", hint = "Finished and waiting on a cheap maintenance ration that keeps its condition. Sell it, or pick a finishing feed to keep building marbling." },
	none = { icon = "👍", title = "Doing well", hint = "Nothing is holding this animal back." },
} :: { [string]: LimitInfo }

return CattleTuning
