--!strict
-- HudQuestTracker (G9b, internal): the quest tracker at the top right (HintId Hud.QuestTracker) — the current
-- tutorial step first, else the current / claimable quest (G6b Quests.tracked). Gold "Claim!" state when the
-- objective is met. Tap opens Quests with { questId }.

local AppLogic = require(script.Parent.AppLogic)
local HudData = require(script.Parent.HudData)
local UiBits = require(script.Parent.UiBits)

local HudQuestTracker = {}

export type Tracker = {
	frame: TextButton,
	update: (state: any) -> (),
	layout: (compact: boolean, inTopRow: boolean, top: number, right: number) -> (),
	hasContent: () -> boolean,
}

function HudQuestTracker.new(app: any, parent: Frame): Tracker
	local theme = app.Theme
	local current: HudData.Tracked? = nil

	local frame = UiBits.new("TextButton", {
		Name = "QuestTracker",
		Text = "",
		AutoButtonColor = true,
		BackgroundColor3 = UiBits.color(theme, "paper"),
		BackgroundTransparency = 0.05,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -8, 0, 56),
		Size = UDim2.fromOffset(230, 56),
		Visible = false,
		Selectable = true,
		Parent = parent,
	}) :: TextButton
	frame:SetAttribute("HintId", "Hud.QuestTracker")
	UiBits.corner(frame, 12)
	local edge = UiBits.stroke(frame, UiBits.color(theme, "ink"), 1.5, 0.7)

	local tag = UiBits.label(theme, {
		Name = "Tag",
		style = "bold",
		Text = "📜",
		TextSize = 18,
		Position = UDim2.fromOffset(6, 0),
		Size = UDim2.new(0, 26, 1, 0),
		Parent = frame,
	})
	local title = UiBits.label(theme, {
		Name = "Title",
		style = "bold",
		Text = "",
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(36, 6),
		Size = UDim2.new(1, -44, 0, 18),
		Parent = frame,
	})
	local track = UiBits.new("Frame", {
		Name = "Track",
		BackgroundColor3 = UiBits.color(theme, "paperDark"),
		Position = UDim2.new(0, 36, 1, -20),
		Size = UDim2.new(1, -100, 0, 8),
		Parent = frame,
	})
	UiBits.corner(track, 4)
	local fill = UiBits.new("Frame", {
		Name = "Fill",
		BackgroundColor3 = UiBits.color(theme, "green"),
		Size = UDim2.fromScale(0, 1),
		Parent = track,
	})
	UiBits.corner(fill, 4)
	local count = UiBits.label(theme, {
		Name = "Count",
		style = "bold",
		Text = "",
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -8, 1, -26),
		Size = UDim2.fromOffset(60, 20),
		Parent = frame,
	})
	local stopPulse: () -> () = function() end
	local pulsing = false

	local function update(state: any)
		current = if state ~= nil then HudData.quest(state, app.Config) else nil
		local q = current
		if q == nil then
			frame.Visible = false
			return
		end
		frame.Visible = true
		tag.Text = if q.isTutorial then "🎓" else "📜"
		title.Text = AppLogic.safeText(q.title)
		local progress = math.clamp(q.progress / math.max(1, q.target), 0, 1)
		fill.Size = UDim2.fromScale(progress, 1)
		if q.claimable then
			count.Text = "Claim!"
			count.TextColor3 = UiBits.color(theme, "vermilion")
			fill.BackgroundColor3 = UiBits.color(theme, "gold")
			edge.Color = UiBits.color(theme, "gold")
			edge.Thickness = 2.5
			edge.Transparency = 0
			if not pulsing then
				pulsing = true
				stopPulse = UiBits.pulse(count, app.Fx.reducedMotion())
			end
		else
			count.Text = string.format("%s / %s", app.Format.compact(math.floor(q.progress)), app.Format.compact(q.target))
			count.TextColor3 = UiBits.color(theme, "ink")
			fill.BackgroundColor3 = UiBits.color(theme, "green")
			edge.Color = UiBits.color(theme, "ink")
			edge.Thickness = 1.5
			edge.Transparency = 0.7
			if pulsing then
				pulsing = false
				stopPulse()
			end
		end
	end

	frame.Activated:Connect(function()
		local q = current
		if app.Screens.has("Quests") then
			app.Screens.open("Quests", if q then { questId = q.id } else nil)
		end
	end)

	-- inTopRow: the tracker shares the top-bar row (wide viewports) and is then as tall as the top bar
	local function layout(compact: boolean, inTopRow: boolean, top: number, right: number)
		local height = if inTopRow then 44 elseif compact then 48 else 56
		frame.Size = UDim2.fromOffset(if compact then 210 else 230, height)
		frame.Position = UDim2.new(1, -right, 0, top)
		title.TextSize = if compact then 12 else 13
		title.Position = UDim2.fromOffset(36, if inTopRow then 3 else 6)
		track.Position = UDim2.new(0, 36, 1, if inTopRow then -14 else -20)
		count.Position = UDim2.new(1, -8, 1, if inTopRow then -22 else -26)
	end

	return {
		frame = frame,
		update = update,
		layout = layout,
		hasContent = function(): boolean
			return current ~= nil
		end,
	}
end

return HudQuestTracker
