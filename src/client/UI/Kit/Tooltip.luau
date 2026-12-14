--!strict
-- Tooltip (G9a): ink bubbles in the popup layer. Hover (mouse), selection (gamepad) or long-press (touch).
-- At most one tooltip is visible at a time.

local UserInputService = game:GetService("UserInputService")

local Base = require(script.Parent.Base)
local Env = require(script.Parent.Env)
local KitMath = require(script.Parent.KitMath)
local Tween = require(script.Parent.Tween)
local Theme = require(script.Parent.Parent.Theme)

local Tooltip = {}

local C = Theme.Color

type Current = { frame: GuiObject, hide: () -> (), owner: any }
local current: Current? = nil

-- `holder` is a fixed-size (AutomaticSize None) frame sized here from the auto-sized `bubble`, so the arrow
-- (a child of the holder, hanging over its edge) can never feed back into the measured size: the tooltip keeps
-- a constant size while shown (E2 round C: the old auto-sized holder grew every frame). Geometry: KitMath.
local function layout(holder: GuiObject, bubble: GuiObject, arrow: Frame, target: GuiObject, layer: GuiObject, prefer: string?)
	if not target.Parent or not holder.Parent then
		return
	end
	local scale = Env.layerScale(layer)
	local tpos = (target.AbsolutePosition - layer.AbsolutePosition) / scale
	local tsize = target.AbsoluteSize / scale
	local lsize = layer.AbsoluteSize / scale
	local size = bubble.AbsoluteSize / scale
	local place = KitMath.tooltipPlace(tpos.X, tpos.Y, tsize.X, tsize.Y, lsize.X, lsize.Y, size.X, size.Y, prefer, 10)
	local sized = UDim2.fromOffset(place.w, place.h)
	if holder.Size ~= sized then
		holder.Size = sized
	end
	holder.Position = UDim2.fromOffset(place.x, place.y)
	arrow.Position = UDim2.fromOffset(place.arrowX, place.arrowY)
end

-- Shows a tooltip next to `target` now. Returns hide(). opts: { seconds (auto-hide; nil = until hidden),
-- prefer ("above" | "below"), tone ("ink" | "vermilion" | "indigo"), title }
function Tooltip.show(target: GuiObject, text: string, opts: any?): () -> ()
	local o = opts or {}
	if current then
		current.hide()
	end
	local layer = Env.popupLayer()
	if layer == nil or text == nil or text == "" then
		return function() end
	end
	local tone = Theme.tone(o.tone or "ink")

	local holder = Base.frame()
	holder.Name = "KitTooltip"
	holder.Size = UDim2.fromOffset(0, 0)
	holder.AutomaticSize = Enum.AutomaticSize.None
	holder.ZIndex = Theme.Z.tooltip

	local tip = Instance.new("CanvasGroup")
	tip.Name = "Bubble"
	tip.BackgroundColor3 = tone.bg
	tip.BorderSizePixel = 0
	tip.Size = UDim2.fromOffset(0, 0)
	tip.AutomaticSize = Enum.AutomaticSize.XY
	tip.GroupTransparency = 1
	tip.ZIndex = Theme.Z.tooltip
	Base.corner(tip, Theme.Radius.sm)
	Base.padding(tip, { x = Theme.Space.md, y = Theme.Space.sm })
	Base.list(tip, "vertical", 2)
	tip.Parent = holder

	if o.title then
		local t = Base.text(o.title, "bodyStrong", { autoSize = "xy", color = tone.fg })
		t.ZIndex = Theme.Z.tooltip
		t.LayoutOrder = 1
		Base.sizeConstraint(t, nil, Vector2.new(Theme.Size.tooltipMax, math.huge))
		t.Parent = tip
	end
	local label = Base.text(text, "body", { autoSize = "xy", wrap = true, color = tone.fg })
	label.ZIndex = Theme.Z.tooltip
	label.LayoutOrder = 2
	label.TextWrapped = true
	Base.sizeConstraint(label, nil, Vector2.new(Theme.Size.tooltipMax, math.huge))
	label.Parent = tip

	local arrow = Instance.new("Frame")
	arrow.Name = "Arrow"
	arrow.Size = UDim2.fromOffset(10, 10)
	arrow.AnchorPoint = Vector2.new(0.5, 0.5)
	arrow.Rotation = 45
	arrow.BackgroundColor3 = tone.bg
	arrow.BorderSizePixel = 0
	arrow.ZIndex = Theme.Z.tooltip - 1
	arrow.BackgroundTransparency = 1
	arrow.Parent = holder

	holder.Parent = layer
	local conns: {RBXScriptConnection} = {}
	local function relayout()
		layout(holder, tip, arrow, target, layer :: GuiObject, o.prefer)
	end
	relayout()
	table.insert(conns, tip:GetPropertyChangedSignal("AbsoluteSize"):Connect(relayout))
	table.insert(conns, target:GetPropertyChangedSignal("AbsolutePosition"):Connect(relayout))

	Tween.fade(tip, true, Theme.Motion.fast)
	Tween.to(arrow, { BackgroundTransparency = 0 }, { duration = Theme.Motion.fast, force = true })

	local alive = true
	local entry: Current
	local function hide()
		if not alive then
			return
		end
		alive = false
		for _, c in conns do
			c:Disconnect()
		end
		if current == entry then
			current = nil
		end
		Tween.fade(tip, false, Theme.Motion.fast, function()
			holder:Destroy()
		end)
		arrow.BackgroundTransparency = 1
	end
	entry = { frame = holder, hide = hide, owner = target }
	current = entry
	table.insert(conns, target.AncestryChanged:Connect(function()
		if not target:IsDescendantOf(game) then
			hide()
		end
	end))
	if o.seconds then
		task.delay(o.seconds, hide)
	end
	return hide
