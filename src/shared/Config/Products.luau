--!strict
-- Config/Products (G8): game passes, developer products, store categories and social tuning.
-- Pure data. Roblox ids of 0 mean "not for sale": never prompted, never ownership-checked.
-- Every effect is declarative and fully disclosed to the player before purchase (GAME_FRAME §10).

export type ModKind = "flat" | "pct" | "mult"
export type ModSpec = { key: string, kind: ModKind, value: number }

export type PassDef = {
	id: string, -- state key and command argument ("vip")
	gamePassId: number, -- Roblox game pass id; 0 = not for sale
	order: number,
	name: string,
	desc: string,
	icon: string,
	perks: { string }, -- exact effects, one line each
	mods: { ModSpec }, -- contributed while owned
	robux: number, -- intended price (dashboard reference); the store shows the live price
}

export type BoostGrant = { id: string, seconds: number } -- id = Config/BoostDefs id (G6a)

export type ProductEffects = {
	yenMinutes: number?, -- yen = yenMinutes * Monetization.yenPerMin(state, config)
	timeSkip: number?, -- seconds of fast-forward (sim:fastForward), run in slices by the server
	boosts: { BoostGrant }?,
	unlock: string?, -- perm.* flag granted
}

export type ProductCategory = "starter" | "yen" | "skip" | "boost"

export type ProductDef = {
	id: string,
	productId: number, -- Roblox developer product id; 0 = not for sale
	order: number,
	category: ProductCategory,
	name: string,
	desc: string,
	icon: string,
	lines: { string }, -- exact contents, one line each
	effects: ProductEffects,
	limit: number?, -- lifetime purchases offered (1 = one-time); nil = unlimited
	hideWhenRestricted: boolean, -- hidden when PolicyService.ArePaidRandomItemsRestricted
	robux: number,
}

export type CategoryDef = { id: ProductCategory, order: number, name: string, icon: string }

export type SocialTuning = {
	praiseBoostId: string,
	praiseGiverSeconds: number,
	praiseTargetSeconds: number,
	maxPraisesGivenPerDay: number,
	maxPraisesBoostedPerDay: number,
}

local Products = {}

-- Boost ids used by products and praise. They are GAME_FRAME §12 Boosts ids (G6a Config/BoostDefs).
Products.BOOST_IDS = {
	growth = "growth",
	marbling = "marbling",
	sell = "sell", -- BoostDefs id of the sell-price boost
	price = "sell", -- alias of BOOST_IDS.sell (kept stable for existing callers)
	praise = "praise", -- BoostDefs "Neighbour's Praise" (the small social boost)
}

Products.RECEIPT_CAP = 200
Products.PENDING_SKIP_CAP = 2592000 -- seconds (30 days)
Products.SKIP_SLICE = 30 -- seconds simulated per fastForward call by the server pump
-- A skip is the same as that much time away (ORCH decision C, round G): finished animals are auctioned by
-- Market's offline selling (ctx.offline, policy.offlineSell) and their pens restocked with the same breed and
-- star row (policy.offlineRestock, Herd) only when the calf pays for itself; care is the offline basic care
-- unless the ranch has care automation (Sim.fastForward). Round H (ORCH): the store texts say exactly that.
-- Time-skip seconds purchasable per server day (prompts beyond it are refused with "Limit"; a receipt that
-- arrives anyway is always granted). 14400 = two Two-Hour Leaps a day.
Products.SKIP_DAILY_CAP = 14400
-- Organic income reference (Monetization.yenPerMin): average of sales income over the last
-- INCOME_WINDOW_BUCKETS x INCOME_BUCKET_SECONDS of ONLINE play (30 min), divided by at least
-- INCOME_MIN_MINUTES so a single lump sale can size at most 1/20 of itself per minute (yen packs).
-- Minute-priced REWARDS (the VIP gift, Rewards yenMinutes) use the full window instead (Monetization.rewardRate,
-- 1/30 of a lump per minute) and together may never pay more than the window's organic income
-- (Monetization.rewardBudget / notePaid, round G).
Products.INCOME_WINDOW_BUCKETS = 6
Products.INCOME_BUCKET_SECONDS = 300
Products.INCOME_MIN_MINUTES = 20
Products.INCOME_HALFLIFE = 300 -- retired (v1 EMA reference); kept for config compatibility, unused
Products.INCOME_BEST_SHARE = 0 -- share of the run's best reference that floors packs (0 = off; a latched best was exploitable)
Products.MAX_YEN_PER_GRANT = 1e15
Products.QUOTE_MAX_FACTOR = 2 -- a server-made quote is honoured up to 2x the current computation
Products.VIP_PASS = "vip"
Products.VIP_DAILY_YEN_MINUTES = 15
Products.STORE_UNLOCK = "perm.store"
Products.FOUNDER_UNLOCK = "perm.founder"
Products.PROMPT_COOLDOWN = 2 -- seconds between purchase prompts per player (server)
Products.QUOTE_TTL = 600 -- seconds a store quote stays valid (server)

