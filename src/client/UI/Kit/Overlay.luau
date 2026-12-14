--!strict
-- Overlay (G9a): Modal dialogs, confirm / alert. Dialogs live in the App's popup layer (WE_Popups.Root),
-- above screens and overlays and below toasts, with their own scrim. Back / gamepad B closes a closable
-- dialog; non-closable dialogs swallow Back.

local Base = require(script.Parent.Base)
local ButtonModule = require(script.Parent.Button)
local Env = require(script.Parent.Env)
local Tween = require(script.Parent.Tween)
local Theme = require(script.Parent.Parent.Theme)

local Overlay = {}

local C = Theme.Color

local openCount = 0

-- Modal(props) → { instance, content, close(result?), isOpen(), setTitle, setBody, setButtonDisabled(i, on,
--                  reason?), button(i) → Button controller, destroy }
--   Opens immediately. props: title, icon, body (string), build ((content: Frame, modal) -> ()) for custom
--   content, buttons ({ { text, variant?, icon?, onActivated? ((modal) -> ()), closes? (default true),
--   result? (passed to onClosed; default = text), hold?, hint?, disabled?, disabledReason? } }; default one
--   "OK" button), width (420 dp), closable (default true: ✕, scrim tap and Back close with result nil),
--   onClosed ((result) -> ()), focus (index of the button selected first in gamepad mode; default last),
--   hint (HintId for the dialog panel)
function Overlay.Modal(props: any?): any
	local p = props or {}
	local layer = Env.popupLayer()
	local closable = p.closable ~= false
	local self: any = {}
	local isOpen = true
	local buttons: {any} = {}
	local removeBack: (() -> ())? = nil

	local root = Base.frame()
	root.Name = "KitModal"
	root.ZIndex = Theme.Z.modal

	local scrim = Instance.new("TextButton")
	scrim.Name = "Scrim"
	scrim.Text = ""
	scrim.AutoButtonColor = false
	scrim.BorderSizePixel = 0
	scrim.BackgroundColor3 = C.scrim
	scrim.BackgroundTransparency = 1
	scrim.Size = UDim2.new(1, 0, 1, 0)
	scrim.ZIndex = Theme.Z.modal
	scrim.Selectable = false
	scrim.Parent = root

	local layerSize = if layer then layer.AbsoluteSize / Env.layerScale(layer) else Vector2.new(800, 600)
	local width = math.min(p.width or Theme.Size.modalWidth, math.max(260, layerSize.X - 32))

	local dialog = Instance.new("Frame")
	dialog.Name = "Dialog"
	dialog.AnchorPoint = Vector2.new(0.5, 0.5)
	dialog.Position = UDim2.fromScale(0.5, 0.5)
	dialog.Size = UDim2.fromOffset(width, 0)
	dialog.AutomaticSize = Enum.AutomaticSize.Y
	dialog.BackgroundColor3 = C.paper
	dialog.BorderSizePixel = 0
	dialog.ZIndex = Theme.Z.modal + 1
	dialog.Active = true
	Base.corner(dialog, Theme.Radius.xl)
	Base.stroke(dialog, C.paperEdge, 1.5, 0)
	Base.padding(dialog, Theme.Space.lg)
	Base.list(dialog, "vertical", Theme.Space.md)
	Base.sizeConstraint(dialog, nil, Vector2.new(width, math.max(200, layerSize.Y - 32)))
	Base.selectionGroup(dialog)
	if p.hint then
		dialog:SetAttribute("HintId", p.hint)
	end
	dialog.Parent = root

	-- vermilion seal bar across the top: the game's signature accent
	local seal = Instance.new("Frame")
	seal.Name = "Seal"
	seal.BorderSizePixel = 0
	seal.BackgroundColor3 = C.vermilion
	seal.Size = UDim2.new(0, 36, 0, 4)
	seal.LayoutOrder = 0
	seal.ZIndex = Theme.Z.modal + 2
	Base.corner(seal, 2)
	seal.Parent = dialog

	-- header
	local header = Base.frame()
	header.Name = "Header"
	header.Size = UDim2.new(1, 0, 0, 0)
	header.AutomaticSize = Enum.AutomaticSize.Y
	header.LayoutOrder = 1
	header.ZIndex = Theme.Z.modal + 2
	header.Parent = dialog

	local icon = Base.text(p.icon or "", nil, { align = "center", autoShrink = false })
	icon.Name = "Icon"
	icon.TextSize = 26
	icon.Size = UDim2.fromOffset(32, 32)
	icon.ZIndex = Theme.Z.modal + 2
	icon.Visible = (p.icon or "") ~= ""
	icon.Parent = header

	local titleOffset = if icon.Visible then 40 else 0
	local title = Base.text(p.title or "", "heading", { autoSize = "y" })
	title.Name = "Title"
	title.Size = UDim2.new(1, -(titleOffset + (if closable then 48 else 0)), 0, 0)
	title.Position = UDim2.fromOffset(titleOffset, 2)
	title.TextSize = 20
	title.ZIndex = Theme.Z.modal + 2
	title.Parent = header

	-- body (scrolls when tall)
	local bodyScroll = Instance.new("ScrollingFrame")
	bodyScroll.Name = "Body"
	bodyScroll.BackgroundTransparency = 1
	bodyScroll.BorderSizePixel = 0
	bodyScroll.Size = UDim2.new(1, 0, 0, 0)
	bodyScroll.AutomaticSize = Enum.AutomaticSize.Y
	bodyScroll.CanvasSize = UDim2.new()
	bodyScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	bodyScroll.ScrollBarThickness = Theme.Size.scrollBar
	bodyScroll.ScrollBarImageColor3 = C.inkFaint
	bodyScroll.ScrollingDirection = Enum.ScrollingDirection.Y
	bodyScroll.LayoutOrder = 2
	bodyScroll.ZIndex = Theme.Z.modal + 2
	bodyScroll.Selectable = false
	Base.sizeConstraint(bodyScroll, nil, Vector2.new(math.huge, math.max(80, layerSize.Y - 200)))
	Base.list(bodyScroll, "vertical", Theme.Space.sm)
	bodyScroll.Parent = dialog

	local body = Base.text(p.body or "", "body", { autoSize = "y", wrap = true })
	body.Name = "Text"
	body.Size = UDim2.new(1, -8, 0, 0)
	body.TextSize = 15
	body.LayoutOrder = 1
	body.ZIndex = Theme.Z.modal + 2
	body.Visible = (p.body or "") ~= ""
	body.Parent = bodyScroll

	local content = Base.frame()
	content.Name = "Content"
	content.Size = UDim2.new(1, -8, 0, 0)
	content.AutomaticSize = Enum.AutomaticSize.Y
	content.LayoutOrder = 2
	content.ZIndex = Theme.Z.modal + 2
	Base.list(content, "vertical", Theme.Space.sm)
	content.Parent = bodyScroll

	-- buttons
	local row = Base.frame()
	row.Name = "Buttons"
	row.Size = UDim2.new(1, 0, 0, Theme.Size.buttonMd)
	row.LayoutOrder = 3
	row.ZIndex = Theme.Z.modal + 2
	Base.list(row, "horizontal", Theme.Space.sm, "end", "center")
	row.Parent = dialog

	self.instance = root
	self.content = content
	self.dialog = dialog

	local function finish(result: any)
		if not isOpen then
			return
		end
		isOpen = false
		openCount = math.max(0, openCount - 1)
		if removeBack then
			removeBack()
			removeBack = nil
		end
		Env.sound("ui.close")
		Tween.to(scrim, { BackgroundTransparency = 1 }, { duration = Theme.Motion.fast, force = true })
		local s = Tween.scaleOf(dialog)
		Tween.to(s, { Scale = 0.94 }, { duration = Theme.Motion.fast, style = Enum.EasingStyle.Quad, direction = Enum.EasingDirection.In })
		task.delay(if Env.reducedMotion() then 0 else Theme.Motion.fast, function()
			for _, b in buttons do
				b.destroy()
			end
			root:Destroy()
		end)
		if p.onClosed then
			Base.spawn(p.onClosed, result)
		end
	end

	local specs: {any} = p.buttons or { { text = "OK", variant = "primary" } }
	local n = #specs
	for i, spec in specs do
		local b: any
		b = ButtonModule.Button({
			text = spec.text,
			icon = spec.icon,
			variant = spec.variant or (if i == n then "primary" else "secondary"),
			hold = spec.hold,
			holdText = spec.holdText,
			hint = spec.hint,
			disabled = spec.disabled,
			disabledReason = spec.disabledReason,
			size = UDim2.new(1 / n, -math.ceil(Theme.Space.sm * (n - 1) / n), 0, Theme.Size.buttonMd),
			layoutOrder = i,
			name = "Button" .. i,
			onActivated = function()
				if not isOpen then
					return
				end
				if spec.onActivated then
					local ok, err = pcall(spec.onActivated, self)
					if not ok then
						warn("[Kit] Modal button failed: " .. tostring(err))
					end
				end
				if spec.closes ~= false then
					finish(if spec.result ~= nil then spec.result else spec.text)
				end
			end,
		})
		b.instance.ZIndex = Theme.Z.modal + 3
		b.instance.Parent = row
		table.insert(buttons, b)
	end

	local closeButton: any = nil
	if closable then
		closeButton = ButtonModule.IconButton({
			icon = Theme.Glyph.close,
			variant = "ghost",
			sizeName = "sm",
			label = "Close",
			name = "Close",
			autoBusy = false,
			sound = "ui.back",
			onActivated = function()
				finish(nil)
			end,
		})
		closeButton.instance.AnchorPoint = Vector2.new(1, 0)
		closeButton.instance.Position = UDim2.new(1, 4, 0, -6)
		closeButton.instance.Parent = header
		table.insert(buttons, closeButton)
	end

	scrim.Activated:Connect(function()
		if closable then
			finish(nil)
		else
			Tween.shake(dialog, 4, 0.2)
		end
	end)

	if type(p.build) == "function" then
		local ok, err = pcall(p.build, content, self)
		if not ok then
			warn("[Kit] Modal build failed: " .. tostring(err))
		end
	end

	function self.close(result: any?)
		finish(result)
	end
	function self.isOpen(): boolean
		return isOpen
	end
	function self.setTitle(text: string)
		title.Text = text
	end
	function self.setBody(text: string)
		body.Text = text
		body.Visible = text ~= ""
	end
	function self.button(i: number): any
		return buttons[i]
	end
	function self.setButtonDisabled(i: number, on: boolean, reason: string?)
		local b = buttons[i]
		if b then
			b.setDisabled(on, reason)
		end
	end
	function self.destroy()
		if isOpen then
			isOpen = false
			openCount = math.max(0, openCount - 1)
			if removeBack then
				removeBack()
			end
		end
		for _, b in buttons do
			b.destroy()
		end
		root:Destroy()
	end

	-- open
	if layer == nil then
		warn("[Kit] Modal: no popup layer available")
		isOpen = false
		if p.onClosed then
			Base.spawn(p.onClosed, nil)
		end
		return self
	end
	openCount += 1
	root.Parent = layer
	Env.sound("ui.open")
	Tween.to(scrim, { BackgroundTransparency = 0.45 }, { duration = Theme.Motion.base, force = true })
	if not Env.reducedMotion() then
		local s = Tween.scaleOf(dialog)
		s.Scale = 0.9
		Tween.to(s, { Scale = 1 }, { duration = Theme.Motion.slow, style = Enum.EasingStyle.Back })
	end
	removeBack = Env.onBack(function(): boolean
		if not isOpen then
			return false
		end
		if closable then
			finish(nil)
		end
		return true
	end)
	local focusIndex = p.focus or n
	local target = buttons[focusIndex]
	if target then
		Env.focus(target.button)
	end
	return self
