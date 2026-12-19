--!strict
-- HudRail (G9b, internal): the side rail of screen / custom buttons and the "More" drawer
-- (design/specs/G9b_App.md §7.1). Buttons are named Button_<id> and carry HintId Hud.<id>; the More button is
-- Hud.More. Layout: 1 column, 2 columns, or 2 columns with 2*rows-1 buttons plus More (AppLogic.railLayout).

local AppLogic = require(script.Parent.AppLogic)
local UiBits = require(script.Parent.UiBits)

local Pins = require(script.Parent.RanchPins)
local HudRail = {}

export type ButtonData = {
	id: string,
	icon: string,
	title: string,
	shortTitle: string?,
	order: number,
	badge: (number | boolean)?,
	isNew: boolean,
	onActivated: () -> (),
}

type View = {
	id: string,
	tile: boolean,
	button: TextButton,
	badge: TextLabel,
	newTag: TextLabel,
	stopPulse: () -> (),
	data: ButtonData,
}

export type Rail = {
	frame: Frame,
	width: () -> number,
	setButtons: (list: { ButtonData }) -> (),
	setOpen: (id: string?) -> (),
	layout: (compact: boolean, top: number, height: number, left: number) -> (),
	resolve: (id: string) -> GuiObject?,
	reveal: (id: string) -> boolean,
	drawerOpen: () -> boolean,
	openDrawer: () -> (),
	closeDrawer: () -> (),
	toggleDrawer: () -> (),
	firstButton: () -> GuiObject?,
	popIn: (id: string) -> (),
	onLayoutChanged: (fn: () -> ()) -> (),
}

local function makeButton(app: any, theme: any, parent: Instance, id: string, tile: boolean): View
	local name = if tile then "Tile_" .. id else "Button_" .. id
	local button = UiBits.new("TextButton", {
		Name = name,
		Text = "",
		AutoButtonColor = true,
		BackgroundColor3 = UiBits.color(theme, "paper"),
		BackgroundTransparency = 0.04,
		Size = UDim2.fromOffset(56, 56),
		Selectable = true,
		Parent = parent,
	}) :: TextButton
	button:SetAttribute("HintId", "Hud." .. id)
	UiBits.corner(button, 14)
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90
	gradient.Color = ColorSequence.new(Color3.fromRGB(255,255,255), Pins.color(id))
	gradient.Parent = button
	local stroke = UiBits.stroke(button, UiBits.color(theme, "ink"), 1.5, 0.75)
	stroke.Name = "Edge"
	UiBits.label(theme, {
		Name = "Icon",
		Text = "",
		TextSize = 29,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 4),
		Size = UDim2.new(1, 0, 0.58, 0),
		TextScaled = false,
		Parent = button,
	})
	local holder = button:FindFirstChild("Icon") :: TextLabel
	Pins.draw(holder, id)
	local lip = UiBits.new("Frame", {
		Name = "Lip", BackgroundColor3 = Color3.fromRGB(64,29,47), BackgroundTransparency = 0.76,
		Size = UDim2.new(1,-10,0,4), Position = UDim2.new(0,5,1,-5), BorderSizePixel = 0, Parent = button,
	})
	UiBits.corner(lip, 4)
	-- Rail buttons show AppLogic.railLabel (short, never truncated: scaled down to 7 dp at worst); drawer
	-- tiles have room for the full title.
	local titleLabel = UiBits.label(theme, {
		Name = "Title",
		style = "heavy",
		Text = "",
		TextSize = 10,
		TextScaled = not tile,
		TextTruncate = Enum.TextTruncate.AtEnd,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -3),
		Size = UDim2.new(1, -4, 0.32, 0),
		Parent = button,
	})
	if not tile then
		UiBits.new("UITextSizeConstraint", { MaxTextSize = 13, MinTextSize = 7, Parent = titleLabel })
	end
	local badge = UiBits.label(theme, {
		Name = "Badge",
		style = "bold",
		Text = "",
		TextSize = 11,
		TextColor3 = UiBits.color(theme, "white"),
		BackgroundTransparency = 0,
		BackgroundColor3 = UiBits.color(theme, "vermilion"),
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 4, 0, -4),
		Size = UDim2.fromOffset(20, 20),
		Visible = false,
		ZIndex = 3,
		Parent = button,
	})
	UiBits.corner(badge, 10)
	local newTag = UiBits.label(theme, {
		Name = "New",
		style = "heavy",
		Text = "NEW",
		TextSize = 9,
		TextColor3 = UiBits.color(theme, "white"),
		BackgroundTransparency = 0,
		BackgroundColor3 = UiBits.color(theme, "vermilion"),
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.fromOffset(-4, -4),
		Size = UDim2.fromOffset(30, 14),
		Visible = false,
		ZIndex = 3,
		Parent = button,
	})
	UiBits.corner(newTag, 5)
	return {
		id = id,
		tile = tile,
		button = button,
		badge = badge,
		newTag = newTag,
		stopPulse = function() end,
		data = { id = id, icon = "", title = "", order = 0, isNew = false, onActivated = function() end },
	}
