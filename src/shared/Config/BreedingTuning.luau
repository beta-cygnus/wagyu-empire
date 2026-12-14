--!strict
-- BreedingTuning (G2): every number used by Lib/Genetics, Systems/Breeding and Systems/Collection.
-- `list` / `byId` hold the bloodline-collection milestones (the only list-shaped content here);
-- everything else is a named tuning constant. Pure data: requires nothing.

export type MilestoneKind = "discovered" | "owned" | "tier" | "stars" | "grade"

export type Reward = {
	yen: number?,
	yenMinutes: number?,
	rep: number?,
	boost: { id: string, seconds: number }?,
	unlock: string?,
	legacy: number?,
	straw: { breedId: string, quality: number }?,
}

export type Milestone = {
	id: string,
	name: string,
	desc: string,
	icon: string,
	kind: MilestoneKind,
	count: number, -- how many breeds must satisfy the condition ("tier": ignored, every breed of the tier)
	min: number?, -- "stars": minimum best stars; "grade": minimum best quality (1..5)
	tier: number?, -- "tier": which tier must be fully owned
	reward: Reward,
}

export type TraitInfo = { name: string, icon: string, desc: string }

local BreedingTuning = {}

----------------------------------------------------------------------------------------------------
-- Genes, score and stars (Lib/Genetics)
----------------------------------------------------------------------------------------------------

-- Weighted overall score 0..100. Marbling is what the market pays for, so it carries the most weight.
BreedingTuning.SCORE_WEIGHTS = {
	marbling = 0.35,
	growth = 0.20,
	frame = 0.15,
	temperament = 0.15,
	vitality = 0.15,
}

-- score >= STAR_THRESHOLDS[i] => at least i + 1 stars. (score < 30 => 1 star)
BreedingTuning.STAR_THRESHOLDS = { 30, 45, 60, 75 }

-- Genetics.random: quality 0 draws from the bottom 40 % of each breed range, quality 1 from the top 40 %.
BreedingTuning.QUALITY_SHIFT = 0.6

-- Range used when a breed entry is missing a trait range (defensive; every shipped breed has all five).
BreedingTuning.DEFAULT_RANGE = { min = 10, max = 40 }

-- Genetics.combine: child = mid-parent + uniform noise in [-half, +half] + lift, rounded, clamped 0..100.
-- geneBonus (Mods "breeding.geneBonus", flat) is measured in gene points: the "genes" boost gives +0.5, the
-- prestige perk h_genes +0.25 per rank (max 0.75), the genetics lab +0.25 at levels 4 and 7, collection +0.2 per
-- owned breed (15 breeds => +3). All sources together stay under 5.
--   half = max(NOISE_MIN_HALF_WIDTH, NOISE_HALF_WIDTH * NOISE_BONUS_SCALE / (NOISE_BONUS_SCALE + geneBonus))
--   lift = min(MAX_LIFT, geneBonus * LIFT_PER_BONUS)
-- e.g. bonus 3 => half 6.7, lift +3;  bonus 6 => half 5, lift +6;  bonus >= 10 => lift capped at +10.
BreedingTuning.NOISE_HALF_WIDTH = 10
BreedingTuning.NOISE_MIN_HALF_WIDTH = 3
BreedingTuning.NOISE_BONUS_SCALE = 6
BreedingTuning.LIFT_PER_BONUS = 1
BreedingTuning.MAX_LIFT = 10
-- A pregnancy loaded from a save never carries a larger geneBonus snapshot than this (every real source together
-- stays under 5; the margin leaves room for new sources without letting a corrupted save buy the +10 lift cap).
BreedingTuning.JOB_BONUS_MAX = 6

-- Rare upward mutation: at most one trait per birth, + MUTATION_MIN..MUTATION_MAX points (clamped at 100).
-- Chance = Mods.get(state, "breeding.mutationChance", MUTATION_BASE_CHANCE), clamped to 0..MUTATION_MAX_CHANCE.
BreedingTuning.MUTATION_BASE_CHANCE = 0.03
BreedingTuning.MUTATION_MAX_CHANCE = 0.5
BreedingTuning.MUTATION_MIN = 6
BreedingTuning.MUTATION_MAX = 18

