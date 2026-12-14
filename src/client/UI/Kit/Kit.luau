--!strict
-- Kit (G9a): the single entry point of the Wagyu Empire UI kit. app.Kit == require(UI.Kit.Kit).
-- Imperative and dependency-free: every component is a function Kit.X(props) returning a controller table
-- { instance, <setters>, destroy }. See design/specs/G9a_UIKit.md for every signature and prop.

local Base = require(script.Parent.Base)
local ButtonModule = require(script.Parent.Button)
local Charts = require(script.Parent.Charts)
local Display = require(script.Parent.Display)
local Env = require(script.Parent.Env)
local Inputs = require(script.Parent.Inputs)
local KitMath = require(script.Parent.KitMath)
local Lists = require(script.Parent.Lists)
local Overlay = require(script.Parent.Overlay)
local Responsive = require(script.Parent.Responsive)
local Surface = require(script.Parent.Surface)
local Tooltip = require(script.Parent.Tooltip)
local Tween = require(script.Parent.Tween)
local Theme = require(script.Parent.Parent.Theme)

local Kit = {}

Kit.version = "1.0.0"
Kit.Theme = Theme

------------------------------------------------------------------------------------------- binding
-- Binds the App context (sounds, reduced motion, popup layer, server time, input mode, formatting).
-- G9b calls it at boot; calling it again (e.g. from a screen's build) is harmless.
function Kit.init(app: any)
	Env.bind(app)
end

function Kit.app(): any
	return Env.app()
end

function Kit.reducedMotion(): boolean
	return Env.reducedMotion()
end

-- Forces reduced motion for previews / tests (nil = follow the setting).
function Kit.setReducedMotion(value: boolean?)
	Env.setReducedMotion(value)
end

function Kit.sound(key: string)
	Env.sound(key)
end

function Kit.now(): number
	return Env.now()
end

function Kit.popupLayer(): GuiObject?
	return Env.popupLayer()
end

-- Number formatting honouring the player's numberFormat setting when the App is bound.
Kit.Format = Env.Format

------------------------------------------------------------------------------------------- helpers
Kit.create = Base.create
Kit.hint = Base.hint
Kit.Maid = Base.Maid
Kit.selectable = Base.selectable
Kit.selectionGroup = Base.selectionGroup
Kit.focus = Base.focus
Kit.corner = Base.corner
Kit.stroke = Base.stroke
Kit.padding = Base.padding
Kit.list = Base.list
Kit.frame = Base.frame
Kit.text = Base.text
Kit.safeText = Base.safeText
Kit.guardGlyphs = Base.guardGlyphs
Kit.checkmark = Base.checkmark
Kit.spawn = Base.spawn

-- hintFor("Herd") → function(target, "BuyButton") sets HintId "Herd.BuyButton"; returns target.
function Kit.hintFor(screenId: string): (target: any, element: string) -> any
	return function(target: any, element: string): any
		return Base.hint(target, screenId .. "." .. element)
	end
end

Kit.Tween = Tween
Kit.Math = KitMath

------------------------------------------------------------------------------------------ surfaces
Kit.Panel = Surface.Panel
Kit.Card = Surface.Card
Kit.Label = Surface.Label
Kit.IconLabel = Surface.IconLabel
Kit.Badge = Surface.Badge
Kit.Pill = Surface.Pill
Kit.Divider = Surface.Divider

------------------------------------------------------------------------------------------- buttons
Kit.Button = ButtonModule.Button
Kit.IconButton = ButtonModule.IconButton

------------------------------------------------------------------------------------------- display
Kit.NumberTicker = Display.NumberTicker
Kit.Stat = Display.Stat
Kit.ProgressBar = Display.ProgressBar
Kit.StarRating = Display.StarRating
Kit.GradeStamp = Display.GradeStamp
Kit.Countdown = Display.Countdown
Kit.EmptyState = Display.EmptyState

-- Grade pill: Kit.GradePill({ label = "A5", quality = 5 }) — a Pill in the grade colour.
function Kit.GradePill(props: any?): any
	local p = table.clone(props or {})
	p.text = p.label or p.text or Theme.Glyph.dash
	p.color = Theme.gradeColor(p.quality)
	return Surface.Pill(p)
end

-------------------------------------------------------------------------------------------- inputs
Kit.Tabs = Inputs.Tabs
Kit.Toggle = Inputs.Toggle
Kit.Slider = Inputs.Slider
Kit.Stepper = Inputs.Stepper
Kit.Dropdown = Inputs.Dropdown

--------------------------------------------------------------------------------------------- lists
Kit.ScrollList = Lists.ScrollList
Kit.Grid = Lists.Grid

------------------------------------------------------------------------------------------ overlays
Kit.Modal = Overlay.Modal
Kit.confirm = Overlay.confirm
Kit.confirmAsync = Overlay.confirmAsync
Kit.alert = Overlay.alert
Kit.isDialogOpen = Overlay.isAnyOpen
Kit.tooltip = Tooltip.attach
Kit.showTooltip = Tooltip.show
Kit.hideTooltip = Tooltip.hide

-------------------------------------------------------------------------------------------- charts
Kit.LineChart = Charts.LineChart
Kit.GeneChart = Charts.GeneChart

------------------------------------------------------------------------------------------ responsive
Kit.Responsive = Responsive
Kit.ResponsiveRoot = Responsive.root

return Kit
