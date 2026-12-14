--!strict
-- Loading (G9b): the branded loading screen in WE_Loading (washi paper, vermilion seal, rotating ranch tips).
-- Raw Instances and the GAME_FRAME §11 palette only, so it renders even when a UI module is broken. It stays
-- exactly until the ranch is ready (no fake timer).

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Loading = {}

local PAPER = Color3.fromHex("F5EEDC")
local PAPER_DARK = Color3.fromHex("E6DCC3")
local INK = Color3.fromHex("1F1B18")
local INK_MUTED = Color3.fromHex("7A7065")
local VERMILION = Color3.fromHex("C8372D")
local GOLD = Color3.fromHex("D4A537")

local TIPS = {
	"Brushing and massaging keeps cattle calm — calm cattle grade higher.",
	"Better feed builds marbling. Watch the cost per minute, though!",
	"A finished cow does not wait forever: sell it or send it to the butchery while the market is kind.",
	"The auction index moves through the day. Check the ticker before you sell.",
	"Restaurant contracts pay far more than the auction for the right cut and grade.",
	"Breeding two strong parents is the surest road to a perfect BMS 12.",
	"Staff keep the ranch running while you are away — offline progress is capped, so check in often.",
	"Reputation opens new buyers, breeds and, one day, the family Legacy.",
	"Every A5 is announced to the whole server. Make them proud!",
}

export type Loading = {
	setStatus: (text: string) -> (),
	finish: (onDone: (() -> ())?) -> (),
	isFinished: () -> boolean,
}

local function new(className: string, props: { [string]: any }): any
	local inst = Instance.new(className) :: any
	local parent = props.Parent
	for k, v in props do
		if k ~= "Parent" then
			inst[k] = v
		end
	end
	if inst:IsA("GuiObject") then
		inst.BorderSizePixel = 0
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

function Loading.new(root: Frame): Loading
	local finished = false
	local gui = root:FindFirstAncestorOfClass("ScreenGui")

	local canvas = new("CanvasGroup", {
		Name = "Loading",
		BackgroundColor3 = PAPER,
		Size = UDim2.fromScale(1, 1),
		Active = true,
		GroupTransparency = 0,
		Parent = root,
	}) :: CanvasGroup
	new("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(PAPER, PAPER_DARK),
		Parent = canvas,
	})

	-- red seal (hanko) with the ranch mark
	local seal = new("Frame", {
		Name = "Seal",
		BackgroundColor3 = VERMILION,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.36),
		Size = UDim2.fromOffset(120, 120),
		Rotation = -6,
		Parent = canvas,
	}) :: Frame
	new("UICorner", { CornerRadius = UDim.new(0, 18), Parent = seal })
	new("UIStroke", { Color = PAPER, Thickness = 4, Transparency = 0.2, Parent = seal })
	new("TextLabel", {
		Name = "Mark",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Font = Enum.Font.GothamBlack,
		TextScaled = true,
		TextColor3 = PAPER,
		Text = "和牛",
		Parent = seal,
	})
	new("UIPadding", {
		PaddingTop = UDim.new(0, 16),
		PaddingBottom = UDim.new(0, 16),
		PaddingLeft = UDim.new(0, 12),
		PaddingRight = UDim.new(0, 12),
		Parent = seal:FindFirstChild("Mark"),
	})

	new("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.36, 76),
		Size = UDim2.fromOffset(520, 48),
		Font = Enum.Font.Merriweather,
		TextSize = 40,
		TextColor3 = INK,
		Text = "Wagyu Empire",
		Parent = canvas,
	})
	new("TextLabel", {
		Name = "Subtitle",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.36, 126),
		Size = UDim2.fromOffset(520, 22),
		Font = Enum.Font.GothamMedium,
		TextSize = 16,
		TextColor3 = INK_MUTED,
		Text = "Mizuho Province · est. by your family",
		Parent = canvas,
	})

	-- three dots that breathe while we wait
	local dots = new("Frame", {
		Name = "Dots",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.36, 166),
		Size = UDim2.fromOffset(60, 14),
		Parent = canvas,
	}) :: Frame
	local dotList = {}
	for i = 1, 3 do
		local d = new("Frame", {
			BackgroundColor3 = GOLD,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0, (i - 1) * 22 + 8, 0.5, 0),
			Size = UDim2.fromOffset(10, 10),
			Parent = dots,
		})
		new("UICorner", { CornerRadius = UDim.new(1, 0), Parent = d })
		dotList[i] = d
	end

	local status = new("TextLabel", {
		Name = "Status",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.36, 190),
		Size = UDim2.fromOffset(520, 20),
		Font = Enum.Font.GothamMedium,
		TextSize = 14,
		TextColor3 = INK_MUTED,
		Text = "Opening the ranch gates…",
		Parent = canvas,
	}) :: TextLabel

	local tip = new("TextLabel", {
		Name = "Tip",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -36),
		Size = UDim2.new(0.8, 0, 0, 44),
		Font = Enum.Font.Gotham,
		TextSize = 15,
		TextWrapped = true,
		TextColor3 = INK,
		Text = "",
		Parent = canvas,
	}) :: TextLabel
	new("UITextSizeConstraint", { MaxTextSize = 16, MinTextSize = 11, Parent = tip })

	local tipIndex = math.random(1, #TIPS)
	tip.Text = "💡 " .. TIPS[tipIndex]
	local t = 0
	local tipTimer = 0
	local conn: RBXScriptConnection
	conn = RunService.RenderStepped:Connect(function(dt: number)
		t += dt
		for i, d in dotList do
			local phase = math.sin(t * 4 - i * 0.7)
			local s = 8 + 4 * (phase + 1) / 2
			d.Size = UDim2.fromOffset(s, s)
		end
		tipTimer += dt
		if tipTimer >= 4.5 then
			tipTimer = 0
			tipIndex = (tipIndex % #TIPS) + 1
			tip.Text = "💡 " .. TIPS[tipIndex]
		end
	end)

	local function setStatus(text: string)
		if not finished then
			status.Text = text
		end
	end

	local function finish(onDone: (() -> ())?)
		if finished then
			return
		end
		finished = true
		status.Text = "Welcome back to the ranch!"
		local tween = TweenService:Create(canvas, TweenInfo.new(0.6, Enum.EasingStyle.Sine), { GroupTransparency = 1 })
		tween.Completed:Once(function()
			conn:Disconnect()
			canvas:Destroy()
			if gui then
				gui.Enabled = false
			end
			if onDone then
				onDone()
			end
		end)
		tween:Play()
	end

	return {
		setStatus = setStatus,
		finish = finish,
		isFinished = function(): boolean
			return finished
		end,
	}
end

return Loading
