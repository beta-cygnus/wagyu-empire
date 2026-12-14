--!strict
-- SettingsDefs (G9b): the player preferences of GAME_FRAME §12, in display order.
-- Pure data (no functions, no requires). Validated by Core/Systems/Settings (K) with the rule of
-- design/specs/G9b_App.md §3.3, applied on the client by src/client/App/Settings.luau.

export type SettingKind = "slider" | "toggle" | "choice"
export type SettingValue = boolean | number | string
export type SettingOption = { id: string, name: string, desc: string }
export type SettingCategory = { id: string, name: string, icon: string }
export type SettingDef = {
	id: string, -- key in state.settings and in Settings.Set args
	name: string,
	desc: string,
	icon: string,
	category: string, -- a SettingCategory.id
	kind: SettingKind,
	default: SettingValue,
	min: number?, -- slider only
	max: number?, -- slider only
	step: number?, -- slider only
	display: string?, -- "percent": print the slider value as Format.percent(value, 0)
	options: { SettingOption }?, -- choice only
}
export type SettingsDefs = {
	list: { SettingDef },
	byId: { [string]: SettingDef },
	categories: { SettingCategory },
	categoriesById: { [string]: SettingCategory },
	SAVE_DEBOUNCE: number,
}

local categories: { SettingCategory } = {
	{ id = "audio", name = "Sound", icon = "🔊" },
	{ id = "interface", name = "Interface", icon = "📋" },
	{ id = "comfort", name = "Comfort & performance", icon = "🍃" },
}

local list: { SettingDef } = {
	{
		id = "musicVolume",
		name = "Music volume",
		desc = "How loud the background music plays.",
		icon = "🎵",
		category = "audio",
		kind = "slider",
		default = 0.5,
		min = 0,
		max = 1,
		step = 0.05,
		display = "percent",
	},
	{
		id = "sfxVolume",
		name = "Effects volume",
		desc = "How loud clicks, coins and ceremonies sound.",
		icon = "🔊",
		category = "audio",
		kind = "slider",
		default = 0.8,
		min = 0,
		max = 1,
		step = 0.05,
		display = "percent",
	},
	{
		id = "uiScale",
		name = "Interface size",
		desc = "Makes every menu, button and label bigger or smaller.",
		icon = "🔍",
		category = "interface",
		kind = "slider",
		default = 1,
		min = 0.8,
		max = 1.3,
		step = 0.05,
		display = "percent",
	},
	{
		id = "numberFormat",
		name = "Number format",
		desc = "How yen and other big numbers are written.",
		icon = "🔢",
		category = "interface",
		kind = "choice",
		default = "compact",
		options = {
			{ id = "compact", name = "Short", desc = "¥1.25M" },
			{ id = "full", name = "Full", desc = "¥1,250,000" },
		},
	},
	{
		id = "notifications",
		name = "Notifications",
		desc = "Which pop-up messages you see.",
		icon = "🔔",
		category = "interface",
		kind = "choice",
		default = "all",
		options = {
			{ id = "all", name = "All", desc = "Every message, including routine reports." },
			{ id = "important", name = "Important", desc = "Rewards, results and warnings only." },
			{ id = "minimal", name = "Minimal", desc = "Only warnings and errors." },
		},
	},
	{
		id = "reducedMotion",
		name = "Reduced motion",
		desc = "Replaces confetti, flashes and sliding panels with gentle fades.",
		icon = "🍃",
		category = "comfort",
		kind = "toggle",
		default = false,
	},
	{
		id = "performanceMode",
		name = "Performance mode",
		desc = "Simpler effects and ranch details for slower devices.",
		icon = "⚡",
		category = "comfort",
		kind = "choice",
		default = "auto",
		options = {
			{ id = "auto", name = "Auto", desc = "Switches to simple effects if the game runs slowly." },
			{ id = "on", name = "On", desc = "Always use simple effects." },
			{ id = "off", name = "Off", desc = "Always use full effects." },
		},
	},
}

local byId: { [string]: SettingDef } = {}
for _, def in list do
	byId[def.id] = def
end

local categoriesById: { [string]: SettingCategory } = {}
for _, cat in categories do
	categoriesById[cat.id] = cat
end

local SettingsDefs: SettingsDefs = {
	list = list,
	byId = byId,
	categories = categories,
	categoriesById = categoriesById,
	SAVE_DEBOUNCE = 0.6, -- seconds without a further change before the client persists a setting
}

return SettingsDefs