end

-- Hides whatever tooltip is showing.
function Tooltip.hide()
	if current then
		current.hide()
	end
end

-- Attaches a tooltip to `target`. text may be a string or a function returning a string (evaluated when
-- shown; empty / nil → nothing shown). Returns { setText, destroy }.
-- opts: { delay (Theme.Motion.tooltipDelay), prefer, tone, title }
function Tooltip.attach(target: GuiObject, text: any, opts: any?): any
	local o = opts or {}
	local source = text
	local hideFn: (() -> ())? = nil
	local token = 0
	local conns: {RBXScriptConnection} = {}

	local function resolve(): string?
		if type(source) == "function" then
			local ok, value = pcall(source)
			return if ok and type(value) == "string" then value else nil
		end
		return if type(source) == "string" then source else nil
	end

	local function open()
		local value = resolve()
		if value and value ~= "" then
			hideFn = Tooltip.show(target, value, { prefer = o.prefer, tone = o.tone, title = o.title })
		end
	end
	local function close()
		token += 1
		if hideFn then
			hideFn()
			hideFn = nil
		end
	end
	local function openAfter(delay: number)
		token += 1
		local mine = token
		task.delay(delay, function()
			if mine == token then
				open()
			end
		end)
	end

	table.insert(conns, target.MouseEnter:Connect(function()
		if Env.inputMode() ~= "touch" then
			openAfter(o.delay or Theme.Motion.tooltipDelay)
		end
	end))
	table.insert(conns, target.MouseLeave:Connect(close))
	table.insert(conns, target.SelectionGained:Connect(function()
		openAfter(0.5)
	end))
	table.insert(conns, target.SelectionLost:Connect(close))
	table.insert(conns, target.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.Touch then
			openAfter(Theme.Motion.longPress)
		end
	end))
	table.insert(conns, target.InputEnded:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.Touch then
			-- keep a long-press tip readable for a moment after release
			local h = hideFn
			token += 1
			if h then
				task.delay(1.5, function()
					if hideFn == h then
						close()
					end
				end)
			end
		end
	end))

	local self: any = {}
	function self.setText(value: any)
		source = value
		if hideFn then
			close()
			open()
		end
	end
	function self.destroy()
		close()
		for _, c in conns do
			c:Disconnect()
		end
		table.clear(conns)
	end
	-- keyboard: hide on Escape-like keys
	table.insert(conns, UserInputService.InputBegan:Connect(function(input: InputObject)
		if hideFn and input.KeyCode == Enum.KeyCode.Escape then
			close()
		end
	end))
	return self
end

return Tooltip
