--!strict
-- Inputs (G9a): Tabs, Toggle, Slider, Stepper, Dropdown. All are touch-first (≥ 44 dp targets), selectable
-- for gamepad / keyboard, and play the App's ui.* sounds.

local GuiService = game:GetService("GuiService")
local UserInputService = game:GetService("UserInputService")

local Base = require(script.Parent.Base)
local ButtonModule = require(script.Parent.Button)
local Env = require(script.Parent.Env)
local KitMath = require(script.Parent.KitMath)
local Surface = require(script.Parent.Surface)
local Tooltip = require(script.Parent.Tooltip)
local Tween = require(script.Parent.Tween)
local Theme = require(script.Parent.Parent.Theme)

local Inputs = {}

local C = Theme.Color

------------------------------------------------------------------------------------------------ Tabs
-- Tabs(props) → { instance, setSelected(id, silent?), getSelected, setBadge(id, value), setItems(items),
--                 setDisabled(id, on, reason?), destroy }
--   props: CommonProps + items ({ { id, text, icon?, badge?, hint?, disabled?, disabledReason? } }),
--   selected (id; default first item), onChanged ((id) -> ()), variant ("segmented" | "underline"),
--   fill (default true: tabs share the width equally), sound ("ui.tab")
function Inputs.Tabs(props: any?): any
	local p = props or {}
	local underline = p.variant == "underline"
	local fill = p.fill ~= false
	local height = KitMath.tabsMinHeight(Theme.Size.tab, underline)

	local root = Instance.new("Frame")
	root.Name = p.name or "Tabs"
	root.BorderSizePixel = 0
	root.Size = UDim2.new(1, 0, 0, height)
	root.BackgroundColor3 = C.paperDark
	root.BackgroundTransparency = if underline then 1 else 0
	if not underline then
		Base.corner(root, Theme.Radius.md + 2)
		Base.stroke(root, C.paperEdge, 1, 0.4)
	end
	Base.selectionGroup(root)

	local thumb = Instance.new("Frame")
	thumb.Name = "Thumb"
	thumb.BorderSizePixel = 0
	thumb.ZIndex = 1
	if underline then
		thumb.BackgroundColor3 = C.vermilion
		Base.corner(thumb, 2)
	else
		thumb.BackgroundColor3 = C.paperLight
		Base.corner(thumb, Theme.Radius.md)
		Base.stroke(thumb, C.paperEdge, 1, 0.2)
	end
	thumb.Visible = false
	thumb.Parent = root

	local row = Base.frame()
	row.Name = "Row"
	row.ZIndex = 2
	if not underline then
		row.Size = UDim2.new(1, -6, 1, -6)
		row.Position = UDim2.fromOffset(3, 3)
	end
	local rowLayout = Base.list(row, "horizontal", if underline then Theme.Space.xs else 2, if fill then "center" else "start", "center")
	rowLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	row.Parent = root

	if underline then
		local base = Instance.new("Frame")
		base.Name = "Baseline"
		base.BorderSizePixel = 0
		base.BackgroundColor3 = C.ink
		base.BackgroundTransparency = 0.88
		base.Size = UDim2.new(1, 0, 0, 1)
		base.Position = UDim2.new(0, 0, 1, -1)
		base.Parent = root
	end

	type TabEntry = { item: any, button: TextButton, label: TextLabel, badge: any, disabled: boolean, reason: string? }
	local entries: {[string]: TabEntry} = {}
	local order: {string} = {}
	local selected: string? = nil
	local conns: {RBXScriptConnection} = {}
	-- minHeight: the smallest root height that keeps every tab a full 44 dp touch target (round F, E2).
	-- Screens that lay out a tab row should reserve this height.
	local self: any = { instance = root, minHeight = height }

	local function placeThumb(instant: boolean)
		local e = if selected then entries[selected :: string] else nil
		if e == nil or e.button.AbsoluteSize.X <= 0 then
			thumb.Visible = false
			return
		end
		local scale = Env.layerScale(root)
		local rel = (e.button.AbsolutePosition - root.AbsolutePosition) / scale
		local size = e.button.AbsoluteSize / scale
		local goalPos: UDim2
		local goalSize: UDim2
		if underline then
			goalPos = UDim2.fromOffset(rel.X + 6, height - 3)
			goalSize = UDim2.fromOffset(math.max(0, size.X - 12), 3)
		else
			goalPos = UDim2.fromOffset(rel.X, rel.Y)
			goalSize = UDim2.fromOffset(size.X, size.Y)
		end
		local wasVisible = thumb.Visible
		thumb.Visible = true
		if instant or not wasVisible then
			thumb.Position = goalPos
			thumb.Size = goalSize
		else
			Tween.to(thumb, { Position = goalPos, Size = goalSize }, { duration = Theme.Motion.base })
		end
	end

	local function paint()
		for id, e in entries do
			local on = id == selected
			e.label.TextColor3 = if e.disabled then C.inkFaint elseif on then (if underline then C.vermilionDark else C.ink) else C.inkMuted
			e.label.Font = if on then Theme.Font.bold else Theme.Font.medium
		end
	end

	local function selectTab(id: string, silent: boolean?, instant: boolean?)
		local e = entries[id]
		if e == nil then
			return
		end
		if e.disabled then
			Env.sound("ui.error")
			if e.reason then
				Tooltip.show(e.button, e.reason, { seconds = 2.2 })
			end
			return
		end
		local changed = selected ~= id
		selected = id
		paint()
		placeThumb(instant == true)
		if changed and not silent then
			if p.sound ~= false then
				Env.sound(if type(p.sound) == "string" then p.sound else "ui.tab")
			end
			if p.onChanged then
				Base.spawn(p.onChanged, id)
			end
		end
	end

	local function build(items: {any})
		for _, e in entries do
			e.button:Destroy()
		end
		table.clear(entries)
		table.clear(order)
		local n = math.max(1, #items)
		for i, item in items do
			local id = tostring(item.id)
			local b = Instance.new("TextButton")
			b.Name = "Tab_" .. id
			b.Text = ""
			b.AutoButtonColor = false
			b.BackgroundTransparency = 1
			b.LayoutOrder = i
			b.ZIndex = 2
			if fill then
				b.Size = UDim2.new(1 / n, -math.ceil(2 * (n - 1) / n), 1, 0)
			else
				b.Size = UDim2.new(0, 0, 1, 0)
				b.AutomaticSize = Enum.AutomaticSize.X
				Base.padding(b, { x = 14 })
			end
			Base.selectable(b)
			if item.hint then
				b:SetAttribute("HintId", item.hint)
			end
			local text = (if item.icon then item.icon .. "  " else "") .. tostring(item.text or id)
			local label = Base.text(text, "label", { align = "center", autoSize = if fill then nil else "x" })
			label.Name = "Text"
			label.ZIndex = 3
			if fill then
				label.Size = UDim2.new(1, -8, 1, 0)
				label.Position = UDim2.fromOffset(4, 0)
			else
				label.Size = UDim2.new(0, 0, 1, 0)
			end
			label.Parent = b
			local badge = Surface.Badge({ value = item.badge, parent = b, zIndex = 4 })
			badge.instance.Position = UDim2.new(1, -8, 0, 8)
			b.Parent = row
			local e: TabEntry = { item = item, button = b, label = label, badge = badge, disabled = item.disabled == true, reason = item.disabledReason }
			entries[id] = e
			table.insert(order, id)
			table.insert(conns, b.Activated:Connect(function()
				selectTab(id)
			end))
			table.insert(conns, b.MouseEnter:Connect(function()
				if id ~= selected and not e.disabled then
					label.TextColor3 = C.inkSoft
				end
			end))
			table.insert(conns, b.MouseLeave:Connect(paint))
		end
		local want = if selected and entries[selected :: string] then selected else (p.selected or order[1])
		selected = nil
		if want and entries[want] then
			selected = want
		elseif order[1] then
			selected = order[1]
		end
		paint()
		task.defer(placeThumb, true)
	end

	table.insert(conns, root:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		placeThumb(true)
	end))
	table.insert(conns, row:GetPropertyChangedSignal("AbsolutePosition"):Connect(function()
		placeThumb(true)
	end))

	function self.setSelected(id: string, silent: boolean?)
		selectTab(id, if silent == nil then true else silent)
	end
	function self.getSelected(): string?
		return selected
	end
	function self.setBadge(id: string, value: any)
		local e = entries[id]
		if e then
			e.badge.setValue(value)
		end
	end
	function self.setItems(items: {any})
		build(items)
	end
	function self.setDisabled(id: string, on: boolean, reason: string?)
		local e = entries[id]
		if e then
			e.disabled = on
			e.reason = reason
			paint()
		end
	end
	function self.destroy()
		for _, c in conns do
			c:Disconnect()
		end
		root:Destroy()
	end

	selected = p.selected
	build(p.items or {})
	Base.applyCommon(root, p)
	-- never shorter than a full touch target, whatever props.size or a later resize asks (round F, E2)
	local s = root.Size
	root.Size = UDim2.new(s.X.Scale, s.X.Offset, s.Y.Scale, KitMath.minOffset(s.Y.Scale, s.Y.Offset, height))
	local minSize = Base.sizeConstraint(root, Vector2.new(0, height), nil)
	minSize.Name = "TouchMin"
	Base.mount(root, p)
	return self
