--!strict
-- WorldTuning (G13b): every number the client world uses, in one pure table.
-- Pure data: no Roblox API, no requires (colours are hex strings; WorldCore converts them).
-- Pairs written as { normal, performance } are indexed with WorldCore.pick(pair).

local WorldTuning = {}

WorldTuning.VERSION = 1

-- Palette (GAME_FRAME section 11 plus world materials)
WorldTuning.PALETTE = {
	washi = "#F5EEDC",
	sumi = "#1F1B18",
	vermilion = "#C8372D",
	gold = "#D4A537",
	indigo = "#2B4162",
	green = "#6A994E",
	wood = "#8B5A3C",
	darkWood = "#5A3A28",
	cedar = "#A0673F",
	plaster = "#EFE6D2",
	roof = "#3B3F4A",
	roofRed = "#8E2F28",
	stone = "#9A968E",
	darkStone = "#6E6A63",
	hay = "#D8B65A",
	steel = "#A7AEB5",
	darkSteel = "#6B737C",
	glass = "#BFE3F0",
	white = "#FFFFFF",
	leaf = "#4F7F3A",
	water = "#5C9BC2",
	ice = "#DDF2F8",
	pink = "#F2A7B5",
	ivory = "#E9E0CC",
	paleGold = "#E2C879",
	heart = "#E2546B",
	yen = "#D4A537",
}

-- Stage colours for nameplates
WorldTuning.STAGE_COLOR = { calf = "#6A994E", grower = "#2B4162", finisher = "#C8372D", finished = "#D4A537" }
WorldTuning.STAGE_TEXT = { calf = "Calf", grower = "Grower", finisher = "Finisher", finished = "Ready!" }

-- Level of detail (camera distance in studs). { normal, performance }
WorldTuning.LOD_NEAR = { 70, 45 }
WorldTuning.LOD_MID = { 150, 100 }
WorldTuning.LOD_FAR = { 320, 200 }
WorldTuning.LOD_CULL = { 450, 280 }
WorldTuning.CULL_HYSTERESIS = 40
WorldTuning.NEAR_EVERY_FRAMES = { 1, 2 } -- LOD 0 animates every n-th frame
WorldTuning.MID_INTERVAL = { 1 / 12, 1 / 6 } -- seconds between LOD 1 updates
WorldTuning.FAR_INTERVAL = { 1 / 3, 1 / 1.5 } -- seconds between LOD 2 updates
WorldTuning.LOD_REEVAL = 0.5 -- seconds between per-cow LOD re-evaluations (staggered)

-- Frame-budget governor (milliseconds of World work per frame, smoothed)
WorldTuning.BUDGET_UP_MS = 2.5
WorldTuning.BUDGET_DOWN_MS = 1.0
WorldTuning.GOVERNOR_UP_SECONDS = 3
WorldTuning.GOVERNOR_DOWN_SECONDS = 10
WorldTuning.GOVERNOR_DISTANCE = { 1, 0.8, 0.6 } -- by governor level 0..2
WorldTuning.GOVERNOR_RATE = { 1, 0.6, 0.4 }

-- Cows
WorldTuning.COW_SCALE_MIN = 0.40
WorldTuning.COW_SCALE_MAX = 1.15
WorldTuning.COW_SCALE_STEP = 0.02
WorldTuning.COW_WALK_SPEED = 2.4 -- studs per second at scale 1
WorldTuning.COW_TURN_RATE = 140 -- degrees per second
WorldTuning.COW_SPACING = 5.0 -- times scale
WorldTuning.COW_MARGIN = 2.5 -- times scale, inset from the pasture edge
WorldTuning.MAX_COWS_LOCAL = 60
WorldTuning.MAX_COWS_OTHER = { 32, 16 }
WorldTuning.POOL_SPARE_MAX = 48
WorldTuning.SPAWN_PER_FRAME = { 6, 3 }
WorldTuning.BUILDINGS_PER_FRAME = 1
WorldTuning.MOOD_STRESSED = 70
WorldTuning.MOOD_SICK = 40

-- Buildings
WorldTuning.BUILDING_PARTS_MAX = { 14, 20, 28, 36, 44 } -- normal; performance mode halves it
WorldTuning.POP_DURATION = 0.55
WorldTuning.POP_STAGGER = 0.35
WorldTuning.POP_MAX_CONCURRENT = 2
WorldTuning.POP_DISTANCE = 160
WorldTuning.TIER_THRESHOLDS_FALLBACK = { 1, 3, 6, 10, 15 }

-- Nameplates and prompts
WorldTuning.PLATE_FULL = { 36, 24 }
WorldTuning.PLATE_COMPACT = { 90, 55 }
WorldTuning.PROMPT_DISTANCE_COW = 10
WorldTuning.PROMPT_DISTANCE_BUILDING = 16
WorldTuning.PROMPT_DISTANCE_STATIC = 14
WorldTuning.TAP_DISTANCE = 300
WorldTuning.CARE_THROTTLE_COW = 0.35
WorldTuning.CARE_THROTTLE_GLOBAL = 0.12
WorldTuning.TAP_CARE_ACTION_ID = "brush"

