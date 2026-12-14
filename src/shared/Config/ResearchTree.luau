--!strict
-- Config/ResearchTree (G5 Investment)
-- 32 technologies in four branches, eight tiers each. Paid up front in yen when queued; progress is
-- research-seconds (duration at research.speed 1). Finishing a tech grants the flag `tech.<id>`,
-- bumps stat `research.completed` and switches its modifiers on for the rest of the run.
-- Tier t needs the Research Institute at level ceil(t/2) (requirement) and the previous tier of its
-- branch (prereqs); a few capstones also need a tech from another branch.

export type Requirement = { unlocks: { string }?, run: { [string]: number }?, life: { [string]: number }? }
export type ModEntry = { key: string, kind: string, value: number }
export type Branch = { id: string, name: string, icon: string, desc: string, order: number }
export type Tech = {
	id: string,
	name: string,
	icon: string,
	desc: string,
	branch: string,
	tier: number,
	cost: number,
	duration: number, -- research-seconds at speed 1
	prereqs: { string },
	requirement: Requirement?,
	mods: { ModEntry },
	unlocks: { string }, -- extra flags granted on completion (tech.<id> is always granted)
	unlockText: { [string]: string }, -- readable line per entry of `unlocks` (always present for each flag)
}

local TIER_COST = { 120000, 300000, 750000, 2000000, 5000000, 12000000, 30000000, 75000000 }
local TIER_DURATION = { 90, 150, 240, 360, 540, 780, 1080, 1500 }

local branches: { Branch } = {
	{ id = "husbandry", name = "Husbandry", icon = "🐂", desc = "Welfare, growth and bloodlines.", order = 1 },
	{ id = "nutrition", name = "Nutrition", icon = "🌾", desc = "Rations, feed cost and marbling.", order = 2 },
	{ id = "craft", name = "Craft", icon = "🔪", desc = "Butchery, storage and dry-aging.", order = 3 },
	{ id = "commerce", name = "Commerce", icon = "💴", desc = "Prices, reputation, contracts and retail.", order = 4 },
}

type Raw = {
	id: string,
	name: string,
	icon: string,
	desc: string,
	branch: string,
	tier: number,
	extraPrereqs: { string }?,
	mods: { ModEntry },
	unlocks: { string }?,
	unlockText: { [string]: string }?, -- optional per-flag text; falls back to UNLOCK_TEXT / unlockTextFor
}

-- Readable text for unlock flags a tech may grant (G12a prints these instead of raw flag ids).
local UNLOCK_TEXT: { [string]: string } = {
	["sys.processing"] = "Unlocks the Butchery",
	["sys.contracts"] = "Unlocks restaurant contracts",
	["sys.staff"] = "Unlocks hiring staff",
	["sys.breeding"] = "Unlocks breeding",
	["sys.research"] = "Unlocks research",
	["sys.retail"] = "Unlocks the Farm Shop",
	["sys.facilities"] = "Unlocks building facilities",
	["sys.prestige"] = "Unlocks Legacy (prestige)",
}

local function titleCase(word: string): string
	local spaced = string.gsub(string.gsub(word, "[_%-]", " "), "(%l)(%u)", "%1 %2")
	return (string.gsub(spaced, "^%l", string.upper))
end

-- Readable line for any unlock flag: the explicit table first, then a phrase built from the flag's prefix.
local function unlockTextFor(flag: string): string
	local known = UNLOCK_TEXT[flag]
	if known then
		return known
	end
	local prefix, rest = string.match(flag, "^([%w_]+)%.(.+)$")
	if prefix == "feed" and rest then
		return `Unlocks the {titleCase(rest)} feed`
	elseif prefix == "sys" and rest then
		return `Unlocks {titleCase(rest)}`
	elseif prefix == "tech" and rest then
		return `Counts as researched: {titleCase(rest)}`
	elseif rest then
		return `New unlock: {titleCase(rest)}`
	end
	return `New unlock: {titleCase(flag)}`
