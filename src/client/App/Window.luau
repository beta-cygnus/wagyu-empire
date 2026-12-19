--!strict
-- Window (G9b, internal): the host a screen controller's `root` lives in (design/specs/G9b_App.md §6.5).
-- With chrome: paper panel, 44 dp header (36 compact) with icon, title, back hint and ✕ (HintId <ScreenId>.Close),
-- body padding 12 dp (8 compact). Without chrome: a transparent host. Open / close animate the host's own
-- UIScale (never the screen's root).

local TweenService = game:GetService("TweenService")

local AppLogic = require(script.Parent.AppLogic)
local UiBits = require(script.Parent.UiBits)

local Window = {}

export type Window = {
	frame: Frame,
	body: Frame,
	setTitle: (title: string, icon: string) -> (),
	setClosable: (closable: boolean) -> (),
	layout: (pos: Vector2, size: Vector2, compact: boolean) -> (),
	show: (animated: boolean) -> (),
	hide: (animated: boolean) -> (),
	refreshHint: () -> (),
	destroy: () -> (),
}

function Window.new(app: any, id: string, chrome: boolean, onClose: () -> ()): Window
	local theme = app.Theme
	local compact = false
	local closable = true

	local frame = UiBits.new("Frame", {
		Name = "Window_" .. id,
		BackgroundTransparency = if chrome then 0 else 1,
		BackgroundColor3 = UiBits.color(theme, "paper"),
		Visible = false,
		Active = chrome,
		ClipsDescendants = false,
	}) :: Frame
	local scale = UiBits.new("UIScale", { Name = "WindowScale", Scale = 1, Parent = frame }) :: UIScale

	local header: Frame? = nil
	local titleLabel: TextLabel? = nil
	local iconLabel: TextLabel? = nil
	local closeButton: TextButton? = nil
	local backHint: TextLabel? = nil
	local bodyPadding: UIPadding? = nil

	local body = UiBits.new("Frame", {
		Name = "Body",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ClipsDescendants = chrome,
		Parent = frame,
	}) :: Frame

	if chrome then
		UiBits.corner(frame, 14)
		UiBits.stroke(frame, UiBits.color(theme, "ink"), 1.5, 0.6)
		local h = UiBits.new("Frame", {
			Name = "Header",
			BackgroundColor3 = UiBits.color(theme, "paperDark"),
			Size = UDim2.new(1, 0, 0, 44),
			Parent = frame,
		}) :: Frame
		UiBits.corner(h, 14)
		-- square off the header's lower corners
		UiBits.new("Frame", {
			Name = "HeaderBase",
			BackgroundColor3 = UiBits.color(theme, "paperDark"),
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.fromScale(0, 1),
			Size = UDim2.new(1, 0, 0, 14),
			Parent = h,
		})
		UiBits.new("Frame", {
			Name = "Rule",
			BackgroundColor3 = UiBits.color(theme, "vermilion"),
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.fromScale(0, 1),
			Size = UDim2.new(1, 0, 0, 2),
			ZIndex = 2,
			Parent = h,
		})
		iconLabel = UiBits.label(theme, {
			Name = "Icon",
			Text = "",
			TextSize = 20,
			Position = UDim2.fromOffset(10, 0),
			Size = UDim2.new(0, 28, 1, 0),
			ZIndex = 2,
			Parent = h,
		})
		titleLabel = UiBits.label(theme, {
			Name = "Title",
			style = "display",
			Text = "",
			TextSize = 18,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(44, 0),
			Size = UDim2.new(1, -140, 1, 0),
			ZIndex = 2,
			Parent = h,
		})
		backHint = UiBits.label(theme, {
			Name = "BackHint",
			TextScaled = true,
			style = "bold",
			Text = "",
			TextSize = 12,
			TextColor3 = UiBits.color(theme, "inkMuted"),
			TextXAlignment = Enum.TextXAlignment.Right,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -52, 0.5, 0),
			Size = UDim2.fromOffset(70, 20),
			ZIndex = 2,
			Parent = h,
		})
		local close = UiBits.new("TextButton", {
			Name = "Close",
			-- U+00D7 (Latin-1). U+2715 has no glyph in the font on the real engine and drew an empty box
			-- (review session screenshot, 2026-12-13 22:54).
			Text = "×",
			Font = UiBits.font(theme, "bold", Enum.Font.GothamBold),
			TextSize = 24,
			TextColor3 = UiBits.color(theme, "ink"),
			AutoButtonColor = true,
			BackgroundColor3 = UiBits.color(theme, "paper"),
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -4, 0.5, 0),
			Size = UDim2.fromOffset(44, 44),
			Selectable = true,
			ZIndex = 3,
			Parent = h,
		}) :: TextButton
		close:SetAttribute("HintId", id .. ".Close")
		UiBits.corner(close, 10)
		close.Activated:Connect(function()
			if closable then
				app.Sound.play("ui.back")
				onClose()
			end
		end)
		closeButton = close
		header = h
		body.Position = UDim2.fromOffset(0, 44)
		body.Size = UDim2.new(1, 0, 1, -44)
		bodyPadding = UiBits.padding(body, 12, 12, 12, 12)
	end

	local function refreshHint()
		if backHint then
			local label = app.Input.label("back")
			backHint.Text = if closable and label ~= "" then label else ""
		end
	end

	local function setTitle(title: string, icon: string)
		if titleLabel then
			titleLabel.Text = AppLogic.safeText(title)
		end
		if iconLabel then
			iconLabel.Text = AppLogic.safeText(icon)
		end
	end

	local function setClosable(value: boolean)
		closable = value
		if closeButton then
			closeButton.Visible = value
		end
		refreshHint()
	end

	local function layout(pos: Vector2, size: Vector2, isCompact: boolean)
		compact = isCompact
		frame.AnchorPoint = Vector2.new(0.5, 0.5)
		frame.Position = UDim2.fromOffset(pos.X + size.X / 2, pos.Y + size.Y / 2)
		frame.Size = UDim2.fromOffset(math.max(0, size.X), math.max(0, size.Y))
		if header then
			local hh = if compact then 36 else 44
			header.Size = UDim2.new(1, 0, 0, hh)
			body.Position = UDim2.fromOffset(0, hh)
			body.Size = UDim2.new(1, 0, 1, -hh)
			if closeButton then
				closeButton.Size = UDim2.fromOffset(44, if compact then 36 else 44)
			end
			if titleLabel then
				titleLabel.TextSize = if compact then 16 else 18
			end
		end
		if bodyPadding then
			local p = UDim.new(0, if compact then 8 else 12)
			bodyPadding.PaddingTop = p
			bodyPadding.PaddingBottom = p
			bodyPadding.PaddingLeft = p
			bodyPadding.PaddingRight = p
		end
	end

	local hideToken = 0

	local function show(animated: boolean)
		hideToken += 1
		frame.Visible = true
		refreshHint()
		if animated then
			scale.Scale = 0.92
			TweenService:Create(scale, TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
		else
			scale.Scale = 1
		end
	end

	local function hide(animated: boolean)
		hideToken += 1
		local token = hideToken
		if not animated then
			frame.Visible = false
			scale.Scale = 1
			return
		end
		local tween = TweenService:Create(scale, TweenInfo.new(0.10, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Scale = 0.95 })
		tween.Completed:Once(function()
			if token == hideToken then
				frame.Visible = false
				scale.Scale = 1
			end
		end)
		tween:Play()
	end

	return {
		frame = frame,
		body = body,
		setTitle = setTitle,
		setClosable = setClosable,
		layout = layout,
		show = show,
		hide = hide,
		refreshHint = refreshHint,
		destroy = function()
			frame:Destroy()
		end,
	}
end

return Window
