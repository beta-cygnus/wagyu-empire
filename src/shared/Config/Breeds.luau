--!strict
-- Breeds (G2): the fifteen fictional bloodlines of Mizuho Province, five tiers of three.
-- Read by G1 (calf offers: ranges, priceMult, unlock), G3 (priceMult), G13a/G13b (coat, horns, look),
-- G2 Breeding / Collection. Pure data: requires nothing.
--
-- Design: every tier shares a base trait band; each bloodline lifts one signature trait by +10 and drops
-- one weakness trait by -10, so every line has a clear personality.
--   tier 1 band 12..40 (typically 1★, good calves 2★)    tier 2 band 25..55 (2★, best 3★)
--   tier 3 band 38..68 (3★, best 4★)                      tier 4 band 52..80 (4★, best 5★)
--   tier 5 band 65..92 (5★)
-- Breeding can push genes beyond a breed's band (up to 100): that is the long-term chase.
-- `unlock` (TECH_FRAME Requirement) gates breed.<id>; G2 Breeding grants the flag when it is met
-- (tier 1 has none and is granted at init).

export type Range = { min: number, max: number }
export type Requirement = { unlocks: { string }?, run: { [string]: number }?, life: { [string]: number }? }
export type Look = { coat: string, accent: string, pattern: string, horns: string }
export type Breed = {
	id: string,
	name: string,
	tier: number, -- 1..5
	icon: string,
	priceMult: number, -- multiplier on calf and sale prices (in-tier flavour; the rarity ladder lives on stars)
	sizeMult: number?, -- multiplier on finished target weight (G1 Cattle.targetWeight, default 1)
	coat: string, -- "black" | "brown" | "red" | "white" | "silver" | "gold"
	horns: string, -- "none" | "nub" | "short" | "long"
	look: Look, -- hex colours + pattern for the world renderer (G13b BreedLook)
	ranges: { [string]: Range }, -- per trait, 0..100
	signature: string, -- trait name of the signature strength
	weakness: string, -- trait name of the weakness
	strength: string, -- player-facing one-liner
	flaw: string, -- player-facing one-liner
	origin: string, -- fictional home district
	unlock: Requirement?,
	unlockHint: string, -- player-facing description of `unlock`
	desc: string, -- flavour text
}

local function r(min: number, max: number): Range
	return { min = min, max = max }
end

