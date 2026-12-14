--!strict
-- PrestigePerks (G6a): the Legacy ("prestige") heirloom tree and the Legacy Point curve.
--
-- Legacy Points for a reset:  floor(LEGACY_SCALE * (earnings / LEGACY_REF) ^ LEGACY_EXP * Mods.get("legacy.gain", 1))
--   earnings = run stat "yen.earned". ~10 LP at ¥1 B, ~17 at ¥10 B, ~30 at ¥100 B (GAME_FRAME §9).
--
-- Perk ranks: buying rank r (1-based) costs  baseCost + costStep * (r - 1)  Legacy Points.
-- A perk mod's value at rank r is  perRank * r  or, when `byRank` is given, byRank[r] (total at that rank).
-- `flags` are granted while rank >= 1 (use the `perm.` prefix so they survive resets; Prestige.init re-grants them).
-- `requires` = every listed perk must be owned at >= rank before rank 1 can be bought.
-- Layout (`branch`, `row`, `col`) is for the Prestige screen only.

export type PerkMod = {
	key: string,
	kind: "flat" | "pct",
	perRank: number?,
	byRank: { number }?,
}
export type PerkReq = { id: string, rank: number }
export type PerkDef = {
	id: string,
	name: string,
	icon: string,
	desc: string,
	branch: string,
	row: number,
	col: number,
	maxRank: number,
	baseCost: number,
	costStep: number,
	mods: { PerkMod },
	flags: { string },
	requires: { PerkReq },
}
export type BranchDef = { id: string, name: string, icon: string, desc: string }

local branches: { BranchDef } = {
	{ id = "husbandry", name = "Husbandry", icon = "🐄", desc = "Healthier, faster-growing, better-marbled cattle." },
	{ id = "commerce", name = "Commerce", icon = "💴", desc = "Better prices, a lasting name and more Legacy." },
	{ id = "estate", name = "Estate", icon = "🏡", desc = "Start every generation richer, bigger and more automated." },
	{ id = "crown", name = "Crown", icon = "👑", desc = "The founder's crowning achievement." },
}

local function perk(def: PerkDef): PerkDef
	return def
end

