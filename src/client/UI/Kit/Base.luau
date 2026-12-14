--!strict
-- Base (G9a): Kit.create, decorators (corner, stroke, padding, layouts), common props, Maid, HintId and
-- gamepad-selection helpers. Every component module builds on these.

local Env = require(script.Parent.Env)
local KitMath = require(script.Parent.KitMath)
local Theme = require(script.Parent.Parent.Theme)

local Base = {}

-- Props every component accepts (all optional).
export type CommonProps = {
	parent: any?, -- Instance or Kit controller (its .content, else .instance)
	position: UDim2?,
	size: UDim2?,
	anchorPoint: Vector2?,
	layoutOrder: number?,
	name: string?,
	hint: string?, -- HintId "<ScreenId>.<Element>"
	zIndex: number?,
	visible: boolean?,
}

-- Resolves an Instance or a controller (table with .content / .instance) to a parent Instance.
function Base.resolve(target: any): Instance?
	if typeof(target) == "Instance" then
		return target
	end
	if type(target) == "table" then
		if typeof(target.content) == "Instance" then
			return target.content
		end
		if typeof(target.instance) == "Instance" then
			return target.instance
		end
	end
	return nil
end

-- Kit.create(className, props?, children?) — imperative Instance factory.
--  * props: property = value. Special keys: Parent (set last), HintId (attribute), Attributes ({[name]=value}).
--    A function value under a signal name connects it: { Activated = function() ... end }.
--  * children: array or dictionary of Instances / Kit controllers. Dictionary keys become child Names.
function Base.create(className: string, props: {[string]: any}?, children: {[any]: any}?): any
	local inst = Instance.new(className)
	local parent: any = nil
	if props then
		for key, value in props do
			if key == "Parent" then
				parent = value
			elseif key == "HintId" then
				inst:SetAttribute("HintId", value)
			elseif key == "Attributes" then
				for attr, attrValue in value do
					inst:SetAttribute(attr, attrValue)
				end
			elseif type(value) == "function" then
				local ok, signal = pcall(function(): any
					return (inst :: any)[key]
				end)
				if ok and typeof(signal) == "RBXScriptSignal" then
					(signal :: RBXScriptSignal):Connect(value)
				else
					warn(`[Kit] create({className}): {key} is not an event`)
				end
			else
				local ok, err = pcall(function()
					(inst :: any)[key] = value
				end)
				if not ok then
					warn(`[Kit] create({className}): cannot set {key}: {err}`)
				end
			end
		end
	end
	if children then
		for key, child in children do
			local childInst: Instance? = nil
			if typeof(child) == "Instance" then
				childInst = child
			elseif type(child) == "table" and typeof(child.instance) == "Instance" then
				childInst = child.instance
			end
			if childInst then
				if type(key) == "string" then
					childInst.Name = key
				end
				childInst.Parent = inst
			end
		end
	end
	if parent ~= nil then
		inst.Parent = Base.resolve(parent)
	end
	return inst
end

-- Sets the tutorial HintId attribute ("<ScreenId>.<Element>"). Accepts an Instance or a controller.
function Base.hint(target: any, hintId: string?): any
	local inst = if typeof(target) == "Instance" then target elseif type(target) == "table" then target.instance else nil
	if typeof(inst) == "Instance" then
		inst:SetAttribute("HintId", hintId)
	end
	return target
end

-- Applies CommonProps to a GuiObject. Parent is applied last by the caller via Base.mount.
function Base.applyCommon(gui: GuiObject, props: any)
	if props == nil then
		return
	end
	if props.name then
		gui.Name = props.name
	end
	if props.position then
		gui.Position = props.position
	end
	if props.size then
		gui.Size = props.size
	end
	if props.anchorPoint then
		gui.AnchorPoint = props.anchorPoint
	end
	if props.layoutOrder then
		gui.LayoutOrder = props.layoutOrder
	end
	if props.zIndex then
		gui.ZIndex = props.zIndex
	end
	if props.visible ~= nil then
		gui.Visible = props.visible
	end
	if props.hint then
		gui:SetAttribute("HintId", props.hint)
	end
end

function Base.mount(gui: Instance, props: any)
	if props and props.parent ~= nil then
		gui.Parent = Base.resolve(props.parent)
	end
end

------------------------------------------------------------------------------------------ Decorators
function Base.corner(parent: Instance, radius: number?): UICorner
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or Theme.Radius.md)
	c.Parent = parent
	return c
end

function Base.stroke(parent: Instance, color: Color3?, thickness: number?, transparency: number?, contextual: boolean?): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = color or Theme.Color.paperEdge
	s.Thickness = thickness or Theme.Stroke.hairline.thickness
	s.Transparency = transparency or 0
	s.ApplyStrokeMode = if contextual then Enum.ApplyStrokeMode.Contextual else Enum.ApplyStrokeMode.Border
	s.LineJoinMode = Enum.LineJoinMode.Round
	s.Parent = parent
	return s