BreedingTuning.TRAIT_INFO = {
	marbling = { name = "Marbling", icon = "🥩", desc = "How readily the animal lays down fine intramuscular fat. The biggest driver of BMS." },
	growth = { name = "Growth", icon = "📈", desc = "How fast the animal gains weight and reaches finishing condition." },
	frame = { name = "Frame", icon = "📐", desc = "Skeleton size: a bigger frame finishes heavier and yields more beef." },
	temperament = { name = "Temperament", icon = "🍃", desc = "Calm animals stress less, which keeps colour and firmness grades high." },
	vitality = { name = "Vitality", icon = "💚", desc = "Hardiness: health recovers faster and illness is rarer." },
} :: { [string]: TraitInfo }

----------------------------------------------------------------------------------------------------
-- Breeding system
----------------------------------------------------------------------------------------------------

BreedingTuning.BASE_SLOTS = 1 -- base of Mods "breeding.slots" (flat)
BreedingTuning.MAX_SLOTS = 8
BreedingTuning.MIN_SPEED = 0.1 -- floor on Mods "breeding.speed" (base 1)

-- Gestation length in seconds at speed 1, indexed by the offspring breed's tier.
BreedingTuning.GESTATION_SECONDS = { 150, 210, 300, 420, 540 }

BreedingTuning.MIN_DAM_STAGE_BLOCKED = "calf" -- dams must be at least growers
BreedingTuning.SIRE_STAGE = "finished" -- only finished males may be registered as sires
BreedingTuning.FEMALE_CHANCE = 0.5

BreedingTuning.NURSERY_CAP = 3 -- calves born while the pens are full wait here until claimed
BreedingTuning.STRAW_LOT_CAP = 12 -- player-initiated lots (buy, register) stop at this many lots
BreedingTuning.STRAW_HARD_CAP = 20 -- reward straws may exceed the soft cap up to this; beyond it they are refunded
BreedingTuning.STRAW_MAX_USES = 99
BreedingTuning.OVERFLOW_REFUND_FRACTION = 0.5 -- reward straw that cannot be stored pays this share of its list price

-- Sire catalogue
BreedingTuning.CATALOGUE_SIZE = 4
BreedingTuning.CATALOGUE_REFRESH_SECONDS = 900
BreedingTuning.CATALOGUE_QUALITY = { min = 0.35, max = 1.0 }
BreedingTuning.CATALOGUE_USES = { min = 1, max = 3 }
-- Weight of an unlocked breed by (highest unlocked tier - breed tier): 0, 1, 2, 3+.
BreedingTuning.CATALOGUE_TIER_WEIGHTS = { 5, 3, 2, 1 }

-- Straw price = STRAW_PRICE_BY_TIER[tier] * qualityFactor * (1 + EXTRA_USE_PRICE * (uses - 1)), rounded to PRICE_ROUND.
--   qualityFactor = clamp(1 + (score - STRAW_TIER_AVG_SCORE[tier]) / STRAW_QUALITY_SPAN, STRAW_QUALITY_MIN, STRAW_QUALITY_MAX)
BreedingTuning.STRAW_PRICE_BY_TIER = { 1200, 7500, 45000, 280000, 1800000 }
BreedingTuning.STRAW_TIER_AVG_SCORE = { 27, 40, 53, 66, 79 }
BreedingTuning.STRAW_QUALITY_SPAN = 20
BreedingTuning.STRAW_QUALITY_MIN = 0.6
BreedingTuning.STRAW_QUALITY_MAX = 2.5
BreedingTuning.EXTRA_USE_PRICE = 0.8
BreedingTuning.PRICE_ROUND = 10

-- Catalogue re-roll: max(REROLL_MIN_COST, REROLL_INCOME_MINUTES * Wallet.incomePerMin), rounded to PRICE_ROUND.
BreedingTuning.REROLL_MIN_COST = 500
BreedingTuning.REROLL_INCOME_MINUTES = 2

