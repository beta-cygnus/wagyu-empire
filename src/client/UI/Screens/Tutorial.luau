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
--   * never catches input (only the bubble's small ✕ button is clickable) and steps aside while the player
--     is busy elsewhere: an unrelated window, a ceremony, or a dialog is open, or the target is off-screen;
--   * can be hidden with ✕ and resumed from the Quests screen (LocalPlayer attribute WE_TutorialPaused).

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
}

local PAUSE_ATTR = "WE_TutorialPaused"
local RESOLVE_INTERVAL = 0.2 -- seconds between Hints.find scans
local DOCK_SECONDS = 10 -- how long the docked bubble stays when the target cannot be pointed at
local SHOW_DELAY = 0.6 -- grace after a step change before pointing (claims and patches settle)
local BUBBLE_WIDTH = 270
local ARROW_GAP = 26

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
	["Market.Sell"] = { "Market.List" }, -- only while a finisher / finished cow is in the herd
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
	slices = { "quests", "derived", "unlocks" },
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
	for _, c in { stepLabel, titleLabel, textLabel, hideButton } do
		maid:add(c)
	end
	makeInputTransparent(bubble.instance)

	---------------------------------------------------------------------------------------------- model
	local plan: Plan = { active = false, questId = nil, ready = false, title = "", text = "", step = "", hint = nil }
	local stepChangedAt = os.clock()
	local attentionUntil = os.clock() + DOCK_SECONDS
	local revealedFor: string? = nil

	local target: GuiObject? = nil
	local targetIsHud = false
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
			dirty = true
			return
		end
		local quest = defs.quests[entry.questId]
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
		textLabel.setText(plan.text)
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

	local function overlaps(ax: number, ay: number, aw: number, ah: number, r: Rect): boolean
		return ax < r.Max.X and ax + aw > r.Min.X and ay < r.Max.Y and ay + ah > r.Min.Y
	end

	local function showRing(on: boolean)
		ring.Visible = on
		glow.Visible = on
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
		local w = math.max(rect.Width + 14, 52)
		local h = math.max(rect.Height + 14, 52)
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

		local placement = if cur.cx < W * 0.22 and rect.Height < 160 then "right" elseif cur.cy < H * 0.55 then "below" else "above"
		local bob = if reduced then 0 else math.sin(os.clock() * 4) * 5
		local ax, ay, rot
		if placement == "right" then
			ax, ay, rot = cur.cx + cur.w / 2 + ARROW_GAP + bob, cur.cy, 90
		elseif placement == "below" then
			ax, ay, rot = cur.cx, cur.cy + cur.h / 2 + ARROW_GAP + bob, 180
		else
			ax, ay, rot = cur.cx, cur.cy - cur.h / 2 - ARROW_GAP - bob, 0
		end
		arrow.Position = UDim2.fromOffset(ax, ay)
		arrow.Rotation = rot
		setArrowColor(if plan.ready then Theme.Color.green else Theme.Color.vermilion)

		local bs = bubbleSize()
		local bx, by
		if placement == "right" then
			bx, by = ax + 22, cur.cy - bs.Y / 2
		elseif placement == "below" then
			bx, by = cur.cx - bs.X / 2, ay + 22
		else
			bx, by = cur.cx - bs.X / 2, ay - 22 - bs.Y
		end
		local minY = topReserve() + 8
		bx = math.clamp(bx, 8, math.max(8, W - bs.X - 8))
		by = math.clamp(by, minY, math.max(minY, H - bs.Y - 8))
		local covered = overlaps(bx, by, bs.X, bs.Y, rect)
		if covered and placement ~= "right" then
			-- try the other side of the target
			local alt = if placement == "below" then cur.cy - cur.h / 2 - ARROW_GAP - 22 - bs.Y else cur.cy + cur.h / 2 + ARROW_GAP + 22
			alt = math.clamp(alt, minY, math.max(minY, H - bs.Y - 8))
			if not overlaps(bx, alt, bs.X, bs.Y, rect) then
				by = alt
				covered = false
			end
		end
		bubble.instance.Position = UDim2.fromOffset(bx, by)
		showBubble(not covered)
	end

	local function layoutDock()
		local size = rootSize()
		local bs = bubbleSize()
		local bx = math.max(8, size.X / 2 - bs.X / 2)
		local by = math.max(8, size.Y - bs.Y - 44)
		bubble.instance.Position = UDim2.fromOffset(bx, by)
		showBubble(true)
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
			local rect = app.Hints.rect(target)
			if rect and rect.Width > 0 and rect.Height > 0 then
				showRing(true)
				layoutRing(rect, dt)
				return
			end
			-- target scrolled away / hidden: step aside until the next resolve finds it again
			cur.valid = false
		end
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
