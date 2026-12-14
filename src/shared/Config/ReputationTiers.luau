--!strict
-- ReputationTiers (G6a): the six brand-reputation tiers of GAME_FRAME §9 and the reputation tuning.
-- list[i] describes tier i (1..6). `points` is the threshold to reach that tier.
-- `mods` are the TOTAL modifiers active while the player is at that tier (not cumulative across tiers).
-- `unlocks` are flags Reputation grants on reaching the tier (data-driven; re-granted by init after a reset).
-- Other groups gate their own content on the run stat `rep.tier` via their own `unlock` Requirements
-- (GAME_FRAME §12), e.g. `run = { ["rep.tier"] = 3 }`.

export type TierMod = { key: string, kind: "flat" | "pct" | "mult", value: number }
export type TierDef = {
	id: string,
	name: string,
	icon: string,
	desc: string,
	points: number,
	mods: { TierMod },
	unlocks: { string },
	highlights: { string },
}

local list: { TierDef } = {
	{
		id = "unknown",
		name = "Unknown",
		icon = "🌾",
		points = 0,
		desc = "A run-down ranch in the hills that nobody has heard of — yet.",
		mods = {},
		unlocks = {},
		highlights = { "Sell well-raised cattle to start building your name." },
	},
	{
		id = "local",
		name = "Local",
		icon = "🏘️",
		points = 100,
		desc = "The village butcher asks for your cattle by name.",
		mods = {
			{ key = "market.sellPrice", kind = "pct", value = 0.03 },
			{ key = "contracts.rewardMult", kind = "pct", value = 0.05 },
			{ key = "contracts.quality", kind = "flat", value = 1 },
		},
		unlocks = {},
		highlights = { "+3% sell price", "+5% contract rewards", "Better contract orders" },
	},
	{
		id = "regional",
		name = "Regional",
		icon = "⛰️",
		points = 1000,
		desc = "Restaurants across Mizuho Province know your brand.",
		mods = {
			{ key = "market.sellPrice", kind = "pct", value = 0.06 },
			{ key = "contracts.rewardMult", kind = "pct", value = 0.10 },
			{ key = "contracts.quality", kind = "flat", value = 2 },
			{ key = "retail.salesRate", kind = "pct", value = 0.05 },
		},
		unlocks = {},
		highlights = { "+6% sell price", "+10% contract rewards", "+5% shop sales", "Regional buyers and breeds" },
	},
	{
		id = "national",
		name = "National",
		icon = "🗾",
		points = 10000,
		desc = "Your wagyu is talked about in the capital. The family Legacy can now be passed on.",
		mods = {
			{ key = "market.sellPrice", kind = "pct", value = 0.10 },
			{ key = "contracts.rewardMult", kind = "pct", value = 0.18 },
			{ key = "contracts.quality", kind = "flat", value = 3 },
			{ key = "retail.salesRate", kind = "pct", value = 0.10 },
			{ key = "contracts.slots", kind = "flat", value = 1 },
		},
		unlocks = { "sys.prestige" },
		highlights = { "+10% sell price", "+18% contract rewards", "+10% shop sales", "+1 contract slot", "Legacy unlocked" },
	},
	{
		id = "international",
		name = "International",
		icon = "✈️",
		points = 100000,
		desc = "Chefs fly in from abroad to taste your A5.",
		mods = {
			{ key = "market.sellPrice", kind = "pct", value = 0.15 },
			{ key = "contracts.rewardMult", kind = "pct", value = 0.28 },
			{ key = "contracts.quality", kind = "flat", value = 4 },
			{ key = "retail.salesRate", kind = "pct", value = 0.15 },
			{ key = "contracts.slots", kind = "flat", value = 1 },
		},
		unlocks = {},
		highlights = { "+15% sell price", "+28% contract rewards", "+15% shop sales", "+1 contract slot", "International buyers" },
	},
	{
		id = "legendary",
		name = "Legendary",
		icon = "👑",
		points = 1000000,
		desc = "Your ranch is a legend. Every plate carries your family crest.",
		mods = {
			{ key = "market.sellPrice", kind = "pct", value = 0.22 },
			{ key = "contracts.rewardMult", kind = "pct", value = 0.40 },
			{ key = "contracts.quality", kind = "flat", value = 5 },
			{ key = "retail.salesRate", kind = "pct", value = 0.25 },
			{ key = "contracts.slots", kind = "flat", value = 2 },
		},
		unlocks = {},
		highlights = { "+22% sell price", "+40% contract rewards", "+25% shop sales", "+2 contract slots" },
	},
}

local byId: { [string]: TierDef } = {}
for _, def in list do
	byId[def.id] = def
end

-- Reputation earned automatically from grading events (Market.CowSold / Processing.CowProcessed).
--   auction:  QUALITY_BASE[q] + VALUE_COEF * sqrt(total yen) + (A5 and A5_BONUS or 0)
--   butchery: QUALITY_BASE[q] * BUTCHERY_MULT + BMS_COEF * bms + (A5 and A5_BONUS or 0)
-- Both are then multiplied by the modifier `reputation.gain` inside Reputation.add.
local SALE_REP = {
	QUALITY_BASE = { 1, 2, 4, 8, 16 },
	VALUE_COEF = 0.08,
	BUTCHERY_MULT = 2,
	BMS_COEF = 1,
	A5_BONUS = 25,
	MAX_PER_SALE = 5000, -- hard ceiling per single event (before reputation.gain)
}

return {
	list = list,
	byId = byId,
	SALE_REP = SALE_REP,
	POINTS_CAP = 1e9, -- reputation points never exceed this
	SOURCE_KEYS_MAX = 16, -- max distinct categories in state.reputation.sources
	MAX_ADD = 1e7, -- a single Reputation.add call adds at most this many points (after reputation.gain)
	KEEP_SHARE_MAX = 0.5, -- prestige.keepRep is clamped to this share
}
