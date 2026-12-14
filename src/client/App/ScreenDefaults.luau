--!strict
-- ScreenDefaults (G9b): the canonical screen table (design/specs/G9b_App.md §6.4). Screen teams cannot see each
-- other's `order`, so HUD positions and layer defaults are fixed here. A module's own fields win over these
-- defaults, except `order` for listed ids (the table positions the button; the module's own order > 0 decides
-- whether a button exists at all).

export type Defaults = {
	order: number,
	layer: "main" | "overlay",
	modal: boolean?,
	queue: boolean?,
	closable: boolean?,
	chrome: boolean?,
	maxSize: Vector2?,
	autoOpen: boolean?,
}

local byId: { [string]: Defaults } = {
	Herd = { order = 10, layer = "main" },
	Market = { order = 20, layer = "main" },
	CalfShop = { order = 30, layer = "main" },
	Quests = { order = 40, layer = "main" },
	Facilities = { order = 50, layer = "main" },
	Processing = { order = 60, layer = "main" },
	Contracts = { order = 70, layer = "main" },
	Staff = { order = 80, layer = "main" },
	Breeding = { order = 90, layer = "main" },
	Research = { order = 100, layer = "main" },
	Retail = { order = 110, layer = "main" },
	Collection = { order = 120, layer = "main" },
	Prestige = { order = 130, layer = "main" },
	Daily = { order = 140, layer = "main" },
	Achievements = { order = 150, layer = "main" },
	Leaderboard = { order = 160, layer = "main" },
	Social = { order = 170, layer = "main" },
	Store = { order = 180, layer = "main" },
	Settings = { order = 190, layer = "main" },
	CowDetail = { order = 0, layer = "overlay", chrome = true, maxSize = Vector2.new(720, 560) },
	GradeReveal = { order = 0, layer = "overlay", queue = true, chrome = false },
	OfflineSummary = { order = 0, layer = "overlay", queue = true, chrome = false },
	Tutorial = { order = 0, layer = "overlay", modal = false, closable = false, chrome = false, autoOpen = true },
}

return {
	byId = byId,
	DEFAULT_MAX_SIZE = Vector2.new(960, 620),
	-- HUD element ids a Hud.addButton spec id may not use (they are HintIds of fixed HUD parts)
	RESERVED_BUTTON_IDS = {
		Yen = true,
		Reputation = true,
		Legacy = true,
		Boosts = true,
		Boost = true,
		Ticker = true,
		QuestTracker = true,
		More = true,
	},
}
