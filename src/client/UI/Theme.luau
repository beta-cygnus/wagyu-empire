--!strict
-- Wagyu Empire — UI Theme tokens (G9a).
-- Every colour, size, font and duration the UI uses lives here so the whole game reads as one system.
-- All sizes are in dp (design pixels); the App (G9b) applies the single global UIScale.
-- Palette from GAME_FRAME §11: washi paper, sumi ink, vermilion, gold, indigo, pasture green.

local Theme = {}

local function hex(s: string): Color3
	return Color3.fromHex(s)
end

----------------------------------------------------------------------------------------------- Colour
Theme.Color = {
	-- core palette (GAME_FRAME §11)
	paper = hex("#F5EEDC"),
	ink = hex("#1F1B18"),
	vermilion = hex("#C8372D"),
	gold = hex("#D4A537"),
	indigo = hex("#2B4162"),
	green = hex("#6A994E"),

	-- paper surfaces, light to deep
	paperLight = hex("#FBF7EC"),
	paperDark = hex("#EDE3CB"),
	paperDeep = hex("#E0D3B5"),
	paperEdge = hex("#CDBE9C"),

	-- ink tints for text hierarchy
	inkSoft = hex("#3D3631"),
	inkMuted = hex("#6E645A"),
	inkFaint = hex("#A1968A"),

	-- accent shades (hover / pressed / tint backgrounds)
	vermilionDark = hex("#A12A22"),
	vermilionLight = hex("#E0584D"),
	vermilionTint = hex("#F6DCD6"),
	goldDark = hex("#B08622"),
	goldLight = hex("#E8C463"),
	goldTint = hex("#F7EBC8"),
	indigoDark = hex("#1E2E47"),
	indigoLight = hex("#3E5A85"),
	indigoTint = hex("#D9E0EC"),
	greenDark = hex("#527A3B"),
	greenLight = hex("#86B567"),
	greenTint = hex("#E1ECD6"),

	-- semantic
	success = hex("#5E8C43"),
	warn = hex("#D98E04"),
	warnTint = hex("#F9E7C4"),
	danger = hex("#C8372D"),
	info = hex("#2B4162"),
	positive = hex("#4F8A33"),
	negative = hex("#C8372D"),

	white = Color3.new(1, 1, 1),
	black = Color3.new(0, 0, 0),
	scrim = hex("#1F1B18"),
	shadow = hex("#1F1B18"),
	focus = hex("#D4A537"),
}

-- Grade colours by quality 1..5 (GAME_FRAME §11): grey, green, blue, purple, gold.
Theme.Grade = {
	[1] = hex("#8E8A84"),
	[2] = hex("#5E9A45"),
	[3] = hex("#3C78C3"),
	[4] = hex("#8A4FC0"),
	[5] = hex("#D4A537"),
}
Theme.GradeTint = {
	[1] = hex("#E6E3DE"),
	[2] = hex("#DDEBD4"),
	[3] = hex("#D7E4F4"),
	[4] = hex("#E8DCF3"),
	[5] = hex("#F7EBC8"),
}
Theme.GradeName = { [1] = "Standard", [2] = "Good", [3] = "Fine", [4] = "Superb", [5] = "Legendary" }