end

-- padding: number (all sides) or { top, bottom, left, right, x, y }
function Base.padding(parent: Instance, padding: any): UIPadding
	local p = Instance.new("UIPadding")
	local top, bottom, left, right = 0, 0, 0, 0
	if type(padding) == "number" then
		top, bottom, left, right = padding, padding, padding, padding
	elseif type(padding) == "table" then
		local x = padding.x or 0
		local y = padding.y or 0
		top = padding.top or y
		bottom = padding.bottom or y
		left = padding.left or x
		right = padding.right or x
	end
	p.PaddingTop = UDim.new(0, top)
	p.PaddingBottom = UDim.new(0, bottom)
	p.PaddingLeft = UDim.new(0, left)
	p.PaddingRight = UDim.new(0, right)
	p.Parent = parent
	return p
end

-- direction: "vertical" | "horizontal"; align: "start" | "center" | "end"
function Base.list(parent: Instance, direction: string?, gap: number?, align: string?, valign: string?): UIListLayout
	local l = Instance.new("UIListLayout")
	l.FillDirection = if direction == "horizontal" then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical
	l.SortOrder = Enum.SortOrder.LayoutOrder
	l.Padding = UDim.new(0, gap or Theme.Space.sm)
	l.HorizontalAlignment = if align == "center"
		then Enum.HorizontalAlignment.Center
		elseif align == "end" then Enum.HorizontalAlignment.Right
		else Enum.HorizontalAlignment.Left
	l.VerticalAlignment = if valign == "center"
		then Enum.VerticalAlignment.Center
		elseif valign == "end" then Enum.VerticalAlignment.Bottom
		else Enum.VerticalAlignment.Top
	l.Parent = parent
	return l
end

function Base.textSize(parent: Instance, max: number, min: number): UITextSizeConstraint
	local c = Instance.new("UITextSizeConstraint")
	c.MaxTextSize = math.max(1, math.floor(max))
	c.MinTextSize = math.max(1, math.floor(math.min(min, max)))
	c.Parent = parent
	return c
end

function Base.sizeConstraint(parent: Instance, min: Vector2?, max: Vector2?): UISizeConstraint
	local c = Instance.new("UISizeConstraint")
	c.MinSize = min or Vector2.zero
	c.MaxSize = max or Vector2.new(math.huge, math.huge)
	c.Parent = parent
	return c
end

function Base.gradient(parent: Instance, top: Color3, bottom: Color3, rotation: number?): UIGradient
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new(top, bottom)
	g.Rotation = rotation or 90
	g.Parent = parent
	return g
end

-- A transparent Frame (layout helper).
function Base.frame(props: any?): Frame
	local f = Instance.new("Frame")
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	f.Size = UDim2.fromScale(1, 1)
	Base.applyCommon(f, props)
	return f
end

-- Applies a Theme text style to a TextLabel / TextButton / TextBox.
function Base.style(gui: any, styleName: string?, color: Color3?)
	local s = Theme.text(styleName)
	gui.Font = s.font
	gui.TextSize = s.size
	gui.TextColor3 = color or s.color
end

-- A styled TextLabel. autoShrink (default true for fixed boxes) uses TextScaled + a size constraint so text
-- never exceeds its style size and never overflows its box.
function Base.text(text: string?, styleName: string?, opts: any?): TextLabel
	local o = opts or {}
	local s = Theme.text(styleName)
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.BorderSizePixel = 0
	l.Text = Base.safeText(text or "")
	l.Font = s.font
	l.TextSize = s.size
	l.TextColor3 = o.color or s.color
	l.RichText = o.rich == true
	l.TextXAlignment = if o.align == "center"
		then Enum.TextXAlignment.Center
		elseif o.align == "right" then Enum.TextXAlignment.Right
		else Enum.TextXAlignment.Left
	l.TextYAlignment = if o.valign == "top"
		then Enum.TextYAlignment.Top
		elseif o.valign == "bottom" then Enum.TextYAlignment.Bottom
		else Enum.TextYAlignment.Center
	l.Size = UDim2.new(1, 0, 0, math.ceil(s.size * 1.35))
	local autoSize = o.autoSize
	if autoSize == "y" then
		l.AutomaticSize = Enum.AutomaticSize.Y
		l.TextWrapped = true
	elseif autoSize == "x" then
		l.AutomaticSize = Enum.AutomaticSize.X
		l.Size = UDim2.new(0, 0, 0, math.ceil(s.size * 1.35))
	elseif autoSize == "xy" then
		l.AutomaticSize = Enum.AutomaticSize.XY
		l.Size = UDim2.new(0, 0, 0, 0)
		l.TextWrapped = o.wrap == true
	elseif o.autoShrink ~= false then
		l.TextScaled = true
		l.TextWrapped = o.wrap == true
		Base.textSize(l, s.size, o.minSize or s.minSize)
	else
		l.TextWrapped = o.wrap == true
		l.TextTruncate = Enum.TextTruncate.AtEnd
	end
	Base.guardGlyphs(l)
	return l