local list: { Breed } = {
	----------------------------------------------------------------------------------------------
	-- Tier 1: the valley lines every ranch starts with
	----------------------------------------------------------------------------------------------
	{
		id = "mizuho_black", name = "Mizuho Black", tier = 1, icon = "🐄", priceMult = 1.0, sizeMult = 1.0,
		coat = "black", horns = "short",
		look = { coat = "#2A2420", accent = "#4A403A", pattern = "solid", horns = "short" },
		ranges = {
			marbling = r(12, 40), growth = r(2, 30), frame = r(12, 40), temperament = r(22, 50), vitality = r(12, 40),
		},
		signature = "temperament", weakness = "growth",
		strength = "Unflappably calm: stress barely touches them.",
		flaw = "Slow to put on weight.",
		origin = "Mizuho Lowlands",
		unlock = nil,
		unlockHint = "Available from the start.",
		desc = "The patient black cattle of the Mizuho lowlands. Forgiving of a beginner's mistakes, they are the breed every ranch in the province starts with.",
	},
	{
		id = "hillside_brown", name = "Hillside Brown", tier = 1, icon = "🐂", priceMult = 1.0, sizeMult = 1.02,
		coat = "brown", horns = "short",
		look = { coat = "#8A4B2D", accent = "#C98B5E", pattern = "solid", horns = "short" },
		ranges = {
			marbling = r(2, 30), growth = r(12, 40), frame = r(12, 40), temperament = r(12, 40), vitality = r(22, 50),
		},
		signature = "vitality", weakness = "marbling",
		strength = "Hardy hill stock that shrugs off cold and illness.",
		flaw = "Lean beef with little marbling.",
		origin = "Terraced Hills of Kamiyama",
		unlock = nil,
		unlockHint = "Available from the start.",
		desc = "Raised on the steep terraces above the rice paddies, Hillside Browns are tough, cheerful grazers. Their beef is lean, but they almost never fall ill.",
	},
	{
		id = "riverbend_polled", name = "Riverbend Polled", tier = 1, icon = "🐮", priceMult = 1.05, sizeMult = 0.98,
		coat = "black", horns = "none",
		look = { coat = "#1F1B18", accent = "#F5EEDC", pattern = "blaze", horns = "none" },
		ranges = {
			marbling = r(12, 40), growth = r(22, 50), frame = r(12, 40), temperament = r(2, 30), vitality = r(12, 40),
		},
		signature = "growth", weakness = "temperament",
		strength = "Hornless fast growers that finish early.",
		flaw = "Skittish and quick to stress.",
		origin = "Riverbend Meadows",
		unlock = nil,
		unlockHint = "Available from the start.",
		desc = "A hornless line bred along the slow bends of the Hoshi River. They grow quickly and finish early, but a loud noise sends the whole herd running.",
	},
	----------------------------------------------------------------------------------------------
	-- Tier 2
	----------------------------------------------------------------------------------------------
	{
		id = "kasumi_red", name = "Kasumi Red", tier = 2, icon = "🌫️", priceMult = 1.2, sizeMult = 1.05,
		coat = "red", horns = "short",
		look = { coat = "#7A3E34", accent = "#E7D7C9", pattern = "brindle", horns = "short" },
		ranges = {
			marbling = r(25, 55), growth = r(25, 55), frame = r(35, 65), temperament = r(15, 45), vitality = r(25, 55),
		},
		signature = "frame", weakness = "temperament",
		strength = "Big-framed: finishes heavy and yields well.",
		flaw = "Proud and a little stubborn.",
		origin = "Kasumi Mist Valley",
		unlock = { run = { ["cows.sold"] = 5 } },
		unlockHint = "Sell 5 animals this run.",
		desc = "Red cattle from a valley where the morning mist never quite lifts. Big, broad and proud, they carry more beef than any valley line.",
	},
	{
		id = "tsuru_belted", name = "Tsuru Belted", tier = 2, icon = "🕊️", priceMult = 1.25, sizeMult = 0.97,
		coat = "black", horns = "nub",
		look = { coat = "#1F1B18", accent = "#F5EEDC", pattern = "belt", horns = "nub" },
		ranges = {
			marbling = r(25, 55), growth = r(15, 45), frame = r(25, 55), temperament = r(35, 65), vitality = r(25, 55),
		},
		signature = "temperament", weakness = "growth",
		strength = "Gentle as a crane; ideal for hands-on care.",
		flaw = "Takes its time to grow.",
		origin = "Tsuru Wetlands",
		unlock = { run = { ["rep.tier"] = 2 } },
		unlockHint = "Reach reputation tier 2 (Local).",
		desc = "Named for the cranes that winter in the same wetlands, these belted cattle are famously gentle. Breeders say they stand still for a brushing like a statue.",
	},
	{
		id = "shirakawa_cream", name = "Shirakawa Cream", tier = 2, icon = "🥛", priceMult = 1.3, sizeMult = 1.0,
		coat = "white", horns = "short",
		look = { coat = "#E9E0CC", accent = "#8A4B2D", pattern = "patch", horns = "short" },
		ranges = {
			marbling = r(35, 65), growth = r(25, 55), frame = r(25, 55), temperament = r(25, 55), vitality = r(15, 45),
		},
		signature = "marbling", weakness = "vitality",
		strength = "Marbles beautifully for a tier 2 line.",
		flaw = "Delicate; health needs watching.",
		origin = "Shirakawa Snow Fields",
		unlock = { run = { ["facility.feed_mill"] = 1 } },
		unlockHint = "Build the Feed Mill.",
		desc = "Cream-coated cattle from the snowy north. Pampered on rich feed, they marble like a line two tiers above, but they catch every chill going.",
	},
	----------------------------------------------------------------------------------------------
	-- Tier 3
	----------------------------------------------------------------------------------------------
	{
		id = "akane_ridge", name = "Akane Ridge", tier = 3, icon = "🌄", priceMult = 1.5, sizeMult = 1.08,
		coat = "red", horns = "long",
		look = { coat = "#8A4B2D", accent = "#E7D7C9", pattern = "socks", horns = "long" },
		ranges = {
			marbling = r(38, 68), growth = r(38, 68), frame = r(48, 78), temperament = r(28, 58), vitality = r(38, 68),
		},
		signature = "frame", weakness = "temperament",
		strength = "Massive frames and outstanding carcass weight.",
		flaw = "Fiery tempered; keep stress low.",
		origin = "Akane Ridge",
		unlock = { run = { ["rep.tier"] = 3 } },
		unlockHint = "Reach reputation tier 3 (Regional).",
		desc = "Long-horned red giants from the ridge that glows crimson at sunset. They make enormous carcasses, if you can keep them calm long enough to finish.",
	},
	{
		id = "kurogane", name = "Kurogane", tier = 3, icon = "⚙️", priceMult = 1.6, sizeMult = 1.0,
		coat = "black", horns = "long",
		look = { coat = "#262B3D", accent = "#7C8BB0", pattern = "solid", horns = "long" },
		ranges = {
			marbling = r(48, 78), growth = r(38, 68), frame = r(38, 68), temperament = r(38, 68), vitality = r(28, 58),
		},
		signature = "marbling", weakness = "vitality",
		strength = "Iron-black line with deep, even marbling.",
		flaw = "Prone to illness without good care.",
		origin = "Kurogane Forge Hills",
		unlock = { run = { ["facility.genetics_lab"] = 1 } },
		unlockHint = "Build the Genetics Lab.",
		desc = "Bred by the smiths of the old forge hills, who swore that iron-black cattle made the finest beef. The first serious marbling line most breeders meet.",
	},
	{
		id = "hoshizora", name = "Hoshizora", tier = 3, icon = "✨", priceMult = 1.55, sizeMult = 1.02,
		coat = "black", horns = "short",
		look = { coat = "#1F1B18", accent = "#D9DADF", pattern = "patch", horns = "short" },
		ranges = {
			marbling = r(38, 68), growth = r(38, 68), frame = r(28, 58), temperament = r(38, 68), vitality = r(48, 78),
		},
		signature = "vitality", weakness = "frame",
		strength = "Starry-coated and almost never sick.",
		flaw = "Compact frame, lighter carcasses.",
		origin = "Hoshizora Plateau",
		unlock = { run = { ["cows.born"] = 3 } },
		unlockHint = "Breed 3 calves this run.",
		desc = "Black cattle flecked with pale spots like a night sky. Plateau herders breed them for endurance; they thrive where other lines falter.",
	},
	----------------------------------------------------------------------------------------------
	-- Tier 4
	----------------------------------------------------------------------------------------------
	{
		id = "ginrei_silver", name = "Ginrei Silver", tier = 4, icon = "🥈", priceMult = 1.9, sizeMult = 1.03,
		coat = "silver", horns = "long",
		look = { coat = "#8D8F94", accent = "#D9DADF", pattern = "socks", horns = "long" },
		ranges = {
			marbling = r(52, 80), growth = r(42, 70), frame = r(52, 80), temperament = r(52, 80), vitality = r(62, 90),
		},
		signature = "vitality", weakness = "growth",
		strength = "Mountain-hardy silver line with superb health.",
		flaw = "A long road to finishing weight.",
		origin = "Ginrei Peaks",
		unlock = { run = { ["rep.tier"] = 4 } },
		unlockHint = "Reach reputation tier 4 (National).",
		desc = "Silver-grey cattle from the high passes, prized by connoisseurs for clean, sweet fat. They take their time, and they are worth the wait.",
	},
	{
		id = "momiji_royal", name = "Momiji Royal", tier = 4, icon = "🍁", priceMult = 2.0, sizeMult = 1.05,
		coat = "red", horns = "short",
		look = { coat = "#6B3A22", accent = "#C8372D", pattern = "blaze", horns = "short" },
		ranges = {
			marbling = r(62, 90), growth = r(52, 80), frame = r(42, 70), temperament = r(52, 80), vitality = r(52, 80),
		},
		signature = "marbling", weakness = "frame",
		strength = "Exquisite marbling, autumn-leaf red coat.",
		flaw = "Fine-boned and lighter than its peers.",
		origin = "Momiji Temple Gardens",
		unlock = { run = { ["facility.genetics_lab"] = 3 } },
		unlockHint = "Upgrade the Genetics Lab to level 3.",
		desc = "Once raised only for the temple's autumn festival, the Royal line marbles like lace. Small, elegant, and the pride of any show ring.",
	},
	{
		id = "yamabuki", name = "Yamabuki", tier = 4, icon = "🌼", priceMult = 1.85, sizeMult = 1.08,
		coat = "brown", horns = "long",
		look = { coat = "#9C6A2E", accent = "#E2C879", pattern = "brindle", horns = "long" },
		ranges = {
			marbling = r(52, 80), growth = r(62, 90), frame = r(52, 80), temperament = r(42, 70), vitality = r(52, 80),
		},
		signature = "growth", weakness = "temperament",
		strength = "Grows like spring kerria: the fastest tier 4 line.",
		flaw = "Restless; needs steady care.",
		origin = "Yamabuki Riverlands",
		unlock = { run = { ["cows.born"] = 12 } },
		unlockHint = "Breed 12 calves this run.",
		desc = "Golden-brown cattle named for the yellow kerria that lines their home rivers. Vigorous and quick to finish, but they hate standing still.",
	},
	----------------------------------------------------------------------------------------------
	-- Tier 5: the legends
	----------------------------------------------------------------------------------------------
	{
		id = "kinsei_imperial", name = "Kinsei Imperial", tier = 5, icon = "👑", priceMult = 2.6, sizeMult = 1.06,
		coat = "gold", horns = "long",
		look = { coat = "#C9A24A", accent = "#F2E2B0", pattern = "socks", horns = "long" },
		ranges = {
			marbling = r(75, 100), growth = r(65, 92), frame = r(65, 92), temperament = r(65, 92), vitality = r(55, 82),
		},
		signature = "marbling", weakness = "vitality",
		strength = "The most marbled line in the province.",
		flaw = "Pampered; illness hits hard.",
		origin = "Kinsei Imperial Pastures",
		unlock = { run = { ["rep.tier"] = 5 } },
		unlockHint = "Reach reputation tier 5 (International).",
		desc = "A golden-coated line said to descend from the herd of an old provincial lord. Kinsei beef is the benchmark every A5 is measured against.",
	},
	{
		id = "tsukiyo", name = "Tsukiyo Moonlit", tier = 5, icon = "🌙", priceMult = 2.4, sizeMult = 0.98,
		coat = "white", horns = "nub",
		look = { coat = "#D9DADF", accent = "#262B3D", pattern = "blaze", horns = "nub" },
		ranges = {
			marbling = r(65, 92), growth = r(55, 82), frame = r(65, 92), temperament = r(75, 100), vitality = r(65, 92),
		},
		signature = "temperament", weakness = "growth",
		strength = "Serene as moonlight: flawless colour and firmness.",
		flaw = "The slowest growers of all.",
		origin = "Tsukiyo Lake Shore",
		unlock = { run = { ["cows.graded.A5"] = 1 } },
		unlockHint = "Earn an A5 grade this run.",
		desc = "Pale cattle that graze the lake shore by night. Nothing disturbs them, and their beef has a colour and shine that judges call perfect.",
	},
	{
		id = "ryujin_sumi", name = "Ryujin Sumi", tier = 5, icon = "🐉", priceMult = 2.5, sizeMult = 1.12,
		coat = "black", horns = "long",
		look = { coat = "#1F1B18", accent = "#D4A537", pattern = "belt", horns = "long" },
		ranges = {
			marbling = r(65, 92), growth = r(65, 92), frame = r(75, 100), temperament = r(55, 82), vitality = r(65, 92),
		},
		signature = "frame", weakness = "temperament",
		strength = "Dragon-sized frames and record carcass weights.",
		flaw = "Volatile tempers; stress control is everything.",
		origin = "Ryujin Sea Cliffs",
		unlock = { run = { ["breeding.mutations"] = 3 } },
		unlockHint = "Breed 3 calves with a genetic mutation this run.",
		desc = "Ink-black giants with a gold belt, said to be blessed by the sea dragon. Only breeders who have seen nature surprise them a few times are trusted with this line.",
	},
}

local byId: { [string]: Breed } = {}
for _, breed in list do
	byId[breed.id] = breed
end

local Breeds = {
	list = list,
	byId = byId,
	TIERS = 5,
	COATS = { "black", "brown", "red", "white", "silver", "gold" },
	HORNS = { "none", "nub", "short", "long" },
	TIER_NAMES = { "Valley", "Select", "Premier", "Royal", "Legendary" },
	STARTER_IDS = { "mizuho_black", "hillside_brown", "riverbend_polled" },
}

return Breeds
