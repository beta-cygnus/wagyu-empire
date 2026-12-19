--!strict
-- Surface (G9a): Panel, Card, Label, IconLabel, Badge, Pill, Divider.

local Base = require(script.Parent.Base)
local Env = require(script.Parent.Env)
local Tween = require(script.Parent.Tween)
local Theme = require(script.Parent.Parent.Theme)

local Surface = {}

local C = Theme.Color

---------------------------------------------------------------------------------------------- Panel
-- Panel(props) → { instance, surface, content, setTone, setHighlighted, setVisible, destroy }
--   props: CommonProps + tone ("paper"), elevation (0..3, default 1), radius, padding (number | table,
--   default Space.lg), layout ("vertical" | "horizontal"), gap, align, valign, stroke (default true),
--   clip, autoSize ("x" | "y" | "xy"), transparency (0), button (true → surface is a TextButton)
function Surface.Panel(props: any?): any
	local p = props or {}
	local tone = Theme.tone(p.tone or "paper")
	local elevation = math.clamp(math.floor(p.elevation or 1), 0, 3)
	local radius = p.radius or Theme.Radius.lg
	local autoSize: Enum.AutomaticSize = if p.autoSize == "y"
		then Enum.AutomaticSize.Y
		elseif p.autoSize == "x" then Enum.AutomaticSize.X
		elseif p.autoSize == "xy" then Enum.AutomaticSize.XY
		else Enum.AutomaticSize.None

	local surface: GuiObject
	if p.button then
		local b = Instance.new("TextButton")
		b.Text = ""
		b.AutoButtonColor = false
		surface = b
	else
		surface = Instance.new("Frame")
	end
	surface.Name = "Surface"
	surface.BorderSizePixel = 0
	surface.BackgroundColor3 = tone.bg
	surface.BackgroundTransparency = p.transparency or 0
	surface.ClipsDescendants = p.clip == true
	surface.AutomaticSize = autoSize
	Base.corner(surface, radius)
	local stroke: UIStroke? = nil
	if p.stroke ~= false then
		stroke = Base.stroke(surface, tone.stroke, Theme.Stroke.hairline.thickness, Theme.Stroke.hairline.transparency)
	end
	if p.padding ~= false then
		Base.padding(surface, p.padding or Theme.Space.lg)
	end
	if p.layout then
		Base.list(surface, p.layout, p.gap, p.align, p.valign)
	end

	local root: GuiObject
	if elevation > 0 then
		local e = Theme.Elevation[elevation]
		local container = Base.frame()
		container.Name = p.name or "Panel"
		container.AutomaticSize = autoSize
		container.Size = if autoSize == Enum.AutomaticSize.None then UDim2.fromScale(1, 1) else UDim2.fromScale(1, 0)
		local shadow = Instance.new("Frame")
		shadow.Name = "Shadow"
		shadow.BorderSizePixel = 0
		shadow.BackgroundColor3 = C.shadow
		shadow.BackgroundTransparency = e.transparency
		shadow.Size = UDim2.fromScale(1, 1)
		shadow.Position = UDim2.fromOffset(0, e.offset)
		Base.corner(shadow, radius)
		shadow.Parent = container
		surface.Size = if autoSize == Enum.AutomaticSize.None then UDim2.fromScale(1, 1) else UDim2.fromScale(1, 0)
		surface.Parent = container
		root = container
	else
		surface.Name = p.name or "Panel"
		surface.Size = if autoSize == Enum.AutomaticSize.None then UDim2.fromScale(1, 1) else UDim2.fromScale(1, 0)
		root = surface
	end
	Base.applyCommon(root, p)
	if p.zIndex then
		surface.ZIndex = p.zIndex
	end

	local self: any = { instance = root, surface = surface, content = surface }
	local currentTone = p.tone or "paper"
	local highlighted = false

	function self.setTone(name: string)
		currentTone = name
		local t = Theme.tone(name)
		Tween.color(surface, { BackgroundColor3 = t.bg })
		if stroke and not highlighted then
			stroke.Color = t.stroke
		end
	end

	-- Gold (or given colour) emphasis ring — selection, "ready to claim", tutorial focus.
	function self.setHighlighted(on: boolean, color: Color3?)
		highlighted = on
		if stroke == nil then
			stroke = Base.stroke(surface, C.paperEdge, Theme.Stroke.hairline.thickness, Theme.Stroke.hairline.transparency)
		end
		local s = stroke :: UIStroke
		if on then
			s.Color = color or C.gold
			s.Thickness = Theme.Stroke.strong.thickness + 0.5
			s.Transparency = 0
		else
			s.Color = Theme.tone(currentTone).stroke
			s.Thickness = Theme.Stroke.hairline.thickness
			s.Transparency = Theme.Stroke.hairline.transparency
		end
	end

	function self.setVisible(v: boolean)
		root.Visible = v
	end

	function self.destroy()
		root:Destroy()
	end

	Base.mount(root, p)
	return self
