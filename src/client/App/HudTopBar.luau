--!strict
-- HudTopBar (G9b, internal): the HUD top bar — yen chip (tick-up, income per minute, floating deltas),
-- reputation chip (tier + progress), Legacy chip, time-skip pill and boost chips with countdowns.
-- HintIds: Hud.Yen, Hud.Reputation, Hud.Legacy, Hud.Boosts, Hud.Boost.<boostId>.

local RunService = game:GetService("RunService")

local AppLogic = require(script.Parent.AppLogic)
local HudData = require(script.Parent.HudData)
local UiBits = require(script.Parent.UiBits)

local HudTopBar = {}

type BoostView = { button: TextButton, label: TextLabel, id: string, endsAtLocal: number }

local TICK_SECONDS = 0.6
local FLOAT_WINDOW = 0.8
local MAX_FLOATERS = 3
local MAX_BOOST_CHIPS = 3

export type TopBar = {
	frame: Frame,
	height: () -> number,
	update: (state: any, changed: { [string]: boolean }?) -> (),
	snap: () -> (),
	layout: (compact: boolean, leftInset: number, rightInset: number, top: number?) -> (),
	anchor: (name: string) -> GuiObject?,
}

local function chip(theme: any, name: string, hint: string, parent: Instance, order: number): TextButton
	local b = UiBits.new("TextButton", {
		Name = name,
		AutoButtonColor = true,
		Text = "",
		BackgroundColor3 = UiBits.color(theme, "paper"),
		BackgroundTransparency = 0.05,
		Size = UDim2.new(0, 120, 1, 0),
		LayoutOrder = order,
		Selectable = true,
		Parent = parent,
	})
	b:SetAttribute("HintId", hint)
	UiBits.corner(b, 10)
	UiBits.stroke(b, UiBits.color(theme, "ink"), 1.5, 0.75)
	return b
end

local function showBubble(app: any, target: GuiObject, text: string)
	local ok = pcall(function()
		app.Kit.showTooltip(target, text, { seconds = 3, prefer = "below" })
	end)
	if not ok then
		app.Fx.floatText(text, target, { size = 14, seconds = 2.5 })
	end
end

