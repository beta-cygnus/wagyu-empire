--!strict
-- Feeds (G1): feed plans for the herd.
--
-- costPerKgMin : yen per kg of live body weight per minute (before the "feed.costMult" modifier)
-- growth       : multiplier on the growth rate (1.0 = reference ration the cycle times are tuned for)
-- marbling     : multiplier on marbling accrual (1.0 = reference)
-- fatQuality   : 0..100, the fat quality this feed pushes the cow's running `fat` value toward
-- stageFit     : effectiveness by stage; both growth and marbling are multiplied by it.
--                Finishing rations are poor for calves, starter pellets are poor for finishers.
-- unlock       : Requirement; when met, Herd grants the flag "feed.<id>". The free pasture has none and
--                needs no flag. A nil requirement means "granted at the start of every run".
--
-- Tuning: a well-raised animal of each rarity eats feed worth ~20-30 % of its reference sale value
-- (GAME_FRAME §9): 1★ grain, 2★ barley, 3★ soy & maize, 4★ elite, 5★ imperial. Round D raised the
-- finishing rations (barley 2.4 -> 4.2, soy & maize 8 -> 9.5, elite 35 -> 65, imperial 200 -> 300) because the
-- probe measured only 11-18 % for 2★-5★; finished animals no longer eat them while they wait (maintenance).

export type StageFit = { calf: number, grower: number, finisher: number, finished: number }
export type Requirement = { unlocks: { string }?, run: { [string]: number }?, life: { [string]: number }? }
export type Feed = {
	id: string,
	name: string,
	icon: string,
	desc: string,
	order: number,
	costPerKgMin: number,
	growth: number,
	marbling: number,
	fatQuality: number,
	stageFit: StageFit,
	bestFor: string, -- short player-facing hint ("Calves", "Finishing", ...)
	unlock: Requirement?,
}

local Feeds = {}

Feeds.FREE_ID = "pasture" -- always available, costs nothing; the fallback when the wallet is empty

Feeds.list = {
	{
		id = "pasture",
		name = "Pasture Grass",
		icon = "🌱",
		desc = "Free hillside grazing. Slow growth and almost no marbling, but it never costs a yen.",
		order = 1,
		costPerKgMin = 0,
		growth = 0.55,
		marbling = 0.15,
		fatQuality = 15,
		stageFit = { calf = 1, grower = 1, finisher = 1, finished = 1 },
		bestFor = "Emergencies",
		unlock = nil,
	},
	{
		id = "hay",
		name = "Meadow Hay",
		icon = "🌾",
		desc = "Sun-dried mountain hay. Cheap, gentle and fine at any age.",
		order = 2,
		costPerKgMin = 0.3,
		growth = 0.85,
		marbling = 0.5,
		fatQuality = 35,
		stageFit = { calf = 1, grower = 1, finisher = 0.9, finished = 0.9 },
		bestFor = "Any age, on a budget",
		unlock = nil,
	},
	{
		id = "calf_starter",
		name = "Calf Starter Pellets",
		icon = "🥣",
		desc = "Soft, protein-rich pellets that get young calves growing fast. Wasted on finishers.",
		order = 3,
		costPerKgMin = 0.55,
		growth = 1.1,
		marbling = 0.35,
		fatQuality = 45,
		stageFit = { calf = 1.3, grower = 1.1, finisher = 0.6, finished = 0.5 },
		bestFor = "Calves",
		unlock = { run = { ["cows.bought"] = 1 } },
	},
	{
		id = "grain",
		name = "Rice Bran & Grain",
		icon = "🍚",
		desc = "The ranch's everyday ration of rice bran, wheat and straw. Balanced growth and marbling.",
		order = 4,
		costPerKgMin = 0.7,
		growth = 1.0,
		marbling = 1.0,
		fatQuality = 58,
		stageFit = { calf = 0.85, grower = 1, finisher = 1, finished = 1 },
		bestFor = "Growers and 1★ finishers",
		unlock = nil,
	},
	{
		id = "barley",
		name = "Rolled Barley Finisher",
		icon = "🌾",
		desc = "Steam-rolled barley that builds clean white fat in the finishing months.",
		order = 5,
		costPerKgMin = 4.2,
		growth = 1.0,
		marbling = 1.25,
		fatQuality = 70,
		stageFit = { calf = 0.6, grower = 0.9, finisher = 1.1, finished = 1.1 },
		bestFor = "Finishing 2★ animals",
		unlock = { run = { ["facility.feed_mill"] = 1 } },
	},
	{
		id = "soy_corn",
		name = "Soy & Maize Ration",
		icon = "🌽",
		desc = "A rich blend milled on the ranch. Strong marbling for good bloodlines.",
		order = 6,
		costPerKgMin = 9.5,
		growth = 1.08,
		marbling = 1.45,
		fatQuality = 80,
		stageFit = { calf = 0.5, grower = 0.85, finisher = 1.1, finished = 1.1 },
		bestFor = "Finishing 3★ animals",
		unlock = { run = { ["facility.feed_mill"] = 2, ["rep.tier"] = 3 } },
	},
	{
		id = "elite",
		name = "Kinboshi Elite Ration",
		icon = "⭐",
		desc = "Hand-mixed grains, toasted soy and a secret pinch of kelp. Deep, fine marbling.",
		order = 7,
		costPerKgMin = 65,
		growth = 1.12,
		marbling = 1.65,
		fatQuality = 90,
		stageFit = { calf = 0.4, grower = 0.75, finisher = 1.15, finished = 1.15 },
		bestFor = "Finishing 4★ animals",
		unlock = { run = { ["facility.feed_mill"] = 3, ["rep.tier"] = 4 } },
	},
	{
		id = "imperial",
		name = "Mizuho Imperial Finisher",
		icon = "👑",
		desc = "The province's legendary finishing ration. Only worth it for the very best animals.",
		order = 8,
		costPerKgMin = 300,
		growth = 1.15,
		marbling = 1.85,
		fatQuality = 98,
		stageFit = { calf = 0.35, grower = 0.7, finisher = 1.2, finished = 1.2 },
		bestFor = "Finishing 5★ animals",
		unlock = { run = { ["facility.feed_mill"] = 4, ["rep.tier"] = 5 } },
	},
} :: { Feed }

Feeds.byId = {} :: { [string]: Feed }
for _, feed in Feeds.list do
	Feeds.byId[feed.id] = feed
end

return Feeds