end

---------------------------------------------------------------------------------------------- Label
-- Label(props) → { instance, setText, setColor, setStyle, setVisible, destroy }
--   props: CommonProps + text, style ("body"), color, align ("left"|"center"|"right"), valign,
--   autoSize ("x"|"y"|"xy"), wrap, rich, minSize, autoShrink (default true for fixed boxes)
function Surface.Label(props: any?): any
	local p = props or {}
	local label = Base.text(p.text, p.style, p)
	label.Name = p.name or "Label"
	Base.applyCommon(label, p)
	local self: any = { instance = label }

	function self.setText(text: string)
		label.Text = text
	end
	function self.setColor(color: Color3)
		label.TextColor3 = color
	end
	function self.setStyle(styleName: string, color: Color3?)
		local s = Theme.text(styleName)
		label.Font = s.font
		label.TextSize = s.size
		label.TextColor3 = color or s.color
		local c = label:FindFirstChildOfClass("UITextSizeConstraint")
		if c then
			c.MaxTextSize = s.size
			c.MinTextSize = math.min(s.minSize, s.size)
		end
	end
	function self.setVisible(v: boolean)
		label.Visible = v
	end
	function self.destroy()
		label:Destroy()
	end

	Base.mount(label, p)
	return self
end

------------------------------------------------------------------------------------------ IconLabel
-- IconLabel(props) → { instance, setIcon, setText, setColor, destroy }
--   props: CommonProps + icon (emoji), text, style ("body"), color, iconSize (style size + 4), gap (Space.xs)
--   Without props.size it sizes itself to its content (AutomaticSize X).
function Surface.IconLabel(props: any?): any
	local p = props or {}
	local s = Theme.text(p.style)
	local iconSize = p.iconSize or (s.size + 4)
	local height = math.max(iconSize, math.ceil(s.size * 1.35))
	local fixed = p.size ~= nil

	local row = Base.frame()
	row.Name = p.name or "IconLabel"
	row.Size = UDim2.new(0, 0, 0, height)
	if not fixed then
		row.AutomaticSize = Enum.AutomaticSize.X
	end
	local layout = Base.list(row, "horizontal", p.gap or Theme.Space.xs, if p.align == "center" then "center" elseif p.align == "right" then "end" else "start", "center")
	layout.VerticalAlignment = Enum.VerticalAlignment.Center

	local icon = Base.text(p.icon or "", nil, { align = "center", autoShrink = true })
	icon.Name = "Icon"
	icon.Size = UDim2.fromOffset(iconSize, iconSize)
	icon.TextSize = iconSize
	local iconConstraint = icon:FindFirstChildOfClass("UITextSizeConstraint")
	if iconConstraint then
		iconConstraint.MaxTextSize = iconSize
	end
	icon.TextColor3 = p.iconColor or p.color or s.color
	icon.LayoutOrder = 1
	icon.Visible = (p.icon or "") ~= ""
	icon.Parent = row

	local text: TextLabel
	if fixed then
		text = Base.text(p.text, p.style, { color = p.color, rich = p.rich })
		text.Size = UDim2.new(1, -(iconSize + (p.gap or Theme.Space.xs)), 1, 0)
		local flex = Instance.new("UIFlexItem")
		flex.FlexMode = Enum.UIFlexMode.Fill
		flex.Parent = text
	else
		text = Base.text(p.text, p.style, { color = p.color, rich = p.rich, autoSize = "x" })
		text.Size = UDim2.new(0, 0, 1, 0)
	end
	text.Name = "Text"
	text.LayoutOrder = 2
	text.Parent = row

	Base.applyCommon(row, p)
	local self: any = { instance = row, icon = icon, label = text }

	function self.setIcon(value: string?)
		icon.Text = value or ""
		icon.Visible = (value or "") ~= ""
	end
	function self.setText(value: string)
		text.Text = value
	end
	function self.setColor(color: Color3)
		text.TextColor3 = color
	end
	function self.destroy()
		row:Destroy()
	end

	Base.mount(row, p)
	return self
