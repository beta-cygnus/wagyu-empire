--!strict
-- Grades (G3): everything the Grading library needs to turn a cow into a GradeResult, plus the price
-- multipliers by quality / yield / BMS that Market applies. Pure data. Read at runtime through
-- ctx.config.Grades (tests may inject variants); require this module directly only for its types.
--
-- The authentic rule: quality (1..5) is the LOWEST of four sub-scores (marbling, colour, firmness, fat).
-- That is why every stat the player looks after matters.
--
-- Icons (round D, real-engine glyph rule): one code point each, default emoji presentation, Unicode 10 or
-- older, no U+FE0F / ZWJ. These are the canonical icons per concept: screens should read them from here
-- (Grades.byQuality[q].icon, Grades.subScoreById[id].icon) so a grade looks the same everywhere.

export type QualityEntry = {
	id: string, -- "q1".."q5"
	quality: number, -- 1..5
	name: string,
	desc: string,
	icon: string,
	colorHex: string, -- GAME_FRAME §11 grade colours
	priceMult: number, -- price per kg multiplier (GAME_FRAME §9: ×1 / ×1.6 / ×2.6 / ×4.5 / ×8)
}

export type BmsEntry = {
	bms: number, -- 1..12
	minMarbling: number, -- cow.marbling (0..100) needed to reach this BMS
	score: number, -- marbling sub-score 1..5 (real BMS -> marbling-grade mapping)
	priceMult: number, -- BMS premium (only paid up to MAX_BMS_FOR_QUALITY[quality])
	name: string,
}

export type YieldEntry = {
	id: string, -- "A" | "B" | "C"
	minPct: number, -- yieldPct needed
	priceMult: number, -- GAME_FRAME §9: C ×0.85, B ×1, A ×1.15
	name: string,
	desc: string,
}

export type SubScoreEntry = {
	id: string, -- "marbling" | "color" | "firmness" | "fat"
	name: string,
	icon: string,
	desc: string,
	tip: string, -- the improvement advice shown when this is the limiting sub-score
}

local QUALITIES: { QualityEntry } = {
	{
		id = "q1",
		quality = 1,
		name = "Poor",
		desc = "Sold before it was ready, or raised without care.",
		icon = "⬜",
		colorHex = "#8A8A8A",
		priceMult = 1.0,
	},
	{
		id = "q2",
		quality = 2,
		name = "Below Average",
		desc = "Honest beef. The buyers nod politely.",
		icon = "💚",
		colorHex = "#6A994E",
		priceMult = 1.6,
	},
	{
		id = "q3",
		quality = 3,
		name = "Average",
		desc = "Solid wagyu with a respectable marbling plate.",
		icon = "💙",
		colorHex = "#2B4162",
		priceMult = 2.6,
	},
	{
		id = "q4",
		quality = 4,
		name = "Good",
		desc = "Restaurants start asking where it came from.",
		icon = "💜",
		colorHex = "#7B4BA8",
		priceMult = 4.5,
	},
	{
		id = "q5",
		quality = 5,
		name = "Excellent",
		desc = "The top grade. Every sub-score is perfect.",
		icon = "🥇",
		colorHex = "#D4A537",
		priceMult = 8.0,
	},
}

-- BMS ladder. minMarbling thresholds get steeper at the top: BMS 12 is the chase.
-- score follows the real standard: BMS 1 -> 1, 2 -> 2, 3-4 -> 3, 5-7 -> 4, 8-12 -> 5.
local BMS: { BmsEntry } = {
	{ bms = 1, minMarbling = 0, score = 1, priceMult = 1.0, name = "No marbling" },
	{ bms = 2, minMarbling = 6, score = 2, priceMult = 1.0, name = "Trace marbling" },
	{ bms = 3, minMarbling = 13, score = 3, priceMult = 1.0, name = "Slight marbling" },
	{ bms = 4, minMarbling = 20, score = 3, priceMult = 1.06, name = "Light marbling" },
	{ bms = 5, minMarbling = 28, score = 4, priceMult = 1.0, name = "Modest marbling" },
	{ bms = 6, minMarbling = 36, score = 4, priceMult = 1.07, name = "Moderate marbling" },
	{ bms = 7, minMarbling = 44, score = 4, priceMult = 1.14, name = "Good marbling" },
	{ bms = 8, minMarbling = 52, score = 5, priceMult = 1.0, name = "Fine marbling" },
	{ bms = 9, minMarbling = 61, score = 5, priceMult = 1.2, name = "Rich marbling" },
	{ bms = 10, minMarbling = 70, score = 5, priceMult = 1.45, name = "Very rich marbling" },
	{ bms = 11, minMarbling = 80, score = 5, priceMult = 1.7, name = "Lavish marbling" },
	{ bms = 12, minMarbling = 91, score = 5, priceMult = 2.0, name = "Perfect snowflake marbling" },
}

-- Ordered best -> worst so the first entry whose minPct is met wins.
local YIELDS: { YieldEntry } = {
	{
		id = "A",
		minPct = 72,
		priceMult = 1.15,
		name = "Yield A",
		desc = "Above-standard cutability: a big frame at the right weight.",
	},
	{
		id = "B",
		minPct = 69,
		priceMult = 1.0,
		name = "Yield B",
		desc = "Standard cutability.",
	},
	{
		id = "C",
		minPct = 0,
		priceMult = 0.85,
		name = "Yield C",
		desc = "Below-standard cutability: a small frame, underweight or overfat.",
	},
}

