--!strict
-- HudTicker (G9b, internal): the market ticker at the bottom centre (HintId Hud.Ticker). One line every 5 s:
-- pushed lines first (Hud.pushTicker, Global shouts; queue cap 6, each shown once for its full own duration;
-- a push cuts a rotation line short but queues behind a pushed line), then the
-- rotation of market indices and active market events. Tap opens Market.

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local AppLogic = require(script.Parent.AppLogic)
local HudData = require(script.Parent.HudData)
local UiBits = require(script.Parent.UiBits)

local HudTicker = {}

local LINE_SECONDS = 5
local PUSHED_SECONDS = 6
local PUSH_CAP = 6

export type Ticker = {
	frame: TextButton,
	push: (text: string, icon: string?, seconds: number?) -> (),
	layout: (compact: boolean, bottom: number) -> (),
}

function HudTicker.new(app: any, parent: Frame): Ticker
	local theme = app.Theme
	local frame = UiBits.new("TextButton", {
		Name = "Ticker",
		Text = "",
		AutoButtonColor = true,
		BackgroundColor3 = UiBits.color(theme, "ink"),
		BackgroundTransparency = 0.25,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -8),
		Size = UDim2.fromOffset(440, 26),
		ClipsDescendants = true,
		Selectable = true,
		Parent = parent,
	}) :: TextButton
	frame:SetAttribute("HintId", "Hud.Ticker")
	local corner = UiBits.corner(frame, 13)
	local label = UiBits.label(theme, {
		Name = "Line",
		style = "medium",
		Text = "",
		TextSize = 13,
		TextColor3 = UiBits.color(theme, "paper"),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(1, -24, 1, 0),
		Parent = frame,
	})

	local pushed: { { text: string, seconds: number } } = {}
	local rotation = 0
	local destination = "Market"
	local nextRefresh = 0
	local function restock(state: any)
		local left = math.max(0, state.herd.offersAt - app.State.serverNow())
		return "Calves  ·  Refresh in " .. app.Format.duration(math.ceil(left))
	end
	local nextAt = 0
	local showingPushed = false -- the line on screen came from `pushed` (it keeps its full duration)

	local function show(raw: string)
		local text = AppLogic.safeText(raw)
		if label.Text == text then
			return
		end
		if app.Fx.reducedMotion() then
			label.Text = text
			return
		end
		local out = TweenService:Create(label, TweenInfo.new(0.15), { TextTransparency = 1 })
		out.Completed:Once(function()
			label.Text = text
			TweenService:Create(label, TweenInfo.new(0.2), { TextTransparency = 0 }):Play()
		end)
		out:Play()
	end

	local function advance()
		local now = os.clock()
		destination = "Market"
		frame.BackgroundColor3 = UiBits.color(theme,"ink")
		if #pushed > 0 then
			local item = table.remove(pushed, 1) :: { text: string, seconds: number }
			show(item.text)
			nextAt = now + item.seconds
			showingPushed = true
			return
		end
		showingPushed = false
		local state = app.State.get()
		if state == nil then
			nextAt = now + 1
			return
		end
		local lines = HudData.tickerLines(state, app.Config, app.State.serverNow(), app.Format.duration)
		if state.herd and state.herd.offersAt then
			table.insert(lines, 1, restock(state))
		end
		if #lines == 0 then
			show("🏮 Mizuho Province market")
		else
			rotation = (rotation % #lines) + 1
			if rotation == 1 and state.herd and state.herd.offersAt then
				destination = "CalfShop"
				frame.BackgroundColor3 = Color3.fromRGB(18,104,83)
				nextRefresh = now + 1
			end
			show(lines[rotation])
		end
		nextAt = now + LINE_SECONDS
	end

	RunService.Heartbeat:Connect(function()
		if not frame.Visible then return end
		local now = os.clock()
		if now >= nextAt then
			advance()
		elseif destination == "CalfShop" and now >= nextRefresh then
			nextRefresh = now + 1
			local state = app.State.get()
			if state and state.herd and state.herd.offersAt then label.Text = restock(state) end
		end
	end)

	frame.Activated:Connect(function()
		if app.Screens.has(destination) then
			app.Screens.toggle(destination)
		end
	end)

	local function push(text: string, icon: string?, seconds: number?)
		if type(text) ~= "string" or text == "" then
			return
		end
		local line = if type(icon) == "string" and icon ~= "" then icon .. " " .. text else text
		local secs = if type(seconds) == "number" and seconds > 0 then math.clamp(seconds, 2, 20) else PUSHED_SECONDS
		table.insert(pushed, { text = line, seconds = secs })
		while #pushed > PUSH_CAP do
			table.remove(pushed, 1)
		end
		-- a pushed line interrupts a rotation line after a short beat, but never a pushed line still on screen
		nextAt = AppLogic.tickerPushDeadline(nextAt, os.clock(), showingPushed)
	end

	local function layout(compact: boolean, bottom: number)
		frame.Size = if compact then UDim2.fromOffset(340, 22) else UDim2.fromOffset(440, 26)
		frame.Position = UDim2.new(0.5, 0, 1, -bottom)
		label.TextSize = if compact then 12 else 13
		corner.CornerRadius = UDim.new(0, if compact then 11 else 13)
	end

	return { frame = frame, push = push, layout = layout }
end

return HudTicker
