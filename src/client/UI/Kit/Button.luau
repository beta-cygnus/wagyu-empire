--!strict
-- Button (G9a): the tactile "lipped" button. A face sits on a darker lip; hover lifts the face, press sinks
-- it into the lip, release springs back. Variants: primary, secondary, danger, ghost, gold, indigo, success.
-- States: disabled (with a reason shown on tap / hover), busy (spinner, ignores taps), hold-to-confirm.

local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Base = require(script.Parent.Base)
local Env = require(script.Parent.Env)
local KitMath = require(script.Parent.KitMath)
local Tooltip = require(script.Parent.Tooltip)
local Tween = require(script.Parent.Tween)
local Theme = require(script.Parent.Parent.Theme)

local ButtonModule = {}

local C = Theme.Color

-- Heights include the lip; the tappable Face is height - lip and is >= 44 dp for every size
-- (KitMath.buttonFaceHeight; checked by the KitMath spec).
local SIZES = {
	sm = { height = Theme.Size.buttonSm, text = 13, sub = 10, icon = 18, padX = 12, lip = KitMath.BUTTON_LIP.sm, minW = 44 },
	md = { height = Theme.Size.buttonMd, text = 15, sub = 11, icon = 20, padX = 16, lip = KitMath.BUTTON_LIP.md, minW = 96 },
	lg = { height = Theme.Size.buttonLg, text = 18, sub = 12, icon = 24, padX = 22, lip = KitMath.BUTTON_LIP.lg, minW = 140 },
}

local function variantTone(variant: string?): any
	local toneName = (Theme.ButtonVariants :: any)[variant or "primary"] or "vermilion"
	return Theme.tone(toneName)
end

local function makeSpinner(color: Color3): (Frame, () -> ())
	local spinner = Instance.new("Frame")
	spinner.Name = "Spinner"
	spinner.BackgroundTransparency = 1
	spinner.Size = UDim2.fromOffset(18, 18)
	spinner.AnchorPoint = Vector2.new(0.5, 0.5)
	spinner.Position = UDim2.fromScale(0.5, 0.5)
	spinner.Visible = false
	Base.corner(spinner, 9)
	local ring = Base.stroke(spinner, color, 2.5, 0)
	local grad = Instance.new("UIGradient")
	grad.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.7, 0.85),
		NumberSequenceKeypoint.new(1, 1),
	})
	grad.Parent = ring
	local tween: Tween? = nil
	local function setSpinning(on: boolean)
		if tween then
			tween:Cancel()
			tween = nil
		end
		spinner.Rotation = 0
		if on and not Env.reducedMotion() then
			local info = TweenInfo.new(0.8, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1)
			local t = TweenService:Create(spinner, info, { Rotation = 360 })
			t:Play()
			tween = t
		end
	end
	return spinner, function()
		setSpinning(spinner.Visible)
	end
end

