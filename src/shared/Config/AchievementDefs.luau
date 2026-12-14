--!strict
-- AchievementDefs (G6b): lifetime achievements. Every achievement watches the SUM of the LIFETIME values
-- (Stats.get) of its stats and unlocks tier k when that sum >= tiers[k].target. Most have Bronze / Silver / Gold
-- tiers; "feat" achievements have a single tier. `desc` contains "{n}", replaced by the next tier's target.

local QuestDefs = require("./QuestDefs")

export type Reward = QuestDefs.Reward
export type Unit = "count" | "yen" | "kg" | "tier" | "bms" | "stars" | "time"
export type Tier = { target: number, reward: Reward }
export type AchievementDef = {
	id: string,
	name: string,
	desc: string,
	icon: string,
	category: string,
	stats: { string },
	unit: Unit,
	tiers: { Tier },
	order: number,
}
export type Category = { id: string, name: string, icon: string }

local AchievementDefs = {}

AchievementDefs.TIER_NAMES = { "Bronze", "Silver", "Gold" }
AchievementDefs.TIER_ICONS = { "🏅", "🏆", "👑" }
AchievementDefs.FEAT_NAME = "Feat"
AchievementDefs.FEAT_ICON = "🎯"
-- Every claimed tier adds this much "quests.rewardMult" (pct), capped.
AchievementDefs.MOD_PER_TIER = 0.005
AchievementDefs.MOD_CAP = 0.5

AchievementDefs.CATEGORIES = {
	{ id = "herd", name = "Herd", icon = "🐄" },
	{ id = "care", name = "Care", icon = "💕" },
	{ id = "quality", name = "Quality", icon = "⭐" },
	{ id = "market", name = "Market", icon = "💴" },
	{ id = "facilities", name = "Facilities", icon = "🏠" },
	{ id = "processing", name = "Butchery", icon = "🔪" },
	{ id = "contracts", name = "Contracts", icon = "🍴" },
	{ id = "staff", name = "Staff", icon = "👷" },
	{ id = "breeding", name = "Breeding", icon = "🔍" },
	{ id = "research", name = "Research", icon = "🔬" },
	{ id = "retail", name = "Retail", icon = "🏪" },
	{ id = "reputation", name = "Reputation", icon = "🏮" },
	{ id = "legacy", name = "Legacy", icon = "🏯" },
	{ id = "dedication", name = "Dedication", icon = "📅" },
} :: { Category }

-- Per-claim yenMinutes cap (after quests.rewardMult), shared with quests and the daily login (round D, BH).
AchievementDefs.MAX_CLAIM_YEN_MINUTES = QuestDefs.MAX_CLAIM_YEN_MINUTES

-- Round D (BH): yen parts cut from 5 / 15 / 40 (feats 15) so achievements stay a top-up; rep and boosts unchanged.
local function tierReward(tier: number, boostId: string): Reward
	if tier == 1 then
		return { yenMinutes = 2, rep = 10 }
	elseif tier == 2 then
		return { yenMinutes = 5, rep = 40 }
	end
	return { yenMinutes = 12, rep = 150, boost = { id = boostId, seconds = 1800 } }
end

local list: { AchievementDef } = {}

local function tiered(
	id: string,
	name: string,
	icon: string,
	category: string,
	desc: string,
	stats: { string },
	targets: { number },
	unit: Unit?,
	boostId: string?
)
	local tiers: { Tier } = {}
	for i, t in targets do
		table.insert(tiers, { target = t, reward = tierReward(i, boostId or "sell") })
	end
	table.insert(list, {
		id = id, name = name, desc = desc, icon = icon, category = category, stats = stats,
		unit = unit or "count", tiers = tiers, order = #list + 1,
	})
end

local function feat(id: string, name: string, icon: string, category: string, desc: string, stats: { string }, target: number)
	table.insert(list, {
		id = id, name = name, desc = desc, icon = icon, category = category, stats = stats, unit = "count",
		tiers = { { target = target, reward = { yenMinutes = 5, rep = 30 } } }, order = #list + 1,
	})
end

local Q3 = QuestDefs.Q3_PLUS
local Q4 = QuestDefs.Q4_PLUS
local YIELD_A = { "cows.graded.A1", "cows.graded.A2", "cows.graded.A3", "cows.graded.A4", "cows.graded.A5" }