-- Glyphs the Kit draws as text. Round C (real engine): each is either Latin-1, a WGL4 shape (present in the
-- engine's fallback fonts) or a long-established emoji with no variation selector, so none renders as a
-- missing-glyph box. Screens should use these instead of typing their own symbols; check marks are drawn
-- with frames (Kit.checkmark), never with a glyph. KitMath.glyphSafe(s) tells whether a string is safe.
Theme.Glyph = {
	star = "★",
	up = "▲",
	down = "▼",
	chevronDown = "▼",
	close = "×",
	times = "×",
	minus = "−",
	ellipsis = "…",
	dash = "—",
	yen = "¥",
	dot = "•",
	placeholderIcon = "🌾",
}

-- Gene trait presentation (GAME_FRAME §4 Genetics.TRAITS order). Icons are Unicode 6 emoji without
-- variation selectors (the earlier marbling snowflake carried U+FE0F, a real-engine rendering risk).
Theme.Traits = {
	{ id = "marbling", name = "Marbling", short = "MRB", icon = "🍖", color = hex("#C8372D") },
	{ id = "growth", name = "Growth", short = "GRW", icon = "📈", color = hex("#6A994E") },
	{ id = "frame", name = "Frame", short = "FRM", icon = "🐂", color = hex("#8C5A2B") },
	{ id = "temperament", name = "Temperament", short = "TMP", icon = "🍃", color = hex("#2B4162") },
	{ id = "vitality", name = "Vitality", short = "VIT", icon = "💗", color = hex("#D4A537") },
}

------------------------------------------------------------------------------------- Tones (variants)
-- A tone is a coherent background / foreground / stroke triple used by Panels, Pills, Buttons.
export type Tone = { bg: Color3, fg: Color3, stroke: Color3, hover: Color3, press: Color3, muted: Color3 }

local C = Theme.Color
Theme.Tones = {
	paper = { bg = C.paper, fg = C.ink, stroke = C.paperEdge, hover = C.paperLight, press = C.paperDark, muted = C.inkMuted },
	paperLight = { bg = C.paperLight, fg = C.ink, stroke = C.paperEdge, hover = C.white, press = C.paper, muted = C.inkMuted },
	paperDark = { bg = C.paperDark, fg = C.ink, stroke = C.paperEdge, hover = C.paper, press = C.paperDeep, muted = C.inkMuted },
	ink = { bg = C.ink, fg = C.paper, stroke = C.inkSoft, hover = C.inkSoft, press = C.black, muted = C.inkFaint },
	indigo = { bg = C.indigo, fg = C.paperLight, stroke = C.indigoDark, hover = C.indigoLight, press = C.indigoDark, muted = C.indigoTint },
	vermilion = { bg = C.vermilion, fg = C.paperLight, stroke = C.vermilionDark, hover = C.vermilionLight, press = C.vermilionDark, muted = C.vermilionTint },
	gold = { bg = C.gold, fg = C.ink, stroke = C.goldDark, hover = C.goldLight, press = C.goldDark, muted = C.goldTint },
	green = { bg = C.green, fg = C.paperLight, stroke = C.greenDark, hover = C.greenLight, press = C.greenDark, muted = C.greenTint },
	-- tinted (soft) tones for pills and notices
	neutral = { bg = C.paperDark, fg = C.inkSoft, stroke = C.paperEdge, hover = C.paperDeep, press = C.paperDeep, muted = C.inkMuted },
	success = { bg = C.greenTint, fg = C.greenDark, stroke = C.green, hover = C.greenTint, press = C.greenTint, muted = C.green },
	warn = { bg = C.warnTint, fg = hex("#8A5A00"), stroke = C.warn, hover = C.warnTint, press = C.warnTint, muted = C.warn },
	danger = { bg = C.vermilionTint, fg = C.vermilionDark, stroke = C.vermilion, hover = C.vermilionTint, press = C.vermilionTint, muted = C.vermilion },
	info = { bg = C.indigoTint, fg = C.indigo, stroke = C.indigoLight, hover = C.indigoTint, press = C.indigoTint, muted = C.indigoLight },
	reward = { bg = C.goldTint, fg = hex("#7A5A10"), stroke = C.gold, hover = C.goldTint, press = C.goldTint, muted = C.goldDark },
	dangerOutline = { bg = C.paperLight, fg = C.vermilionDark, stroke = C.vermilion, hover = C.vermilionTint, press = C.vermilionTint, muted = C.vermilion },
	clear = { bg = C.paper, fg = C.ink, stroke = C.paperEdge, hover = C.paperDark, press = C.paperDeep, muted = C.inkMuted },
}

-- Button variants map onto tones. "ghost" is transparent with ink text.
Theme.ButtonVariants = {
	primary = "vermilion",
	secondary = "paperLight",
	danger = "dangerOutline",
	ghost = "clear",
	gold = "gold",
	indigo = "indigo",
	success = "green",
}

------------------------------------------------------------------------------------------- Spacing
-- 4-dp base grid. Generous by default: panels use lg padding, lists use sm gaps.
Theme.Space = {
	none = 0,
	xxs = 2,
	xs = 4,
	sm = 8,
	md = 12,
	lg = 16,
	xl = 24,
	xxl = 32,
	xxxl = 48,
}

Theme.Radius = {
	none = 0,
	xs = 4,
	sm = 6,
	md = 10,
	lg = 14,
	xl = 20,
	pill = 999,
}

-- Stroke widths (dp) and transparency used for depth.
Theme.Stroke = {
	hairline = { thickness = 1, transparency = 0.55 },
	normal = { thickness = 1.5, transparency = 0.25 },
	strong = { thickness = 2, transparency = 0 },
	focus = { thickness = 3, transparency = 0 },
}

-- Elevation = drop-shadow layer offset (dp) and opacity, plus stroke weight.
Theme.Elevation = {
	[0] = { offset = 0, transparency = 1 },
	[1] = { offset = 2, transparency = 0.86 },
	[2] = { offset = 4, transparency = 0.80 },
	[3] = { offset = 7, transparency = 0.72 },
}

------------------------------------------------------------------------------------------ Typography
-- Built-in Roblox fonts only (Enum.Font). Sizes in dp.
Theme.Font = {
	body = Enum.Font.Gotham,
	medium = Enum.Font.GothamMedium,
	bold = Enum.Font.GothamBold,
	heavy = Enum.Font.GothamBlack,
	display = Enum.Font.Merriweather,
	mono = Enum.Font.RobotoMono,
	hand = Enum.Font.PatrickHand,
}

export type TextStyle = { font: Enum.Font, size: number, color: Color3, minSize: number }

-- Type scale. `minSize` is the floor Kit labels auto-shrink to.
Theme.Text = {
	micro = { font = Enum.Font.GothamBold, size = 10, color = C.inkMuted, minSize = 8 },
	caption = { font = Enum.Font.GothamMedium, size = 12, color = C.inkMuted, minSize = 9 },
	body = { font = Enum.Font.Gotham, size = 14, color = C.inkSoft, minSize = 10 },
	bodyStrong = { font = Enum.Font.GothamBold, size = 14, color = C.ink, minSize = 10 },
	label = { font = Enum.Font.GothamMedium, size = 13, color = C.inkSoft, minSize = 9 },
	button = { font = Enum.Font.GothamBold, size = 15, color = C.ink, minSize = 10 },
	title = { font = Enum.Font.GothamBold, size = 18, color = C.ink, minSize = 12 },
	heading = { font = Enum.Font.Merriweather, size = 22, color = C.ink, minSize = 14 },
	display = { font = Enum.Font.Merriweather, size = 30, color = C.ink, minSize = 16 },
	number = { font = Enum.Font.GothamBold, size = 16, color = C.ink, minSize = 10 },
	numberLarge = { font = Enum.Font.GothamBlack, size = 26, color = C.ink, minSize = 14 },
	hero = { font = Enum.Font.GothamBlack, size = 44, color = C.ink, minSize = 20 },
	stamp = { font = Enum.Font.GothamBlack, size = 40, color = C.vermilion, minSize = 14 },
}

------------------------------------------------------------------------------------------ Dimensions
Theme.Size = {
	touch = 44, -- minimum touch target (TECH_FRAME §6.3)
	-- Button heights include the lip (sm 2, md 3, lg 4); the tappable face is height - lip, so every face
	-- is >= touch (sm 46 - 2 = 44).
	buttonSm = 46,
	buttonMd = 48,
	buttonLg = 56,
	icon = 20,
	iconLg = 28,
	row = 64, -- standard list row height
	rowCompact = 52,
	tab = 44, -- height of one tab button (>= touch)
	toggleW = 52,
	toggleH = 30,
	sliderTrack = 6,
	sliderKnob = 24,
	progress = 10,
	badge = 20,
	pill = 24,
	modalWidth = 420,
	tooltipMax = 260,
	scrollBar = 6,
}

-- Breakpoints on the safe-area width in dp (and height for phones in landscape).
Theme.Breakpoints = {
	phoneMaxWidth = 700, -- width < 700 dp  -> phone
	phoneMaxHeight = 480, -- or height < 480 dp -> phone (landscape phones)
	tabletMaxWidth = 1100, -- width < 1100 dp -> tablet, else desktop
}

-------------------------------------------------------------------------------------------- Motion
-- Durations in seconds. Under reduced motion the Kit replaces movement with instant changes or fades.
Theme.Motion = {
	instant = 0.06,
	fast = 0.12,
	base = 0.18,
	slow = 0.30,
	slower = 0.50,
	tick = 0.60, -- number tick-up
	stamp = 0.42, -- grade stamp slam
	hold = 1.0, -- default hold-to-confirm
	tooltipDelay = 0.35,
	longPress = 0.45,
	pressScale = 0.95,
	hoverLift = 2,
	easing = Enum.EasingStyle.Quint,
	easingSoft = Enum.EasingStyle.Sine,
	easingBounce = Enum.EasingStyle.Back,
}

-- ZIndex bands inside a Kit popup (Sibling behaviour; popups live in WE_Popups.Root).
Theme.Z = {
	base = 1,
	raised = 5,
	popup = 50,
	tooltip = 80,
	modal = 100,
}

----------------------------------------------------------------------------------------------- Helpers
function Theme.gradeColor(quality: number?): Color3
	local q = math.clamp(math.floor(tonumber(quality) or 1), 1, 5)
	return Theme.Grade[q]
end

function Theme.gradeTint(quality: number?): Color3
	local q = math.clamp(math.floor(tonumber(quality) or 1), 1, 5)
	return Theme.GradeTint[q]
end

function Theme.tone(name: string?): Tone
	local t = (Theme.Tones :: any)[name or "paper"]
	return (t or Theme.Tones.paper) :: Tone
end

function Theme.text(styleName: string?): TextStyle
	local s = (Theme.Text :: any)[styleName or "body"]
	return (s or Theme.Text.body) :: TextStyle
end

-- Picks readable text (ink or paper) for any background colour.
function Theme.contrastText(bg: Color3): Color3
	local lum = 0.2126 * bg.R + 0.7152 * bg.G + 0.0722 * bg.B
	return if lum > 0.55 then C.ink else C.paperLight
end

-- Blend two colours (alpha 0 = a, 1 = b).
function Theme.mix(a: Color3, b: Color3, alpha: number): Color3
	return a:Lerp(b, math.clamp(alpha, 0, 1))
end

return Theme