Products.SOCIAL = {
	praiseBoostId = Products.BOOST_IDS.praise,
	praiseGiverSeconds = 300,
	praiseTargetSeconds = 600,
	maxPraisesGivenPerDay = 20,
	maxPraisesBoostedPerDay = 10,
} :: SocialTuning

Products.PROMO_COOLDOWN = 600
Products.gear = {
	{ id = "brush", name = "Silk Brush", icon = "🧹", cost = 3500, desc = "Brush 30% sooner." },
	{ id = "speed", name = "Speed Coil", icon = "⚡", cost = 8500, desc = "Run 40% faster." },
	{ id = "gravity", name = "Gravity Coil", icon = "🌀", cost = 14000, desc = "Jump twice as high." },
	{ id = "kit", name = "Care Satchel", icon = "🎒", cost = 22000, desc = "Every care action is 15% stronger." },
}
Products.automation = { auto_sell = true, auto_buy = true, auto_brush = true }

local passes: { PassDef } = {
	{
		id = "auto_sell", gamePassId = 0, order = 6, name = "Auto Sell", icon = "🔨",
		desc = "Auction finished cattle under your sale rules.", perks = { "Skips kept and busy cattle." }, mods = { { key = "auto.sell", kind = "flat", value = 1 } }, robux = 199,
	},
	{
		id = "auto_buy", gamePassId = 0, order = 7, name = "Auto Buy", icon = "🐮",
		desc = "Restock selected breeds while online.", perks = { "Stops at your budget, reserve or pen limit." }, mods = { { key = "auto.buy", kind = "flat", value = 1 } }, robux = 149,
	},
	{
		id = "auto_brush", gamePassId = 0, order = 8, name = "Auto Brush", icon = "💧",
		desc = "Brush growing cattle while online.", perks = { "Uses the regular brush cooldown." }, mods = { { key = "auto.brush", kind = "flat", value = 1 } }, robux = 99,
	},
	{
		id = "vip",
		gamePassId = 0,
		order = 1,
		name = "VIP Rancher",
		desc = "A golden name over your ranch and a better price on everything you sell.",
		icon = "👑",
		perks = {
			"+15% sell price on everything you sell",
			"Gold name on your ranch",
			"Daily VIP gift: 15 minutes of income (bounded by what you sold recently)",
		},
		mods = { { key = "market.sellPrice", kind = "pct", value = 0.15 } },
		robux = 399,
	},
	{
		id = "offline_plus",
		gamePassId = 0,
		order = 2,
		name = "Night Shift",
		desc = "Your hands keep the ranch running while you are away.",
		icon = "🌙",
		perks = {
			"Offline progress cap: 2h to 12h",
			"Offline efficiency: 50% to 75%",
		},
		mods = {
			{ key = "offline.capSeconds", kind = "flat", value = 36000 },
			{ key = "offline.efficiency", kind = "flat", value = 0.25 },
		},
		robux = 249,
	},
	{
		id = "auto_care",
		gamePassId = 0,
		order = 3,
		name = "Gentle Hands",
		desc = "A patient helper brushes and soothes your animals from minute one.",
		icon = "🤲",
		perks = {
			"Basic automatic care for every animal, from minute one",
			"Hands-on care and staff still do better",
		},
		mods = { { key = "auto.care", kind = "flat", value = 0.35 } },
		robux = 199,
	},
	{
		id = "big_ranch",
		gamePassId = 0,
		order = 4,
		name = "Grand Pasture",
		desc = "Four extra pens of rolling pasture, on every Legacy run.",
		icon = "🌾",
		perks = { "+4 pens, forever" },
		mods = { { key = "herd.capacity", kind = "flat", value = 4 } },
		robux = 299,
	},
	{
		id = "lucky_genes",
		gamePassId = 0,
		order = 5,
		name = "Lucky Genes",
		desc = "Old breeders' wisdom: a better chance of a surprising calf.",
		icon = "🧬",
		perks = { "+5% mutation chance on every pairing (always shown in the preview)" },
		mods = { { key = "breeding.mutationChance", kind = "flat", value = 0.05 } },
		robux = 199,
	},
}