end

-- Round C (real engine): text with a glyph the engine font lacks draws a box. safeText strips the risky
-- code points (KitMath.safeGlyphs: variation selectors, joiners, modifiers, private use, Unicode 12+ emoji).
function Base.safeText(text: string): string
	return KitMath.safeGlyphs(text)
end

-- Keeps a text object's Text glyph-safe for its whole life, also when screen code later writes .Text
-- directly. Pure-ASCII text costs one string.find per change.
function Base.guardGlyphs(gui: Instance): Instance
	local function clean()
		local t = (gui :: any).Text
		if type(t) == "string" and string.find(t, "[\128-\255]") then
			local safe = KitMath.safeGlyphs(t)
			if safe ~= t then
				(gui :: any).Text = safe
			end
		end
	end
	clean()
	gui:GetPropertyChangedSignal("Text"):Connect(clean)
	return gui
end

-- A check mark drawn from two rounded bars (no glyph): a size x size transparent Frame named "Check".
function Base.checkmark(color: Color3, size: number, thickness: number?): Frame
	local box = Base.frame()
	box.Name = "Check"
	box.Size = UDim2.fromOffset(size, size)
	local t = thickness or math.max(2, math.floor(size / 6 + 0.5))
	for i, seg in KitMath.checkmark(size) do
		local bar = Instance.new("Frame")
		bar.Name = "Leg" .. i
		bar.BorderSizePixel = 0
		bar.BackgroundColor3 = color
		bar.AnchorPoint = Vector2.new(0.5, 0.5)
		bar.Position = UDim2.fromOffset(seg.cx, seg.cy)
		bar.Size = UDim2.fromOffset(seg.length + t * 0.5, t)
		bar.Rotation = seg.angle
		Base.corner(bar, Theme.Radius.pill)
		bar.Parent = box
	end
	return box
end

------------------------------------------------------------------------------------- Selection
-- Makes a GuiObject a gamepad / keyboard selection target with the Kit's gold focus ring.
function Base.selectable(gui: GuiObject, selectable: boolean?): GuiObject
	gui.Selectable = selectable ~= false
	gui.SelectionImageObject = Env.selectionImage()
	return gui
end

-- Marks a container as a selection group so gamepad navigation stays inside it first.
function Base.selectionGroup(gui: GuiObject): GuiObject
	gui.SelectionGroup = true
	return gui
end

-- Selects `gui` when the player is on a gamepad (no-op otherwise).
function Base.focus(gui: GuiObject?)
	Env.focus(gui)
end

-------------------------------------------------------------------------------------------- Maid
export type Maid = {
	add: (self: Maid, item: any) -> any,
	clean: (self: Maid) -> (),
	destroy: (self: Maid) -> (),
}

local MaidImpl = {}
MaidImpl.__index = MaidImpl

local function cleanup(item: any)
	local kind = typeof(item)
	if kind == "RBXScriptConnection" then
		item:Disconnect()
	elseif kind == "Instance" then
		item:Destroy()
	elseif kind == "function" then
		item()
	elseif kind == "table" then
		if type(item.destroy) == "function" then
			item.destroy()
		elseif type(item.Destroy) == "function" then
			item:Destroy()
		elseif type(item.disconnect) == "function" then
			item.disconnect()
		elseif type(item.Disconnect) == "function" then
			item:Disconnect()
		end
	end
end

function MaidImpl.add(self: any, item: any): any
	table.insert(self._items, item)
	return item
end

function MaidImpl.clean(self: any)
	local items = self._items
	self._items = {}
	for i = #items, 1, -1 do
		local ok, err = pcall(cleanup, items[i])
		if not ok then
			warn("[Kit] Maid cleanup failed: " .. tostring(err))
		end
	end
end

MaidImpl.destroy = MaidImpl.clean

Base.Maid = {
	new = function(): Maid
		return (setmetatable({ _items = {} }, MaidImpl) :: any) :: Maid
	end,
}

-- Runs fn in its own thread, isolating errors (component callbacks that may yield, e.g. Net.command).
function Base.spawn(fn: any, ...: any)
	if type(fn) ~= "function" then
		return
	end
	local args = table.pack(...)
	task.spawn(function()
		local ok, err = pcall(fn, table.unpack(args, 1, args.n))
		if not ok then
			warn("[Kit] callback failed: " .. tostring(err))
		end
	end)
end

return Base