end

local function applyBadge(view: View, value: (number | boolean)?)
	local text = AppLogic.badgeText(value)
	if text == nil then
		view.badge.Visible = false
		return
	end
	view.badge.Visible = true
	view.badge.Text = text
	view.badge.Size = if text == "" then UDim2.fromOffset(12, 12) else UDim2.fromOffset(if #text > 1 then 24 else 20, 20)
end

function HudRail.new(app: any, parent: Frame, drawerParent: Frame): Rail
	local theme = app.Theme
	local compact = false
	local railHeight = 300
	local buttons: { [string]: View } = {}
	local tiles: { [string]: View } = {}
	local ordered: { ButtonData } = {}
	local shownIds: { [string]: boolean } = {}
	local openId: string? = nil
	local currentWidth = 68
	local layoutListeners: { () -> () } = {}

	local frame = UiBits.new("Frame", {
		Name = "Rail",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(8, 56),
		Size = UDim2.fromOffset(68, 300),
		Parent = parent,
	}) :: Frame
	frame:SetAttribute("HintId", "Hud.Rail")

	local moreView = makeButton(app, theme, frame, "More", false)
	moreView.button.Name = "Button_More"
	;(moreView.button:FindFirstChild("Icon") :: TextLabel).Text = ""
	for i = -1, 1 do
		local line = UiBits.new("Frame", {
			Name = "MenuLine", Size = UDim2.fromOffset(22, 3),
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.35, i * 7),
			BackgroundColor3 = UiBits.color(theme, "ink"), BorderSizePixel = 0, Parent = moreView.button,
		})
		UiBits.corner(line, 2)
	end
	;(moreView.button:FindFirstChild("Title") :: TextLabel).Text = "More"
	moreView.button.Visible = false

	---------------------------------------------------------------------------------------- drawer
	local drawerScrim = UiBits.new("TextButton", {
		Name = "DrawerScrim",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = UiBits.color(theme, "ink"),
		BackgroundTransparency = 0.65,
		Position = UDim2.fromOffset(-600, -600),
		Size = UDim2.new(1, 1200, 1, 1200),
		Visible = false,
		ZIndex = 40,
		Selectable = false,
		Parent = drawerParent,
	}) :: TextButton
	local drawer = UiBits.new("Frame", {
		Name = "MoreDrawer",
		BackgroundColor3 = UiBits.color(theme, "paperLight"),
		Position = UDim2.fromOffset(84, 56),
		Size = UDim2.fromOffset(340, 300),
		Visible = false,
		ZIndex = 41,
		Parent = drawerParent,
	}) :: Frame
	UiBits.corner(drawer, 14)
	UiBits.stroke(drawer, UiBits.color(theme, "ink"), 1.5, 0.6)
	UiBits.label(theme, {
		Name = "Heading",
		style = "display",
		Text = "All menus",
		TextSize = 18,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(14, 8),
		Size = UDim2.new(1, -28, 0, 26),
		ZIndex = 42,
		Parent = drawer,
	})
	local grid = UiBits.new("ScrollingFrame", {
		Name = "Tiles",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 40),
		Size = UDim2.new(1, -20, 1, -50),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 6,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ZIndex = 42,
		Parent = drawer,
	}) :: ScrollingFrame
	local gridLayout = UiBits.new("UIGridLayout", {
		CellSize = UDim2.fromOffset(96, 76),
		CellPadding = UDim2.fromOffset(8, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = grid,
	}) :: UIGridLayout
	UiBits.padding(grid, 6, 6, 6, 6)

	local function drawerOpen(): boolean
		return drawer.Visible
	end

	local function closeDrawer()
		if not drawer.Visible then
			return
		end
		drawer.Visible = false
		drawerScrim.Visible = false
		app.Sound.play("ui.close")
	end

	local function sizeDrawer()
		local vp = app.Device.viewport()
		local cols = math.clamp(math.floor((vp.X - currentWidth - 48) / 104), 2, 5)
		local count = #ordered
		local rows = math.max(1, math.ceil(count / cols))
		local w = cols * 104 + 32
		local h = math.min(rows * 84 + 64, math.max(160, vp.Y - 80))
		drawer.Size = UDim2.fromOffset(w, h)
		local x = math.max(4,math.min(frame.Position.X.Offset+currentWidth+8,vp.X-w-4))
		local y = math.max(4,math.min(frame.Position.Y.Offset,vp.Y-h-4))
		drawer.Position = UDim2.fromOffset(x,y)
		gridLayout.CellSize = UDim2.fromOffset(96, 76)
	end

	local function openDrawer()
		if drawer.Visible then
			return
		end
		sizeDrawer()
		drawer.Visible = true
		drawerScrim.Visible = true
		app.Sound.play("ui.open")
		if app.Input.mode() == "gamepad" then
			for _, data in ordered do
				local tile = tiles[data.id]
				if tile then
					app.Input.focus(tile.button)
					break
				end
			end
		end
	end

	local function toggleDrawer()
		if drawer.Visible then
			closeDrawer()
		else
			openDrawer()
		end
	end

	drawerScrim.Activated:Connect(closeDrawer)
	moreView.button.Activated:Connect(toggleDrawer)

	---------------------------------------------------------------------------------------- views
	local function fill(view: View, data: ButtonData)
		view.data = data
		local icon = view.button:FindFirstChild("Icon") :: TextLabel?
		local title = view.button:FindFirstChild("Title") :: TextLabel?
		if icon then
			icon.Text = if icon:FindFirstChild("Enamel") then "" else AppLogic.safeText(data.icon)
		end
		if title then
			title.Text = if view.tile then AppLogic.safeText(data.title) else AppLogic.railLabel(data.title, data.shortTitle)
		end
		applyBadge(view, data.badge)
		local wasNew = view.newTag.Visible
		view.newTag.Visible = data.isNew
		if data.isNew and not wasNew then
			view.stopPulse()
			view.stopPulse = UiBits.pulse(view.newTag, app.Fx.reducedMotion())
		elseif not data.isNew and wasNew then
			view.stopPulse()
			view.stopPulse = function() end
		end
	end

	local function highlight(view: View, on: boolean)
		local edge = view.button:FindFirstChild("Edge") :: UIStroke?
		if edge then
			edge.Color = if on then UiBits.color(theme, "vermilion") else UiBits.color(theme, "ink")
			edge.Thickness = if on then 3.5 else 2.4
			edge.Transparency = if on then 0 else 0.19
		end
		view.button.BackgroundColor3 = if on then UiBits.color(theme, "paperLight") else UiBits.color(theme, "paper")
	end

	local function ensure(map: { [string]: View }, id: string, tile: boolean): View
		local view = map[id]
		if view == nil then
			view = makeButton(app, theme, if tile then grid else frame, id, tile)
			local captured = view
			view.button.Activated:Connect(function()
				local glyph = captured.button:FindFirstChild("Icon")
				if glyph and glyph:IsA("GuiObject") then app.Fx.pop(glyph, { scale = 1.22, seconds = 0.2 }) end
				if tile then
					closeDrawer()
				end
				local ok, err = xpcall(captured.data.onActivated, debug.traceback)
				if not ok then
					warn("[App] HUD button failed: " .. tostring(err))
				end
			end)
			map[id] = view
		end
		return view
	end

	local function relayout()
		local n = #ordered
		local button = if compact then 48 else 62
		local gap = if compact then 4 else 6
		local l = AppLogic.railLayout(n, math.min(railHeight, 4*button+3*gap), button, gap)
		local cols = if n == 0 then 1 else l.columns
		currentWidth = if cols == 1 then (if compact then 54 else 68) else (if compact then 104 else 130)
		local inner = button
		local pad = math.floor(((if cols == 1 then currentWidth else currentWidth / 2) - inner) / 2)
		frame.Size = UDim2.fromOffset(currentWidth, railHeight)
		table.clear(shownIds)
		local slot = 0
		local hiddenBadge = false
		local hiddenNew = false
		for i, data in ordered do
			local view = buttons[data.id]
			if view then
				if i <= l.shown then
					slot += 1
					local col = if cols == 1 then 0 else (slot - 1) % 2
					local rowIndex = if cols == 1 then slot - 1 else (slot - 1) // 2
					view.button.Visible = true
					view.button.Size = UDim2.fromOffset(inner, inner)
					view.button.Position = UDim2.fromOffset(col * (currentWidth / 2) + pad, rowIndex * (button + gap))
					shownIds[data.id] = true
				else
					view.button.Visible = false
					if AppLogic.badgeText(data.badge) ~= nil then
						hiddenBadge = true
					end
					if data.isNew then
						hiddenNew = true
					end
				end
			end
		end
		moreView.button.Visible = l.more
		if l.more then
			slot += 1
			local col = (slot - 1) % 2
			local rowIndex = (slot - 1) // 2
			moreView.button.Size = UDim2.fromOffset(inner, inner)
			moreView.button.Position = UDim2.fromOffset(col * (currentWidth / 2) + pad, rowIndex * (button + gap))
			applyBadge(moreView, if hiddenBadge then true else nil)
			local wasNew = moreView.newTag.Visible
			moreView.newTag.Visible = hiddenNew
			if hiddenNew and not wasNew then
				moreView.stopPulse = UiBits.pulse(moreView.newTag, app.Fx.reducedMotion())
			elseif not hiddenNew and wasNew then
				moreView.stopPulse()
				moreView.stopPulse = function() end
			end
		else
			closeDrawer()
		end
		for _, view in buttons do
			local title = view.button:FindFirstChild("Title") :: TextLabel?
			if title then
				title.Visible = not compact
			end
			local icon = view.button:FindFirstChild("Icon") :: TextLabel?
			if icon then
				icon.TextSize = if compact then 22 else 24
				icon.Size = if compact then UDim2.new(1, 0, 1, -8) else UDim2.new(1, 0, 0.58, 0)
			end
		end
		if drawer.Visible then
			sizeDrawer()
		end
		for _, fn in layoutListeners do
			task.spawn(fn)
		end
	end

	local function setButtons(list: { ButtonData })
		local sorted = table.clone(list)
		table.sort(sorted, AppLogic.screenLess)
		ordered = sorted
		local keep: { [string]: boolean } = {}
		for i, data in sorted do
			keep[data.id] = true
			local view = ensure(buttons, data.id, false)
			fill(view, data)
			highlight(view, openId == data.id)
			local tile = ensure(tiles, data.id, true)
			fill(tile, data)
			tile.button.LayoutOrder = i
			tile.button.Size = UDim2.fromOffset(96, 76)
			highlight(tile, openId == data.id)
		end
		for id, view in buttons do
			if not keep[id] then
				view.stopPulse()
				view.button:Destroy()
				buttons[id] = nil
			end
		end
		for id, view in tiles do
			if not keep[id] then
				view.stopPulse()
				view.button:Destroy()
				tiles[id] = nil
			end
		end
		relayout()
	end

	local function setOpen(id: string?)
		openId = id
		for bid, view in buttons do
			highlight(view, bid == id)
		end
		for bid, view in tiles do
			highlight(view, bid == id)
		end
	end

	local function layout(isCompact: boolean, top: number, height: number, left: number)
		compact = isCompact
		railHeight = math.max(60, height)
		frame.Position = UDim2.fromOffset(left, top)
		relayout()
	end

	local function resolve(id: string): GuiObject?
		if drawer.Visible then
			local tile = tiles[id]
			if tile then
				return tile.button
			end
		end
		local view = buttons[id]
		if view == nil then
			return nil
		end
		if shownIds[id] then
			return view.button
		end
		if moreView.button.Visible then
			return moreView.button
		end
		return nil
	end

	local function reveal(id: string): boolean
		if buttons[id] == nil then
			return false
		end
		if shownIds[id] then
			closeDrawer()
			return true
		end
		openDrawer()
		return true
	end

	local function firstButton(): GuiObject?
		for _, data in ordered do
			if shownIds[data.id] then
				return buttons[data.id].button
			end
		end
		return if moreView.button.Visible then moreView.button else nil
	end

	local function popIn(id: string)
		local view = buttons[id]
		if view and view.button.Visible then
			app.Fx.pop(view.button, { scale = 1.25, seconds = 0.35 })
		end
	end

	return {
		frame = frame,
		width = function(): number
			return currentWidth
		end,
		setButtons = setButtons,
		setOpen = setOpen,
		layout = layout,
		resolve = resolve,
		reveal = reveal,
		drawerOpen = drawerOpen,
		openDrawer = openDrawer,
		closeDrawer = closeDrawer,
		toggleDrawer = toggleDrawer,
		firstButton = firstButton,
		popIn = popIn,
		onLayoutChanged = function(fn: () -> ())
			table.insert(layoutListeners, fn)
		end,
	}
end

return HudRail