end

---------------------------------------------------------------------------------------------- Badge
-- Badge(props) → { instance, setValue, destroy }
--   props: CommonProps + value (number | boolean | nil), tone ("vermilion"), max (9 → "9+"),
--   corner (default true: pinned to the parent's top-right corner)
function Surface.Badge(props: any?): any
	local p = props or {}
	local tone = Theme.tone(p.tone or "vermilion")
	local max = p.max or 9
	local size = Theme.Size.badge

	local badge = Instance.new("Frame")
	badge.Name = p.name or "Badge"
	badge.BorderSizePixel = 0
	badge.BackgroundColor3 = tone.bg
	badge.AutomaticSize = Enum.AutomaticSize.X
	badge.Size = UDim2.fromOffset(size, size)
	badge.ZIndex = (p.zIndex or 1) + 5
	if p.corner ~= false then
		badge.AnchorPoint = Vector2.new(0.5, 0.5)
		badge.Position = UDim2.new(1, -4, 0, 4)
	end
	Base.corner(badge, Theme.Radius.pill)
	Base.stroke(badge, C.paperLight, 2, 0)
	local badgePadding = Base.padding(badge, { x = 5 })
	Base.sizeConstraint(badge, Vector2.new(size, size), Vector2.new(48, size))

	local text = Base.text("", "micro", { color = tone.fg, align = "center", autoShrink = false })
	text.Size = UDim2.fromScale(0, 1)
	text.AutomaticSize = Enum.AutomaticSize.X
	text.TextSize = 11
	text.ZIndex = badge.ZIndex
	text.Parent = badge
	local layout = Base.list(badge, "horizontal", 0, "center", "center")
	layout.VerticalAlignment = Enum.VerticalAlignment.Center

	Base.applyCommon(badge, p)
	if p.zIndex then
		badge.ZIndex = p.zIndex + 5
		text.ZIndex = badge.ZIndex
	end

	local self: any = { instance = badge }
	local last: any = nil

	function self.setValue(value: any)
		local shown = value ~= nil and value ~= false and value ~= 0
		badge.Visible = shown
		if not shown then
			last = value
			return
		end
		if value == true or type(value) ~= "number" then
			text.Text = ""
			badge.AutomaticSize = Enum.AutomaticSize.None
			badge.Size = UDim2.fromOffset(10, 10)
			badgePadding.PaddingLeft = UDim.new(0, 0)
			badgePadding.PaddingRight = UDim.new(0, 0)
			local constraint = badge:FindFirstChildOfClass("UISizeConstraint")
			if constraint then
				constraint.MinSize = Vector2.new(10, 10)
				constraint.MaxSize = Vector2.new(10, 10)
			end
		else
			badge.AutomaticSize = Enum.AutomaticSize.X
			badgePadding.PaddingLeft = UDim.new(0, 5)
			badgePadding.PaddingRight = UDim.new(0, 5)
			local constraint = badge:FindFirstChildOfClass("UISizeConstraint")
			if constraint then
				constraint.MinSize = Vector2.new(size, size)
				constraint.MaxSize = Vector2.new(48, size)
			end
			badge.Size = UDim2.fromOffset(size, size)
			local n = math.floor(value)
			text.Text = if n > max then tostring(max) .. "+" else tostring(n)
			if type(last) == "number" and n > last then
				Tween.pop(badge, 1.25)
			end
		end
		last = value
	end

	function self.destroy()
		badge:Destroy()
	end

	self.setValue(p.value)
	Base.mount(badge, p)
	return self
end

----------------------------------------------------------------------------------------------- Pill
-- Pill(props) → { instance, setText, setIcon, setTone, setColor, destroy }
--   props: CommonProps + text, icon, tone ("neutral"), color (solid background override, e.g. a grade
--   colour; text colour is picked for contrast), small (22 dp instead of 26 dp)
function Surface.Pill(props: any?): any
	local p = props or {}
	local height = if p.small then 22 else 26

	local pill = Instance.new("Frame")
	pill.Name = p.name or "Pill"
	pill.BorderSizePixel = 0
	pill.Size = UDim2.fromOffset(0, height)
	pill.AutomaticSize = Enum.AutomaticSize.X
	Base.corner(pill, Theme.Radius.pill)
	local stroke = Base.stroke(pill, C.paperEdge, 1, 0.2)
	Base.padding(pill, { x = if p.small then 8 else 10 })
	local layout = Base.list(pill, "horizontal", 4, "center", "center")
	layout.VerticalAlignment = Enum.VerticalAlignment.Center

	local icon = Base.text(p.icon or "", "caption", { autoSize = "x", align = "center" })
	icon.Name = "Icon"
	icon.Size = UDim2.new(0, 0, 1, 0)
	icon.LayoutOrder = 1
	icon.Visible = (p.icon or "") ~= ""
	icon.Parent = pill

	local text = Base.text(p.text or "", if p.small then "micro" else "caption", { autoSize = "x" })
	text.Name = "Text"
	text.Font = Theme.Font.bold
	text.Size = UDim2.new(0, 0, 1, 0)
	text.LayoutOrder = 2
	text.Parent = pill

	local function paint(toneName: string?, color: Color3?)
		if color then
			pill.BackgroundColor3 = color
			stroke.Color = Theme.mix(color, C.ink, 0.25)
			local fg = Theme.contrastText(color)
			text.TextColor3 = fg
			icon.TextColor3 = fg
		else
			local t = Theme.tone(toneName or "neutral")
			pill.BackgroundColor3 = t.bg
			stroke.Color = t.stroke
			text.TextColor3 = t.fg
			icon.TextColor3 = t.fg
		end
	end
	paint(p.tone, p.color)

	Base.applyCommon(pill, p)
	local self: any = { instance = pill }

	function self.setText(value: string)
		text.Text = value
	end
	function self.setIcon(value: string?)
		icon.Text = value or ""
		icon.Visible = (value or "") ~= ""
	end
	function self.setTone(toneName: string)
		paint(toneName, nil)
	end
	function self.setColor(color: Color3)
		paint(nil, color)
	end
	function self.destroy()
		pill:Destroy()
	end

	Base.mount(pill, p)
	return self
end

-------------------------------------------------------------------------------------------- Divider
-- Divider(props) → { instance, destroy }   props: CommonProps + vertical, color, inset (dp each side)
function Surface.Divider(props: any?): any
	local p = props or {}
	local inset = p.inset or 0
	local line = Instance.new("Frame")
	line.Name = p.name or "Divider"
	line.BorderSizePixel = 0
	line.BackgroundColor3 = p.color or C.ink
	line.BackgroundTransparency = if p.color then 0 else 0.85
	if p.vertical then
		line.Size = UDim2.new(0, 1, 1, -inset * 2)
	else
		line.Size = UDim2.new(1, -inset * 2, 0, 1)
	end
	Base.applyCommon(line, p)
	local self: any = { instance = line }
	function self.destroy()
		line:Destroy()
	end
	Base.mount(line, p)
	return self
end

----------------------------------------------------------------------------------------------- Card
-- Card(props) → { instance, content, header, trailing, setTitle, setSubtitle, setIcon, setAccent,
--                 setSelected, setDisabled, setOnActivated, destroy }
--   props: CommonProps + title, subtitle, icon, accent (Color3 strip on the left, e.g. grade colour),
--   tone ("paperLight"), elevation (1), padding (Space.md), gap (Space.sm), onActivated (makes the whole
--   card a button with hover / press feedback), selected, sound ("ui.click")
--   Default size: full width, height grows with content (AutomaticSize Y). `content` is the body below the
--   header (vertical list, gap). `trailing` is a right-aligned slot in the header for pills / buttons.
function Surface.Card(props: any?): any
	local p = props or {}
	local clickable = type(p.onActivated) == "function"
	local fixedSize = p.size ~= nil
	local panel = Surface.Panel({
		tone = p.tone or "paperLight",
		elevation = if p.elevation == nil then 1 else p.elevation,
		padding = false,
		autoSize = if fixedSize then nil else "y",
		button = clickable,
		clip = false,
		radius = p.radius,
		name = p.name or "Card",
	})
	local root: GuiObject = panel.instance
	local surface: GuiObject = panel.surface
	if not fixedSize then
		root.Size = UDim2.new(1, 0, 0, 0)
	end

	-- accent strip
	local accent = Instance.new("Frame")
	accent.Name = "Accent"
	accent.BorderSizePixel = 0
	accent.Size = UDim2.new(0, 4, 1, -16)
	accent.Position = UDim2.fromOffset(0, 8)
	accent.BackgroundColor3 = p.accent or C.gold
	accent.Visible = p.accent ~= nil
	Base.corner(accent, 2)
	accent.Parent = surface

	local inner = Base.frame()
	inner.Name = "Inner"
	inner.Size = if fixedSize then UDim2.fromScale(1, 1) else UDim2.fromScale(1, 0)
	inner.AutomaticSize = if fixedSize then Enum.AutomaticSize.None else Enum.AutomaticSize.Y
	local pad = p.padding or Theme.Space.md
	Base.padding(inner, { top = pad, bottom = pad, left = pad + (if p.accent then 6 else 0), right = pad })
	Base.list(inner, "vertical", p.gap or Theme.Space.sm)
	inner.Parent = surface

	-- header
	local header = Base.frame()
	header.Name = "Header"
	header.Size = UDim2.new(1, 0, 0, 0)
	header.AutomaticSize = Enum.AutomaticSize.Y
	header.LayoutOrder = 0
	local hl = Base.list(header, "horizontal", Theme.Space.sm, "start", "center")
	hl.VerticalAlignment = Enum.VerticalAlignment.Center
	header.Parent = inner

	local icon = Base.text(p.icon or "", nil, { align = "center" })
	icon.Name = "Icon"
	icon.Size = UDim2.fromOffset(32, 32)
	icon.TextSize = 26
	local ic = icon:FindFirstChildOfClass("UITextSizeConstraint")
	if ic then
		ic.MaxTextSize = 26
	end
	icon.LayoutOrder = 1
	icon.Visible = (p.icon or "") ~= ""
	icon.Parent = header

	local titles = Base.frame()
	titles.Name = "Titles"
	titles.Size = UDim2.new(0, 0, 0, 0)
	titles.AutomaticSize = Enum.AutomaticSize.Y
	titles.LayoutOrder = 2
	Base.list(titles, "vertical", 1)
	local flex = Instance.new("UIFlexItem")
	flex.FlexMode = Enum.UIFlexMode.Fill
	flex.Parent = titles
	titles.Parent = header

	local title = Base.text(p.title or "", "title")
	title.Name = "Title"
	if p.fitTitle then
		title.TextScaled = true
		local cap = title:FindFirstChildOfClass("UITextSizeConstraint") or Instance.new("UITextSizeConstraint")
		cap.MinTextSize, cap.MaxTextSize = 8, 18
		cap.Parent = title
	end
	title.LayoutOrder = 1
	title.Visible = (p.title or "") ~= ""
	title.Parent = titles
	local subtitle = Base.text(p.subtitle or "", "caption", { autoSize = "y" })
	subtitle.Name = "Subtitle"
	subtitle.Size = UDim2.new(1, 0, 0, 0)
	subtitle.LayoutOrder = 2
	subtitle.Visible = (p.subtitle or "") ~= ""
	subtitle.Parent = titles

	local trailing = Base.frame()
	trailing.Name = "Trailing"
	trailing.Size = UDim2.new(0, 0, 0, 32)
	trailing.AutomaticSize = Enum.AutomaticSize.X
	trailing.LayoutOrder = 3
	local tl = Base.list(trailing, "horizontal", Theme.Space.xs, "end", "center")
	tl.VerticalAlignment = Enum.VerticalAlignment.Center
	trailing.Parent = header

	header.Visible = title.Visible or icon.Visible or subtitle.Visible or p.trailing == true

	local body = Base.frame()
	body.Name = "Body"
	body.Size = UDim2.new(1, 0, 0, 0)
	body.AutomaticSize = Enum.AutomaticSize.Y
	body.LayoutOrder = 1
	Base.list(body, "vertical", p.gap or Theme.Space.sm)
	body.Parent = inner

	Base.applyCommon(root, p)
	local self: any = { instance = root, content = body, header = header, trailing = trailing, surface = surface }
	local onActivated = p.onActivated
	local disabled = false
	local hovering = false
	local baseTone = Theme.tone(p.tone or "paperLight")

	local function refreshHeader()
		header.Visible = title.Visible or icon.Visible or subtitle.Visible or #trailing:GetChildren() > 1
	end
	trailing.ChildAdded:Connect(refreshHeader)
	trailing.ChildRemoved:Connect(refreshHeader)

	function self.setTitle(text: string?)
		title.Text = text or ""
		title.Visible = (text or "") ~= ""
		refreshHeader()
	end
	function self.setSubtitle(text: string?)
		subtitle.Text = text or ""
		subtitle.Visible = (text or "") ~= ""
		refreshHeader()
	end
	function self.setIcon(text: string?)
		icon.Text = text or ""
		icon.Visible = (text or "") ~= ""
		refreshHeader()
	end
	function self.setAccent(color: Color3?)
		accent.Visible = color ~= nil
		if color then
			accent.BackgroundColor3 = color
		end
	end
	function self.setSelected(on: boolean)
		panel.setHighlighted(on)
	end
	function self.setDisabled(on: boolean)
		disabled = on
		surface.BackgroundTransparency = if on then 0.35 else 0
	end
	function self.setOnActivated(fn: any)
		onActivated = fn
	end
	function self.destroy()
		root:Destroy()
	end

	if clickable and surface:IsA("TextButton") then
		local button = surface :: TextButton
		Base.selectable(button)
		local scale = Tween.scaleOf(button)
		button.MouseEnter:Connect(function()
			hovering = true
			if not disabled then
				Tween.color(button, { BackgroundColor3 = baseTone.hover })
			end
		end)
		button.MouseLeave:Connect(function()
			hovering = false
			Tween.color(button, { BackgroundColor3 = baseTone.bg })
			Tween.to(scale, { Scale = 1 }, { duration = Theme.Motion.fast })
		end)
		button.SelectionGained:Connect(function()
			Tween.color(button, { BackgroundColor3 = baseTone.hover })
		end)
		button.SelectionLost:Connect(function()
			Tween.color(button, { BackgroundColor3 = baseTone.bg })
		end)
		button.MouseButton1Down:Connect(function()
			if not disabled then
				Tween.to(scale, { Scale = 0.98 }, { duration = Theme.Motion.instant })
			end
		end)
		button.MouseButton1Up:Connect(function()
			Tween.to(scale, { Scale = 1 }, { duration = Theme.Motion.base, style = Enum.EasingStyle.Back })
		end)
		button.Activated:Connect(function()
			if disabled or onActivated == nil then
				return
			end
			Env.sound(if p.sound == nil then "ui.click" else p.sound)
			Base.spawn(onActivated)
			if not hovering then
				Tween.color(button, { BackgroundColor3 = baseTone.bg })
			end
		end)
	end
	if p.selected then
		panel.setHighlighted(true)
	end

	Base.mount(root, p)
	return self
end

return Surface
