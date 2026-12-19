--!strict
-- Tutorial (G12b): the pass-through guide overlay (order 0, layer "overlay", modal = false, never closed).
-- It follows the active tutorial quest (state.derived.quests.tutorial + Config.QuestDefs hint
-- { screen, hintId, world? }) and:
--   * resolves the GUI target through app.Hints.find: the in-screen element (`hintId`) while that screen is open,
--     otherwise its HUD button `Hud.<screen>` (Hints resolves to `Hud.More` when the button sits in the drawer);
--     screens without a HUD button are reached through their parent (CowDetail → Herd.List / Hud.Herd);
--     a finished step points at the claim: `Hud.Quests` → `Quests.TutorialClaim` / `Quests.TutorialTab`;
--   * spotlights it with a pulsing ring and a bobbing arrow plus an instruction bubble, re-measured every frame
--     (follows scrolling, resizing, rotation), smoothed unless reduced motion is on;
--   * shows the step's `World.*` hint as a 3-D beacon through WorldApi.showBeacon while no window is open;
--   * scrolls a hinted element below the fold of its list into view once per step (ScrollAssist), and docks the
--     bubble with "Scroll down to find it" when the player has scrolled it out of sight;
--   * never catches input (only the bubble's small X button is clickable) and steps aside while the player
--     is busy elsewhere: an unrelated window, a ceremony, or a dialog is open, or the target is off-screen;
--   * can be hidden with X and resumed from the Quests screen (LocalPlayer attribute WE_TutorialPaused).

local GuiService = game:GetService("GuiService")

local Kit = require(script.Parent.Parent.Kit.Kit)
local Theme = require(script.Parent.Parent.Theme)
local AppTypes = require(script.Parent.Parent.Parent.App.Types)
type App = AppTypes.App

type Plan = {
	active: boolean,
	questId: string?,
	ready: boolean,
	title: string,
	text: string,
	step: string,
	hint: any?,
	ack: boolean, -- round H: a lesson step (derived ack) that is current and not ready: the bubble shows "Got it"
}

-- Round H (G6b decision D): errors of the "Got it" claim for a lesson step (Quests.Claim is the acknowledgement)
local ACK_ERRORS = {
	NotReady = "Take a look first, then tap Got it.",
	Locked = "That step is not open yet.",
	Invalid = "That step was already done.",
	NotFound = "The guide has moved on to the next step.",
}

-- BEGIN PURE AckRule
-- Whether the bubble offers "Got it" for the current tutorial entry (derived.quests.tutorial): only a lesson step
-- (ack = true) that is neither ready (the normal Claim flow takes over) nor held by the first-ten-minutes staging.
local AckRule = {}
function AckRule.show(entry: any): boolean
	return type(entry) == "table" and entry.ack == true and entry.ready ~= true and entry.held ~= true
end
-- END PURE AckRule

local PAUSE_ATTR = "WE_TutorialPaused"
local RESOLVE_INTERVAL = 0.2 -- seconds between Hints.find scans
local DOCK_SECONDS = 10 -- how long the docked bubble stays when the target cannot be pointed at
local SHOW_DELAY = 0.6 -- grace after a step change before pointing (claims and patches settle)
local BUBBLE_WIDTH = 270

-- Screens that have no HUD button, and the screen the player reaches them from.
local REACHED_VIA: { [string]: { screen: string, hintId: string } } = {
	CowDetail = { screen = "Herd", hintId = "Herd.List" },
	GradeReveal = { screen = "Market", hintId = "Market.Sell" },
}

-- In-screen targets that only exist on one tab or while a matching item exists (G11 as-built): when the hint's own
-- element is not found while its screen is open, point at these instead (first visible wins).
local FALLBACKS: { [string]: { string } } = {
	["Processing.Sell"] = { "Processing.TabStorage" }, -- Sell lives on Processing > Storage
	["Processing.Queue"] = { "Processing.Ready" }, -- only while a finished cow exists
	["Contracts.Deliver"] = { "Contracts.TabActive" }, -- Deliver lives on Contracts > Active
	["Market.Sell"] = { "Market.TabSell", "Market.List" }, -- only while a finisher / finished cow is in the herd
}

local function withFallbacks(hintId: string): { string }
	local list = { hintId }
	local extra = FALLBACKS[hintId]
	if extra then
		for _, id in extra do
			table.insert(list, id)
		end
	end
	return list
end

-- BEGIN PURE CalloutLayout
-- Callout placement as a pure function (plain numbers and tables, no Roblox API), loaded headlessly by
-- tests/specs/ScreensDSeams.spec.luau. Every value is in dp relative to the overlay root's top-left.
-- STUDIO (round D, real engine 1310 x 690): the step-1 callout pointed at Calves in the LEFT column of the nav
-- rail; its arrow sat on the Quests button in the right column and its bubble started inside the rail. Now:
--   * a target inside the HUD rail gets its arrow just outside the rail's right edge (pointing left at the target,
--     bobbing outward only) and its bubble beside the arrow; on narrow phones below the rail or in a narrower
--     column beside it, above or below the arrow;
--   * every other target keeps its bubble out of the rail;
--   * the arrow side is chosen so the arrow covers no other HUD region when any side allows it;
--   * a bubble position that would cover the target, the arrow, the rail or another visible HUD region is never
--     used; when no position is free the bubble hides (ring, arrow and the HUD quest tracker's step title remain).
type Box = { x0: number, y0: number, x1: number, y1: number }
export type CalloutInput = {
	W: number, -- overlay root size
	H: number,
	minY: number, -- dp covered by Roblox's own top bar (topReserve)
	ring: { cx: number, cy: number, w: number, h: number }, -- smoothed spotlight
	target: Box, -- the target's real rect
	bubble: { w: number, h: number }, -- bubble size as measured now (h at width w)
	rail: Box?, -- the HUD rail while it is visible
	inRail: boolean, -- the target is a rail button (or More)
	obstacles: { Box }, -- other visible HUD regions (top-bar chips, ticker, quest tracker)
	bob: number, -- arrow bob offset, -5..5
}
export type CalloutResult = {
	placement: string, -- "rail" | "right" | "below" | "above"
	arrowX: number,
	arrowY: number,
	rotation: number, -- 0 points down, 90 left, 180 up
	bubbleX: number,
	bubbleY: number,
	bubbleW: number,
	showBubble: boolean,
}

local CalloutLayout = {
	BUBBLE_WIDTH = 270,
	MIN_BUBBLE_WIDTH = 180, -- narrowest bubble beside a rail arrow
	NARROW_BUBBLE_WIDTH = 120, -- narrowest bubble in the column beside the rail (phones)
	ARROW_GAP = 26,
	ARROW_HALF = 20, -- the arrow frame is 40 x 40
	RAIL_ARROW_OFFSET = 6, -- arrow's left edge sits 1..11 dp right of the rail while it bobs
	MARGIN = 8,
}

function CalloutLayout.box(x: number, y: number, w: number, h: number): Box
	return { x0 = x, y0 = y, x1 = x + w, y1 = y + h }
end

function CalloutLayout.overlaps(a: Box, b: Box): boolean
	return a.x0 < b.x1 and a.x1 > b.x0 and a.y0 < b.y1 and a.y1 > b.y0
end

-- Bubble height at width w, estimated from the height measured at the current width (wrapped text reflows
-- roughly inversely to the width).
local function bubbleHeightAt(input: CalloutInput, w: number): number
	local cw = math.max(1, input.bubble.w)
	local h = math.max(40, input.bubble.h)
	if math.abs(w - cw) < 1 then
		return h
	end
	return math.max(60, h * cw / math.max(1, w))
end

local function arrowFor(placement: string, ring: { cx: number, cy: number, w: number, h: number }, bob: number): (number, number, number)
	local gap = CalloutLayout.ARROW_GAP
	if placement == "right" then
		return ring.cx + ring.w / 2 + gap + bob, ring.cy, 90
	elseif placement == "below" then
		return ring.cx, ring.cy + ring.h / 2 + gap + bob, 180
	end
	return ring.cx, ring.cy - ring.h / 2 - gap - bob, 0
end

function CalloutLayout.place(input: CalloutInput): CalloutResult
	local L = CalloutLayout
	local M = L.MARGIN
	local HALF = L.ARROW_HALF
	local W, H = input.W, input.H
	local ring = input.ring
	local target = input.target
	local rail = input.rail
	local bob = math.clamp(input.bob, -5, 5)
	local top = math.max(0, input.minY) + M

	local others: { Box } = {}
	for _, o in input.obstacles do
		if not L.overlaps(o, target) then
			table.insert(others, o)
		end
	end
	local function clearOf(b: Box, list: { Box }): boolean
		for _, o in list do
			if L.overlaps(b, o) then
				return false
			end
		end
		return true
	end

	type Cand = { x: number, y: number, w: number, h: number }
	local cands: { Cand } = {}
	local leftBound = M
	local function add(x: number, y: number, w: number, h: number, minTop: number)
		local cx = math.clamp(x, leftBound, math.max(leftBound, W - w - M))
		local cy = math.clamp(y, minTop, math.max(minTop, H - h - M))
		table.insert(cands, { x = cx, y = cy, w = w, h = h })
	end

	local placement: string
	local ax, ay, rot
	if input.inRail and rail then
		placement = "rail"
		ax, ay, rot = rail.x1 + HALF + L.RAIL_ARROW_OFFSET + bob, ring.cy, 90
		local railTop = math.max(top, rail.y0)
		local left = rail.x1 + L.RAIL_ARROW_OFFSET + 5 + 2 * HALF + M -- clear of the arrow at its furthest bob
		local avail = W - left - M
		if avail >= L.MIN_BUBBLE_WIDTH then
			local w = math.min(L.BUBBLE_WIDTH, avail)
			local h = bubbleHeightAt(input, w)
			add(left, ay - h / 2, w, h, railTop)
		end
		local below = math.min(L.BUBBLE_WIDTH, W - 2 * M)
		add(M, rail.y1 + M, below, bubbleHeightAt(input, below), top)
		local narrow = math.min(L.BUBBLE_WIDTH, W - rail.x1 - 2 * M)
		if narrow >= L.NARROW_BUBBLE_WIDTH then
			local h = bubbleHeightAt(input, narrow)
			leftBound = rail.x1 + M
			add(rail.x1 + M, ay + HALF + 6, narrow, h, railTop)
			add(rail.x1 + M, ay - HALF - 6 - h, narrow, h, railTop)
		end
	else
		local th = target.y1 - target.y0
		local primary = if ring.cx < W * 0.22 and th < 160 then "right" elseif ring.cy < H * 0.55 then "below" else "above"
		-- keep the arrow off other HUD regions and the rail when another side allows it
		local arrowBlockers: { Box } = table.clone(others)
		if rail and not L.overlaps(rail, target) then
			table.insert(arrowBlockers, rail)
		end
		placement = primary
		for _, side in { primary, "below", "above", "right" } do
			local x, y = arrowFor(side, ring, 0)
			local b = L.box(x - HALF - 5, y - HALF - 5, 2 * HALF + 10, 2 * HALF + 10)
			if b.x0 >= 0 and b.x1 <= W and b.y0 >= top - M and b.y1 <= H and clearOf(b, arrowBlockers) then
				placement = side
				break
			end
		end
		ax, ay, rot = arrowFor(placement, ring, bob)
		if rail then
			leftBound = math.max(leftBound, rail.x1 + M)
		end
		local w = math.min(L.BUBBLE_WIDTH, math.max(L.NARROW_BUBBLE_WIDTH, W - leftBound - M))
		local h = bubbleHeightAt(input, w)
		local aboveY = ring.cy - ring.h / 2 - L.ARROW_GAP - 22 - h
		local belowY = ring.cy + ring.h / 2 + L.ARROW_GAP + 22
		if placement == "right" then
			add(ring.cx + ring.w / 2 + L.ARROW_GAP + 22, ring.cy - h / 2, w, h, top)
			add(ring.cx - w / 2, belowY, w, h, top)
			add(ring.cx - w / 2, aboveY, w, h, top)
		elseif placement == "below" then
			add(ring.cx - w / 2, belowY, w, h, top)
			add(ring.cx - w / 2, aboveY, w, h, top)
		else
			add(ring.cx - w / 2, aboveY, w, h, top)
			add(ring.cx - w / 2, belowY, w, h, top)
		end
	end

	local arrowBox = L.box(ax - HALF, ay - HALF, 2 * HALF, 2 * HALF)
	local blockers: { Box } = { target, arrowBox }
	if rail then
		table.insert(blockers, rail)
	end
	for _, o in others do
		table.insert(blockers, o)
	end
	local function free(b: Box): boolean
		if b.x0 < M - 0.5 or b.x1 > W - M + 0.5 or b.y0 < top - 0.5 or b.y1 > H - M + 0.5 then
			return false
		end
		return clearOf(b, blockers)
	end
	local function result(c: Cand?, show: boolean): CalloutResult
		local cc: Cand = c or { x = M, y = top, w = math.min(L.BUBBLE_WIDTH, math.max(0, W - 2 * M)), h = 0 }
		return {
			placement = placement,
			arrowX = ax,
			arrowY = ay,
			rotation = rot,
			bubbleX = cc.x,
			bubbleY = cc.y,
			bubbleW = cc.w,
			showBubble = show,
		}
	end
	for _, c in cands do
		if free(L.box(c.x, c.y, c.w, c.h)) then
			return result(c, true)
		end
	end
	-- slide a candidate vertically past whatever is in its way
	for _, c in cands do
		for _, o in blockers do
			for _, y in { o.y1 + M, o.y0 - M - c.h } do
				if free(L.box(c.x, y, c.w, c.h)) then
					return result({ x = c.x, y = y, w = c.w, h = c.h }, true)
				end
			end
		end
	end
	return result(cands[1], false)
end
-- END PURE CalloutLayout

-- BEGIN PURE ScrollAssist
-- E1 (round F): a hinted element below the fold of a scrolling list (Facilities.butchery at y 847 inside a list
-- that ends at y 642; CowDetail.Feed at y 1066) had no rect, so the ring and the bubble both hid and the player
-- saw no pointer at all. Now, once per step and target, the guide scrolls the nearest ScrollingFrame that clips
-- the target so the target's top sits MARGIN below the window's top (re-measured and corrected for at most
-- MAX_ATTEMPTS frames, which also absorbs any difference between screen pixels and canvas units). It never
-- fights the player: after that it only points while the target is visible and otherwise docks the bubble
-- with "Scroll down / up to find it". Plain numbers only (screen pixels of one axis); loaded headlessly by
-- tests/specs/ScreensDRoundF.spec.luau.
local ScrollAssist = {
	MARGIN = 8, -- target top this far below the window top after a scroll
	MAX_ATTEMPTS = 4, -- scroll corrections per step and target
	MIN_VISIBLE = 24, -- px of a clipped target that must show before the ring points at it
}

-- Visible span of [t0, t1] inside the window [v0, v1] (0 when disjoint).
function ScrollAssist.overlap(t0: number, t1: number, v0: number, v1: number): number
	return math.max(0, math.min(t1, v1) - math.max(t0, v0))
end

-- True when the target is fully visible, or fills the whole window (taller than the window and covering it).
function ScrollAssist.inView(t0: number, t1: number, v0: number, v1: number): boolean
	local th, vh = t1 - t0, v1 - v0
	if th ~= th or vh ~= vh or vh <= 0 then
		return false
	end
	local need = math.min(math.max(0, th), vh)
	return ScrollAssist.overlap(t0, t1, v0, v1) >= need - 1
end

-- Enough of the target shows to point the ring at it (all of it, or at least MIN_VISIBLE px).
function ScrollAssist.pointable(t0: number, t1: number, v0: number, v1: number): boolean
	local th = t1 - t0
	if th ~= th or th <= 0 then
		return false
	end
	return ScrollAssist.overlap(t0, t1, v0, v1) >= math.min(th, ScrollAssist.MIN_VISIBLE) - 0.5
end

-- New canvas Y that brings the target's top MARGIN below the window's top. `scale` converts screen px to canvas
-- units (UI scale); never negative. nil for broken input.
function ScrollAssist.canvasFor(canvasY: number, t0: number, v0: number, scale: number): number?
	local s = if type(scale) == "number" and scale == scale and scale > 0.01 and scale < 100 then scale else 1
	local y = canvasY + (t0 - v0 - ScrollAssist.MARGIN) / s
	if y ~= y or y == math.huge or y == -math.huge then
		return nil
	end
	return math.max(0, math.floor(y + 0.5))
end

-- Which way the player has to scroll to reach the target.
function ScrollAssist.direction(t0: number, v0: number): string
	return if t0 < v0 then "up" else "down"
end
-- END PURE ScrollAssist

local Screen = {
	id = "Tutorial",
	title = "Guide",
	icon = "📖",
	order = 0,
	layer = "overlay",
	modal = false,
	closable = false,
	chrome = false,
	autoOpen = true,
	slices = { "herd", "quests", "derived", "unlocks" },
}

local function loadWorldApi(): any?
	local ok, api = pcall(function(): any
		local client = script.Parent.Parent.Parent
		local world = client:FindFirstChild("World")
		local mod = world and world:FindFirstChild("WorldApi")
		if mod and mod:IsA("ModuleScript") then
			return require(mod :: any)
		end
		return nil
	end)
	return if ok and type(api) == "table" then api else nil
end

local function shorten(text: string, max: number): string
	if utf8.len(text) == nil or (utf8.len(text) :: number) <= max then
		return text
	end
	local cut = utf8.offset(text, max) or (max + 1)
	return string.sub(text, 1, cut - 1) .. "…"
end

-- STUDIO (round C): "[box] A Gentle Brush" on the real engine. The step icon comes from QuestDefs; keep only the
-- glyphs the engine can draw (Kit.safeText) and drop the icon (and its separating space) when nothing is left.
local function titleWithIcon(icon: any, title: any): string
	local t = tostring(title or "")
	local i = if type(icon) == "string" then Kit.safeText(icon) else ""
	i = string.match(i, "^%s*(.-)%s*$") or ""
	return if i ~= "" then i .. " " .. t else t
end

local function makeInputTransparent(gui: Instance)
	for _, d in gui:GetDescendants() do
		if d:IsA("GuiButton") or d:IsA("TextBox") then
			continue
		end
		if d:IsA("GuiObject") then
			d.Active = false
		end
	end
	if gui:IsA("GuiObject") and not gui:IsA("GuiButton") then
		gui.Active = false
	end
end

function Screen.build(app: App): AppTypes.ScreenController
	Kit.init(app)
	local maid = Kit.Maid.new()
	local defs = app.Config.QuestDefs
	local destroyed = false

	---------------------------------------------------------------------------------------------- visuals
	local root = Instance.new("Frame")
	root.Name = "TutorialOverlay"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)
	root.Active = false

	local function ringFrame(name: string, color: Color3, thickness: number, transparency: number): (Frame, UIStroke)
		local f = Instance.new("Frame")
		f.Name = name
		f.BackgroundTransparency = 1
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.Active = false
		f.Visible = false
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, Theme.Radius.lg)
		corner.Parent = f
		local stroke = Instance.new("UIStroke")
		stroke.Color = color
		stroke.Thickness = thickness
		stroke.Transparency = transparency
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Parent = f
		f.Parent = root
		return f, stroke
	end
	local glow, glowStroke = ringFrame("Glow", Theme.Color.vermilion, 2, 0.35)
	local ring, ringStroke = ringFrame("Ring", Theme.Color.gold, 3, 0)

	-- STUDIO (round C): the arrow is drawn from three rounded bars (shaft + two head strokes) instead of a "▼"
	-- glyph, which the real engine's fonts are not guaranteed to have. At Rotation 0 it points down (its tip at
	-- the bottom centre of the 40 x 40 box); layoutRing rotates the whole frame.
	local arrow = Instance.new("Frame")
	arrow.Name = "Arrow"
	arrow.BackgroundTransparency = 1
	arrow.AnchorPoint = Vector2.new(0.5, 0.5)
	arrow.Size = UDim2.fromOffset(40, 40)
	arrow.Active = false
	arrow.Visible = false
	arrow.Parent = root
	local arrowBars: { Frame } = {}
	for _, seg in {
		{ name = "Shaft", x = 20, y = 16, w = 8, h = 26, rot = 0 },
		{ name = "HeadLeft", x = 13.5, y = 27.5, w = 24, h = 8, rot = 45 },
		{ name = "HeadRight", x = 26.5, y = 27.5, w = 24, h = 8, rot = -45 },
	} do
		local bar = Instance.new("Frame")
		bar.Name = seg.name
		bar.BorderSizePixel = 0
		bar.BackgroundColor3 = Theme.Color.vermilion
		bar.AnchorPoint = Vector2.new(0.5, 0.5)
		bar.Position = UDim2.fromOffset(seg.x, seg.y)
		bar.Size = UDim2.fromOffset(seg.w, seg.h)
		bar.Rotation = seg.rot
		bar.Active = false
		local barCorner = Instance.new("UICorner")
		barCorner.CornerRadius = UDim.new(0, 4)
		barCorner.Parent = bar
		local outline = Instance.new("UIStroke")
		outline.Color = Theme.Color.paper
		outline.Thickness = 2
		outline.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		outline.Parent = bar
		bar.Parent = arrow
		table.insert(arrowBars, bar)
	end
	local function setArrowColor(color: Color3)
		for _, bar in arrowBars do
			bar.BackgroundColor3 = color
		end
	end

	local bubble = Kit.Panel({
		tone = "ink",
		elevation = 2,
		padding = Theme.Space.md,
		layout = "vertical",
		gap = Theme.Space.xxs,
		autoSize = "y",
		size = UDim2.fromOffset(BUBBLE_WIDTH, 0),
		name = "Bubble",
		hint = "Tutorial.Bubble",
		parent = root,
	})
	maid:add(bubble)
	bubble.instance.Visible = false

	local headerRow = Kit.create("Frame", {
		Name = "HeaderRow",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 44),
		LayoutOrder = 1,
		Parent = bubble.content,
	})
	local stepLabel = Kit.Label({
		text = "",
		style = "caption",
		color = Theme.Color.goldLight,
		size = UDim2.new(1, -48, 0, 16),
		position = UDim2.fromOffset(0, 2),
		parent = headerRow,
	})
	local titleLabel = Kit.Label({
		text = "",
		style = "bodyStrong",
		color = Theme.Color.paper,
		size = UDim2.new(1, -48, 0, 22),
		position = UDim2.fromOffset(0, 20),
		parent = headerRow,
	})
	local textLabel = Kit.Label({
		text = "",
		style = "body",
		color = Theme.Color.paperDark,
		autoSize = "y",
		layoutOrder = 2,
		parent = bubble,
	})
	local hideButton = Kit.IconButton({
		icon = "X",
		variant = "ghost",
		label = "Hide the guide (resume it from Quests)",
		hint = "Tutorial.Hide",
		position = UDim2.new(1, 4, 0, -4),
		anchorPoint = Vector2.new(1, 0),
		parent = headerRow,
		onActivated = function()
			app.player:SetAttribute(PAUSE_ATTR, true)
			app.Toasts.show("Guide hidden. Resume it any time from Quests (Story tab).", "info")
		end,
	})
	-- Round H (G6b decision D): lesson steps are acknowledged here, so they never sit for the 20-s fallback.
	-- The only other clickable part of the bubble besides X; the overlay still never catches input elsewhere.
	local ackBusy = false
	local plan: Plan
	local ackButton = Kit.Button({
		text = "Got it",
		icon = "✅",
		variant = "gold",
		sizeName = "sm",
		hint = "Tutorial.GotIt",
		layoutOrder = 3,
		parent = bubble,
		onActivated = function()
			local questId = plan.questId
			if ackBusy or destroyed or not plan.ack or type(questId) ~= "string" then
				return
			end
			ackBusy = true
			local title = plan.title
			local ok, result = app.Net.command("Quests.Claim", { questId = questId }, { errors = ACK_ERRORS })
			ackBusy = false
			if ok and not destroyed then
				app.Sound.play("quest.claim")
				local yen = if type(result) == "table" and type(result.yen) == "number" then result.yen else 0
				local suffix = if yen >= 1 then " — +" .. app.Format.yen(yen) else ""
				app.Toasts.show(`Step complete: {title}{suffix}`, "reward")
			end
		end,
	})
	ackButton.instance.Visible = false
	for _, c in { stepLabel, titleLabel, textLabel, hideButton, ackButton } do
		maid:add(c)
	end
	makeInputTransparent(bubble.instance)

	---------------------------------------------------------------------------------------------- model
	plan = { active = false, questId = nil, ready = false, title = "", text = "", step = "", hint = nil, ack = false }
	local stepChangedAt = os.clock()
	local attentionUntil = os.clock() + DOCK_SECONDS
	local revealedFor: string? = nil

	local target: GuiObject? = nil
	local targetIsHud = false
	-- HUD regions the callout must not cover (refreshed by resolve; measured every frame)
	local railInst: GuiObject? = nil
	local targetInRail = false
	local obstacleInsts: { GuiObject } = {}
	local bubbleWidth = BUBBLE_WIDTH
	local worldHint: string? = nil
	local mode: "hidden" | "ring" | "dock" = "hidden"
	local resolveAcc = RESOLVE_INTERVAL
	local dirty = true

	local beaconRemove: (() -> ())? = nil
	local beaconId: string? = nil
	local stopPulse: (() -> ())? = nil

	-- smoothed ring geometry (dp)
	local cur = { cx = 0, cy = 0, w = 0, h = 0, valid = false }
	local bubbleWasVisible = false

	-- E1 (round F): scroll-into-view bookkeeping (once per step and target) and the "scroll to find it" note
	local scrollTarget: GuiObject? = nil
	local scrollQuest: string? = nil
	local scrollAttempts = 0
	local scrollDone = false
	local scrollNote: string? = nil

	local function bodyText(): string
		if scrollNote then
			return if plan.text ~= "" then plan.text .. "\n" .. scrollNote else scrollNote
		end
		return plan.text
	end

	local function setScrollNote(note: string?)
		if note ~= scrollNote then
			scrollNote = note
			textLabel.setText(bodyText())
		end
	end

	local function paused(): boolean
		return app.player:GetAttribute(PAUSE_ATTR) == true
	end

	local function clearBeacon()
		if beaconRemove then
			pcall(beaconRemove)
		end
		beaconRemove = nil
		beaconId = nil
	end

	local function setBeacon(id: string?, label: string)
		if id == beaconId then
			return
		end
		clearBeacon()
		if id == nil then
			return
		end
		local api = loadWorldApi()
		if api and type(api.showBeacon) == "function" then
			local ok, remove = pcall(api.showBeacon, id, { text = shorten(label, 24) })
			if ok and type(remove) == "function" then
				beaconRemove = remove
				beaconId = id
			end
		end
	end

	local function replan(state: any)
		local dq = state and state.derived and state.derived.quests
		local entry = if type(dq) == "table" then dq.tutorial else nil
		if paused() or type(entry) ~= "table" or type(entry.questId) ~= "string" then
			plan.active = false
			plan.questId = nil
			plan.ack = false
			ackButton.instance.Visible = false
			dirty = true
			return
		end
		plan.ack = AckRule.show(entry)
		ackButton.instance.Visible = plan.ack
		local quest = defs.guidance(state, defs.quests[entry.questId])
		if entry.questId ~= plan.questId then
			plan.questId = entry.questId
			stepChangedAt = os.clock()
			attentionUntil = stepChangedAt + SHOW_DELAY + DOCK_SECONDS
			revealedFor = nil
			cur.valid = false
		end
		local wasReady = plan.ready
		plan.active = true
		plan.ready = entry.ready == true
		plan.hint = if quest then quest.hint else nil
		plan.step = `Step {math.floor(tonumber(entry.index) or 1)} of {math.floor(tonumber(entry.count) or #defs.tutorial.quests)}`
		if plan.ready then
			plan.title = "Step complete! 🎉"
			plan.text = "Collect your reward on the Quest board."
			if not wasReady then
				attentionUntil = os.clock() + DOCK_SECONDS
				Kit.Tween.pop(bubble.instance)
			end
		else
			plan.title = if quest then titleWithIcon(quest.icon, quest.title) else "Next step"
			plan.text = if quest then quest.desc else ""
		end
		stepLabel.setText(plan.step)
		titleLabel.setText(plan.title)
		textLabel.setText(bodyText())
		dirty = true
	end

	-- Candidate GUI hint ids (priority order) and the world hint for the current plan.
	local function candidates(): ({ string }, string?)
		if plan.ready then
			if app.Screens.isOpen("Quests") then
				return { "Quests.TutorialClaim", "Quests.TutorialTab" }, nil
			end
			return { "Hud.Quests" }, nil
		end
		local hint = plan.hint
		if type(hint) ~= "table" or type(hint.screen) ~= "string" or type(hint.hintId) ~= "string" then
			return {}, nil
		end
		local screen: string = hint.screen
		local world: string? = if type(hint.world) == "string" then hint.world else nil
		if screen == "Hud" then
			return { hint.hintId }, world
		end
		if app.Screens.isOpen(screen) then
			return withFallbacks(hint.hintId), nil
		end
		local info = app.Screens.info(screen)
		if info and info.hasButton then
			if info.unlocked then
				return { "Hud." .. screen }, world
			end
			return {}, world
		end
		local via = REACHED_VIA[screen]
		if via then
			if app.Screens.isOpen(via.screen) then
				return withFallbacks(via.hintId), nil
			end
			if world then
				return {}, world
			end
			return { "Hud." .. via.screen }, nil
		end
		return {}, world
	end

	local function resolve()
		dirty = false
		resolveAcc = 0
		target = nil
		targetIsHud = false
		worldHint = nil
		if not plan.active or paused() then
			mode = "hidden"
			clearBeacon()
			return
		end
		local now = os.clock()
		if now - stepChangedAt < SHOW_DELAY then
			mode = "hidden"
			return
		end
		local ids, world = candidates()
		for _, id in ids do
			local inst = app.Hints.find(id)
			if inst and inst:IsA("GuiObject") then
				target = inst :: any
				targetIsHud = string.sub(id, 1, 4) == "Hud."
				break
			end
		end
		if target == nil and #ids > 0 then
			-- a HUD button that is not reachable yet: ask the HUD to bring it into reach (once per step)
			local first = ids[1]
			if string.sub(first, 1, 4) == "Hud." and revealedFor ~= plan.questId then
				revealedFor = plan.questId
				app.Hud.reveal(string.sub(first, 5))
			end
		end
		worldHint = world

		-- HUD geometry the callout keeps clear of (Hud.anchor returns nil for hidden regions)
		railInst = nil
		targetInRail = false
		table.clear(obstacleInsts)
		local okA, anchors = pcall(function(): { [string]: GuiObject? }
			local out: { [string]: GuiObject? } = {}
			for _, name in { "rail", "yen", "reputation", "legacy", "boosts", "ticker", "quest" } do
				out[name] = app.Hud.anchor(name :: any)
			end
			return out
		end)
		if okA and anchors then
			railInst = anchors.rail
			for _, name in { "yen", "reputation", "legacy", "boosts", "ticker", "quest" } do
				local inst = anchors[name]
				if inst then
					table.insert(obstacleInsts, inst)
				end
			end
		end
		if target and railInst then
			targetInRail = target == railInst or target:IsDescendantOf(railInst)
		end

		local blocking = app.Screens.isBlocking()
		local dialog = Kit.isDialogOpen()
		local popups = app.Layers.popups
		if target then
			local inPopup = popups ~= nil and target:IsDescendantOf(popups)
			if (targetIsHud and blocking) or (dialog and not inPopup) then
				mode = "hidden" -- the player is busy in another window: step aside
			else
				mode = "ring"
			end
		elseif blocking or dialog then
			mode = "hidden"
		elseif now < attentionUntil then
			mode = "dock"
		else
			mode = "hidden"
		end

		-- World beacon only while the world is in view.
		if worldHint and not blocking and not dialog then
			setBeacon(worldHint, plan.title)
		else
			clearBeacon()
		end
	end

	---------------------------------------------------------------------------------------------- layout
	local function rootSize(): Vector2
		local scale = math.max(0.01, app.Device.scale())
		return root.AbsoluteSize / scale
	end

	local function bubbleSize(): Vector2
		local scale = math.max(0.01, app.Device.scale())
		local s = bubble.instance.AbsoluteSize / scale
		if s.Y < 40 then
			s = Vector2.new(BUBBLE_WIDTH, 96)
		end
		return s
	end

	-- STUDIO (round C): the overlay layer may use DeviceSafeInsets, which does not reserve Roblox's own top bar
	-- (logo, menu, chat buttons). The bubble never goes above the bottom of that bar: returns the dp below the
	-- root's top that the bar covers (0 when the layer already avoids the core UI or the engine reports no bar).
	-- GuiService.TopbarInset is in screen pixels; the full-bleed scrim layer's origin is the screen's top-left.
	local function topReserve(): number
		local gui = root:FindFirstAncestorOfClass("ScreenGui")
		if gui then
			local okI, insets = pcall(function()
				return (gui :: ScreenGui).ScreenInsets
			end)
			if okI and (insets == Enum.ScreenInsets.CoreUISafeInsets or insets == Enum.ScreenInsets.TopbarSafeInsets) then
				return 0
			end
		end
		local ok, dp = pcall(function(): number
			local bottomPx = GuiService.TopbarInset.Max.Y
			if type(bottomPx) ~= "number" or bottomPx ~= bottomPx or bottomPx <= 0 then
				return 0
			end
			local originY = 0
			local scrim = (app.Layers :: any).scrim
			if typeof(scrim) == "Instance" and scrim:IsA("GuiObject") then
				originY = root.AbsolutePosition.Y - (scrim :: GuiObject).AbsolutePosition.Y
			end
			local scale = math.max(0.01, app.Device.scale())
			return (bottomPx - originY) / scale
		end)
		if not ok or type(dp) ~= "number" or dp ~= dp or dp <= 0 then
			return 0
		end
		-- never give away more than a third of the layer to the bar (tiny or odd viewports)
		return math.floor(math.min(dp, rootSize().Y / 3) + 0.5)
	end

	-- Rect of a HUD region in overlay dp as a plain box; nil when it is hidden, off-screen or gone.
	local function rectBox(inst: GuiObject?): Box?
		if inst == nil or inst.Parent == nil then
			return nil
		end
		local ok, r = pcall(app.Hints.rect, inst)
		if not ok or r == nil or r.Width <= 0 or r.Height <= 0 then
			return nil
		end
		return { x0 = r.Min.X, y0 = r.Min.Y, x1 = r.Max.X, y1 = r.Max.Y }
	end

	local function setBubbleWidth(w: number)
		local width = math.max(CalloutLayout.NARROW_BUBBLE_WIDTH, math.floor(w + 0.5))
		if width ~= bubbleWidth then
			bubbleWidth = width
			bubble.instance.Size = UDim2.fromOffset(width, 0)
		end
	end

	local function showRing(on: boolean)
		ring.Visible = on
		glow.Visible = on and not targetInRail -- the pulsing glow would spill onto neighbouring rail buttons
		arrow.Visible = on
		if on and stopPulse == nil then
			stopPulse = Kit.Tween.pulse(glow, 1.08, 1.1)
		elseif not on and stopPulse then
			stopPulse()
			stopPulse = nil
		end
	end

	local function showBubble(on: boolean)
		if on and not bubbleWasVisible then
			bubble.instance.Visible = true
			Kit.Tween.pop(bubble.instance, 1.05)
		elseif not on then
			bubble.instance.Visible = false
		end
		bubbleWasVisible = on
	end

	local function layoutRing(rect: Rect, dt: number)
		local size = rootSize()
		local W, H = size.X, size.Y
		local reduced = app.Fx.reducedMotion()
		local cx = (rect.Min.X + rect.Max.X) / 2
		local cy = (rect.Min.Y + rect.Max.Y) / 2
		-- a rail button gets a snug ring (rail gap is 4-6 dp) so the stroke never lies on its neighbours
		local pad = if targetInRail then 2 else 14
		local minSide = if targetInRail then 0 else 52
		local w = math.max(rect.Width + pad, minSide)
		local h = math.max(rect.Height + pad, minSide)
		if not cur.valid or reduced then
			cur.cx, cur.cy, cur.w, cur.h, cur.valid = cx, cy, w, h, true
		else
			local a = 1 - math.exp(-dt * 14)
			cur.cx += (cx - cur.cx) * a
			cur.cy += (cy - cur.cy) * a
			cur.w += (w - cur.w) * a
			cur.h += (h - cur.h) * a
		end
		ring.Position = UDim2.fromOffset(cur.cx, cur.cy)
		ring.Size = UDim2.fromOffset(cur.w, cur.h)
		glow.Position = ring.Position
		glow.Size = UDim2.fromOffset(cur.w + 10, cur.h + 10)
		local color = if plan.ready then Theme.Color.green else Theme.Color.gold
		ringStroke.Color = color
		glowStroke.Color = if plan.ready then Theme.Color.green else Theme.Color.vermilion

		-- STUDIO (round D): pure placement keeps the arrow and bubble off the rail and the other HUD regions.
		local bs = bubbleSize()
		local railBox = rectBox(railInst)
		local obstacleBoxes: { Box } = {}
		for _, inst in obstacleInsts do
			local b = rectBox(inst)
			if b then
				table.insert(obstacleBoxes, b)
			end
		end
		local placed = CalloutLayout.place({
			W = W,
			H = H,
			minY = topReserve(),
			ring = { cx = cur.cx, cy = cur.cy, w = cur.w, h = cur.h },
			target = { x0 = rect.Min.X, y0 = rect.Min.Y, x1 = rect.Max.X, y1 = rect.Max.Y },
			bubble = { w = bs.X, h = bs.Y },
			rail = railBox,
			inRail = targetInRail and railBox ~= nil,
			obstacles = obstacleBoxes,
			bob = if reduced then 0 else math.sin(os.clock() * 4) * 5,
		})
		arrow.Position = UDim2.fromOffset(placed.arrowX, placed.arrowY)
		arrow.Rotation = placed.rotation
		setArrowColor(if plan.ready then Theme.Color.green else Theme.Color.vermilion)
		setBubbleWidth(placed.bubbleW)
		bubble.instance.Position = UDim2.fromOffset(placed.bubbleX, placed.bubbleY)
		showBubble(placed.showBubble)
	end

	local function layoutDock()
		local size = rootSize()
		-- keep the docked bubble out of the rail (on phones the rail takes a third of the width)
		local left = 8
		local railBox = rectBox(railInst)
		if railBox then
			left = math.max(left, railBox.x1 + 8)
		end
		setBubbleWidth(math.min(BUBBLE_WIDTH, math.max(CalloutLayout.NARROW_BUBBLE_WIDTH, size.X - left - 8)))
		local bs = bubbleSize()
		local bx = math.clamp(size.X / 2 - bs.X / 2, left, math.max(left, size.X - bs.X - 8))
		local by = math.max(8, size.Y - bs.Y - 44)
		bubble.instance.Position = UDim2.fromOffset(bx, by)
		showBubble(true)
	end

	-- E1 (round F): a target inside scrolling lists. Once per step and target, scrolls the nearest list that does
	-- not show it fully (inner lists first) so it comes into view; afterwards it only measures. Returns whether the
	-- ring may point at it, the visible vertical window in screen px (to clip the ring to), and, when it is
	-- scrolled out of sight, the "scroll to find it" note.
	local function scrollCheck(t: GuiObject): (boolean, { y0: number, y1: number }?, string?)
		local frames: { ScrollingFrame } = {}
		local node = t.Parent
		while node ~= nil and #frames < 3 do
			if node:IsA("ScrollingFrame") then
				local sf = node :: ScrollingFrame
				if sf.Visible and sf.AbsoluteWindowSize.Y > 0 then
					table.insert(frames, sf)
				end
			end
			node = node.Parent
		end
		if #frames == 0 then
			return true, nil, nil
		end
		if scrollTarget ~= t or scrollQuest ~= plan.questId then
			scrollTarget = t
			scrollQuest = plan.questId
			scrollAttempts = 0
			scrollDone = false
		end
		local t0 = t.AbsolutePosition.Y
		local t1 = t0 + t.AbsoluteSize.Y
		if not scrollDone then
			for _, sf in frames do
				local v0 = sf.AbsolutePosition.Y
				local v1 = v0 + sf.AbsoluteWindowSize.Y
				if not ScrollAssist.inView(t0, t1, v0, v1) then
					if scrollAttempts < ScrollAssist.MAX_ATTEMPTS then
						scrollAttempts += 1
						local y = ScrollAssist.canvasFor(sf.CanvasPosition.Y, t0, v0, app.Device.scale())
						if y then
							sf.CanvasPosition = Vector2.new(sf.CanvasPosition.X, y)
						end
						return false, nil, nil -- re-measured next frame
					end
					break
				end
			end
			scrollDone = true -- in view, or as close as the list allows
		end
		local w0, w1 = -math.huge, math.huge
		for _, sf in frames do
			local v0 = sf.AbsolutePosition.Y
			local v1 = v0 + sf.AbsoluteWindowSize.Y
			if not ScrollAssist.pointable(t0, t1, v0, v1) then
				return false, nil, `Scroll {ScrollAssist.direction(t0, v0)} to find it.`
			end
			w0 = math.max(w0, v0)
			w1 = math.min(w1, v1)
		end
		return true, { y0 = w0, y1 = w1 }, nil
	end

	-- The target's dp rect cut to the part its lists show (px window mapped linearly onto the dp rect).
	local function clipToWindow(rect: Rect, t: GuiObject, win: { y0: number, y1: number }): Rect
		local t0 = t.AbsolutePosition.Y
		local th = t.AbsoluteSize.Y
		if th <= 0 then
			return rect
		end
		local a = math.max(t0, win.y0)
		local b = math.min(t0 + th, win.y1)
		if b <= a or (a <= t0 and b >= t0 + th) then
			return rect
		end
		local k = rect.Height / th
		return Rect.new(Vector2.new(rect.Min.X, rect.Min.Y + (a - t0) * k), Vector2.new(rect.Max.X, rect.Min.Y + (b - t0) * k))
	end

	local function tick(dt: number)
		if destroyed then
			return
		end
		resolveAcc += dt
		if dirty or resolveAcc >= RESOLVE_INTERVAL then
			resolve()
		end
		if mode == "ring" and target then
			local visible, window, note = scrollCheck(target)
			local rect = if visible then app.Hints.rect(target) else nil
			if rect and rect.Width > 0 and rect.Height > 0 then
				if window then
					rect = clipToWindow(rect, target, window)
				end
				setScrollNote(nil)
				showRing(true)
				layoutRing(rect, dt)
				return
			end
			-- target scrolled away / hidden: step aside until the next resolve finds it again
			cur.valid = false
			if note then
				-- scrolled out of sight inside its list: no ring, but say where it is
				setScrollNote(note)
				showRing(false)
				layoutDock()
				return
			end
		end
		setScrollNote(nil)
		showRing(false)
		if mode == "dock" then
			layoutDock()
		else
			showBubble(false)
		end
	end

	---------------------------------------------------------------------------------------------- signals
	maid:add(app.player:GetAttributeChangedSignal(PAUSE_ATTR):Connect(function()
		if not paused() then
			attentionUntil = os.clock() + DOCK_SECONDS
			stepChangedAt = os.clock() - SHOW_DELAY
		end
		replan(app.State.get())
	end))
	maid:add(app.Screens.changed:connect(function(_what: string, _id: string)
		dirty = true
	end))
	maid:add(app.Net.finished:connect(function()
		dirty = true
	end))

	local function update(state: any, _changed: AppTypes.Slices?)
		if destroyed or type(state) ~= "table" then
			return
		end
		replan(state)
	end

	return {
		root = root,
		update = update,
		onOpen = function(_params: any)
			dirty = true
			cur.valid = false
		end,
		onClose = function()
			clearBeacon()
			showRing(false)
			showBubble(false)
		end,
		tick = tick,
		defaultFocus = function(): GuiObject?
			return nil
		end,
		destroy = function()
			destroyed = true
			clearBeacon()
			if stopPulse then
				stopPulse()
				stopPulse = nil
			end
			maid:destroy()
			root:Destroy()
		end,
	}
end

return Screen