end

-- True while any Kit dialog is open.
function Overlay.isAnyOpen(): boolean
	return openCount > 0
end

-- confirmAsync(props, callback) — non-yielding confirm. callback(confirmed: boolean).
--   props: title, body, icon, confirmText ("Confirm"), cancelText ("Cancel"), danger (confirm button uses
--   the danger variant), hold (true | seconds: hold-to-confirm), hint, confirmHint
function Overlay.confirmAsync(props: any?, callback: ((confirmed: boolean) -> ())?): any
	local p = props or {}
	return Overlay.Modal({
		title = p.title or "Are you sure?",
		body = p.body,
		icon = p.icon,
		hint = p.hint,
		width = p.width,
		build = p.build,
		buttons = {
			{ text = p.cancelText or "Cancel", variant = "secondary", result = false },
			{
				text = p.confirmText or "Confirm",
				variant = if p.danger then "danger" else (p.variant or "primary"),
				hold = p.hold,
				holdText = p.holdText,
				hint = p.confirmHint,
				result = true,
			},
		},
		onClosed = function(result: any)
			if callback then
				callback(result == true)
			end
		end,
	})
end

-- confirm(props) → boolean. YIELDS until the player answers: call it from a Button onActivated (which runs in
-- its own thread) or a task.spawn, never directly inside a screen's update / onOpen.
function Overlay.confirm(props: any?): boolean
	local event = Instance.new("BindableEvent")
	local answered = false
	local answer = false
	Overlay.confirmAsync(props, function(confirmed: boolean)
		answered = true
		answer = confirmed
		event:Fire()
	end)
	if not answered then
		event.Event:Wait()
	end
	event:Destroy()
	return answer
end

-- alert(props) — one-button notice. props: title, body, icon, okText ("OK"), onClosed
function Overlay.alert(props: any?): any
	local p = props or {}
	return Overlay.Modal({
		title = p.title,
		body = p.body,
		icon = p.icon,
		build = p.build,
		buttons = { { text = p.okText or "OK", variant = "primary" } },
		onClosed = p.onClosed,
	})
end

return Overlay