end

---------------------------------------------------------------------------------------------- Toggle
-- Toggle(props) → { instance, setValue(v, silent?), getValue, setDisabled(on, reason?), setLabel, destroy }
--   props: CommonProps + value (false), onChanged ((v: boolean) -> ()), label, description, disabled,
--   disabledReason, sound ("ui.toggle")
--   With a label it is a full-width row (label left, switch right); without, just the 52×30 switch in a
--   44 dp touch box.
function Inputs.Toggle(props: any?): any
	local p = props or {}
	local value = p.value == true
	local disabled = p.disabled == true
	local reason: string? = p.disabledReason
	local hasLabel = p.label ~= nil

	local root = Instance.new("TextButton")
	root.Name = p.name or "Toggle"
	root.Text = ""
	root.AutoButtonColor = false
	root.BackgroundTransparency = 1
	root.Size = if hasLabel then UDim2.new(1, 0, 0, if p.description then 56 else 44) else UDim2.fromOffset(Theme.Size.toggleW + 8, 44)
	Base.selectable(root)

	local track = Instance.new("Frame")
	track.Name = "Track"
	track.BorderSizePixel = 0
	track.AnchorPoint = Vector2.new(1, 0.5)
	track.Position = UDim2.new(1, -4, 0.5, 0)
	track.Size = UDim2.fromOffset(Theme.Size.toggleW, Theme.Size.toggleH)
	Base.corner(track, Theme.Radius.pill)
	local trackStroke = Base.stroke(track, C.paperEdge, 1, 0.2)
	track.Parent = root

	local knobSize = Theme.Size.toggleH - 6
	local knob = Instance.new("Frame")
	knob.Name = "Knob"
	knob.BorderSizePixel = 0
	knob.AnchorPoint = Vector2.new(0, 0.5)
	knob.Size = UDim2.fromOffset(knobSize, knobSize)
	knob.BackgroundColor3 = C.paperLight
	Base.corner(knob, Theme.Radius.pill)
	Base.stroke(knob, C.ink, 1, 0.8)
	knob.Parent = track

	-- drawn check mark (no glyph: the real engine's fonts are not guaranteed to have U+2713)
	local markSize = math.max(8, math.floor(knobSize * 0.6))
	local mark = Base.checkmark(C.greenDark, markSize)
	mark.Name = "Mark"
	mark.AnchorPoint = Vector2.new(0.5, 0.5)
	mark.Position = UDim2.fromScale(0.5, 0.5)
	mark.Visible = false
	mark.Parent = knob

	local label: TextLabel? = nil
	local desc: TextLabel? = nil
	if hasLabel then
		local l = Base.text(p.label, "bodyStrong")
		l.Name = "Label"
		l.Size = UDim2.new(1, -(Theme.Size.toggleW + 16), 0, 20)
		l.Position = UDim2.fromOffset(0, if p.description then 8 else 12)
		l.Parent = root
		label = l
		if p.description then
			local d = Base.text(p.description, "caption")
			d.Name = "Description"
			d.Size = UDim2.new(1, -(Theme.Size.toggleW + 16), 0, 16)
			d.Position = UDim2.fromOffset(0, 30)
			d.Parent = root
			desc = d
		end
	else
		track.AnchorPoint = Vector2.new(0.5, 0.5)
		track.Position = UDim2.fromScale(0.5, 0.5)
	end

	local function paint(instant: boolean)
		local x = if value then Theme.Size.toggleW - knobSize - 3 else 3
		local goal = { Position = UDim2.new(0, x, 0.5, 0) }
		if instant then
			knob.Position = goal.Position
		else
			Tween.to(knob, goal, { duration = Theme.Motion.base, style = Enum.EasingStyle.Back })
		end
		local trackColor = if disabled then C.paperDeep elseif value then C.green else C.paperDeep
		Tween.color(track, { BackgroundColor3 = trackColor })
		trackStroke.Color = if value and not disabled then C.greenDark else C.paperEdge
		mark.Visible = value == true
		knob.BackgroundTransparency = if disabled then 0.3 else 0
		if label then
			label.TextColor3 = if disabled then C.inkFaint else C.ink
		end
		if desc then
			desc.TextColor3 = C.inkMuted
		end
	end

	local self: any = { instance = root }
	local conns: {RBXScriptConnection} = {}

	local function set(v: boolean, silent: boolean?)
		local changed = v ~= value
		value = v
		paint(false)
		if changed and not silent then
			if p.sound ~= false then
				Env.sound(if type(p.sound) == "string" then p.sound else "ui.toggle")
			end
			if p.onChanged then
				Base.spawn(p.onChanged, v)
			end
		end
	end

	table.insert(conns, root.Activated:Connect(function()
		if disabled then
			Env.sound("ui.error")
			Tween.shake(track, 3, 0.2)
			if reason then
				Tooltip.show(track, reason, { seconds = 2.2 })
			end
			return
		end
		set(not value)
	end))
	table.insert(conns, root.MouseEnter:Connect(function()
		if not disabled then
			Tween.color(knob, { BackgroundColor3 = C.white })
		end
	end))
	table.insert(conns, root.MouseLeave:Connect(function()
		Tween.color(knob, { BackgroundColor3 = C.paperLight })
	end))

	function self.setValue(v: boolean, silent: boolean?)
		set(v == true, if silent == nil then true else silent)
	end
	function self.getValue(): boolean
		return value
	end
	function self.setDisabled(on: boolean, why: string?)
		disabled = on == true
		reason = why
		paint(true)
	end
	function self.setLabel(text: string)
		if label then
			label.Text = text
		end
	end
	function self.destroy()
		for _, c in conns do
			c:Disconnect()
		end
		root:Destroy()
	end

	paint(true)
	Base.applyCommon(root, p)
	Base.mount(root, p)
	return self
end

---------------------------------------------------------------------------------------------- Slider
-- Slider(props) → { instance, setValue(v, silent?), getValue, setDisabled(on, reason?), setLabel, destroy }
--   props: CommonProps + min (0), max (1), step (0.05; 0 = continuous), value (min), label,
--   format ((v) -> string; shown at the right of the label row), showValue (default true),
--   onChanged ((v) -> ()) while dragging (snapped values only), onCommitted ((v) -> ()) on release /
--   after gamepad or arrow-key adjustment (0.4 s debounce), color (fill, gold), disabled, disabledReason
function Inputs.Slider(props: any?): any
	local p = props or {}
	local min: number = KitMath.num(p.min, 0)
	local max: number = KitMath.num(p.max, 1)
	if max <= min then
		max = min + 1
	end
	local step: number = KitMath.num(p.step, 0.05)
	local value = KitMath.snap(KitMath.num(p.value, min), min, max, step)
	local disabled = p.disabled == true
	local reason: string? = p.disabledReason
	local fmt: (v: number) -> string = p.format or function(v: number): string
		return KitMath.number(v)
	end
	local showTop = p.label ~= nil or p.showValue ~= false

	local root = Base.frame()
	root.Name = p.name or "Slider"
	root.Size = UDim2.new(1, 0, 0, if showTop then 64 else 44)

	local labelText: TextLabel? = nil
	local valueText: TextLabel? = nil
	if showTop then
		local l = Base.text(p.label or "", "bodyStrong")
		l.Size = UDim2.new(0.65, 0, 0, 20)
		l.Position = UDim2.fromOffset(0, 0)
		l.Parent = root
		labelText = l
		if p.showValue ~= false then
			local v = Base.text("", "number", { align = "right" })
			v.TextSize = 14
			v.Size = UDim2.new(0.35, 0, 0, 20)
			v.Position = UDim2.fromScale(0.65, 0)
			v.Parent = root
			valueText = v
		end
	end

	local hit = Instance.new("TextButton")
	hit.Name = "Hit"
	hit.Text = ""
	hit.AutoButtonColor = false
	hit.BackgroundTransparency = 1
	hit.Size = UDim2.new(1, 0, 0, 44)
	hit.Position = UDim2.new(0, 0, 1, -44)
	hit.Selectable = false
	hit.Parent = root

	local knobSize = Theme.Size.sliderKnob
	local track = Instance.new("Frame")
	track.Name = "Track"
	track.BorderSizePixel = 0
	track.BackgroundColor3 = C.paperDeep
	track.AnchorPoint = Vector2.new(0, 0.5)
	track.Position = UDim2.new(0, knobSize / 2, 0.5, 0)
	track.Size = UDim2.new(1, -knobSize, 0, Theme.Size.sliderTrack)
	Base.corner(track, Theme.Radius.pill)
	track.Parent = hit

	local fillBar = Instance.new("Frame")
	fillBar.Name = "Fill"
	fillBar.BorderSizePixel = 0
	fillBar.BackgroundColor3 = p.color or C.gold
	fillBar.Size = UDim2.fromScale(0, 1)
	Base.corner(fillBar, Theme.Radius.pill)
	fillBar.Parent = track

	local knob = Instance.new("TextButton")
	knob.Name = "Knob"
	knob.Text = ""
	knob.AutoButtonColor = false
	knob.AnchorPoint = Vector2.new(0.5, 0.5)
	knob.Size = UDim2.fromOffset(knobSize, knobSize)
	knob.BackgroundColor3 = C.paperLight
	knob.ZIndex = 3
	Base.corner(knob, Theme.Radius.pill)
	local knobStroke = Base.stroke(knob, p.color or C.gold, 2.5, 0)
	Base.selectable(knob)
	knob.NextSelectionLeft = knob
	knob.NextSelectionRight = knob
	knob.Parent = track

	local self: any = { instance = root, knob = knob }
	local conns: {RBXScriptConnection} = {}
	local dragging = false
	local commitToken = 0

	local function paint()
		local f = KitMath.fraction(value, min, max)
		fillBar.Size = UDim2.fromScale(f, 1)
		knob.Position = UDim2.fromScale(f, 0.5)
		if valueText then
			valueText.Text = fmt(value)
		end
		fillBar.BackgroundColor3 = if disabled then C.inkFaint else (p.color or C.gold)
		knobStroke.Color = if disabled then C.inkFaint else (p.color or C.gold)
		if labelText then
			labelText.TextColor3 = if disabled then C.inkFaint else C.ink
		end
	end

	local function setInternal(v: number, notify: boolean)
		local snapped = KitMath.snap(v, min, max, step)
		if snapped == value then
			return
		end
		value = snapped
		paint()
		if notify then
			Env.sound("ui.slider")
			if p.onChanged then
				Base.spawn(p.onChanged, value)
			end
		end
	end

	local function commit()
		if p.onCommitted then
			Base.spawn(p.onCommitted, value)
		end
	end

	local dragX, dragWidth = 0, 0
	local function fromX(x: number)
		local abs = if dragging then dragX else track.AbsolutePosition.X
		local width = if dragging then dragWidth else track.AbsoluteSize.X
		if width <= 0 then
			return
		end
		local f = math.clamp((x - abs) / width, 0, 1)
		setInternal(min + f * (max - min), true)
	end

	local function blocked(): boolean
		if disabled then
			Env.sound("ui.error")
			if reason then
				Tooltip.show(knob, reason, { seconds = 2.2 })
			end
			return true
		end
		return false
	end

	local function onPress(input: InputObject)
		local t = input.UserInputType
		if t ~= Enum.UserInputType.MouseButton1 and t ~= Enum.UserInputType.Touch then
			return
		end
		if blocked() then
			return
		end
		dragX, dragWidth = track.AbsolutePosition.X, track.AbsoluteSize.X
		dragging = true
		if not Env.reducedMotion() then
			Tween.to(Tween.scaleOf(knob), { Scale = 1.18 }, { duration = Theme.Motion.fast })
		end
		fromX(input.Position.X)
	end
	table.insert(conns, hit.InputBegan:Connect(onPress))
	table.insert(conns, knob.InputBegan:Connect(onPress))
	table.insert(conns, UserInputService.InputChanged:Connect(function(input: InputObject)
		if not dragging then
			return
		end
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseMovement or t == Enum.UserInputType.Touch then
			fromX(input.Position.X)
		end
	end))
	table.insert(conns, UserInputService.InputEnded:Connect(function(input: InputObject)
		if not dragging then
			return
		end
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
			dragging = false
			Tween.to(Tween.scaleOf(knob), { Scale = 1 }, { duration = Theme.Motion.base, style = Enum.EasingStyle.Back })
			commit()
		end
	end))
	-- gamepad D-pad / arrow keys while the knob is selected
	table.insert(conns, UserInputService.InputBegan:Connect(function(input: InputObject)
		if GuiService.SelectedObject ~= knob then
			return
		end
		local k = input.KeyCode
		local dir = 0
		if k == Enum.KeyCode.DPadLeft or k == Enum.KeyCode.Left then
			dir = -1
		elseif k == Enum.KeyCode.DPadRight or k == Enum.KeyCode.Right then
			dir = 1
		end
		if dir == 0 or blocked() then
			return
		end
		local inc = if step > 0 then step else (max - min) / 20
		setInternal(value + dir * inc, true)
		commitToken += 1
		local mine = commitToken
		task.delay(0.4, function()
			if mine == commitToken then
				commit()
			end
		end)
	end))

	function self.setValue(v: number, silent: boolean?)
		setInternal(KitMath.num(v, value), silent == false)
	end
	function self.getValue(): number
		return value
	end
	function self.setDisabled(on: boolean, why: string?)
		disabled = on == true
		reason = why
		paint()
	end
	function self.setLabel(text: string)
		if labelText then
			labelText.Text = text
		end
	end
	function self.destroy()
		for _, c in conns do
			c:Disconnect()
		end
		root:Destroy()
	end

	paint()
	Base.applyCommon(root, p)
	Base.mount(root, p)
	return self
end

--------------------------------------------------------------------------------------------- Stepper
-- Stepper(props) → { instance, setValue(v, silent?), getValue, setBounds(min, max), setDisabled(on, reason?),
--                    destroy }
--   props: CommonProps + value (min), min (0), max (100), step (1), format ((v) -> string),
--   onChanged ((v) -> ()), valueWidth (64 dp), minReason / maxReason (tooltips at the limits),
--   disabled, disabledReason. Holding − / + repeats (after 0.4 s, accelerating).
function Inputs.Stepper(props: any?): any
	local p = props or {}
	local min: number = KitMath.num(p.min, 0)
	local max: number = KitMath.num(p.max, 100)
	local step: number = math.max(KitMath.num(p.step, 1), 1e-6)
	local value = KitMath.clamp(KitMath.num(p.value, min), min, max)
	local disabled = p.disabled == true
	local reason: string? = p.disabledReason
	local fmt: (v: number) -> string = p.format or function(v: number): string
		return KitMath.number(v)
	end
	local valueWidth = p.valueWidth or 64

	local root = Base.frame()
	root.Name = p.name or "Stepper"
	root.Size = UDim2.fromOffset(Theme.Size.buttonSm * 2 + valueWidth + 8, Theme.Size.buttonSm)
	local layout = Base.list(root, "horizontal", 4, "start", "center")
	layout.VerticalAlignment = Enum.VerticalAlignment.Center

	local self: any = { instance = root }
	local valueLabel = Base.text(fmt(value), "number", { align = "center" })
	valueLabel.Name = "Value"
	valueLabel.Size = UDim2.fromOffset(valueWidth, 40)
	valueLabel.LayoutOrder = 2

	local minus: any
	local plus: any
	local suppressClick = false -- a press-and-hold that already repeated must not add one more on release

	local function refresh()
		valueLabel.Text = fmt(value)
		valueLabel.TextColor3 = if disabled then C.inkFaint else C.ink
		if minus and plus then
			if disabled then
				minus.setDisabled(true, reason)
				plus.setDisabled(true, reason)
			else
				minus.setDisabled(value <= min, p.minReason or "That is the minimum.")
				plus.setDisabled(value >= max, p.maxReason or "That is the maximum.")
			end
		end
	end

	local function change(delta: number, notify: boolean): boolean
		local nextValue = KitMath.clamp(KitMath.round(value + delta, 6), min, max)
		if nextValue == value then
			return false
		end
		value = nextValue
		refresh()
		if notify then
			Tween.pop(valueLabel, 1.1, 0.16)
			if p.onChanged then
				Base.spawn(p.onChanged, value)
			end
		end
		return true
	end

	minus = ButtonModule.Button({ icon = Theme.Glyph.minus, variant = "secondary", sizeName = "sm", autoBusy = false, layoutOrder = 1, name = "Minus", parent = root, hint = p.hint and (p.hint .. ".Minus") or nil, onActivated = function()
		if suppressClick then
			suppressClick = false
			return
		end
		change(-step, true)
	end })
	valueLabel.Parent = root
	plus = ButtonModule.Button({ icon = "+", variant = "secondary", sizeName = "sm", autoBusy = false, layoutOrder = 3, name = "Plus", parent = root, hint = p.hint and (p.hint .. ".Plus") or nil, onActivated = function()
		if suppressClick then
			suppressClick = false
			return
		end
		change(step, true)
	end })

	-- press-and-hold repeat
	local conns: {RBXScriptConnection} = {}
	local repeatToken = 0
	local function wireRepeat(btn: any, dir: number)
		table.insert(conns, btn.button.InputBegan:Connect(function(input: InputObject)
			local t = input.UserInputType
			if t ~= Enum.UserInputType.MouseButton1 and t ~= Enum.UserInputType.Touch then
				return
			end
			repeatToken += 1
			suppressClick = false
			local mine = repeatToken
			task.spawn(function()
				task.wait(0.4)
				local interval = 0.12
				while mine == repeatToken and not disabled do
					if not change(dir * step, true) then
						break
					end
					suppressClick = true
					Env.sound("ui.click")
					task.wait(interval)
					interval = math.max(0.04, interval * 0.88)
				end
			end)
		end))
		table.insert(conns, btn.button.InputEnded:Connect(function()
			repeatToken += 1
		end))
		table.insert(conns, btn.button.MouseLeave:Connect(function()
			repeatToken += 1
		end))
	end
	wireRepeat(minus, -1)
	wireRepeat(plus, 1)

	function self.setValue(v: number, silent: boolean?)
		local target = KitMath.clamp(KitMath.num(v, value), min, max)
		change(target - value, silent == false)
	end
	function self.getValue(): number
		return value
	end
	function self.setBounds(newMin: number, newMax: number)
		min = KitMath.num(newMin, min)
		max = math.max(min, KitMath.num(newMax, max))
		value = KitMath.clamp(value, min, max)
		refresh()
	end
	function self.setDisabled(on: boolean, why: string?)
		disabled = on == true
		reason = why
		refresh()
	end
	function self.destroy()
		repeatToken += 1
		for _, c in conns do
			c:Disconnect()
		end
		minus.destroy()
		plus.destroy()
		root:Destroy()
	end

	refresh()
	Base.applyCommon(root, p)
	Base.mount(root, p)
	return self
end

-------------------------------------------------------------------------------------------- Dropdown
-- Dropdown(props) → { instance, setOptions(options), setSelected(id, silent?), getSelected, open, close,
--                     isOpen, setDisabled(on, reason?), destroy }
--   props: CommonProps + options ({ { id, text, icon?, desc? } }), selected (id), placeholder ("Choose…"),
--   onChanged ((id) -> ()), maxVisible (6 rows), disabled, disabledReason
--   The list opens in the popup layer under the field (above it when there is no room); tap outside,
--   Back / B or picking an option closes it.
function Inputs.Dropdown(props: any?): any
	local p = props or {}
	local options: {any} = p.options or {}
	local selected: string? = p.selected
	local disabled = p.disabled == true
	local reason: string? = p.disabledReason
	local rowH = 44

	local field = Instance.new("TextButton")
	field.Name = p.name or "Dropdown"
	field.Text = ""
	field.AutoButtonColor = false
	field.BorderSizePixel = 0
	field.BackgroundColor3 = C.paperLight
	field.Size = UDim2.new(1, 0, 0, rowH)
	Base.corner(field, Theme.Radius.md)
	local fieldStroke = Base.stroke(field, C.paperEdge, 1.5, 0)
	Base.padding(field, { x = Theme.Space.md })
	Base.selectable(field)

	local current = Base.text("", "body")
	current.Name = "Current"
	current.Size = UDim2.new(1, -24, 1, 0)
	current.Parent = field
	local chevron = Base.text(Theme.Glyph.chevronDown, "caption", { align = "right", color = C.inkMuted })
	chevron.Name = "Chevron"
	chevron.Size = UDim2.new(0, 20, 1, 0)
	chevron.Position = UDim2.new(1, -20, 0, 0)
	chevron.Parent = field

	local self: any = { instance = field }
	local conns: {RBXScriptConnection} = {}
	local popup: Frame? = nil
	local removeBack: (() -> ())? = nil

	local function find(id: string?): any
		if id == nil then
			return nil
		end
		for _, o in options do
			if tostring(o.id) == id then
				return o
			end
		end
		return nil
	end

	local function paint()
		local o = find(selected)
		if o then
			current.Text = (if o.icon then o.icon .. "  " else "") .. tostring(o.text or o.id)
			current.TextColor3 = if disabled then C.inkFaint else C.ink
		else
			current.Text = p.placeholder or ("Choose" .. Theme.Glyph.ellipsis)
			current.TextColor3 = C.inkFaint
		end
		field.BackgroundColor3 = if disabled then C.paperDark else C.paperLight
	end

	local function close()
		if popup == nil then
			return
		end
		local pop = popup :: Frame
		popup = nil
		if removeBack then
			removeBack()
			removeBack = nil
		end
		Tween.to(chevron, { Rotation = 0 }, { duration = Theme.Motion.fast })
		fieldStroke.Color = C.paperEdge
		pop:Destroy()
		Env.focus(field)
	end

	local function choose(id: string)
		local changed = id ~= selected
		selected = id
		paint()
		Env.sound("ui.click")
		close()
		if changed and p.onChanged then
			Base.spawn(p.onChanged, id)
		end
	end

	local function open()
		if popup or disabled then
			return
		end
		local layer = Env.popupLayer()
		if layer == nil then
			return
		end
		local scale = Env.layerScale(layer)
		local pos = (field.AbsolutePosition - layer.AbsolutePosition) / scale
		local size = field.AbsoluteSize / scale
		local lsize = layer.AbsoluteSize / scale
		local visibleRows = math.min(#options, p.maxVisible or 6)
		local listH = visibleRows * rowH + 8
		local below = pos.Y + size.Y + 6 + listH <= lsize.Y - 8 or pos.Y - listH - 6 < 8

		local catcher = Instance.new("TextButton")
		catcher.Name = "KitDropdown"
		catcher.Text = ""
		catcher.AutoButtonColor = false
		catcher.BackgroundTransparency = 1
		catcher.Size = UDim2.fromScale(1, 1)
		catcher.ZIndex = Theme.Z.popup
		catcher.Selectable = false
		catcher.Activated:Connect(close)

		local panel = Instance.new("Frame")
		panel.Name = "List"
		panel.BorderSizePixel = 0
		panel.BackgroundColor3 = C.paperLight
		panel.Size = UDim2.fromOffset(size.X, listH)
		panel.Position = UDim2.fromOffset(pos.X, if below then pos.Y + size.Y + 6 else pos.Y - listH - 6)
		panel.ZIndex = Theme.Z.popup + 1
		panel.Active = true
		Base.corner(panel, Theme.Radius.md)
		Base.stroke(panel, C.paperEdge, 1.5, 0)
		Base.selectionGroup(panel)
		panel.Parent = catcher

		local shadow = Instance.new("Frame")
		shadow.Name = "Shadow"
		shadow.BorderSizePixel = 0
		shadow.BackgroundColor3 = C.shadow
		shadow.BackgroundTransparency = 0.8
		shadow.Size = panel.Size
		shadow.Position = panel.Position + UDim2.fromOffset(0, 4)
		shadow.ZIndex = Theme.Z.popup
		Base.corner(shadow, Theme.Radius.md)
		shadow.Parent = catcher

		local scroller = Instance.new("ScrollingFrame")
		scroller.Name = "Scroller"
		scroller.BackgroundTransparency = 1
		scroller.BorderSizePixel = 0
		scroller.Size = UDim2.new(1, 0, 1, -8)
		scroller.Position = UDim2.fromOffset(0, 4)
		scroller.CanvasSize = UDim2.new()
		scroller.AutomaticCanvasSize = Enum.AutomaticSize.Y
		scroller.ScrollBarThickness = Theme.Size.scrollBar
		scroller.ScrollBarImageColor3 = C.inkFaint
		scroller.ScrollingDirection = Enum.ScrollingDirection.Y
		scroller.ZIndex = Theme.Z.popup + 2
		Base.list(scroller, "vertical", 0)
		scroller.Parent = panel

		local focusTarget: GuiObject? = nil
		for i, o in options do
			local id = tostring(o.id)
			local isSel = id == selected
			local row = Instance.new("TextButton")
			row.Name = "Option_" .. id
			row.Text = ""
			row.AutoButtonColor = false
			row.BorderSizePixel = 0
			row.BackgroundColor3 = if isSel then C.goldTint else C.paperLight
			row.BackgroundTransparency = if isSel then 0 else 1
			row.Size = UDim2.new(1, 0, 0, rowH)
			row.LayoutOrder = i
			row.ZIndex = Theme.Z.popup + 3
			Base.padding(row, { x = Theme.Space.md })
			Base.selectable(row)
			local t = Base.text((if o.icon then o.icon .. "  " else "") .. tostring(o.text or id), if isSel then "bodyStrong" else "body")
			t.Size = UDim2.new(1, -24, 0, if o.desc then 20 else rowH)
			t.Position = UDim2.fromOffset(0, if o.desc then 4 else 0)
			t.ZIndex = Theme.Z.popup + 4
			t.Parent = row
			if o.desc then
				local d = Base.text(o.desc, "caption")
				d.Size = UDim2.new(1, -24, 0, 16)
				d.Position = UDim2.fromOffset(0, 24)
				d.ZIndex = Theme.Z.popup + 4
				d.Parent = row
			end
			if isSel then
				local check = Base.checkmark(C.goldDark, 14)
				check.AnchorPoint = Vector2.new(1, 0.5)
				check.Position = UDim2.new(1, -2, 0.5, 0)
				check.ZIndex = Theme.Z.popup + 4
				for _, leg in check:GetChildren() do
					(leg :: GuiObject).ZIndex = Theme.Z.popup + 4
				end
				check.Parent = row
				focusTarget = row
			end
			row.MouseEnter:Connect(function()
				if not isSel then
					row.BackgroundTransparency = 0
					row.BackgroundColor3 = C.paperDark
				end
			end)
			row.MouseLeave:Connect(function()
				if not isSel then
					row.BackgroundTransparency = 1
				end
			end)
			row.Activated:Connect(function()
				choose(id)
			end)
			row.Parent = scroller
			if focusTarget == nil and i == 1 then
				focusTarget = row
			end
		end

		catcher.Parent = layer
		popup = catcher
		Env.sound("ui.open")
		Tween.to(chevron, { Rotation = 180 }, { duration = Theme.Motion.fast })
		fieldStroke.Color = C.gold
		if not Env.reducedMotion() then
			local from = panel.Position + UDim2.fromOffset(0, if below then -6 else 6)
			local goal = panel.Position
			panel.Position = from
			Tween.to(panel, { Position = goal }, { duration = Theme.Motion.fast })
		end
		removeBack = Env.onBack(function(): boolean
			if popup then
				close()
				return true
			end
			return false
		end)
		Env.focus(focusTarget)
	end

	table.insert(conns, field.Activated:Connect(function()
		if disabled then
			Env.sound("ui.error")
			if reason then
				Tooltip.show(field, reason, { seconds = 2.2 })
			end
			return
		end
		if popup then
			close()
		else
			open()
		end
	end))
	table.insert(conns, field.MouseEnter:Connect(function()
		if not disabled and popup == nil then
			fieldStroke.Color = C.inkFaint
		end
	end))
	table.insert(conns, field.MouseLeave:Connect(function()
		if popup == nil then
			fieldStroke.Color = C.paperEdge
		end
	end))
	table.insert(conns, field.AncestryChanged:Connect(function()
		if not field:IsDescendantOf(game) then
			close()
		end
	end))

	function self.setOptions(list: {any})
		options = list or {}
		if find(selected) == nil then
			selected = nil
		end
		close()
		paint()
	end
	function self.setSelected(id: string?, silent: boolean?)
		local changed = id ~= selected
		selected = id
		paint()
		if changed and silent == false and p.onChanged and id then
			Base.spawn(p.onChanged, id)
		end
	end
	function self.getSelected(): string?
		return selected
	end
	self.open = open
	self.close = close
	function self.isOpen(): boolean
		return popup ~= nil
	end
	function self.setDisabled(on: boolean, why: string?)
		disabled = on == true
		reason = why
		if disabled then
			close()
		end
		paint()
	end
	function self.destroy()
		close()
		for _, c in conns do
			c:Disconnect()
		end
		field:Destroy()
	end

	paint()
	Base.applyCommon(field, p)
	Base.mount(field, p)
	return self
end

return Inputs