-- Effects
WorldTuning.FLOAT_MAX = { 12, 6 }
WorldTuning.HEART_MAX = { 16, 8 }
WorldTuning.FLOAT_RISE = 4.5
WorldTuning.FLOAT_SECONDS = 1.25
WorldTuning.HEART_MERGE = 1.5 -- seconds: a Herd.Cared event within this of a shown burst adds nothing
WorldTuning.YEN_WINDOW_AUCTION = 0.6
WorldTuning.YEN_WINDOW_CUTS = 2.5
WorldTuning.YEN_WINDOW_RETAIL = { 3, 6 }
WorldTuning.CELEBRATE_COOLDOWN = 3
WorldTuning.BEACON_MAX = 4

-- Festival dressing in town
WorldTuning.FESTIVAL_LANTERNS = { 24, 12 }
WorldTuning.FESTIVAL_BANNERS = { 8, 4 }
WorldTuning.FESTIVAL_POLL = 5
WorldTuning.FESTIVAL_SWAY_DISTANCE = 150
WorldTuning.FESTIVAL_SETS = {
	{ "#C8372D", "#D4A537" },
	{ "#2B4162", "#F5EEDC" },
	{ "#6A994E", "#D4A537" },
}

-- Camera
WorldTuning.FOCUS_DURATION = 0.6
WorldTuning.FOCUS_RETURN = 0.35

-- Sound keys (played only when app.Sound.has(key) is true, so absent keys stay silent without warnings)
WorldTuning.SOUND = {
	brush = "cow.brush",
	happy = "cow.happy",
	moo = "cow.moo",
	ready = "fx.sparkle",
	arrive = "calf.born",
	pop = "fx.whoosh",
	bump = "level.up",
	yen = "coin.tick",
	celebrate = "fx.confetti",
	denied = "ui.error",
	focus = "fx.whoosh",
	festival = "world.festival",
	birds = "world.birds",
}
WorldTuning.SOUND_INTERVAL = {
	["cow.brush"] = 0.15,
	["cow.happy"] = 0.5,
	["cow.moo"] = 4,
	["fx.sparkle"] = 1,
	["calf.born"] = 0.5,
	["fx.whoosh"] = 0.3,
	["level.up"] = 0.3,
	["coin.tick"] = 0.4,
	["fx.confetti"] = 3,
	["ui.error"] = 0.3,
	["world.festival"] = 40,
	["world.birds"] = 25,
}
WorldTuning.MOO_INTERVAL = { 18, 40 }
WorldTuning.BIRDS_INTERVAL = { 25, 60 }
WorldTuning.MOO_RANGE = 80

-- Hint ids (pseudo screen id "World")
WorldTuning.HINT = {
	Cow = "World.Cow",
	CowReady = "World.CowReady",
	Nameplate = "World.Nameplate",
	Pasture = "World.Pasture",
	Gate = "World.Gate",
	FacilityPrefix = "World.Facility.",
}

-- Screen opened by tapping a building at level >= 1 (falls back to "Facilities" while that screen is locked)
WorldTuning.FACILITY_SCREEN = {
	pens = "Herd",
	barn = "Herd",
	feed_mill = "Herd",
	butchery = "Processing",
	cold_storage = "Processing",
	sales_office = "Contracts",
	bunkhouse = "Staff",
	genetics_lab = "Breeding",
	research_institute = "Research",
	farm_shop = "Retail",
	ranch_house = "Facilities",
}

-- Fallback looks for breed ids without a usable Config.Breeds[].look (indexed by hash % 10 + 1)
WorldTuning.FALLBACK_LOOKS = {
	{ coat = "#2A2420", accent = "#4A403A", pattern = "solid", horns = "short" },
	{ coat = "#8A4B2D", accent = "#C98B5E", pattern = "solid", horns = "short" },
	{ coat = "#6B3A22", accent = "#F5EEDC", pattern = "blaze", horns = "short" },
	{ coat = "#1F1B18", accent = "#F5EEDC", pattern = "belt", horns = "nub" },
	{ coat = "#E9E0CC", accent = "#8A4B2D", pattern = "patch", horns = "short" },
	{ coat = "#8D8F94", accent = "#D9DADF", pattern = "socks", horns = "long" },
	{ coat = "#7A3E34", accent = "#E7D7C9", pattern = "brindle", horns = "short" },
	{ coat = "#262B3D", accent = "#7C8BB0", pattern = "solid", horns = "long" },
	{ coat = "#C9A24A", accent = "#F2E2B0", pattern = "socks", horns = "long" },
	{ coat = "#E8C7C0", accent = "#C8372D", pattern = "blaze", horns = "nub" },
}

-- Loader order (G9b: module.order or 100, then name). Tuning has no work to do.
WorldTuning.order = 1

function WorldTuning.init(_app: any) end

return WorldTuning