function HudTopBar.new(app: any, parent: Frame): TopBar
	local theme = app.Theme
	local compact = false

	local frame = UiBits.new("Frame", {
		Name = "TopBar",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(8, 6),
		Size = UDim2.new(1, -16, 0, 44),
		Parent = parent,
	}) :: Frame
	local row = UiBits.new("Frame", { Name = "Row", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = frame })
	UiBits.list(row, true, 6)

	------------------------------------------------------------------------------------------ yen chip
	local yenChip = chip(theme, "Yen", "Hud.Yen", row, 1)
	yenChip.Size = UDim2.new(0, 178, 1, 0)
	UiBits.label(theme, { Name = "Icon", Text = "💴", TextSize = 20, Size = UDim2.new(0, 30, 1, 0), Position = UDim2.fromOffset(6, 0), Parent = yenChip })
	local token = yenChip:FindFirstChild("Icon") :: TextLabel
	token.Text = ""
	require(script.Parent.RanchPins).draw(token, "Yen")
	local yenLabel = UiBits.label(theme, {
		Name = "Amount",
		style = "heavy",
		Text = "¥0",
		TextSize = 18,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextScaled = true,
		Position = UDim2.fromOffset(38, 3),
		Size = UDim2.new(1, -44, 0.58, -2),
		Parent = yenChip,
	})
	UiBits.new("UITextSizeConstraint", { MaxTextSize = 19, MinTextSize = 10, Parent = yenLabel })
	local incomeLabel = UiBits.label(theme, {
		Name = "Income",
		style = "medium",
		Text = "",
		TextSize = 11,
		TextColor3 = UiBits.color(theme, "green"),
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.new(0, 38, 0.58, 0),
		Size = UDim2.new(1, -44, 0.42, -3),
		Parent = yenChip,
	})

	------------------------------------------------------------------------------------------ reputation chip
	local repChip = chip(theme, "Reputation", "Hud.Reputation", row, 2)
	repChip.Size = UDim2.new(0, 150, 1, 0)
	local repIcon = UiBits.label(theme, { Name = "Icon", Text = "", TextSize = 18, Size = UDim2.new(0, 28, 1, 0), Position = UDim2.fromOffset(4, 0), Parent = repChip })
	-- STUDIO round C: the tier name alone ("Unknown") read like a missing value, so the chip says what it is.
	local repCaption = UiBits.label(theme, {
		Name = "Caption",
		style = "medium",
		Text = "Reputation",
		TextSize = 9,
		TextColor3 = UiBits.color(theme, "inkSoft"),
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(34, 3),
		Size = UDim2.new(1, -40, 0, 10),
		Parent = repChip,
	})
	local repName = UiBits.label(theme, {
		Name = "Tier",
		style = "bold",
		Text = "",
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(34, 13),
		Size = UDim2.new(1, -40, 0, 16),
		Parent = repChip,
	})
	local repTrack = UiBits.new("Frame", {
		Name = "Track",
		BackgroundColor3 = UiBits.color(theme, "paperDark"),
		Position = UDim2.new(0, 34, 1, -11),
		Size = UDim2.new(1, -44, 0, 6),
		Parent = repChip,
	})
	UiBits.corner(repTrack, 3)
	local repFill = UiBits.new("Frame", {
		Name = "Fill",
		BackgroundColor3 = UiBits.color(theme, "gold"),
		Size = UDim2.fromScale(0, 1),
		Parent = repTrack,
	})
	UiBits.corner(repFill, 3)

	------------------------------------------------------------------------------------------ legacy chip
	local legacyChip = chip(theme, "Legacy", "Hud.Legacy", row, 3)
	legacyChip.Size = UDim2.new(0, 84, 1, 0)
	legacyChip.Visible = false
	local legacyLabel = UiBits.label(theme, {
		Name = "Points",
		style = "bold",
		Text = "🏯 0",
		TextSize = 15,
		Size = UDim2.fromScale(1, 1),
		Parent = legacyChip,
	})

	------------------------------------------------------------------------------------------ boosts row
	local boostRow = UiBits.new("Frame", {
		Name = "Boosts",
		BackgroundTransparency = 1,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.new(0, 0, 1, 0),
		LayoutOrder = 4,
		Parent = row,
	})
	boostRow:SetAttribute("HintId", "Hud.Boosts")
	UiBits.list(boostRow, true, 4)

	local skipPill = UiBits.new("Frame", {
		Name = "Skip",
		BackgroundColor3 = UiBits.color(theme, "indigo"),
		Size = UDim2.new(0, 132, 1, -8),
		LayoutOrder = 0,
		Visible = false,
		ClipsDescendants = true,
		Parent = boostRow,
	})
	UiBits.corner(skipPill, 8)
	local skipFill = UiBits.new("Frame", {
		Name = "Fill",
		BackgroundColor3 = UiBits.color(theme, "gold"),
		BackgroundTransparency = 0.55,
		Size = UDim2.fromScale(0, 1),
		Parent = skipPill,
	})
	local skipLabel = UiBits.label(theme, {
		Name = "Text",
		style = "bold",
		TextSize = 12,
		TextColor3 = UiBits.color(theme, "paper"),
		Size = UDim2.fromScale(1, 1),
		Text = "",
		ZIndex = 2,
		Parent = skipPill,
	})

	local boostViews: { [string]: BoostView } = {}
	local moreBoosts = UiBits.new("TextLabel", {
		Name = "MoreBoosts",
		BackgroundColor3 = UiBits.color(theme, "paper"),
		BackgroundTransparency = 0.05,
		Font = UiBits.font(theme, "bold", Enum.Font.GothamBold),
		TextSize = 12,
		TextColor3 = UiBits.color(theme, "ink"),
		Size = UDim2.new(0, 36, 1, -8),
		LayoutOrder = 100,
		Visible = false,
		Parent = boostRow,
	})
	UiBits.corner(moreBoosts, 8)
	local boostData: { [string]: HudData.BoostChip } = {}

	------------------------------------------------------------------------------------------ yen logic
	local displayed = 0
	local fromValue = 0
	local target = 0
	local animT = 1
	local initialised = false
	local windowSum = 0
	local windowStart = 0
	local floaters = 0
	local perMin = 0

	local function setYenText(v: number)
		yenLabel.Text = app.Format.yen(v)
	end

	local function snap()
		local state = app.State.get()
		if state == nil then
			return
		end
		local balance, income = HudData.yen(state)
		target = balance
		displayed = balance
		fromValue = balance
		animT = 1
		windowSum = 0
		windowStart = 0
		perMin = income
		initialised = true
		setYenText(balance)
	end

	local function showFloater(sum: number)
		if floaters >= MAX_FLOATERS then
			return
		end
		floaters += 1
		local text = (if sum >= 0 then "+" else "−") .. app.Format.yen(math.abs(sum))
		local color = if sum >= 0 then UiBits.color(theme, "green") else UiBits.color(theme, "vermilion")
		app.Fx.floatText(text, yenChip, { color = color, size = 18, seconds = 1.1 })
		if sum > 0 then
			app.Sound.play("yen.gain")
			app.Fx.pop(token, { scale = 1.32, seconds = 0.22 })
		end
		task.delay(1.1, function()
			floaters -= 1
		end)
	end

	local function onBalance(balance: number)
		if not initialised then
			snap()
			return
		end
		if balance == target then
			return
		end
		local delta = balance - target
		fromValue = displayed
		target = balance
		animT = 0
		if app.Fx.reducedMotion() then
			animT = 1
			displayed = balance
			setYenText(balance)
		end
		if windowStart == 0 then
			windowStart = os.clock()
		end
		windowSum += delta
	end

	RunService.Heartbeat:Connect(function(dt: number)
		if animT < 1 then
			animT = math.min(1, animT + dt / TICK_SECONDS)
			local e = 1 - (1 - animT) ^ 3
			displayed = fromValue + (target - fromValue) * e
			setYenText(if animT >= 1 then target else displayed)
		end
		if windowStart > 0 and os.clock() - windowStart >= FLOAT_WINDOW then
			local sum = windowSum
			windowSum = 0
			windowStart = 0
			if sum ~= 0 and math.abs(sum) >= AppLogic.floaterThreshold(target, perMin) then
				showFloater(sum)
			end
		end
		-- boost countdowns between patches (local clock; resynced on every state update)
		local now = os.clock()
		for _, view in boostViews do
			local remaining = math.max(0, view.endsAtLocal - now)
			local fill = view.button:FindFirstChild("TimeLeft")
			if fill and fill:IsA("Frame") then
				local duration = math.max(1,fill:GetAttribute("Duration") or 0,remaining)
				if fill:GetAttribute("Duration") ~= duration then fill:SetAttribute("Duration",duration) end
				fill.Size = UDim2.fromOffset(84*remaining/duration,3)
			end
			view.label.Text = app.Format.duration(remaining)
		end
	end)

	------------------------------------------------------------------------------------------ taps
	yenChip.Activated:Connect(function()
		if app.Screens.isUnlocked("Store") then
			app.Screens.toggle("Store")
		else
			showBubble(app, yenChip, string.format("Income: %s / min", app.Format.yen(perMin)))
		end
	end)
	repChip.Activated:Connect(function()
		local state = app.State.get()
		if state == nil then
			return
		end
		local rep = HudData.reputation(state, app.Config)
		if rep == nil then
			return
		end
		local text = if rep.nextName and rep.nextPoints
			then string.format("%s / %s to %s", app.Format.number(math.floor(rep.points)), app.Format.number(rep.nextPoints), rep.nextName)
			else string.format("%s — the highest tier (%s points)", rep.name, app.Format.number(math.floor(rep.points)))
		showBubble(app, repChip, AppLogic.safeText("Reputation: " .. text))
	end)
	legacyChip.Activated:Connect(function()
		if app.Screens.isUnlocked("Prestige") then
			app.Screens.toggle("Prestige")
		else
			showBubble(app, legacyChip, "Legacy points — spend them on permanent perks.")
		end
	end)

	------------------------------------------------------------------------------------------ update
	local function updateBoosts(state: any)
		local list = HudData.boosts(state, app.Config)
		table.sort(list, function(a, b)
			return a.remaining > b.remaining
		end)
		local keep: { [string]: boolean } = {}
		local now = os.clock()
		for i, b in list do
			if i > MAX_BOOST_CHIPS then
				break
			end
			keep[b.id] = true
			boostData[b.id] = b
			local view = boostViews[b.id]
			if view == nil then
				local button = UiBits.new("TextButton", {
					Name = "Boost_" .. b.id,
					Text = "",
					AutoButtonColor = true,
					BackgroundColor3 = UiBits.color(theme, "paper"),
					BackgroundTransparency = 0.05,
					Size = UDim2.new(0, 92, 1, -8),
					Selectable = true,
					Parent = boostRow,
				})
				button:SetAttribute("HintId", "Hud.Boost." .. b.id)
				UiBits.corner(button, 8)
				local accent = if b.color then Color3.fromHex(b.color) else UiBits.color(theme, "gold")
				UiBits.stroke(button, accent, 2, 0.1)
				button.BackgroundColor3 = accent:Lerp(Color3.fromRGB(255,251,231),0.68)
				local fill = UiBits.new("Frame", {
					Name = "TimeLeft", BackgroundColor3 = accent, BorderSizePixel = 0,
					Position = UDim2.new(0,4,1,-4), Size = UDim2.new(1,-8,0,3), Parent = button,
				})
				UiBits.corner(fill,2)
				UiBits.label(theme, { Name = "Icon", Text = AppLogic.safeText(b.icon), TextSize = 15, Size = UDim2.new(0, 24, 1, 0), Position = UDim2.fromOffset(4, 0), Parent = button })
				local label = UiBits.label(theme, {
					Name = "Time",
					style = "bold",
					TextSize = 12,
					TextXAlignment = Enum.TextXAlignment.Left,
					Position = UDim2.fromOffset(28, 0),
					Size = UDim2.new(1, -30, 1, 0),
					Text = "",
					Parent = button,
				})
				local id = b.id
				button.Activated:Connect(function()
					local data = boostData[id]
					if data then
						local left = 0
						local v = boostViews[id]
						if v then
							left = math.max(0, v.endsAtLocal - os.clock())
						end
						showBubble(app, button, AppLogic.safeText(string.format("%s %s — %s (%s left)", data.icon, data.name, data.desc, app.Format.duration(left))))
					end
				end)
				view = { button = button, label = label, id = b.id, endsAtLocal = now + b.remaining }
				boostViews[b.id] = view
				app.Fx.pop(button)
			end
			local age = math.max(0, app.State.serverNow() - app.State.stamp())
			view.endsAtLocal = now + math.max(0, b.remaining - age)
			view.button.LayoutOrder = i
		end
		for id, view in boostViews do
			if not keep[id] then
				view.button:Destroy()
				boostViews[id] = nil
				boostData[id] = nil
			end
		end
		local extra = #list - MAX_BOOST_CHIPS
		moreBoosts.Visible = extra > 0
		moreBoosts.Text = if extra > 0 then "+" .. tostring(extra) else ""
	end

	local function updateSkip(state: any)
		local pending, total = HudData.skip(state)
		if pending > 0 then
			skipPill.Visible = true
			skipLabel.Text = "⏩ Skipping… " .. app.Format.duration(pending)
			local progress = if total > 0 then math.clamp(1 - pending / total, 0, 1) else 0
			skipFill.Size = UDim2.fromScale(progress, 1)
		else
			skipPill.Visible = false
		end
	end

	local function update(state: any, changed: { [string]: boolean }?)
		if state == nil then
			return
		end
		local function has(key: string): boolean
			return changed == nil or changed[key] == true
		end
		if has("wallet") then
			local balance, income = HudData.yen(state)
			perMin = income
			incomeLabel.Text = if income >= 1 then "+" .. app.Format.yen(income) .. "/min" else ""
			onBalance(balance)
		end
		if has("reputation") or has("derived") then
			local rep = HudData.reputation(state, app.Config)
			repChip.Visible = rep ~= nil
			if rep then
				repIcon.Text = AppLogic.safeText(rep.icon)
				repName.Text = AppLogic.safeText(rep.name)
				repFill.Size = UDim2.fromScale(rep.progress, 1)
			end
		end
		if has("prestige") or has("unlocks") or has("stats") then
			local visible, points = HudData.legacy(state)
			legacyChip.Visible = visible
			legacyLabel.Text = "🏯 " .. app.Format.compact(points)
		end
		if has("boosts") then
			updateBoosts(state)
		end
		if has("monetization") then
			updateSkip(state)
		end
	end

	local function height(): number
		return if compact then 36 else 44
	end

	local function layout(isCompact: boolean, leftInset: number, rightInset: number, top: number?)
		compact = isCompact
		local h = height()
		frame.Position = UDim2.fromOffset(leftInset, if type(top) == "number" then top else (if isCompact then 4 else 6))
		repCaption.TextSize = if isCompact then 8 else 9
		repCaption.Position = UDim2.fromOffset(34, if isCompact then 2 else 3)
		repName.TextSize = if isCompact then 11 else 13
		repName.Position = UDim2.fromOffset(34, if isCompact then 10 else 13)
		repName.Size = UDim2.new(1, -40, 0, if isCompact then 14 else 16)
		repTrack.Position = UDim2.new(0, 34, 1, if isCompact then -9 else -11)
		frame.Size = UDim2.new(1, -(leftInset + rightInset), 0, h)
		yenChip.Size = UDim2.new(0, if isCompact then 150 else 178, 1, 0)
		repChip.Size = UDim2.new(0, if isCompact then 124 else 150, 1, 0)
		incomeLabel.TextSize = if isCompact then 10 else 11
	end

	local function anchor(name: string): GuiObject?
		local target: GuiObject? = nil
		if name == "yen" then
			target = yenChip
		elseif name == "reputation" then
			target = repChip
		elseif name == "legacy" then
			target = legacyChip
		elseif name == "boosts" then
			target = boostRow
		end
		if target and target.Visible and frame.Visible then
			return target
		end
		return nil
	end

	return {
		frame = frame,
		height = height,
		update = update,
		snap = snap,
		layout = layout,
		anchor = anchor,
	}
end

return HudTopBar
