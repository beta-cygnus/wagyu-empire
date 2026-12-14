--!strict
-- Cuts (G4): every retail cut the butchery produces from a graded carcass.
--
--   share      fraction of the carcass weight that becomes this cut. Shares sum to exactly 1
--              ("trim" absorbs everything that is not a named cut, so no weight is lost).
--   priceMult  relative price per kg, read by G3 `Market.quoteCuts`. The carcass-weighted average
--              (Σ share × priceMult) is ≈ 1.0 (see WEIGHTED_PRICE) so a whole carcass sold as cuts is
--              worth what the cuts channel index says, and the spread between cuts is the interest.
--   demand     relative shop demand (G4 Retail): kg per minute a menu slot sells at base rate.
--              Cheap everyday cuts sell fast, luxury cuts slowly, so a varied menu beats a single item.
--   agingable  can be put on a dry-aging rack (G4 Inventory).
--   order      display order (most prized first).
--
-- All-ages presentation: crates and cuts only.

export type Cut = {
	id: string,
	name: string,
	share: number,
	priceMult: number,
	demand: number,
	agingable: boolean,
	order: number,
	icon: string,
	desc: string,
}

local list: { Cut } = {
	{
		id = "tenderloin",
		name = "Tenderloin",
		share = 0.035,
		priceMult = 2.6,
		demand = 0.35,
		agingable = false,
		order = 1,
		icon = "👑",
		desc = "The most tender cut on the animal. Tiny yield, royal price: the star of any omakase.",
	},
	{
		id = "ribeye",
		name = "Ribeye",
		share = 0.085,
		priceMult = 2.0,
		demand = 0.6,
		agingable = true,
		order = 2,
		icon = "🥩",
		desc = "Rich, heavily marbled and beloved by steak lovers. Shines brightest after dry-aging.",
	},
	{
		id = "sirloin",
		name = "Sirloin",
		share = 0.08,
		priceMult = 1.75,
		demand = 0.65,
		agingable = true,
		order = 3,
		icon = "🍖",
		desc = "The classic wagyu steak: fine texture, clean sweetness and a generous fat cap.",
	},
	{
		id = "zabuton",
		name = "Zabuton",
		share = 0.025,
		priceMult = 2.0,
		demand = 0.4,
		agingable = false,
		order = 4,
		icon = "🟥",
		desc = "The 'cushion' of the chuck. A chef's secret with ribeye-level marbling.",
	},
	{
		id = "short_rib",
		name = "Short Rib",
		share = 0.07,
		priceMult = 1.3,
		demand = 0.9,
		agingable = true,
		order = 5,
		icon = "🍢",
		desc = "Yakiniku royalty. Sliced thin and seared over charcoal in seconds.",
	},
	{
		id = "tongue",
		name = "Tongue",
		share = 0.015,
		priceMult = 1.6,
		demand = 0.45,
		agingable = false,
		order = 6,
		icon = "🍽️",
		desc = "A grill-house favourite: thick-cut, salted and finished with lemon.",
	},
	{
		id = "flank",
		name = "Flank",
		share = 0.04,
		priceMult = 1.0,
		demand = 0.8,
		agingable = false,
		order = 7,
		icon = "🔪",
		desc = "Long-grained and full of beefy flavour. Perfect for quick, hot cooking.",
	},
	{
		id = "brisket",
		name = "Brisket",
		share = 0.09,
		priceMult = 0.9,
		demand = 1.0,
		agingable = false,
		order = 8,
		icon = "🍲",
		desc = "Slow-braised until it melts. Hot-pot shops and stew kitchens order it by the crate.",
	},
	{
		id = "chuck",
		name = "Chuck",
		share = 0.15,
		priceMult = 0.85,
		demand = 1.2,
		agingable = false,
		order = 9,
		icon = "🥘",
		desc = "The hard-working shoulder. Sukiyaki slices, stews and everyday family dinners.",
	},
	{
		id = "round",
		name = "Round",
		share = 0.17,
		priceMult = 0.65,
		demand = 1.3,
		agingable = false,
		order = 10,
		icon = "🥙",
		desc = "Lean and versatile: roast beef, carpaccio and shabu-shabu platters.",
	},
	{
		id = "shank",
		name = "Shank",
		share = 0.07,
		priceMult = 0.5,
		demand = 1.1,
		agingable = false,
		order = 11,
		icon = "🍜",
		desc = "Gelatin-rich and deeply savoury. The secret behind a great ramen broth.",
	},
	{
		id = "trim",
		name = "Trim",
		share = 0.17,
		priceMult = 0.3,
		demand = 1.6,
		agingable = false,
		order = 12,
		icon = "📦",
		desc = "Wagyu trimmings, crated for burgers and mince. Nothing good goes to waste.",
	},
}

local byId: { [string]: Cut } = {}
local totalShare = 0
local weighted = 0
for _, cut in list do
	byId[cut.id] = cut
	totalShare += cut.share
	weighted += cut.share * cut.priceMult
end

return {
	list = list,
	byId = byId,
	TOTAL_SHARE = totalShare, -- 1.0 (asserted by the Processing spec)
	WEIGHTED_PRICE = weighted, -- ≈ 1.01: carcass-weighted average priceMult
	QUALITY_MIN = 1,
	QUALITY_MAX = 5,
}
