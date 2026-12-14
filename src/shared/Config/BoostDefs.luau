--!strict
-- BoostDefs (G6a): timed multipliers. Ids pinned by GAME_FRAME §12:
-- growth marbling sell reputation care research feed genes  (+ praise, the small social boost used by G8).
-- Stacking rule: granting an active boost EXTENDS its remaining time (capped at maxSeconds).
-- Every mod listed is contributed while the boost is active.

export type BoostMod = { key: string, kind: "flat" | "pct" | "mult", value: number }
export type BoostDef = {
	id: string,
	name: string,
	icon: string,
	desc: string,
	color: string, -- hex, for UI chips
	mods: { BoostMod },
	maxSeconds: number, -- remaining time never exceeds this
}

local list: { BoostDef } = {
	{
		id = "growth",
		name = "Spring Pasture",
		icon = "🌱",
		desc = "Cattle grow 50% faster.",
		color = "#6A994E",
		mods = { { key = "cattle.growthRate", kind = "pct", value = 0.5 } },
		maxSeconds = 28800,
	},
	{
		id = "marbling",
		name = "Golden Marbling",
		icon = "✨",
		desc = "Cattle build marbling 50% faster.",
		color = "#D4A537",
		mods = { { key = "cattle.marblingRate", kind = "pct", value = 0.5 } },
		maxSeconds = 28800,
	},
	{
		id = "sell",
		name = "Festival Prices",
		icon = "🏮",
		desc = "Everything you sell fetches 25% more.",
		color = "#C8372D",
		mods = { { key = "market.sellPrice", kind = "pct", value = 0.25 } },
		maxSeconds = 28800,
	},
	{
		id = "reputation",
		name = "Word Spreads",
		icon = "📣",
		desc = "Earn double reputation.",
		color = "#2B4162",
		mods = { { key = "reputation.gain", kind = "pct", value = 1.0 } },
		maxSeconds = 28800,
	},
	{
		id = "care",
		name = "Helping Hands",
		icon = "🖐️",
		desc = "Care actions are 50% stronger and recharge twice as fast.",
		color = "#E07A5F",
		mods = {
			{ key = "care.power", kind = "pct", value = 0.5 },
			{ key = "care.cooldownMult", kind = "mult", value = 0.5 },
		},
		maxSeconds = 28800,
	},
	{
		id = "research",
		name = "Late Night Study",
		icon = "📚",
		desc = "Research runs twice as fast.",
		color = "#5E548E",
		mods = { { key = "research.speed", kind = "pct", value = 1.0 } },
		maxSeconds = 28800,
	},
	{
		id = "feed",
		name = "Harvest Surplus",
		icon = "🌾",
		desc = "Feed costs half as much.",
		color = "#BC6C25",
		mods = { { key = "feed.costMult", kind = "mult", value = 0.5 } },
		maxSeconds = 28800,
	},
	{
		id = "genes",
		name = "Lucky Genes",
		icon = "🍀",
		desc = "+3% mutation chance and +0.5 gene bonus on every calf bred.",
		color = "#3A7D44",
		-- Units per G2 (Breeding consumer): mutationChance is a probability (base 0.03),
		-- geneBonus is the Genetics.combine `bonus` (lift = 3*bonus, narrower spread).
		mods = {
			{ key = "breeding.mutationChance", kind = "flat", value = 0.03 },
			{ key = "breeding.geneBonus", kind = "flat", value = 0.5 },
		},
		maxSeconds = 28800,
	},
	{
		id = "praise",
		name = "Neighbour's Praise",
		icon = "🙌",
		desc = "A neighbour praised your ranch: +5% sell price and +25% reputation.",
		color = "#F2CC8F",
		mods = {
			{ key = "market.sellPrice", kind = "pct", value = 0.05 },
			{ key = "reputation.gain", kind = "pct", value = 0.25 },
		},
		maxSeconds = 3600,
	},
}

local byId: { [string]: BoostDef } = {}
for _, def in list do
	byId[def.id] = def
end

return {
	list = list,
	byId = byId,
	MAX_GRANT_SECONDS = 604800, -- a single grant above this is rejected as BadArgs (Boosts.Grant)
	MIN_GRANT_SECONDS = 1, -- grants below this are rejected
}