end

local function m(key: string, kind: string, value: number): ModEntry
	return { key = key, kind = kind, value = value }
end

local RAW: { Raw } = {
	-- Husbandry ---------------------------------------------------------------------------------
	{ id = "hus_gentle_handling", name = "Gentle Handling", icon = "🤲", branch = "husbandry", tier = 1,
		desc = "Low voices, slow hands. Cattle stress less in every situation.",
		mods = { m("cattle.stressGain", "pct", -0.1) } },
	{ id = "hus_pasture_rotation", name = "Pasture Rotation", icon = "🌱", branch = "husbandry", tier = 2,
		desc = "Fresh grass every week keeps the herd growing.",
		mods = { m("cattle.growthRate", "pct", 0.08) } },
	{ id = "hus_calf_scouting", name = "Calf Scouting", icon = "🔭", branch = "husbandry", tier = 3,
		desc = "Visit more breeders: one more calf offer, and better calves on offer.",
		mods = { m("calf.offerSlots", "flat", 1), m("calf.qualityBonus", "flat", 0.05) } },
	{ id = "hus_extended_pens", name = "Extended Pens", icon = "🧱", branch = "husbandry", tier = 4,
		desc = "Re-plan the yards to fit two more animals.",
		mods = { m("herd.capacity", "flat", 2) } },
	{ id = "hus_herd_health", name = "Herd Health Plan", icon = "🩹", branch = "husbandry", tier = 5,
		desc = "Preventive care schedules: faster recovery from stress and illness.",
		mods = { m("cattle.healthRegen", "pct", 0.2), m("cattle.stressDecay", "pct", 0.15) } },
	{ id = "hus_selective_breeding", name = "Selective Breeding", icon = "🧬", branch = "husbandry", tier = 6,
		desc = "Match dams and sires on paper first. Stronger offspring, shorter gestations.",
		-- geneBonus is in G2 Genetics.combine units (lift = 3 x bonus, capped at 6): 0.5 is a strong tech.
		mods = { m("breeding.geneBonus", "flat", 0.5), m("breeding.speed", "pct", 0.15) } },
	{ id = "hus_bloodline_records", name = "Bloodline Records", icon = "📜", branch = "husbandry", tier = 7,
		desc = "Generations of careful notes reveal rare traits and better calves.",
		mods = { m("breeding.mutationChance", "flat", 0.01), m("calf.qualityBonus", "flat", 0.05) } },
	{ id = "hus_master_stockman", name = "Master Stockman", icon = "🎖️", branch = "husbandry", tier = 8,
		desc = "A lifetime of craft: four more pens and stronger hands-on care.",
		mods = { m("herd.capacity", "flat", 4), m("care.power", "pct", 0.15) } },
	-- Nutrition ---------------------------------------------------------------------------------
	{ id = "nut_feed_ratios", name = "Feed Ratios", icon = "⚖️", branch = "nutrition", tier = 1,
		desc = "Weigh every scoop. Less waste, lower feed bills.",
		mods = { m("feed.costMult", "pct", -0.08) } },
	{ id = "nut_rice_straw", name = "Rice Straw Roughage", icon = "🌾", branch = "nutrition", tier = 2,
		desc = "The traditional finisher's roughage encourages fine marbling.",
		mods = { m("cattle.marblingRate", "pct", 0.06) } },
	{ id = "nut_mineral_licks", name = "Mineral Licks", icon = "🧂", branch = "nutrition", tier = 3,
		desc = "Salt and mineral blocks in every pen: healthier, faster-growing cattle.",
		mods = { m("cattle.healthRegen", "pct", 0.1), m("cattle.growthRate", "pct", 0.05) } },
	{ id = "nut_fermented_feed", name = "Fermented Feed", icon = "🫙", branch = "nutrition", tier = 4,
		desc = "Home-fermented grain is cheaper and builds marbling.",
		mods = { m("feed.costMult", "pct", -0.1), m("cattle.marblingRate", "pct", 0.06) } },
	{ id = "nut_slow_finishing", name = "Slow Finishing", icon = "🐢", branch = "nutrition", tier = 5,
		desc = "A patient final phase lets marbling settle deep into the muscle.",
		mods = { m("cattle.marblingRate", "pct", 0.1) } },
	{ id = "nut_brewers_mash", name = "Brewer's Grain Mash", icon = "🍶", branch = "nutrition", tier = 6,
		desc = "Spent grain from the village brewery: calmer cattle, richer fat.",
		mods = { m("cattle.stressDecay", "pct", 0.15), m("cattle.marblingRate", "pct", 0.06) } },
	{ id = "nut_precision_rations", name = "Precision Rations", icon = "🎯", branch = "nutrition", tier = 7,
		desc = "Each animal gets its own ration plan: cheaper and faster.",
		mods = { m("feed.costMult", "pct", -0.12), m("cattle.growthRate", "pct", 0.08) } },
	{ id = "nut_master_ration", name = "Master Ration", icon = "👑", branch = "nutrition", tier = 8,
		desc = "The secret family recipe. Every animal grades one BMS higher.",
		extraPrereqs = { "hus_herd_health" },
		mods = { m("grading.bmsBonus", "flat", 1) } },
	-- Craft -------------------------------------------------------------------------------------
	{ id = "cra_knife_skills", name = "Knife Skills", icon = "🔪", branch = "craft", tier = 1,
		desc = "Sharper blades, steadier hands: the butchery works faster.",
		mods = { m("processing.speed", "pct", 0.15) } },
	{ id = "cra_carcass_mapping", name = "Carcass Mapping", icon = "🗺️", branch = "craft", tier = 2,
		desc = "Plan every cut before the first one. More kilos of saleable cuts.",
		mods = { m("processing.yield", "pct", 0.03) } },
	{ id = "cra_cold_chain", name = "Cold Chain", icon = "🧊", branch = "craft", tier = 3,
		desc = "Better insulation and racking add a tonne of storage.",
		mods = { m("inventory.capacityKg", "flat", 1000) } },
	{ id = "cra_dry_aging_rooms", name = "Dry-Aging Rooms", icon = "🌡️", branch = "craft", tier = 4,
		desc = "Controlled humidity and airflow: two more ageing racks, and cuts age faster.",
		mods = { m("aging.speed", "pct", 0.2), m("aging.racks", "flat", 2) } },
	{ id = "cra_second_line", name = "Second Cutting Line", icon = "🏭", branch = "craft", tier = 5,
		desc = "A whole second line in the butchery.",
		mods = { m("processing.slots", "flat", 1) } },
	{ id = "cra_koji_aging", name = "Koji Aging", icon = "🍄", branch = "craft", tier = 6,
		desc = "A koji culture gives aged beef an unforgettable depth.",
		mods = { m("aging.bonus", "pct", 0.1) } },
	{ id = "cra_master_cutter", name = "Master Cutter", icon = "🥇", branch = "craft", tier = 7,
		desc = "Not a gram wasted: higher yield on every animal.",
		mods = { m("processing.yield", "pct", 0.04), m("grading.yieldBonus", "flat", 2) } },
	{ id = "cra_artisan_house", name = "Artisan House", icon = "🏮", branch = "craft", tier = 8,
		desc = "Your cuts become a name chefs ask for.",
		extraPrereqs = { "com_market_timing" },
		mods = { m("market.cutPrice", "pct", 0.1) } },
	-- Commerce ----------------------------------------------------------------------------------
	{ id = "com_auction_savvy", name = "Auction Savvy", icon = "🔨", branch = "commerce", tier = 1,
		desc = "Know the buyers, read the room: better auction prices.",
		mods = { m("market.auctionPrice", "pct", 0.05) } },
	{ id = "com_brand_story", name = "Brand Story", icon = "📖", branch = "commerce", tier = 2,
		desc = "Tell people where your beef comes from. Reputation grows faster.",
		mods = { m("reputation.gain", "pct", 0.1) } },
	{ id = "com_restaurant_network", name = "Restaurant Network", icon = "🍽️", branch = "commerce", tier = 3,
		desc = "Chefs talk to chefs: one more contract slot and better terms.",
		mods = { m("contracts.slots", "flat", 1), m("contracts.rewardMult", "pct", 0.05) } },
	{ id = "com_fair_wages", name = "Fair Wages", icon = "🤝", branch = "commerce", tier = 4,
		desc = "Proper contracts and training budgets: staff work better for less.",
		mods = { m("staff.efficiency", "pct", 0.1), m("staff.wageMult", "pct", -0.1) } },
	{ id = "com_market_timing", name = "Market Timing", icon = "📈", branch = "commerce", tier = 5,
		desc = "Spread your sales out: markets saturate more slowly.",
		mods = { m("market.saturationMult", "pct", -0.15) } },
	{ id = "com_shop_displays", name = "Shop Displays", icon = "🪟", branch = "commerce", tier = 6,
		desc = "Lit counters and tasting plates: the shop sells faster and dearer.",
		extraPrereqs = { "cra_cold_chain" },
		mods = { m("retail.salesRate", "pct", 0.15), m("retail.priceMult", "pct", 0.05) } },
	{ id = "com_export_license", name = "Export License", icon = "✈️", branch = "commerce", tier = 7,
		desc = "Ship to buyers overseas: everything you sell fetches more.",
		mods = { m("market.sellPrice", "pct", 0.06) } },
	{ id = "com_global_brand", name = "Global Brand", icon = "🌏", branch = "commerce", tier = 8,
		desc = "Your ranch name means wagyu, worldwide.",
		extraPrereqs = { "hus_master_stockman" },
		mods = { m("market.sellPrice", "pct", 0.08), m("reputation.gain", "pct", 0.15) } },
}