local list: { ProductDef } = {
	{
		id = "starter_pack",
		productId = 0,
		order = 1,
		category = "starter",
		name = "Founder's Crate",
		desc = "A one-time welcome crate for new ranchers.",
		icon = "🎁",
		lines = {
			"30 minutes of your income in yen",
			"Growth boost for 1 hour",
			"Sell price boost for 1 hour",
			"Founder tag on your ranch",
		},
		effects = {
			yenMinutes = 30,
			boosts = {
				{ id = Products.BOOST_IDS.growth, seconds = 3600 },
				{ id = Products.BOOST_IDS.sell, seconds = 3600 },
			},
			unlock = Products.FOUNDER_UNLOCK,
		},
		limit = 1,
		hideWhenRestricted = true,
		robux = 99,
	},
	{
		id = "yen_s",
		productId = 0,
		order = 2,
		category = "yen",
		name = "Coin Pouch",
		desc = "A pouch of yen sized to your ranch.",
		icon = "👛",
		lines = { "20 minutes of your income in yen" },
		effects = { yenMinutes = 20 },
		hideWhenRestricted = true,
		robux = 49,
	},
	{
		id = "yen_m",
		productId = 0,
		order = 3,
		category = "yen",
		name = "Cash Box",
		desc = "A box of yen sized to your ranch.",
		icon = "💴",
		lines = { "60 minutes of your income in yen" },
		effects = { yenMinutes = 60 },
		hideWhenRestricted = true,
		robux = 129,
	},
	{
		id = "yen_l",
		productId = 0,
		order = 4,
		category = "yen",
		name = "Ranch Safe",
		desc = "A safe full of yen sized to your ranch.",
		icon = "🏦",
		lines = { "180 minutes of your income in yen" },
		effects = { yenMinutes = 180 },
		hideWhenRestricted = true,
		robux = 349,
	},
	{
		id = "yen_xl",
		productId = 0,
		order = 5,
		category = "yen",
		name = "Mizuho Treasury",
		desc = "The province treasury, sized to your ranch.",
		icon = "🏯",
		lines = { "480 minutes of your income in yen" },
		effects = { yenMinutes = 480 },
		hideWhenRestricted = true,
		robux = 799,
	},
	{
		id = "skip_30m",
		productId = 0,
		order = 6,
		category = "skip",
		name = "Half-Hour Leap",
		desc = "Your ranch lives through 30 minutes in a moment, exactly as if you had been away for 30 minutes: animals that are ready are sold at auction, and an empty pen gets a new calf of the same kind only if it will earn back its price. Your away-time sell and restock settings are followed.",
		icon = "⏩",
		lines = {
			"30 minutes of ranch time, instantly",
			"Animals that are ready are sold at auction",
			"An empty pen gets a new calf only if it will earn back its price",
			"Basic care only, unless Groomers or care helpers work for you",
			"Feed and wages are paid as usual",
			"Up to 4 hours of leaps per day",
		},
		effects = { timeSkip = 1800 },
		hideWhenRestricted = false,
		robux = 39,
	},
	{
		id = "skip_2h",
		productId = 0,
		order = 7,
		category = "skip",
		name = "Two-Hour Leap",
		desc = "Your ranch lives through 2 hours in a moment, exactly as if you had been away for 2 hours: animals that are ready are sold at auction, and an empty pen gets a new calf of the same kind only if it will earn back its price. Your away-time sell and restock settings are followed.",
		icon = "⌛", -- U+231B has emoji presentation by default; U+23ED (next-track) drew a missing-glyph box risk
		lines = {
			"2 hours of ranch time, instantly",
			"Animals that are ready are sold at auction",
			"An empty pen gets a new calf only if it will earn back its price",
			"Basic care only, unless Groomers or care helpers work for you",
			"Feed and wages are paid as usual",
			"Up to 4 hours of leaps per day",
		},
		effects = { timeSkip = 7200 },
		hideWhenRestricted = false,
		robux = 119,
	},
	{
		id = "boost_s",
		productId = 0,
		order = 8,
		category = "boost",
		name = "Rancher's Bento",
		desc = "A hearty lunch for the whole ranch.",
		icon = "🍱",
		lines = { "Growth boost for 30 minutes", "Sell price boost for 30 minutes" },
		effects = {
			boosts = {
				{ id = Products.BOOST_IDS.growth, seconds = 1800 },
				{ id = Products.BOOST_IDS.sell, seconds = 1800 },
			},
		},
		hideWhenRestricted = false,
		robux = 59,
	},
	{
		id = "boost_l",
		productId = 0,
		order = 9,
		category = "boost",
		name = "Festival Feast",
		desc = "The harvest festival comes to your ranch.",
		icon = "🏮",
		lines = {
			"Growth boost for 2 hours",
			"Marbling boost for 2 hours",
			"Sell price boost for 2 hours",
		},
		effects = {
			boosts = {
				{ id = Products.BOOST_IDS.growth, seconds = 7200 },
				{ id = Products.BOOST_IDS.marbling, seconds = 7200 },
				{ id = Products.BOOST_IDS.sell, seconds = 7200 },
			},
		},
		hideWhenRestricted = false,
		robux = 179,
	},
}

local categories: { CategoryDef } = {
	{ id = "starter", order = 1, name = "Starter", icon = "🎁" },
	{ id = "yen", order = 2, name = "Yen", icon = "💴" },
	{ id = "skip", order = 3, name = "Time Skips", icon = "⏩" },
	{ id = "boost", order = 4, name = "Boosts", icon = "✨" },
}

local passById: { [string]: PassDef } = {}
local passByGamePassId: { [number]: PassDef } = {}
for _, pass in passes do
	passById[pass.id] = pass
	if pass.gamePassId > 0 then
		passByGamePassId[pass.gamePassId] = pass
	end
end

local byId: { [string]: ProductDef } = {}
local byProductId: { [number]: ProductDef } = {}
for _, product in list do
	byId[product.id] = product
	if product.productId > 0 then
		byProductId[product.productId] = product
	end
end

local categoryById: { [string]: CategoryDef } = {}
for _, category in categories do
	categoryById[category.id] = category
end

Products.passes = passes
Products.passById = passById
Products.passByGamePassId = passByGamePassId
Products.list = list
Products.byId = byId
Products.byProductId = byProductId
Products.categories = categories
Products.categoryById = categoryById

return Products