local SUBSCORES: { SubScoreEntry } = {
	{
		id = "marbling",
		name = "Marbling",
		icon = "🌸",
		desc = "The BMS plate: how much fine intramuscular fat the animal built up.",
		tip = "Raise marbling: finish on a richer feed plan, use the Marbling boost, and breed for the marbling gene.",
	},
	{
		id = "color",
		name = "Colour",
		icon = "🎨",
		desc = "Meat and fat colour: driven by health and long-run calm, spoiled by stress at sale time.",
		tip = "Improve colour: keep health high, brush and massage often for calm, and sell when stress is low.",
	},
	{
		id = "firmness",
		name = "Firmness",
		icon = "💪",
		desc = "Texture: best inside the ideal finishing window, helped by frame and temperament genes.",
		tip = "Improve firmness: let the animal reach its ideal finishing age before selling, and breed for frame and temperament.",
	},
	{
		id = "fat",
		name = "Fat Quality",
		icon = "🥓",
		desc = "Lustre and quality of the fat: a running record of what the animal has eaten.",
		tip = "Improve fat quality: keep it on a high fat-quality feed plan for its whole life, not just at the end.",
	},
}

local function index<T>(list: { T }, key: string): { [any]: T }
	local out: { [any]: T } = {}
	for _, entry in list do
		out[(entry :: any)[key]] = entry
	end
	return out
end

local Grades = {
	-- TECH_FRAME §3.7 shape: `list` (quality entries) + `byId`.
	list = QUALITIES,
	byId = index(QUALITIES, "id"),
	byQuality = index(QUALITIES, "quality"), -- [1..5] -> QualityEntry

	BMS = BMS, -- [1..12] -> BmsEntry (array index == bms)
	YIELDS = YIELDS,
	yieldById = index(YIELDS, "id"),
	SUBSCORES = SUBSCORES,
	subScoreById = index(SUBSCORES, "id"),

	-- Sub-score points (0..100) -> score 1..5: the score is the number of thresholds met.
	SCORE_THRESHOLDS = { 0, 25, 45, 65, 82 },

	-- Price ladder (Market multiplies these; GAME_FRAME §9).
	QUALITY_MULT = { 1.0, 1.6, 2.6, 4.5, 8.0 },
	YIELD_MULT = { A = 1.15, B = 1.0, C = 0.85 },
	-- The BMS premium is only paid up to the BMS a quality grade can represent: marbling beyond what the
	-- weakest sub-score lets the grade show earns nothing extra.
	MAX_BMS_FOR_QUALITY = { 1, 2, 4, 7, 12 },

	-- Estimate / reveal. The estimate is the continuous BMS value ± ESTIMATE_SPREAD (floored);
	-- evaluate() rolls uniformly inside that same window, so the final BMS is always inside the estimate.
	ESTIMATE_SPREAD = 0.5,

	-- Colour points = health * HEALTH_W + calm * CALM_W - stress * STRESS_PENALTY.
	COLOR = { HEALTH_W = 0.55, CALM_W = 0.45, STRESS_PENALTY = 0.3 },

	-- Firmness. Ideal finishing age by stars, in seconds of sim time (GAME_FRAME §9 cycle times),
	-- divided by the live `cattle.growthRate` modifier so boosts and upgrades never punish firmness.
	-- ageRatio = age / idealAge. Window points: <= EARLY_RATIO -> EARLY_POINTS, ramps to 100 at WINDOW_START,
	-- stays 100 until WINDOW_END, then declines to LATE_POINTS at LATE_RATIO (over-mature), flat after.
	-- points = WINDOW_W * window + GENE_W * (FRAME_SHARE * frame + (1 - FRAME_SHARE) * temperament),
	-- then scaled by (UNFINISHED_FLOOR + (1 - UNFINISHED_FLOOR) * finishProgress).
	-- The ideal age ignores growth genes and feed, and the fastest animals (growth gene 90+ on the best finishing
	-- feeds) finish at ≈ 0.72 × idealAge, so the full window opens at 0.7: a well-raised fast grower is never
	-- penalised. Selling before the finish is still punished by finishProgress.
	FIRMNESS = {
		IDEAL_AGE_BY_STARS = { 180, 300, 480, 720, 900 },
		EARLY_RATIO = 0.35,
		EARLY_POINTS = 10,
		WINDOW_START = 0.7,
		WINDOW_END = 2.0,
		LATE_RATIO = 4.0,
		LATE_POINTS = 55,
		WINDOW_W = 0.75,
		GENE_W = 0.25,
		FRAME_SHARE = 0.6,
		UNFINISHED_FLOOR = 0.6,
	},

	-- Yield. yieldPct = BASE + (frame - 50) * FRAME_PER_POINT + weight term + Mods "grading.yieldBonus".
	-- weightRatio = weight / Cattle.targetWeight. Under target: -(1 - r) * UNDER_PENALTY.
	-- 1.0 <= r <= OVER_START: +AT_TARGET_BONUS. Above OVER_START: AT_TARGET_BONUS - (r - OVER_START) * OVER_PENALTY
	-- (overfat). Result clamped to MIN_PCT..MAX_PCT.
	-- carcassKg = weight * clamp(DRESSING + (yieldPct - DRESSING_PIVOT) * DRESSING_PER_PCT, DRESSING_MIN, DRESSING_MAX).
	YIELD = {
		BASE = 70.5,
		FRAME_PER_POINT = 0.06,
		UNDER_PENALTY = 20,
		AT_TARGET_BONUS = 1.0,
		OVER_START = 1.06,
		OVER_PENALTY = 25,
		MIN_PCT = 55,
		MAX_PCT = 80,
		DRESSING = 0.62,
		DRESSING_PIVOT = 71,
		DRESSING_PER_PCT = 0.004,
		DRESSING_MIN = 0.55,
		DRESSING_MAX = 0.68,
	},
}

return Grades