local list: { Tech } = {}
local byId: { [string]: Tech } = {}
local lastInBranch: { [string]: string } = {}

for _, raw in RAW do
	local prereqs: { string } = {}
	local prev = lastInBranch[raw.branch]
	if prev then
		table.insert(prereqs, prev)
	end
	if raw.extraPrereqs then
		for _, p in raw.extraPrereqs do
			table.insert(prereqs, p)
		end
	end
	local tech: Tech = {
		id = raw.id,
		name = raw.name,
		icon = raw.icon,
		desc = raw.desc,
		branch = raw.branch,
		tier = raw.tier,
		cost = TIER_COST[raw.tier],
		duration = TIER_DURATION[raw.tier],
		prereqs = prereqs,
		requirement = { run = { ["facility.research_institute"] = math.ceil(raw.tier / 2) } },
		mods = raw.mods,
		unlocks = if raw.unlocks then raw.unlocks else {},
		unlockText = {},
	}
	for _, flag in tech.unlocks do
		tech.unlockText[flag] = (raw.unlockText and raw.unlockText[flag]) or unlockTextFor(flag)
	end
	table.insert(list, tech)
	byId[tech.id] = tech
	lastInBranch[raw.branch] = raw.id
end

local branchById: { [string]: Branch } = {}
for _, b in branches do
	branchById[b.id] = b
end

return {
	list = list,
	byId = byId,
	branches = branches,
	branchById = branchById,
	UNLOCK_TEXT = UNLOCK_TEXT,
	unlockTextFor = unlockTextFor,
	TIER_COST = TIER_COST,
	TIER_DURATION = TIER_DURATION,
	QUEUE_MAX = 5, -- queued + in-progress technologies
	MAX_SLOTS = 4, -- hard cap on research.slots
	BASE_SLOTS = 1,
	MIN_SPEED = 0.1,
	CANCEL_REFUND_UNSTARTED = 1, -- full refund if no progress yet
	CANCEL_REFUND_STARTED = 0.5, -- half the price back once work has begun
}