BreedingTuning.REWARD_STRAW_USES = 2
BreedingTuning.REWARD_DEFAULT_QUALITY = 0.5
BreedingTuning.OWN_SIRE_USES_BASE = 2 -- registered own sire: BASE + PER_STAR * stars uses (3..7)
BreedingTuning.OWN_SIRE_USES_PER_STAR = 1

BreedingTuning.UNLOCK_CHECK_SECONDS = 1 -- breed.<id> requirement checks in step, at most this often

-- Curated sire names (no free text anywhere).
BreedingTuning.SIRE_NAMES = {
	"Kintaro", "Ginjiro", "Daimaru", "Takemaru", "Raiden", "Shogo", "Haruto", "Tetsu", "Ryoma", "Kenzan",
	"Yamato", "Hayate", "Kaito", "Sora", "Genki", "Fuji", "Kaminari", "Tora", "Musashi", "Benkei",
	"Akatsuki", "Hokuto", "Seiryu", "Kotetsu", "Mitsuru", "Ishimaru", "Kagero", "Shiden", "Tenma", "Hibiki",
	"Kuromaru", "Daichi", "Iwao", "Masamune", "Shinobu", "Hyogo", "Tsubasa", "Gonta", "Kotaro", "Banri",
}

----------------------------------------------------------------------------------------------------
-- Collection
----------------------------------------------------------------------------------------------------

BreedingTuning.COLLECTION_SCAN_SECONDS = 1
-- Collection contributes Mods "breeding.geneBonus" (flat, gene points) = owned breeds * this (15 breeds => +3).
BreedingTuning.COLLECTION_GENE_BONUS_PER_BREED = 0.2

-- Round D (balance BH): collection yen is a garnish, not an income source. Milestones are lifetime
-- (never reset by Legacy) but land in the first run, so a big yenMinutes payout there shortened the first
-- Legacy from 5-6 h to under 2 h. Every milestone pays at most MILESTONE_MAX_YEN_MINUTES of income (all 16
-- together ~103 min, was 610); the late milestones carry their weight in Legacy points, genes boosts and
-- straws instead (Legacy total 9 over the whole collection).
BreedingTuning.MILESTONE_MAX_YEN_MINUTES = 10

-- Round G (balance BAL): early collection claims must not jump reputation tiers. One grade4_5 claim (+5000)
-- was half the tier-4 threshold (10k) and unlocked prestige at 55 min. Every milestone outside
-- LATE_REP_MILESTONES pays at most EARLY_REP_SHARE of the tier-4 threshold (500 rep): discover_all 500,
-- own_10 400, tier_3 300, stars4_3 150, grade4_5 500 (each cut by 10). The late milestones keep their
-- reputation for now (tier 5 moved to 6 h in run F2; calf offer quality is keyed to the tier).
BreedingTuning.EARLY_REP_SHARE = 0.05
BreedingTuning.LATE_REP_MILESTONES = { tier_4 = true, tier_5 = true, own_all = true, stars5_3 = true, grade5_3 = true }