-- Button(props) → controller
--   props: CommonProps + text, icon, subText, variant ("primary"), sizeName ("sm" | "md" | "lg", default
--   "md"), onActivated (may yield; runs in its own thread), disabled, disabledReason, busy,
--   autoBusy (default true: busy while onActivated runs), hold (true | seconds: hold-to-confirm),
--   holdText (shown while holding), sound ("ui.click"; false = silent), tooltip (string | () -> string)
--   Without props.size the button sizes to its content (min 44 dp wide, 96 dp for "md" text buttons).
function ButtonModule.Button(props: any?): any
	local p = props or {}
	local dims = SIZES[p.sizeName or "md"] or SIZES.md
	local variant: string = p.variant or "primary"
	local tone = variantTone(variant)
	local fixed = p.size ~= nil
	local square = (p.text == nil or p.text == "") and p.subText == nil
	local lip = if variant == "ghost" then 0 else dims.lip

	local root = Base.frame()
	root.Name = p.name or "Button"
	root.Size = UDim2.fromOffset(if square then dims.height else 0, dims.height)
	if not fixed and not square then
		root.AutomaticSize = Enum.AutomaticSize.X
	end

	local lipFrame = Instance.new("Frame")
	lipFrame.Name = "Lip"
	lipFrame.BorderSizePixel = 0
	lipFrame.Size = UDim2.new(1, 0, 1, -lip)
	lipFrame.Position = UDim2.fromOffset(0, lip)
	lipFrame.BackgroundColor3 = tone.press
	lipFrame.Visible = lip > 0
	Base.corner(lipFrame, Theme.Radius.md)
	lipFrame.Parent = root

	local face = Instance.new("TextButton")
	face.Name = "Face"
	face.Text = ""
	face.AutoButtonColor = false
	face.BorderSizePixel = 0
	face.BackgroundColor3 = tone.bg
	face.BackgroundTransparency = if variant == "ghost" then 1 else 0
	face.ClipsDescendants = true
	if fixed or square then
		face.Size = UDim2.new(1, 0, 1, -lip)
	else
		face.Size = UDim2.new(0, 0, 1, -lip)
		face.AutomaticSize = Enum.AutomaticSize.X
		Base.sizeConstraint(face, Vector2.new(if square then dims.height else dims.minW, 0), nil)
	end
	Base.corner(face, Theme.Radius.md)
	local stroke = Base.stroke(face, tone.stroke, 1, if variant == "ghost" then 1 else 0.35)
	Base.padding(face, { x = if square then 0 else dims.padX })
	local layout = Base.list(face, "horizontal", 6, "center", "center")
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	Base.selectable(face)
	face.Parent = root

	local holdFill = Instance.new("Frame")
	holdFill.Name = "HoldFill"
	holdFill.BorderSizePixel = 0
	holdFill.BackgroundColor3 = C.white
	holdFill.BackgroundTransparency = 0.72
	holdFill.Size = UDim2.fromScale(0, 1)
	holdFill.Visible = false
	Base.corner(holdFill, Theme.Radius.md)
	-- the fill must ignore the list layout: wrap it in a non-layout holder is impossible inside a list, so
	-- it lives on the lip-less root and is clipped by matching the face geometry
	holdFill.Parent = root
	holdFill.ZIndex = face.ZIndex + 1

	local icon = Base.text(p.icon or "", nil, { autoSize = "x", align = "center" })
	icon.Name = "Icon"
	icon.Size = UDim2.new(0, 0, 0, dims.icon + 4)
	icon.TextSize = dims.icon
	icon.TextColor3 = tone.fg
	icon.LayoutOrder = 1
	icon.Visible = (p.icon or "") ~= ""
	icon.Parent = face

	local column = Base.frame()
	column.Name = "Column"
	column.Size = UDim2.fromOffset(0, 0)
	column.AutomaticSize = Enum.AutomaticSize.XY
	column.LayoutOrder = 2
	Base.list(column, "vertical", 0, "center", "center")
	column.Visible = not square
	column.Parent = face

	local label = Base.text(p.text or "", "button", { autoSize = "x", align = "center" })
	label.Name = "Text"
	label.Size = UDim2.new(0, 0, 0, dims.text + 4)
	label.TextSize = dims.text
	label.TextColor3 = tone.fg
	label.LayoutOrder = 1
	label.Parent = column

	local sub = Base.text(p.subText or "", "caption", { autoSize = "x", align = "center" })
	sub.Name = "SubText"
	sub.Size = UDim2.new(0, 0, 0, dims.sub + 3)
	sub.TextSize = dims.sub
	sub.TextColor3 = tone.fg
	sub.TextTransparency = 0.15
	sub.LayoutOrder = 2
	sub.Visible = (p.subText or "") ~= ""
	sub.Parent = column

	local spinner, refreshSpinner = makeSpinner(tone.fg)

	Base.applyCommon(root, p)
	if p.size then
		-- keep the requested outer size (the face takes the lip into account already), but never below a
		-- full touch target (round F, E2): face height >= 44 dp and width >= 44 dp. The UISizeConstraint
		-- also holds when the size has a scale part or a screen resizes instance later.
		local minH = KitMath.buttonMinHeight(lip)
		local s: UDim2 = p.size
		root.Size = UDim2.new(s.X.Scale, KitMath.minOffset(s.X.Scale, s.X.Offset, KitMath.TOUCH_MIN),
			s.Y.Scale, KitMath.minOffset(s.Y.Scale, s.Y.Offset, minH))
		local minSize = Base.sizeConstraint(root, Vector2.new(KitMath.TOUCH_MIN, minH), nil)
		minSize.Name = "TouchMin"
	end

	local self: any = { instance = root, button = face }
	local onActivated = p.onActivated
	local disabled = p.disabled == true
	local disabledReason: string? = p.disabledReason
	local busy = false
	local manualBusy = false
	local hovering = false
	local pressed = false
	local highlightStop: (() -> ())? = nil
	local highlightStroke: UIStroke? = nil
	local holdSeconds: number? = if p.hold == true then Theme.Motion.hold elseif type(p.hold) == "number" then p.hold else nil
	local holdCancel: (() -> ())? = nil
	local holding = false
	local conns: {RBXScriptConnection} = {}
	local tip: any = nil

	local function faceRest(): UDim2
		return UDim2.fromOffset(0, 0)
	end

	local function paint()
		local t = tone
		if disabled then
			face.BackgroundColor3 = if variant == "ghost" then t.bg else C.paperDeep
			lipFrame.BackgroundColor3 = C.paperEdge
			stroke.Color = C.paperEdge
			label.TextColor3 = C.inkFaint
			sub.TextColor3 = C.inkFaint
			icon.TextColor3 = C.inkFaint
			icon.TextTransparency = 0.35
		else
			face.BackgroundColor3 = if hovering then t.hover else t.bg
			lipFrame.BackgroundColor3 = t.press
			stroke.Color = t.stroke
			label.TextColor3 = t.fg
			sub.TextColor3 = t.fg
			icon.TextColor3 = t.fg
			icon.TextTransparency = 0
		end
		if variant == "ghost" then
			face.BackgroundTransparency = if hovering and not disabled then 0 else 1
		end
		local spinnerStroke = spinner:FindFirstChildOfClass("UIStroke")
		if spinnerStroke then
			spinnerStroke.Color = t.fg
		end
	end

	local function setFaceOffset(y: number, duration: number, style: Enum.EasingStyle?)
		if lip <= 0 then
			return
		end
		Tween.to(face, { Position = UDim2.fromOffset(0, y) }, { duration = duration, style = style or Enum.EasingStyle.Quad })
		Tween.to(holdFill, { Position = UDim2.fromOffset(0, y) }, { duration = duration, style = style or Enum.EasingStyle.Quad })
	end

	local function showReason()
		Env.sound("ui.error")
		Tween.shake(root, 4, 0.25)
		if disabledReason and disabledReason ~= "" then
			Tooltip.show(face, disabledReason, { seconds = 2.5, tone = "ink" })
		end
	end

	local function setBusyVisual(on: boolean)
		local host = if (label.Text ~= "") then label else icon
		spinner.Parent = host
		spinner.Visible = on
		label.TextTransparency = if on and host == label then 1 else 0
		sub.TextTransparency = if on then 1 else 0.15
		icon.TextTransparency = if on and host == icon then 1 elseif on then 0.5 else (if disabled then 0.35 else 0)
		refreshSpinner()
	end

	local function fire()
		if disabled then
			showReason()
			return
		end
		if busy or onActivated == nil then
			return
		end
		if p.sound ~= false then
			Env.sound(if type(p.sound) == "string" then p.sound else "ui.click")
		end
		local handler = onActivated
		if p.autoBusy == false then
			Base.spawn(handler)
			return
		end
		busy = true
		face.Active = false
		local finished = false
		-- only show the spinner when the handler actually takes time (network round trips)
		task.delay(0.15, function()
			if not finished and busy then
				setBusyVisual(true)
			end
		end)
		task.spawn(function()
			local ok, err = pcall(handler)
			if not ok then
				warn("[Kit] Button onActivated failed: " .. tostring(err))
			end
			finished = true
			if not manualBusy then
				busy = false
				face.Active = true
				if root.Parent then
					setBusyVisual(false)
				end
			end
		end)
	end

	------------------------------------------------------------------------------- hold-to-confirm
	local function endHold(completed: boolean)
		if not holding then
			return
		end
		holding = false
		if holdCancel then
			holdCancel()
			holdCancel = nil
		end
		if completed then
			holdFill.Size = UDim2.fromScale(1, 1)
			Tween.pop(face, 1.06)
			fire()
		end
		Tween.to(holdFill, { Size = UDim2.fromScale(0, 1) }, { duration = Theme.Motion.base, force = true, onDone = function()
			if not holding then
				holdFill.Visible = false
			end
		end })
		if p.holdText then
			label.Text = p.text or ""
		end
	end

	local function beginHold()
		if holdSeconds == nil or holding then
			return
		end
		if disabled then
			showReason()
			return
		end
		if busy then
			return
		end
		holding = true
		holdFill.Visible = true
		holdFill.Size = UDim2.fromScale(0, 1)
		holdFill.Position = face.Position
		holdFill.BackgroundColor3 = if tone.fg == C.ink then C.ink else C.white
		holdFill.BackgroundTransparency = if tone.fg == C.ink then 0.82 else 0.7
		if p.holdText then
			label.Text = p.holdText
		end
		Env.sound("ui.toggle")
		holdCancel = Tween.animate(holdSeconds :: number, function(a: number)
			holdFill.Size = UDim2.new(a, 0, 1, -lip)
		end, {
			style = Enum.EasingStyle.Linear,
			force = true,
			onDone = function()
				holdCancel = nil
				endHold(true)
			end,
		})
	end

	--------------------------------------------------------------------------------- interactions
	table.insert(conns, face.MouseEnter:Connect(function()
		hovering = true
		if disabled then
			return
		end
		paint()
		Env.sound("ui.hover")
		setFaceOffset(-1, Theme.Motion.fast)
	end))
	table.insert(conns, face.MouseLeave:Connect(function()
		hovering = false
		pressed = false
		paint()
		setFaceOffset(0, Theme.Motion.fast)
		if holding then
			endHold(false)
		end
	end))
	table.insert(conns, face.SelectionGained:Connect(function()
		hovering = true
		paint()
	end))
	table.insert(conns, face.SelectionLost:Connect(function()
		hovering = false
		paint()
		if holding then
			endHold(false)
		end
	end))
	table.insert(conns, face.InputBegan:Connect(function(input: InputObject)
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
			pressed = true
			if not disabled and not busy then
				face.BackgroundColor3 = tone.press
				if variant == "ghost" then
					face.BackgroundTransparency = 0
				end
				setFaceOffset(lip - 1, Theme.Motion.instant)
				if lip <= 0 and not Env.reducedMotion() then
					Tween.to(Tween.scaleOf(face), { Scale = Theme.Motion.pressScale }, { duration = Theme.Motion.instant })
				end
			end
			if holdSeconds then
				beginHold()
			end
		end
	end))
	table.insert(conns, face.InputEnded:Connect(function(input: InputObject)
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
			pressed = false
			paint()
			setFaceOffset(if hovering and Env.inputMode() == "mouse" then -1 else 0, Theme.Motion.base, Enum.EasingStyle.Back)
			if lip <= 0 then
				Tween.to(Tween.scaleOf(face), { Scale = 1 }, { duration = Theme.Motion.base, style = Enum.EasingStyle.Back })
			end
			if holding then
				endHold(false)
			end
		end
	end))
	table.insert(conns, face.Activated:Connect(function()
		if holdSeconds then
			-- hold buttons fire from the hold; a plain tap explains how to use them
			if not holding and not disabled and not busy then
				Tooltip.show(face, p.holdHint or "Press and hold to confirm", { seconds = 1.8 })
			elseif disabled then
				showReason()
			end
			return
		end
		fire()
	end))
	-- gamepad A / keyboard Enter hold support while this button is selected
	table.insert(conns, UserInputService.InputBegan:Connect(function(input: InputObject)
		if holdSeconds and GuiService.SelectedObject == face then
			if input.KeyCode == Enum.KeyCode.ButtonA or input.KeyCode == Enum.KeyCode.Return then
				beginHold()
			end
		end
	end))
	table.insert(conns, UserInputService.InputEnded:Connect(function(input: InputObject)
		if holding and (input.KeyCode == Enum.KeyCode.ButtonA or input.KeyCode == Enum.KeyCode.Return) then
			endHold(false)
		end
	end))

	if p.tooltip ~= nil then
		tip = Tooltip.attach(face, p.tooltip)
	else
		tip = Tooltip.attach(face, function(): string?
			return if disabled then disabledReason else nil
		end)
	end

	---------------------------------------------------------------------------------- controller
	function self.setText(text: string?)
		label.Text = text or ""
		column.Visible = (text or "") ~= "" or sub.Visible
	end
	function self.setSubText(text: string?)
		sub.Text = text or ""
		sub.Visible = (text or "") ~= ""
		column.Visible = label.Text ~= "" or sub.Visible
	end
	function self.setIcon(value: string?)
		icon.Text = value or ""
		icon.Visible = (value or "") ~= ""
	end
	function self.setVariant(name: string)
		variant = name
		tone = variantTone(name)
		lipFrame.Visible = lip > 0 and name ~= "ghost"
		stroke.Transparency = if name == "ghost" then 1 else 0.35
		face.BackgroundTransparency = if name == "ghost" then 1 else 0
		paint()
	end
	function self.setDisabled(on: boolean, reason: string?)
		if disabled == (on == true) then
			disabledReason = reason
			return
		end
		disabled = on == true
		disabledReason = reason
		face.AutoButtonColor = false
		if holding and disabled then
			endHold(false)
		end
		paint()
	end
	function self.isDisabled(): boolean
		return disabled
	end
	function self.setBusy(on: boolean)
		busy = on == true
		manualBusy = busy
		face.Active = not busy
		setBusyVisual(busy)
	end
	function self.isBusy(): boolean
		return busy
	end
	function self.setOnActivated(fn: any)
		onActivated = fn
	end
	-- Attention state: gold ring + gentle breathing (static ring under reduced motion).
	local highlighted = false
	function self.setHighlight(on: boolean)
		if highlighted == on then return end
		highlighted = on
		if highlightStop then
			highlightStop()
			highlightStop = nil
		end
		if on then
			if highlightStroke == nil then
				local ring = Instance.new("UIStroke")
				ring.Name = "Highlight"
				ring.Color = C.gold
				ring.Thickness = 3
				ring.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
				ring.Parent = lipFrame
				highlightStroke = ring
			end
			(highlightStroke :: UIStroke).Enabled = true
			-- Keep hit boxes stable while the attention ring breathes.
			local ring = highlightStroke :: UIStroke
			ring.Transparency = 0
			if not Env.reducedMotion() then
				local glow = game:GetService("TweenService"):Create(ring,
					TweenInfo.new(0.7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
					{ Transparency = 0.48 })
				glow:Play()
				highlightStop = function() glow:Cancel() end
			end
		elseif highlightStroke then
			highlightStroke.Enabled = false
		end
	end
	function self.flash()
		Tween.pop(root, 1.08)
	end
	-- Runs the click programmatically (respects disabled / busy).
	function self.activate()
		fire()
	end
	function self.destroy()
		if holdCancel then
			holdCancel()
		end
		if highlightStop then
			highlightStop()
		end
		if tip then
			tip.destroy()
		end
		for _, c in conns do
			c:Disconnect()
		end
		root:Destroy()
	end

	face.Position = faceRest()
	paint()
	if p.busy then
		self.setBusy(true)
	end
	Base.mount(root, p)
	return self
end

-- IconButton(props): a square icon-only Button. Same props / controller; `icon` required, text ignored.
-- Defaults to variant "secondary" and a tooltip of props.label when given.
function ButtonModule.IconButton(props: any?): any
	local p = table.clone(props or {})
	p.text = nil
	p.subText = nil
	p.variant = p.variant or "secondary"
	if p.tooltip == nil and p.label then
		p.tooltip = p.label
	end
	return ButtonModule.Button(p)
end

return ButtonModule