-- herd
tiered("cattle_buyer", "Cattle Buyer", "🐮", "herd", "Buy {n} calves.", { "cows.bought" }, { 10, 100, 1000 }, nil, "growth")
tiered("finishing_school", "Finishing School", "⏳", "herd", "Finish {n} cattle.", { "cows.finished" }, { 10, 100, 1000 }, nil, "growth")
tiered("going_once", "Going Once, Going Twice", "🔨", "herd", "Sell {n} cattle.", { "cows.sold" }, { 10, 100, 1000 }, nil, "sell")
tiered("star_gazer", "Star Gazer", "🌠", "herd", "Own an animal of {n} stars.", { "best.stars" }, { 3, 4, 5 }, "stars", "genes")
-- care
tiered("gentle_hands", "Gentle Hands", "💕", "care", "Perform {n} care actions.", { "care.actions" }, { 100, 1000, 10000 }, nil, "care")
tiered("fine_dining", "Fine Dining", "🌾", "care", "Spend {n} on feed.", { "feed.yen" }, { 100000, 10000000, 1000000000 }, "yen", "feed")
-- quality
tiered("solid_stock", "Solid Stock", "⭐", "quality", "Grade {n} animals at quality 3 or better.", Q3, { 5, 50, 500 }, nil, "marbling")
tiered("premium_line", "Premium Line", "🌟", "quality", "Grade {n} animals at quality 4 or better.", Q4, { 1, 25, 250 }, nil, "marbling")
tiered("a5_club", "The A5 Club", "🏅", "quality", "Grade {n} animals A5.", { "cows.graded.A5" }, { 1, 25, 250 }, nil, "marbling")
tiered("marbling_master", "Marbling Master", "⛄", "quality", "Reach a best BMS of {n}.", { "best.bms" }, { 6, 9, 12 }, "bms", "marbling")
tiered("top_yield", "Top Yield", "📐", "quality", "Grade {n} animals with yield grade A.", YIELD_A, { 10, 100, 1000 }, nil, "growth")
-- market
tiered("headline_sale", "Headline Sale", "💰", "market", "Make a single sale worth {n}.", { "best.sale" }, { 10000, 1000000, 50000000 }, "yen", "sell")
tiered("auction_house", "Auction House Royalty", "🎫", "market", "Earn {n} at auction.", { "sales.auction.yen" }, { 1000000, 100000000, 10000000000 }, "yen", "sell")
tiered("rising_fortune", "Rising Fortune", "💴", "market", "Earn {n} in total.", { "yen.earned" }, { 10000000, 1000000000, 100000000000 }, "yen", "sell")
tiered("big_spender", "Big Spender", "🏦", "market", "Spend {n} in total.", { "yen.spent" }, { 1000000, 100000000, 10000000000 }, "yen", "sell")
-- facilities
tiered("architect", "Architect", "🏠", "facilities", "Build {n} different facilities.", { "facilities.built" }, { 3, 7, 11 }, nil, "growth")
tiered("renovator", "Renovator", "🔧", "facilities", "Buy {n} facility upgrades.", { "facilities.levels" }, { 10, 50, 150 }, nil, "growth")
-- processing
tiered("butcher", "Butcher's Pride", "🔪", "processing", "Process {n} animals.", { "cows.processed" }, { 10, 100, 1000 }, nil, "sell")
tiered("wholesaler", "Wholesaler", "📦", "processing", "Sell {n} of cuts.", { "sales.cuts.kg" }, { 1000, 50000, 1000000 }, "kg", "sell")
tiered("cut_above", "A Cut Above", "🍖", "processing", "Earn {n} from cut sales.", { "sales.cuts.yen" }, { 1000000, 100000000, 10000000000 }, "yen", "sell")
-- contracts
tiered("kitchen_partner", "Kitchen Partner", "🍴", "contracts", "Fill {n} contracts.", { "contracts.completed" }, { 5, 50, 500 }, nil, "reputation")
-- staff
tiered("team_builder", "Team Builder", "👷", "staff", "Hire {n} staff members.", { "staff.hired" }, { 3, 10, 25 }, nil, "care")
-- round G (G5): stat staff.trained, +1 per Staff.Train
tiered("mentor", "Mentor", "🎓", "staff", "Train your staff {n} times.", { "staff.trained" }, { 5, 25, 100 }, nil, "care")
-- breeding
tiered("matchmaker", "Matchmaker", "💞", "breeding", "Start {n} breedings.", { "breeding.started" }, { 5, 50, 500 }, nil, "genes")
tiered("nursery", "Nursery", "🐣", "breeding", "Welcome {n} ranch-born calves.", { "cows.born" }, { 5, 50, 500 }, nil, "genes")
tiered("happy_accident", "Happy Accident", "✨", "breeding", "Breed {n} mutations.", { "breeding.mutations" }, { 1, 10, 50 }, nil, "genes")
tiered("collector", "Collector", "📚", "breeding", "Discover {n} breeds.", { "collection.breeds" }, { 3, 5, 7 }, nil, "genes")
-- research
tiered("scholar", "Scholar", "🔬", "research", "Complete {n} research projects.", { "research.completed" }, { 3, 10, 25 }, nil, "research")
-- retail
tiered("shopkeeper", "Shopkeeper", "🏪", "retail", "Earn {n} from retail sales.", { "sales.retail.yen" }, { 1000000, 100000000, 10000000000 }, "yen", "sell")
-- reputation
tiered("word_of_mouth", "Word of Mouth", "🏮", "reputation", "Earn {n} reputation.", { "rep.points" }, { 1000, 100000, 1000000 }, nil, "reputation")
tiered("household_name", "Household Name", "🗾", "reputation", "Reach reputation tier {n}.", { "rep.tier" }, { 3, 5, 6 }, "tier", "reputation")
-- legacy
tiered("dynasty", "Dynasty", "🏯", "legacy", "Complete {n} Legacy resets.", { "prestige.count" }, { 1, 5, 20 }, nil, "growth")
tiered("heritage", "Heritage", "📜", "legacy", "Earn {n} Legacy points.", { "legacy.earned" }, { 10, 100, 1000 }, nil, "growth")
-- round G (G6a): lifetime stat prestige.perks, +1 per Legacy perk rank bought
tiered("legacy_builder", "Legacy Builder", "🌲", "legacy", "Buy {n} Legacy perk ranks.", { "prestige.perks" }, { 1, 10, 30 }, nil, "growth")
-- dedication
tiered("quest_runner", "Quest Runner", "🚩", "dedication", "Complete {n} quests.", { "quests.completed" }, { 25, 100, 500 }, nil, "growth")
tiered("side_hustle", "Side Hustle", "📋", "dedication", "Complete {n} side quests.", { "quests.side" }, { 10, 50, 150 }, nil, "growth")
tiered("daily_devotion", "Daily Devotion", "📅", "dedication", "Complete {n} daily quests.", { "daily.completed" }, { 10, 60, 300 }, nil, "growth")
tiered("clean_sweep", "Clean Sweep", "🚿", "dedication", "Claim the all-dailies bonus {n} times.", { "daily.bonus" }, { 5, 30, 150 }, nil, "growth")
tiered("faithful", "Faithful", "🔥", "dedication", "Reach a login streak of {n} days.", { "daily.streak" }, { 7, 30, 100 }, nil, "growth")
tiered("regular", "Regular", "🚪", "dedication", "Visit the ranch on {n} days.", { "logins" }, { 7, 30, 100 }, nil, "growth")
tiered("gift_unwrapper", "Gift Unwrapper", "🎁", "dedication", "Claim {n} playtime gifts.", { "daily.gifts" }, { 10, 50, 200 }, nil, "growth")
tiered("old_hand", "Old Hand", "⌛", "dedication", "Play for {n}.", { "playtime" }, { 3600, 36000, 180000 }, "time", "growth")
tiered("boosted", "Full Throttle", "⚡", "dedication", "Use {n} boosts.", { "boosts.used" }, { 5, 25, 100 }, nil, "growth")
tiered("achiever", "Achiever", "🏆", "dedication", "Unlock {n} achievement tiers.", { "achievements.unlocked" }, { 15, 50, 100 }, nil, "sell")
-- feats (single tier)
feat("feat_butchery", "Butcher's Block", "🔪", "facilities", "Build the Butchery.", { "facility.butchery" }, 1)
feat("feat_sales_office", "Open for Orders", "🏢", "facilities", "Build the Sales Office.", { "facility.sales_office" }, 1)
feat("feat_genetics_lab", "Lab Coat", "🔍", "facilities", "Build the Genetics Lab.", { "facility.genetics_lab" }, 1)
feat("feat_research", "Think Tank", "🔬", "facilities", "Build the Research Institute.", { "facility.research_institute" }, 1)
feat("feat_farm_shop", "Shop Front", "🏪", "facilities", "Build the Farm Shop.", { "facility.farm_shop" }, 1)
feat("feat_ranch_house", "Home Sweet Home", "🏡", "facilities", "Build the Ranch House.", { "facility.ranch_house" }, 1)
feat("feat_graduate", "Graduate", "🎓", "dedication", "Finish every step of the tutorial.", { "quests.tutorial" }, #QuestDefs.tutorial.quests)

AchievementDefs.list = list
AchievementDefs.byId = {} :: { [string]: AchievementDef }
local totalTiers = 0
for _, def in list do
	AchievementDefs.byId[def.id] = def
	totalTiers += #def.tiers
end
AchievementDefs.TOTAL_TIERS = totalTiers

return AchievementDefs