local list: { Milestone } = {
	{
		id = "discover_5", name = "Bloodline Scout", icon = "🔍", kind = "discovered", count = 5,
		desc = "Discover 5 bloodlines.",
		reward = { yenMinutes = 3, rep = 25 },
	},
	{
		id = "discover_10", name = "Herdbook Keeper", icon = "📖", kind = "discovered", count = 10,
		desc = "Discover 10 bloodlines.",
		reward = { yenMinutes = 6, rep = 300, boost = { id = "genes", seconds = 900 } },
	},
	{
		id = "discover_all", name = "Living Herdbook", icon = "📚", kind = "discovered", count = 15,
		desc = "Discover every bloodline in Mizuho Province.",
		reward = { yenMinutes = 8, rep = 500, boost = { id = "genes", seconds = 1800 }, legacy = 1 },
	},
	{
		id = "own_3", name = "Three Lines", icon = "🐄", kind = "owned", count = 3,
		desc = "Raise animals of 3 different bloodlines.",
		reward = { yenMinutes = 3, rep = 20 },
	},
	{
		id = "own_6", name = "Mixed Pastures", icon = "🌾", kind = "owned", count = 6,
		desc = "Raise animals of 6 different bloodlines.",
		reward = { yenMinutes = 6, rep = 250, straw = { breedId = "kasumi_red", quality = 0.7 } },
	},
	{
		id = "own_10", name = "Master of Lines", icon = "🏯", kind = "owned", count = 10,
		desc = "Raise animals of 10 different bloodlines.",
		reward = { yenMinutes = 8, rep = 400, straw = { breedId = "momiji_royal", quality = 0.6 }, boost = { id = "genes", seconds = 1800 } },
	},
	{
		id = "own_all", name = "The Complete Herdbook", icon = "👑", kind = "owned", count = 15,
		desc = "Raise animals of every bloodline.",
		reward = { yenMinutes = 8, rep = 50000, legacy = 3, boost = { id = "genes", seconds = 3600 } },
	},
	{
		id = "tier_1", name = "Valley Roots", icon = "🌱", kind = "tier", tier = 1, count = 3,
		desc = "Raise every tier 1 bloodline.",
		reward = { yenMinutes = 3, rep = 30 },
	},
	{
		id = "tier_2", name = "Mist and Cream", icon = "🌁", kind = "tier", tier = 2, count = 3,
		desc = "Raise every tier 2 bloodline.",
		reward = { yenMinutes = 6, rep = 300, boost = { id = "genes", seconds = 900 } },
	},
	{
		id = "tier_3", name = "Ridge and Iron", icon = "🗻", kind = "tier", tier = 3, count = 3,
		desc = "Raise every tier 3 bloodline.",
		reward = { yenMinutes = 8, rep = 300, straw = { breedId = "kurogane", quality = 0.9 } },
	},
	{
		id = "tier_4", name = "Royal Stables", icon = "🍁", kind = "tier", tier = 4, count = 3,
		desc = "Raise every tier 4 bloodline.",
		reward = { yenMinutes = 8, rep = 20000, straw = { breedId = "ginrei_silver", quality = 0.9 } },
	},
	{
		id = "tier_5", name = "Legends of Mizuho", icon = "🐉", kind = "tier", tier = 5, count = 3,
		desc = "Raise every tier 5 bloodline.",
		reward = { yenMinutes = 8, rep = 150000, straw = { breedId = "kinsei_imperial", quality = 0.9 }, legacy = 2 },
	},
	{
		id = "stars4_3", name = "Four-Star Herd", icon = "⭐", kind = "stars", min = 4, count = 3,
		desc = "Own a 4-star or better animal in 3 different bloodlines.",
		reward = { yenMinutes = 6, rep = 150, boost = { id = "genes", seconds = 1800 } },
	},
	{
		id = "stars5_3", name = "Constellation", icon = "🌟", kind = "stars", min = 5, count = 3,
		desc = "Own a 5-star animal in 3 different bloodlines.",
		reward = { yenMinutes = 8, rep = 25000, boost = { id = "genes", seconds = 3600 }, legacy = 1 },
	},
	{
		id = "grade4_5", name = "Quality Across the Board", icon = "🏅", kind = "grade", min = 4, count = 5,
		desc = "Earn a quality 4 grade or better in 5 different bloodlines.",
		reward = { yenMinutes = 6, rep = 500, boost = { id = "genes", seconds = 1800 } },
	},
	{
		id = "grade5_3", name = "A5 Pedigree", icon = "🏆", kind = "grade", min = 5, count = 3,
		desc = "Earn a quality 5 grade in 3 different bloodlines.",
		reward = { yenMinutes = 8, rep = 60000, legacy = 2 },
	},
}

local byId: { [string]: Milestone } = {}
for _, m in list do
	byId[m.id] = m
end

BreedingTuning.list = list
BreedingTuning.byId = byId

return BreedingTuning
