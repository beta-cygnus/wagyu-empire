--!strict
-- UiBits (G9b, internal): tiny raw-Instance helpers for the App's own chrome (HUD, windows, loading screen).
-- Uses UI/Theme tokens when available and the GAME_FRAME §11 palette otherwise, so the shell renders even if a
-- UI module is broken.

local UiBits = {}

UiBits.PALETTE = {
	paper = Color3.fromHex("F5EEDC"),
	paperLight = Color3.fromHex("FBF7EC"),
	paperDark = Color3.fromHex("E6DCC3"),
	ink = Color3.fromHex("1F1B18"),
	inkSoft = Color3.fromHex("4A423B"),
	inkMuted = Color3.fromHex("7A7065"),
	vermilion = Color3.fromHex("C8372D"),
	gold = Color3.fromHex("D4A537"),
	goldLight = Color3.fromHex("F2D27A"),
	indigo = Color3.fromHex("2B4162"),
	green = Color3.fromHex("6A994E"),
	white = Color3.new(1, 1, 1),
}

function UiBits.color(theme: any, name: string): Color3
	local c = if type(theme) == "table" and type(theme.Color) == "table" then theme.Color[name] else nil
	if typeof(c) == "Color3" then
		return c
	end
	return (UiBits.PALETTE :: any)[name] or UiBits.PALETTE.ink
end

function UiBits.font(theme: any, name: string, fallback: Enum.Font?): Enum.Font
	local f = if type(theme) == "table" and type(theme.Font) == "table" then theme.Font[name] else nil
	if typeof(f) == "EnumItem" then
		return f :: any
	end
	return fallback or Enum.Font.Gotham
end

-- UiBits.new("Frame", { Name = "X", Size = ..., Parent = p }) — Parent is applied last.
function UiBits.new(className: string, props: { [string]: any }?): any
	local inst = Instance.new(className) :: any
	local parent = nil
	if props then
		for k, v in props do
			if k == "Parent" then
				parent = v
			else
				inst[k] = v
			end
		end
	end
	if inst:IsA("GuiObject") and (props == nil or props.BorderSizePixel == nil) then
		inst.BorderSizePixel = 0
	end
	if parent ~= nil then
		inst.Parent = parent
	end
	return inst
end

function UiBits.corner(parent: Instance, radius: number?): UICorner
	return UiBits.new("UICorner", { CornerRadius = UDim.new(0, radius or 10), Parent = parent })
end

function UiBits.stroke(parent: Instance, color: Color3, thickness: number?, transparency: number?): UIStroke
	return UiBits.new("UIStroke", {
		Color = color,
		Thickness = thickness or 1.5,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = parent,
	})
end

function UiBits.padding(parent: Instance, top: number, bottom: number?, left: number?, right: number?): UIPadding
	return UiBits.new("UIPadding", {
		PaddingTop = UDim.new(0, top),
		PaddingBottom = UDim.new(0, bottom or top),
		PaddingLeft = UDim.new(0, left or top),
		PaddingRight = UDim.new(0, right or left or top),
		Parent = parent,
	})
end

function UiBits.list(parent: Instance, horizontal: boolean, gap: number, align: string?): UIListLayout
	local layout = UiBits.new("UIListLayout", {
		FillDirection = if horizontal then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical,
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, gap),
		Parent = parent,
	})
	if horizontal then
		layout.VerticalAlignment = Enum.VerticalAlignment.Center
		if align == "center" then
			layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		elseif align == "end" then
			layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
		end
	else
		if align == "center" then
			layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		end
	end
	return layout
end

function UiBits.label(theme: any, props: { [string]: any }): TextLabel
	local p = table.clone(props)
	local style = p.style or "body"
	p.style = nil
	local fontName = if style == "bold" then "bold" elseif style == "heavy" then "heavy" elseif style == "medium" then "medium" elseif style == "display" then "display" else "body"
	local fallback = if style == "bold" then Enum.Font.GothamBold
		elseif style == "heavy" then Enum.Font.GothamBlack
		elseif style == "medium" then Enum.Font.GothamMedium
		elseif style == "display" then Enum.Font.Merriweather
		else Enum.Font.Gotham
	if p.Font == nil then
		p.Font = UiBits.font(theme, fontName, fallback)
	end
	if p.BackgroundTransparency == nil then
		p.BackgroundTransparency = 1
	end
	if p.TextColor3 == nil then
		p.TextColor3 = UiBits.color(theme, "ink")
	end
	if p.TextSize == nil then
		p.TextSize = 14
	end
	if p.RichText == nil then
		p.RichText = false
	end
	return UiBits.new("TextLabel", p)
end

-- Endless gentle pulse on a UIScale; returns a stop function. No-op when `reduced` is true.
function UiBits.pulse(target: GuiObject, reduced: boolean): () -> ()
	if reduced then
		return function() end
	end
	local TweenService = game:GetService("TweenService")
	local s = UiBits.new("UIScale", { Name = "Pulse", Scale = 1, Parent = target })
	local tween = TweenService:Create(
		s,
		TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ Scale = 1.1 }
	)
	tween:Play()
	return function()
		tween:Cancel()
		s:Destroy()
	end
end

return UiBits