local list: { PerkDef } = {
	-- Husbandry ---------------------------------------------------------------------------------
	perk({ id = "h_growth", name = "Hardy Bloodlines", icon = "🐂", branch = "husbandry", row = 1, col = 1,
		desc = "Cattle grow 10% faster per rank.", maxRank = 5, baseCost = 1, costStep = 1,
		mods = { { key = "cattle.growthRate", kind = "pct", perRank = 0.10 } }, flags = {}, requires = {} }),
	perk({ id = "h_feed", name = "Bulk Feed Contracts", icon = "🌾", branch = "husbandry", row = 1, col = 2,
		desc = "Feed costs 5% less per rank.", maxRank = 4, baseCost = 1, costStep = 1,
		mods = { { key = "feed.costMult", kind = "pct", perRank = -0.05 } }, flags = {}, requires = {} }),
	perk({ id = "h_welfare", name = "Gentle Hands", icon = "🤲", branch = "husbandry", row = 2, col = 1,
		desc = "Cattle gain 8% less stress per rank.", maxRank = 5, baseCost = 1, costStep = 1,
		mods = { { key = "cattle.stressGain", kind = "pct", perRank = -0.08 } }, flags = {},
		requires = { { id = "h_growth", rank = 1 } } }),
	perk({ id = "h_marbling", name = "Grandfather's Recipe", icon = "🍶", branch = "husbandry", row = 2, col = 2,
		desc = "Cattle marble 8% faster per rank.", maxRank = 5, baseCost = 2, costStep = 1,
		mods = { { key = "cattle.marblingRate", kind = "pct", perRank = 0.08 } }, flags = {},
		requires = { { id = "h_feed", rank = 1 } } }),
	perk({ id = "h_calves", name = "Breeder's Eye", icon = "🔍", branch = "husbandry", row = 2, col = 3,
		desc = "Calves cost 5% less per rank.", maxRank = 4, baseCost = 1, costStep = 1,
		mods = { { key = "calf.priceMult", kind = "pct", perRank = -0.05 } }, flags = {},
		requires = { { id = "h_growth", rank = 1 } } }),
	perk({ id = "h_care", name = "Old Brush", icon = "🧹", branch = "husbandry", row = 3, col = 1,
		desc = "Care actions are 10% stronger per rank.", maxRank = 3, baseCost = 2, costStep = 1,
		mods = { { key = "care.power", kind = "pct", perRank = 0.10 } }, flags = {},
		requires = { { id = "h_welfare", rank = 1 } } }),
	perk({ id = "h_health", name = "Mountain Spring Water", icon = "💧", branch = "husbandry", row = 3, col = 2,
		desc = "Cattle recover health 10% faster per rank.", maxRank = 3, baseCost = 2, costStep = 1,
		mods = { { key = "cattle.healthRegen", kind = "pct", perRank = 0.10 } }, flags = {},
		requires = { { id = "h_welfare", rank = 1 } } }),
	perk({ id = "h_genes", name = "Herd Book", icon = "📖", branch = "husbandry", row = 3, col = 3,
		desc = "+0.25 gene bonus per rank on every calf bred.", maxRank = 3, baseCost = 3, costStep = 2,
		-- geneBonus is the Genetics.combine `bonus` (G2 units): the Lucky Genes boost gives 0.5.
		mods = { { key = "breeding.geneBonus", kind = "flat", perRank = 0.25 } }, flags = {},
		requires = { { id = "h_marbling", rank = 2 } } }),
	perk({ id = "h_grading", name = "Master's Touch", icon = "🥩", branch = "husbandry", row = 4, col = 2,
		desc = "+0.25 BMS on every grading per rank.", maxRank = 4, baseCost = 4, costStep = 2,
		mods = { { key = "grading.bmsBonus", kind = "flat", perRank = 0.25 } }, flags = {},
		requires = { { id = "h_marbling", rank = 3 }, { id = "h_care", rank = 1 } } }),

	-- Commerce ----------------------------------------------------------------------------------
	perk({ id = "c_sell", name = "Family Name", icon = "💴", branch = "commerce", row = 1, col = 1,
		desc = "Everything sells for 5% more per rank.", maxRank = 5, baseCost = 1, costStep = 1,
		mods = { { key = "market.sellPrice", kind = "pct", perRank = 0.05 } }, flags = {}, requires = {} }),
	perk({ id = "c_rep", name = "Word of Mouth", icon = "📣", branch = "commerce", row = 1, col = 2,
		desc = "Earn 10% more reputation per rank.", maxRank = 5, baseCost = 1, costStep = 1,
		mods = { { key = "reputation.gain", kind = "pct", perRank = 0.10 } }, flags = {}, requires = {} }),
	perk({ id = "c_auction", name = "Auctioneer's Friend", icon = "🔨", branch = "commerce", row = 2, col = 1,
		desc = "Auction prices +6% per rank.", maxRank = 3, baseCost = 2, costStep = 1,
		mods = { { key = "market.auctionPrice", kind = "pct", perRank = 0.06 } }, flags = {},
		requires = { { id = "c_sell", rank = 1 } } }),
	perk({ id = "c_cuts", name = "Knife Lineage", icon = "🔪", branch = "commerce", row = 2, col = 2,
		desc = "Cut prices +6% per rank.", maxRank = 3, baseCost = 2, costStep = 1,
		mods = { { key = "market.cutPrice", kind = "pct", perRank = 0.06 } }, flags = {},
		requires = { { id = "c_sell", rank = 1 } } }),
	perk({ id = "c_keeprep", name = "Lasting Name", icon = "🏯", branch = "commerce", row = 2, col = 3,
		desc = "Keep 10% of your reputation per rank when you pass on the ranch.", maxRank = 5, baseCost = 2, costStep = 1,
		mods = { { key = "prestige.keepRep", kind = "flat", perRank = 0.10 } }, flags = {},
		requires = { { id = "c_rep", rank = 2 } } }),
	perk({ id = "c_contracts", name = "Trusted Supplier", icon = "🤝", branch = "commerce", row = 3, col = 1,
		desc = "Contract rewards +8% per rank.", maxRank = 3, baseCost = 2, costStep = 1,
		mods = { { key = "contracts.rewardMult", kind = "pct", perRank = 0.08 } }, flags = {},
		requires = { { id = "c_cuts", rank = 1 } } }),
	perk({ id = "c_retail", name = "Shopfront Heritage", icon = "🏪", branch = "commerce", row = 3, col = 2,
		desc = "Shop and steakhouse prices +6% per rank.", maxRank = 3, baseCost = 3, costStep = 1,
		mods = { { key = "retail.priceMult", kind = "pct", perRank = 0.06 } }, flags = {},
		requires = { { id = "c_cuts", rank = 1 } } }),
	perk({ id = "c_legacy", name = "Storyteller", icon = "📜", branch = "commerce", row = 3, col = 3,
		desc = "Earn 10% more Legacy Points per rank.", maxRank = 5, baseCost = 3, costStep = 2,
		mods = { { key = "legacy.gain", kind = "pct", perRank = 0.10 } }, flags = {},
		requires = { { id = "c_keeprep", rank = 1 } } }),

	-- Estate ------------------------------------------------------------------------------------
	perk({ id = "e_startyen", name = "Inheritance", icon = "💰", branch = "estate", row = 1, col = 1,
		desc = "Start every new generation with extra yen.", maxRank = 5, baseCost = 1, costStep = 1,
		mods = { { key = "prestige.startYen", kind = "flat", byRank = { 20000, 100000, 500000, 2500000, 10000000 } } },
		flags = {}, requires = {} }),
	perk({ id = "e_offline", name = "Night Watchman", icon = "🏮", branch = "estate", row = 1, col = 2,
		desc = "+30 minutes of offline progress per rank.", maxRank = 4, baseCost = 1, costStep = 1,
		mods = { { key = "offline.capSeconds", kind = "flat", perRank = 1800 } }, flags = {}, requires = {} }),
	perk({ id = "e_pens", name = "Extra Paddock", icon = "🏡", branch = "estate", row = 2, col = 1,
		desc = "+1 pen slot per rank.", maxRank = 3, baseCost = 2, costStep = 2,
		mods = { { key = "herd.capacity", kind = "flat", perRank = 1 } }, flags = {},
		requires = { { id = "e_startyen", rank = 1 } } }),
	perk({ id = "e_offeff", name = "Trusted Foreman", icon = "🤠", branch = "estate", row = 2, col = 2,
		desc = "Offline progress +5 efficiency points per rank.", maxRank = 4, baseCost = 2, costStep = 1,
		mods = { { key = "offline.efficiency", kind = "flat", perRank = 0.05 } }, flags = {},
		requires = { { id = "e_offline", rank = 1 } } }),
	perk({ id = "e_festival", name = "Festival Planner", icon = "🎏", branch = "estate", row = 2, col = 3,
		desc = "Boosts you receive last 10% longer per rank.", maxRank = 3, baseCost = 2, costStep = 1,
		mods = { { key = "boosts.duration", kind = "pct", perRank = 0.10 } }, flags = {},
		requires = { { id = "e_offline", rank = 1 } } }),
	perk({ id = "e_butchery", name = "Family Butchery", icon = "🔪", branch = "estate", row = 3, col = 1,
		desc = "Every new generation starts with the Butchery already built.", maxRank = 1, baseCost = 3, costStep = 0,
		mods = {}, flags = { "perm.start.butchery" }, requires = { { id = "e_pens", rank = 1 } } }),
	perk({ id = "e_autofeed", name = "Feed Wagon", icon = "🛒", branch = "estate", row = 3, col = 2,
		desc = "Basic automatic feeding from the very first minute.", maxRank = 1, baseCost = 3, costStep = 0,
		mods = { { key = "auto.feed", kind = "flat", perRank = 0.5 } }, flags = {},
		requires = { { id = "e_offeff", rank = 1 } } }),
	perk({ id = "e_research", name = "Scholar's Library", icon = "📚", branch = "estate", row = 3, col = 3,
		desc = "Research runs 10% faster per rank.", maxRank = 3, baseCost = 2, costStep = 1,
		mods = { { key = "research.speed", kind = "pct", perRank = 0.10 } }, flags = {},
		requires = { { id = "e_festival", rank = 1 } } }),
	perk({ id = "e_office", name = "Old Ledger", icon = "📒", branch = "estate", row = 4, col = 1,
		desc = "Every new generation starts with the Sales Office already built.", maxRank = 1, baseCost = 4, costStep = 0,
		mods = {}, flags = { "perm.start.sales_office" }, requires = { { id = "e_butchery", rank = 1 } } }),
	perk({ id = "e_autocare", name = "Morning Routine", icon = "🌅", branch = "estate", row = 4, col = 2,
		desc = "Basic automatic care from the very first minute.", maxRank = 1, baseCost = 4, costStep = 0,
		mods = { { key = "auto.care", kind = "flat", perRank = 0.5 } }, flags = {},
		requires = { { id = "e_autofeed", rank = 1 } } }),
	perk({ id = "e_wages", name = "Loyal Hands", icon = "🧺", branch = "estate", row = 4, col = 3,
		desc = "Staff wages 8% lower per rank.", maxRank = 3, baseCost = 2, costStep = 1,
		mods = { { key = "staff.wageMult", kind = "pct", perRank = -0.08 } }, flags = {},
		requires = { { id = "e_research", rank = 1 } } }),
	perk({ id = "e_bunkhouse", name = "Bunkhouse Kin", icon = "🛌", branch = "estate", row = 5, col = 1,
		desc = "Every new generation starts with the Bunkhouse already built.", maxRank = 1, baseCost = 5, costStep = 0,
		mods = {}, flags = { "perm.start.bunkhouse" }, requires = { { id = "e_office", rank = 1 } } }),
	perk({ id = "e_lab", name = "Family Herd Records", icon = "🧬", branch = "estate", row = 6, col = 1,
		desc = "Every new generation starts with the Genetics Lab already built.", maxRank = 1, baseCost = 6, costStep = 0,
		mods = {}, flags = { "perm.start.genetics_lab" }, requires = { { id = "e_bunkhouse", rank = 1 } } }),

	-- Crown -------------------------------------------------------------------------------------
	perk({ id = "x_founder", name = "Empire Founder", icon = "👑", branch = "crown", row = 1, col = 1,
		desc = "Cattle grow 15% faster, everything sells for 10% more and Legacy Points +15%.",
		maxRank = 1, baseCost = 20, costStep = 0,
		mods = {
			{ key = "cattle.growthRate", kind = "pct", perRank = 0.15 },
			{ key = "market.sellPrice", kind = "pct", perRank = 0.10 },
			{ key = "legacy.gain", kind = "pct", perRank = 0.15 },
		},
		-- No flag: "perm.founder" is Products.FOUNDER_UNLOCK, the paid starter-pack tag, and must never be earnable
		-- (RT3 / RT_Gates); the former "perm.empire_founder" mark was read by nothing (verifier round C), so it is
		-- gone. Every perk flag must be checked somewhere: only "perm.start.<facilityId>" (Facilities) is shipped.
		flags = {},
		requires = { { id = "h_grading", rank = 2 }, { id = "c_legacy", rank = 2 }, { id = "e_lab", rank = 1 } } }),
}

local byId: { [string]: PerkDef } = {}
for _, def in list do
	byId[def.id] = def
end

local branchById: { [string]: BranchDef } = {}
for _, b in branches do
	branchById[b.id] = b
end

return {
	list = list,
	byId = byId,
	branches = branches,
	branchById = branchById,
	LEGACY_SCALE = 10,
	LEGACY_REF = 1e9,
	LEGACY_EXP = 0.2386, -- = log(3) / log(100): x100 earnings => x3 points
	MIN_EARNINGS = 1e8, -- run earnings required before a reset is allowed (~5 LP)
	POINTS_CAP = 1e9, -- unspent / earned Legacy Points ceiling
	HISTORY_MAX = 10, -- remembered past runs
	RESET_REQUIREMENT = { run = { ["rep.tier"] = 4 } }, -- TECH_FRAME Requirement checked by Prestige.Reset
	LEGACY_FLAG = "perm.legacy", -- granted on the first reset / first Legacy Point
}
