--!strict
-- Quests screen (G12b). Three tabs:
--   * Story  — the tutorial chain: current step card (progress, reward, Claim / "Show me" / guide toggle),
--              chain progress (segmented bar) and the list of every step (done / current / upcoming).
--   * Side   — one card per side line (active, finished or locked with the exact reason), claimable first.
--   * Daily  — the three daily quests (progress, reward, Claim, one free re-roll), the all-clear bonus and the
--              countdown to the next UTC reset.
-- Data: state.derived.quests (G6b §5), Config.QuestDefs. Commands: Quests.Claim { questId },
-- Quests.RerollDaily { slot }. The tutorial guide overlay (Tutorial.luau) is paused / resumed through the
-- LocalPlayer attribute WE_TutorialPaused (client only, session only).
-- onOpen params (all optional, unknown fields ignored): { questId: string? , tab: "tutorial"|"side"|"daily"? }.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Kit = require(script.Parent.Parent.Kit.Kit)
local Theme = require(script.Parent.Parent.Theme)
local AppTypes = require(script.Parent.Parent.Parent.App.Types)
type App = AppTypes.App

local Shared: any = ReplicatedStorage:WaitForChild("Shared")
local Rewards: any = require(Shared.Core.Lib.Rewards)
local Requirements: any = require(Shared.Core.Requirements)

local PAUSE_ATTR = "WE_TutorialPaused"

local CLAIM_ERRORS = {
	NotReady = "Finish the objective first — keep going!",
	Invalid = "That reward was already claimed.",
	Locked = "Finish the earlier quests in this line first.",
	NotFound = "That quest has moved on — the board is refreshing.",
}
local REROLL_ERRORS = {
	Limit = "You have used today's free re-roll.",
	Invalid = "Only unfinished quests can be re-rolled.",
	NotFound = "That daily quest is no longer available.",
}

-- Friendly text for the gates of side lines (GAME_FRAME §12).
local FLAG_TEXT: { [string]: string } = {
	["sys.facilities"] = "Sell your first animal to open Facilities",
	["sys.processing"] = "Build the Butchery",
	["sys.contracts"] = "Build the Sales Office",
	["sys.staff"] = "Build the Bunkhouse",
	["sys.breeding"] = "Build the Genetics Lab",
	["sys.research"] = "Build the Research Institute",
	["sys.retail"] = "Build the Farm Shop",
	["sys.prestige"] = "Reach National reputation (tier 4)",
}

-- BEGIN PURE RewardPreview
-- G6b (round D): every claim pays at most MAX_CLAIM_YEN_MINUTES yenMinutes after quests.rewardMult (and, for the
-- login calendar, the week bonus). The preview mirrors the server's scaleReward exactly (yen rounded to whole yen,
-- yenMinutes to hundredths, then capped) so the "about ¥X now" figure matches what the claim pays. Plain tables
-- only (no Roblox API); the same block lives in Quests, Daily and Achievements and is loaded headlessly by
-- tests/specs/ScreensDRewards.spec.luau.
local RewardPreview = {}

-- The per-claim yenMinutes cap of a defs table (QuestDefs / AchievementDefs / DailyRewards); nil = uncapped.
function RewardPreview.cap(defs: any): number?
	local c = if type(defs) == "table" then defs.MAX_CLAIM_YEN_MINUTES else nil
	if type(c) == "number" and c == c and c ~= math.huge and c >= 0 then
		return c
	end
	return nil
end

-- Copy of `reward` with yen / yenMinutes multiplied by `mult` and yenMinutes clamped to `capMinutes`.
function RewardPreview.scale(reward: any, mult: number, capMinutes: number?): any
	if type(reward) ~= "table" then
		return reward
	end
	local m = if type(mult) == "number" and mult == mult and mult ~= math.huge and mult ~= -math.huge then mult else 1
	local out = table.clone(reward)
	if type(out.yen) == "number" then
		out.yen = math.max(0, math.floor(out.yen * m + 0.5))
	end
	if type(out.yenMinutes) == "number" then
		local v = math.max(0, math.floor(out.yenMinutes * m * 100 + 0.5) / 100)
		if type(capMinutes) == "number" and capMinutes == capMinutes and capMinutes >= 0 then
			v = math.min(v, capMinutes)
		end
		out.yenMinutes = v
	end
	return out
end
-- END PURE RewardPreview

-- BEGIN PURE DailyGate
-- Round H (G6b decision E): while derived.quests.daily.locked, the Daily tab says what still keeps the daily
-- quests closed, from derived.quests.daily.unlock = { sold, soldNeeded, secondsLeft }. `key` changes with the
-- case so the notice row is rebuilt with the matching countdown; `wait` = seconds for that countdown (0 = none).
-- Plain tables only; loaded headlessly by tests/specs/ScreensDRoundH.spec.luau.
local DailyGate = {}

function DailyGate.ordinal(n: number): string
	local k = math.max(0, math.floor(n))
	local tens = k % 100
	if tens >= 11 and tens <= 13 then
		return `{k}th`
	end
	local last = k % 10
	if last == 1 then
		return `{k}st`
	elseif last == 2 then
		return `{k}nd`
	elseif last == 3 then
		return `{k}rd`
	end
	return `{k}th`
end

local function gateNum(x: any): number
	return if type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge then x else 0
end

function DailyGate.describe(unlock: any): { key: string, title: string, body: string, wait: number, prefix: string, doneText: string }
	local title = "Daily quests open soon"
	if type(unlock) ~= "table" then
		return { key = "locked", title = title, body = "Your three daily quests open in a moment.", wait = 0, prefix = "", doneText = "" }
	end
	local need = math.max(0, math.floor(gateNum(unlock.soldNeeded)))
	local salesLeft = math.max(0, need - math.max(0, math.floor(gateNum(unlock.sold))))
	local secs = math.max(0, math.ceil(gateNum(unlock.secondsLeft)))
	local more = if salesLeft == 1 then "1 more sale to go" else `{salesLeft} more sales to go`
	if salesLeft > 0 and secs > 0 then
		return {
			key = "locked.both",
			title = title,
			body = `Three daily quests open after your {DailyGate.ordinal(need)} sale ({more}), once your ranch has settled in.`,
			wait = secs,
			prefix = "Settling in: ",
			doneText = "Settled in. Now just the sale.",
		}
	elseif salesLeft > 0 then
		return {
			key = "locked.sale",
			title = title,
			body = `Three daily quests open after your {DailyGate.ordinal(need)} sale ({more}). Sell a finished animal at the Market.`,
			wait = 0,
			prefix = "",
			doneText = "",
		}
	elseif secs > 0 then
		return {
			key = "locked.time",
			title = title,
			body = "Your ranch is settling in. Three daily quests open when the timer runs out.",
			wait = secs,
			prefix = "Opens in ",
			doneText = "Opening now…",
		}
	end
	return { key = "locked", title = title, body = "Your three daily quests open in a moment.", wait = 0, prefix = "", doneText = "" }
end
-- END PURE DailyGate

local Screen = {
	id = "Quests",
	title = "Quests",
	icon = "📜",
	order = 40,
	slices = { "quests", "derived", "unlocks", "stats", "runStats" },
}

local function num(x: any): number
	if type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge then
		return x
	end
	return 0
end

local function claimableOf(state: any): number
	local derived = state and state.derived
	local dq = if type(derived) == "table" then derived.quests else nil
	if type(dq) == "table" then
		return math.max(0, math.floor(num(dq.claimable)))
	end
	return 0
end

function Screen.badge(state: any, _app: App): (number | boolean)?
	local n = claimableOf(state)
	if n > 0 then
		return n
	end
	return nil
end

local function unitValue(app: App, unit: string?, n: number): string
	if unit == "yen" then
		return app.Format.yen(n)
	elseif unit == "kg" then
		return app.Format.kg(n)
	elseif unit == "time" then
		return app.Format.duration(n)
	end
	return app.Format.number(math.floor(n))
end

local function progressText(app: App, unit: string?, progress: number, target: number): string
	if unit == "bms" then
		return `BMS {app.Format.number(math.floor(progress))} / {app.Format.number(math.floor(target))}`
	elseif unit == "tier" then
		return `Tier {app.Format.number(math.floor(progress))} / {app.Format.number(math.floor(target))}`
	end
	return `{unitValue(app, unit, progress)} / {unitValue(app, unit, target)}`
end

local function requirementText(state: any, req: any): string
	if req == nil then
		return ""
	end
	local ok, missing = pcall(Requirements.missing, state, req)
	if not ok or type(missing) ~= "table" or #missing == 0 then
		return "Unlocks soon"
	end
	local parts: { string } = {}
	for _, m in missing do
		if type(m) == "string" then
			local flag = string.match(m, "^unlock:(.+)$")
			if flag then
				table.insert(parts, FLAG_TEXT[flag] or ("Unlock " .. flag))
			else
				local key, need = string.match(m, "^%a+:(.-)>=(.+)$")
				if key then
					table.insert(parts, `{key} {need}+`)
				else
					table.insert(parts, m)
				end
			end
		end
	end
	return "🔒 " .. table.concat(parts, " · ")
end

-- Event feedback (registered once at boot, works while the screen is closed). Throttled: an offline catch-up
-- can complete several quests in one batch.
function Screen.init(app: App)
	local defs = app.Config.QuestDefs
	local lastAt = -math.huge
	local pending = 0
	local flushScheduled = false
	local function flush()
		flushScheduled = false
		if pending > 0 then
			app.Toasts.show(`📜 {pending} more quest{if pending == 1 then "" else "s"} complete — rewards are waiting on the Quest board`, "reward")
			pending = 0
			lastAt = os.clock()
		end
	end
	app.Net.onEvent("Quests.Completed", function(payload: any)
		if type(payload) ~= "table" or type(payload.questId) ~= "string" then
			return
		end
		local now = os.clock()
		if now - lastAt < 2.5 then
			pending += 1
			if not flushScheduled then
				flushScheduled = true
				task.delay(2.5, flush)
			end
			return
		end
		lastAt = now
		local questId: string = payload.questId
		local text: string
		if string.sub(questId, 1, 6) == "daily." then
			text = "📅 Daily quest complete — claim it on the Quest board"
		else
			local quest = defs.quests[questId]
			local title = if quest then quest.title else "Quest"
			if quest and quest.lineId == "tutorial" then
				text = `✅ Step complete: {title} — claim your reward`
			else
				text = `📜 Quest complete: {title} — claim your reward`
			end
		end
		app.Sound.play("quest.complete")
		app.Toasts.show(text, "reward")
	end)
end

function Screen.build(app: App): AppTypes.ScreenController
	Kit.init(app)
	local maid = Kit.Maid.new()
	local config = app.Config
	local defs = config.QuestDefs
	local tutorialQuests: { any } = defs.tutorial.quests

	local root = Instance.new("Frame")
	root.Name = "QuestsScreen"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)

	local selected = "tutorial"
	local destroyed = false

	---------------------------------------------------------------------------------------------- helpers
	local function rewardMult(state: any): number
		local dq = state.derived and state.derived.quests
		local m = if type(dq) == "table" then num(dq.rewardMult) else 1
		if m <= 0 then
			m = 1
		end
		return m
	end

	local function rewardText(state: any, reward: any): string
		if type(reward) ~= "table" then
			return ""
		end
		local mult = rewardMult(state)
		-- what the claim pays: × rewardMult, yenMinutes capped at QuestDefs.MAX_CLAIM_YEN_MINUTES (G6b round D)
		local scaled = RewardPreview.scale(reward, mult, RewardPreview.cap(config.QuestDefs))
		local okDesc, text = pcall(Rewards.describe, scaled, config)
		local out = if okDesc and type(text) == "string" and text ~= "" then text else "Reward"
		local okYen, yen = pcall(Rewards.yenValue, state, scaled, config)
		if okYen and type(yen) == "number" and yen >= 1 then
			out ..= `  (about {app.Format.yen(yen)} now)`
		end
		if mult > 1.0001 then
			out ..= `  · +{app.Format.percent(mult - 1, 1)} bonus`
		end
		return "🎁 " .. out
	end

	local function guidePaused(): boolean
		return app.player:GetAttribute(PAUSE_ATTR) == true
	end
	local function setGuidePaused(on: boolean)
		app.player:SetAttribute(PAUSE_ATTR, if on then true else nil)
	end

	local function centreOf(gui: GuiObject?): Vector2?
		if gui and gui.Parent then
			return gui.AbsolutePosition + gui.AbsoluteSize / 2
		end
		return nil
	end

	local function boostText(reward: any): string?
		if type(reward) ~= "table" or type(reward.boost) ~= "table" then
			return nil
		end
		local id = reward.boost.id
		local def = config.BoostDefs and config.BoostDefs.byId and config.BoostDefs.byId[id]
		local name = if def and type(def.name) == "string" then def.name else tostring(id)
		return `{name} boost {app.Format.duration(num(reward.boost.seconds))}`
	end

	local function celebrate(title: string, result: any, at: Vector2?, big: boolean)
		app.Sound.play("quest.claim")
		local yen = if type(result) == "table" then num(result.yen) else 0
		local rep = if type(result) == "table" then num(result.rep) else 0
		local parts: { string } = {}
		if yen >= 1 then
			table.insert(parts, "+" .. app.Format.yen(yen))
		end
		if rep >= 1 then
			table.insert(parts, `+{app.Format.number(math.floor(rep))} reputation`)
		end
		local b = boostText(if type(result) == "table" then result.reward else nil)
		if b then
			table.insert(parts, b)
		end
		if at and yen >= 1 then
			app.Fx.coinBurst(at, { text = "+" .. app.Format.yen(yen) })
		end
		if big then
			app.Fx.confetti({ origin = at })
		end
		local suffix = if #parts > 0 then " — " .. table.concat(parts, " · ") else ""
		app.Toasts.show(title .. suffix, "reward")
	end

	local refresh: () -> () = function() end

	local function claimQuest(questId: string, title: string, fromGui: GuiObject?, big: boolean)
		local at = centreOf(fromGui)
		local ok, result = app.Net.command("Quests.Claim", { questId = questId }, { errors = CLAIM_ERRORS })
		if ok and not destroyed then
			celebrate(title, result, at, big)
			refresh()
		end
	end

	---------------------------------------------------------------------------------------------- layout
	local tabs = Kit.Tabs({
		items = {
			{ id = "tutorial", text = "Story", icon = "📖", hint = "Quests.TutorialTab" },
			{ id = "side", text = "Side quests", icon = "📋" },
			{ id = "daily", text = "Daily", icon = "📅", hint = "Quests.DailyTab" },
		},
		selected = selected,
		size = UDim2.new(1, 0, 0, 50),
		onChanged = function(id: string)
			selected = id
			refresh()
		end,
		parent = root,
	})
	maid:add(tabs)
	-- Round G (G9a, E2 touch targets): the tab bar is never shorter than tabs.minHeight (50 dp segmented), so the
	-- pages start below that height plus an 8-dp gap instead of a fixed 54.
	local tabRow = math.max(50, if type(tabs.minHeight) == "number" then tabs.minHeight else 50)

	local pages = Kit.create("Frame", {
		Name = "Pages",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, tabRow + 8),
		Size = UDim2.new(1, 0, 1, -(tabRow + 8)),
		Parent = root,
	})

	local tutorialList = Kit.ScrollList({ parent = pages, size = UDim2.fromScale(1, 1), gap = Theme.Space.sm })
	local sideList = Kit.ScrollList({
		parent = pages,
		size = UDim2.fromScale(1, 1),
		gap = Theme.Space.sm,
		visible = false,
		empty = { icon = "📋", title = "No side quests yet", body = "Side quests appear as your ranch grows." },
	})
	local dailyList = Kit.ScrollList({ parent = pages, size = UDim2.fromScale(1, 1), gap = Theme.Space.sm, visible = false })
	maid:add(tutorialList)
	maid:add(sideList)
	maid:add(dailyList)

	---------------------------------------------------------------------------------------------- quest card
	-- A reusable card: objective title, description, progress bar, reward line and an action row.
	local function makeQuestCard(): any
		local row: any = {}
		local card = Kit.Card({ title = "", icon = "📜" })
		row.card = card
		row.instance = card.instance
		row.status = Kit.Pill({ text = "", tone = "neutral", small = true, parent = card.trailing, visible = false })
		row.objective = Kit.Label({ text = "", style = "bodyStrong", autoSize = "y", layoutOrder = 1, parent = card })
		row.desc = Kit.Label({ text = "", style = "body", color = Theme.Color.inkSoft, autoSize = "y", layoutOrder = 2, parent = card })
		row.bar = Kit.ProgressBar({ value = 0, caption = "Progress", text = "", layoutOrder = 3, parent = card })
		row.reward = Kit.Label({ text = "", style = "caption", color = Theme.Color.inkSoft, autoSize = "y", rich = false, layoutOrder = 4, parent = card })
		local actions = Kit.create("Frame", {
			Name = "Actions",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 48),
			LayoutOrder = 5,
			Parent = card.content,
		})
		Kit.list(actions, "horizontal", Theme.Space.sm, "end", "center")
		row.actions = actions
		row.destroy = function()
			card.destroy()
		end
		return row
	end

	local function setStatus(row: any, text: string?, tone: string?)
		if text then
			row.status.setText(text)
			row.status.setTone(tone or "neutral")
			row.status.instance.Visible = true
		else
			row.status.instance.Visible = false
		end
	end

	---------------------------------------------------------------------------------------------- tutorial page
	local function createTutorialRow(item: any): any
		if item.kind == "current" then
			local row = makeQuestCard()
			row.claim = Kit.Button({
				text = "Claim",
				icon = "🎁",
				variant = "gold",
				sizeName = "sm",
				hint = "Quests.TutorialClaim",
				layoutOrder = 3,
				parent = row.actions,
				onActivated = function()
					local it = row.item
					if it and it.questId then
						claimQuest(it.questId, `Step complete: {it.title}`, row.claim.instance, it.isLast == true)
					end
				end,
			})
			row.showMe = Kit.Button({
				text = "Show me",
				icon = "📖",
				variant = "secondary",
				sizeName = "sm",
				hint = "Quests.ShowMe",
				layoutOrder = 2,
				parent = row.actions,
				onActivated = function()
					setGuidePaused(false)
					app.Screens.close("Quests")
				end,
			})
			row.guide = Kit.Button({
				text = "Hide guide",
				icon = "👀",
				variant = "ghost",
				sizeName = "sm",
				hint = "Quests.Guide",
				layoutOrder = 1,
				parent = row.actions,
				onActivated = function()
					local paused = not guidePaused()
					setGuidePaused(paused)
					if paused then
						app.Toasts.show("Guide hidden — tap Show guide here whenever you want it back.", "info")
					else
						app.Toasts.show("Guide is back on.", "success")
					end
					refresh()
				end,
			})
			return row
		elseif item.kind == "chain" then
			local holder = Kit.create("Frame", { Name = "Chain", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 40) })
			local bar = Kit.ProgressBar({ value = 0, caption = "First Steps", text = "", segments = math.max(2, #tutorialQuests), height = 8, parent = holder })
			return {
				instance = holder,
				bar = bar,
				destroy = function()
					bar.destroy()
					holder:Destroy()
				end,
			}
		end
		-- step row
		local holder = Kit.create("Frame", { Name = "Step", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 30) })
		Kit.padding(holder, { left = Theme.Space.sm, right = Theme.Space.sm })
		local label = Kit.Label({ text = "", style = "body", parent = holder, size = UDim2.fromScale(1, 1), valign = "center" })
		return {
			instance = holder,
			label = label,
			destroy = function()
				label.destroy()
				holder:Destroy()
			end,
		}
	end

	local function updateTutorialRow(row: any, item: any)
		row.item = item
		if item.kind == "current" then
			local paused = guidePaused()
			row.guide.setText(if paused then "Show guide" else "Hide guide")
			if item.done then
				row.card.setIcon("🎓")
				row.card.setTitle("First Steps complete")
				row.card.setSubtitle(nil)
				row.card.setAccent(Theme.Color.gold)
				row.objective.setText("You finished every step of the tutorial. The ranch is yours to grow!")
				row.desc.setText("Side quests and daily quests keep the rewards coming.")
				row.bar.instance.Visible = false
				row.reward.instance.Visible = false
				row.claim.instance.Visible = false
				row.showMe.instance.Visible = false
				row.guide.instance.Visible = false
				setStatus(row, "Done", "success")
				return
			end
			row.card.setIcon(item.icon)
			row.card.setTitle(`Step {item.index} of {item.count}`)
			row.card.setSubtitle(nil)
			row.card.setAccent(if item.ready then Theme.Color.gold else nil)
			row.objective.setText(item.title)
			row.desc.setText(item.desc)
			row.bar.instance.Visible = true
			row.bar.setValue(if item.target > 0 then math.clamp(item.progress / item.target, 0, 1) else 1)
			row.bar.setText(item.progressText)
			row.bar.setColor(if item.ready then Theme.Color.green else Theme.Color.gold)
			row.reward.instance.Visible = true
			row.reward.setText(item.rewardText)
			-- Round H (G6b decision D): a lesson step (ack) is acknowledged with "Got it" (the same Quests.Claim);
			-- a held step (first-ten-minutes staging) is shown as next, never as ready.
			local canAck = item.ack and not item.ready and not item.held
			row.claim.setText(if item.ready then "Claim" else "Got it")
			row.claim.instance.Visible = item.ready or canAck
			row.claim.setHighlight(item.ready or canAck)
			row.showMe.instance.Visible = not item.ready and item.hasHint
			row.guide.instance.Visible = true
			if item.ready then
				setStatus(row, "Ready!", "success")
			elseif item.held then
				setStatus(row, "Next up", "neutral")
			else
				setStatus(row, nil)
			end
		elseif item.kind == "chain" then
			row.bar.setValue(item.value)
			row.bar.setText(item.text)
		else
			local prefix = if item.status == "done" then "✅ " elseif item.status == "current" then "👉 " else "⬜ "
			row.label.setText(prefix .. item.title)
			row.label.setStyle(
				if item.status == "current" then "bodyStrong" else "body",
				if item.status == "upcoming" then Theme.Color.inkMuted else Theme.Color.ink
			)
		end
	end

	local function renderTutorial(state: any, dq: any)
		local entry = dq.tutorial
		local done = dq.tutorialDone == true or entry == nil
		local currentIndex = if done then #tutorialQuests + 1 else math.floor(num(entry.index))
		local items: { any } = {}
		local current: any = { key = "current", kind = "current", done = done }
		if not done then
			local quest = defs.guidance(state, defs.quests[entry.questId])
			local unit = if quest then quest.objective.unit else nil
			current.questId = entry.questId
			current.index = currentIndex
			current.count = math.floor(num(entry.count))
			current.isLast = currentIndex >= #tutorialQuests
			current.title = if quest then quest.title else entry.questId
			current.desc = if quest then quest.desc else ""
			current.icon = if quest then quest.icon else "📖"
			current.progress = num(entry.progress)
			current.target = num(entry.target)
			current.ready = entry.ready == true
			current.held = entry.held == true and not current.ready
			current.ack = entry.ack == true
			current.progressText = progressText(app, unit, current.progress, current.target)
			current.rewardText = rewardText(state, if quest then quest.reward else nil)
			current.hasHint = quest ~= nil and quest.hint ~= nil
		end
		table.insert(items, current)
		local finished = math.clamp(currentIndex - 1, 0, #tutorialQuests)
		table.insert(items, {
			key = "chain",
			kind = "chain",
			value = if #tutorialQuests > 0 then finished / #tutorialQuests else 1,
			text = `{finished} / {#tutorialQuests} steps`,
		})
		for i, quest in tutorialQuests do
			local status = if i < currentIndex then "done" elseif i == currentIndex then "current" else "upcoming"
			table.insert(items, { key = "step:" .. quest.id, kind = "step", title = quest.title, status = status })
		end
		tutorialList.setItems(items, function(it: any): string
			return it.key
		end, createTutorialRow, updateTutorialRow)
	end

	---------------------------------------------------------------------------------------------- side page
	local firstSideClaim: Instance? = nil

	local function createSideRow(item: any): any
		if item.kind == "header" then
			local holder = Kit.create("Frame", { Name = "Header", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 24) })
			local label = Kit.Label({ text = "", style = "caption", color = Theme.Color.inkSoft, size = UDim2.fromScale(1, 1), parent = holder })
			return {
				instance = holder,
				label = label,
				destroy = function()
					label.destroy()
					holder:Destroy()
				end,
			}
		end
		local row = makeQuestCard()
		row.claim = Kit.Button({
			text = "Claim",
			icon = "🎁",
			variant = "gold",
			sizeName = "sm",
			parent = row.actions,
			onActivated = function()
				local it = row.item
				if it and it.questId then
					claimQuest(it.questId, `Quest complete: {it.title}`, row.claim.instance, it.isLast == true)
				end
			end,
		})
		return row
	end

	local function updateSideRow(row: any, item: any)
		row.item = item
		if item.kind == "header" then
			row.label.setText(item.text)
			return
		end
		row.card.setIcon(item.icon)
		row.card.setTitle(item.name)
		if item.state == "locked" then
			row.card.setSubtitle(item.lineDesc)
			row.card.setAccent(nil)
			row.objective.setText(item.lockedText)
			row.desc.instance.Visible = false
			row.bar.instance.Visible = false
			row.reward.instance.Visible = false
			row.claim.instance.Visible = false
			setStatus(row, "Locked", "neutral")
		elseif item.state == "done" then
			row.card.setSubtitle(item.lineDesc)
			row.card.setAccent(nil)
			row.objective.setText(`All {item.count} quests complete. Well done!`)
			row.desc.instance.Visible = false
			row.bar.instance.Visible = false
			row.reward.instance.Visible = false
			row.claim.instance.Visible = false
			setStatus(row, "Complete", "success")
		else
			row.card.setSubtitle(`Quest {item.index} of {item.count}`)
			row.card.setAccent(if item.ready then Theme.Color.gold else nil)
			row.objective.setText(item.qicon .. " " .. item.title)
			row.desc.instance.Visible = true
			row.desc.setText(item.desc)
			row.bar.instance.Visible = true
			row.bar.setValue(if item.target > 0 then math.clamp(item.progress / item.target, 0, 1) else 1)
			row.bar.setText(item.progressText)
			row.bar.setColor(if item.ready or item.held then Theme.Color.green else Theme.Color.gold)
			row.reward.instance.Visible = true
			row.reward.setText(item.rewardText)
			row.claim.instance.Visible = item.ready
			row.claim.setHighlight(item.ready)
			if item.ready then
				setStatus(row, "Ready!", "success")
			elseif item.held then
				-- round H: staged by the first-ten-minutes rule; shown as next, never as ready
				setStatus(row, "Next up", "neutral")
			else
				setStatus(row, nil)
			end
		end
	end

	local function renderSide(state: any, dq: any)
		local progress = if type(state.quests) == "table" and type(state.quests.lines) == "table" then state.quests.lines else {}
		local entries = if type(dq.lines) == "table" then dq.lines else {}
		local ready: { any } = {}
		local active: { any } = {}
		local finished: { any } = {}
		local locked: { any } = {}
		for _, line in defs.list do
			if line.kind ~= "side" then
				continue
			end
			local item: any = {
				key = line.id,
				kind = "line",
				lineId = line.id,
				name = line.name,
				icon = line.icon,
				lineDesc = line.desc,
				count = #line.quests,
				order = line.order,
			}
			local prog = progress[line.id]
			local entry = entries[line.id]
			if type(prog) ~= "table" then
				item.state = "locked"
				item.lockedText = requirementText(state, line.requirement)
				table.insert(locked, item)
			elseif entry == nil or num(prog.idx) > #line.quests then
				item.state = "done"
				table.insert(finished, item)
			else
				local quest = defs.quests[entry.questId]
				local unit = if quest then quest.objective.unit else nil
				item.state = "active"
				item.questId = entry.questId
				item.index = math.floor(num(entry.index))
				item.isLast = item.index >= #line.quests
				item.title = if quest then quest.title else entry.questId
				item.desc = if quest then quest.desc else ""
				item.qicon = if quest then quest.icon else line.icon
				item.progress = num(entry.progress)
				item.target = num(entry.target)
				item.ready = entry.ready == true
				item.held = entry.held == true and not item.ready
				item.progressText = progressText(app, unit, item.progress, item.target)
				item.rewardText = rewardText(state, if quest then quest.reward else nil)
				table.insert(if item.ready then ready else active, item)
			end
		end
		local items: { any } = {}
		local mult = rewardMult(state)
		local readyCount = #ready
		local headerText = if readyCount > 0
			then `{readyCount} reward{if readyCount == 1 then "" else "s"} ready to claim`
			else "Side quests run alongside the story — finish one to unlock the next in its line."
		if mult > 1.0001 then
			headerText ..= `  ·  Achievement bonus +{app.Format.percent(mult - 1, 1)} on rewards`
		end
		table.insert(items, { key = "header", kind = "header", text = headerText })
		for _, group in { ready, active, finished, locked } do
			table.sort(group, function(a: any, b: any): boolean
				return a.order < b.order
			end)
			for _, it in group do
				table.insert(items, it)
			end
		end
		sideList.setItems(items, function(it: any): string
			return it.key
		end, createSideRow, updateSideRow)
		firstSideClaim = nil
		if #ready > 0 then
			local row = sideList.getRow(ready[1].key)
			if row and row.claim then
				firstSideClaim = row.claim.instance
			end
		end
	end

	---------------------------------------------------------------------------------------------- daily page
	local dailyClaimHint: Instance? = nil

	local function createDailyRow(item: any): any
		if item.kind == "header" then
			local holder = Kit.create("Frame", { Name = "Header", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 28) })
			Kit.list(holder, "horizontal", Theme.Space.md, "start", "center")
			local countdown = Kit.Countdown({
				endsAt = item.resetsAt,
				prefix = "🕛 New dailies in ",
				format = "duration",
				doneText = "New dailies are on the board!",
				style = "bodyStrong",
				urgentBelow = 0,
				autoSize = "x",
				layoutOrder = 1,
				parent = holder,
			})
			local rerolls = Kit.Label({ text = "", style = "caption", color = Theme.Color.inkSoft, autoSize = "x", layoutOrder = 2, parent = holder })
			return {
				instance = holder,
				countdown = countdown,
				rerolls = rerolls,
				destroy = function()
					countdown.destroy()
					rerolls.destroy()
					holder:Destroy()
				end,
			}
		elseif item.kind == "empty" then
			local empty = Kit.EmptyState({
				icon = "📅",
				title = if item.staged then "Daily quests open soon" else "Drawing today's quests…",
				body = if item.staged
					then "Three daily quests join the board after your second sale, once your ranch has settled in."
					else "Your three daily quests appear in a moment.",
				compact = true,
			})
			return empty
		elseif item.kind == "locked" then
			-- Round H (decision E): what still keeps the daily quests closed, with a live countdown when time is
			-- one of the missing pieces. The row key changes with the case, so the countdown props fit it.
			local gate = item.gate
			local panel = Kit.Panel({
				tone = "paperLight",
				elevation = 0,
				padding = Theme.Space.md,
				autoSize = "y",
				size = UDim2.new(1, 0, 0, 0),
				layout = "vertical",
				gap = Theme.Space.xs,
				hint = "Quests.DailyLocked",
			})
			local title = Kit.Label({ text = "🔒 " .. gate.title, style = "bodyStrong", autoSize = "y", layoutOrder = 1, parent = panel })
			local body = Kit.Label({ text = gate.body, style = "body", color = Theme.Color.inkSoft, autoSize = "y", layoutOrder = 2, parent = panel })
			local countdown = Kit.Countdown({
				endsAt = if gate.wait > 0 then app.State.stamp() + gate.wait else nil,
				prefix = "⏳ " .. gate.prefix,
				format = "duration",
				doneText = gate.doneText,
				style = "bodyStrong",
				urgentBelow = 0,
				autoSize = "x",
				layoutOrder = 3,
				parent = panel,
			})
			countdown.instance.Visible = gate.wait > 0
			return {
				instance = panel.instance,
				body = body,
				countdown = countdown,
				destroy = function()
					title.destroy()
					body.destroy()
					countdown.destroy()
					panel.destroy()
				end,
			}
		end
		local row = makeQuestCard()
		row.claim = Kit.Button({
			text = "Claim",
			icon = "🎁",
			variant = "gold",
			sizeName = "sm",
			layoutOrder = 2,
			parent = row.actions,
			onActivated = function()
				local it = row.item
				if it and it.questId then
					local big = it.kind == "bonus"
					local title = if big then "All-clear bonus!" else `Daily complete: {it.title}`
					claimQuest(it.questId, title, row.claim.instance, big)
				end
			end,
		})
		if item.kind == "slot" then
			row.reroll = Kit.Button({
				text = "Re-roll",
				icon = "🎲",
				variant = "secondary",
				sizeName = "sm",
				layoutOrder = 1,
				parent = row.actions,
				onActivated = function()
					local it = row.item
					if it and it.slot then
						local ok, result = app.Net.command("Quests.RerollDaily", { slot = it.slot }, { errors = REROLL_ERRORS })
						if ok and not destroyed then
							app.Sound.play("ui.tab")
							local newDef = type(result) == "table" and defs.daily.byId[result.dailyId]
							if newDef then
								app.Toasts.show(`New daily quest: {newDef.title}`, "success")
							end
							refresh()
						end
					end
				end,
			})
		end
		return row
	end

	local function updateDailyRow(row: any, item: any)
		row.item = item
		if item.kind == "header" then
			row.countdown.setEndsAt(item.resetsAt)
			row.rerolls.setText(`🎲 Re-rolls left today: {item.rerollsLeft}`)
			return
		elseif item.kind == "empty" then
			return
		elseif item.kind == "locked" then
			row.body.setText(item.gate.body)
			if item.gate.wait > 0 then
				-- re-derived each state update; secondsLeft is measured at the replica's instant
				row.countdown.setEndsAt(app.State.stamp() + item.gate.wait)
			end
			return
		end
		row.card.setIcon(item.icon)
		row.card.setTitle(item.title)
		row.card.setSubtitle(item.subtitle)
		row.card.setAccent(if item.ready and not item.claimed then Theme.Color.gold else nil)
		row.objective.setText(item.text)
		local note = if item.locked then "Locked until the daily quests open (see above)."
			elseif item.held then "Done! This reward opens up in a moment."
			else item.note
		row.desc.instance.Visible = note ~= nil
		if note then
			row.desc.setText(note)
		end
		row.bar.setValue(if item.target > 0 then math.clamp(item.progress / item.target, 0, 1) else 1)
		row.bar.setText(item.progressText)
		row.bar.setColor(if item.ready or item.held then Theme.Color.green else Theme.Color.gold)
		row.reward.setText(item.rewardText)
		-- round H: a held claim (first-ten-minutes staging) is shown as next, never as ready; locked = not open yet
		local claimable = item.ready and not item.claimed and not item.locked
		row.claim.instance.Visible = claimable
		row.claim.setHighlight(claimable)
		if row.reroll then
			row.reroll.instance.Visible = not item.claimed and not item.ready and not item.held and not item.locked
			if item.rerollsLeft <= 0 then
				row.reroll.setDisabled(true, "You have used today's free re-roll. New quests arrive at the daily reset.")
			else
				row.reroll.setDisabled(false)
			end
		end
		if item.claimed then
			setStatus(row, "✅ Claimed", "success")
		elseif item.locked then
			setStatus(row, "Locked", "neutral")
		elseif item.ready then
			setStatus(row, "Ready!", "success")
		elseif item.held then
			setStatus(row, "Next up", "neutral")
		else
			setStatus(row, nil)
		end
	end

	local function renderDaily(state: any, dq: any)
		local daily = dq.daily
		local items: { any } = {}
		if type(daily) ~= "table" then
			-- Round G (orchestrator decision E): daily quests are staged after the first sale (they open at the
			-- second sale or minute 6 of the ranch, whichever is later), so an empty board before the second sale
			-- says when they open instead of "appear in a moment".
			local stats = if type(state) == "table" and type(state.stats) == "table" then state.stats else {}
			local staged = num(stats["cows.sold"]) < 2
			local emptyKey = if staged then "staged" else "empty"
			dailyList.setItems({ { key = emptyKey, kind = "empty", staged = staged } }, function(it: any): string
				return it.key
			end, createDailyRow, updateDailyRow)
			return
		end
		local rerollsLeft = math.floor(num(daily.rerollsLeft))
		-- Round H (G6b decision E): before the gate opens the drawn quests are shown locked under a notice that
		-- says what opens them; claims and re-rolls would only return Locked meanwhile.
		local locked = daily.locked == true
		if locked then
			local gate = DailyGate.describe(daily.unlock)
			table.insert(items, { key = gate.key, kind = "locked", gate = gate })
		else
			table.insert(items, { key = "header", kind = "header", resetsAt = num(daily.resetsAt), rerollsLeft = rerollsLeft })
		end
		local slots = if type(daily.slots) == "table" then daily.slots else {}
		local slotCount = 0
		local claimedCount = 0
		local firstReady: string? = nil
		for i = 1, num(defs.DAILY_COUNT) do
			local key = tostring(i)
			local slot = slots[key]
			if type(slot) ~= "table" then
				continue
			end
			slotCount += 1
			if slot.claimed then
				claimedCount += 1
			end
			local def = defs.daily.byId[slot.id]
			local unit = if def then def.unit else nil
			local ready = slot.ready == true and not locked
			if ready and not slot.claimed and firstReady == nil then
				firstReady = "slot" .. key
			end
			table.insert(items, {
				key = "slot" .. key,
				kind = "slot",
				slot = i,
				questId = slot.questId or ("daily." .. key),
				title = tostring(slot.title or (def and def.title) or "Daily quest"),
				icon = tostring(slot.icon or (def and def.icon) or "📅"),
				subtitle = `Daily quest {i} of {defs.DAILY_COUNT}`,
				text = tostring(slot.text or ""),
				progress = num(slot.progress),
				target = num(slot.target),
				ready = ready,
				held = slot.held == true and not ready and slot.claimed ~= true,
				locked = locked and slot.claimed ~= true,
				claimed = slot.claimed == true,
				rerollsLeft = rerollsLeft,
				progressText = progressText(app, unit, num(slot.progress), num(slot.target)),
				rewardText = rewardText(state, slot.reward),
			})
		end
		if slotCount == 0 then
			table.insert(items, { key = "empty", kind = "empty" })
		else
			local bonusReady = daily.bonusReady == true and not locked
			local bonusClaimed = daily.bonusClaimed == true
			local bonusHeld = daily.bonusHeld == true and not bonusReady and not bonusClaimed
			if bonusReady and firstReady == nil then
				firstReady = "bonus"
			end
			table.insert(items, {
				key = "bonus",
				kind = "bonus",
				questId = "daily.bonus",
				title = "All-clear bonus",
				icon = "🌟",
				subtitle = "Claim all three daily quests",
				text = "Finish and claim every daily quest today for an extra reward.",
				note = if bonusClaimed then "See you tomorrow for a fresh set!" else nil,
				progress = claimedCount,
				target = slotCount,
				ready = bonusReady or bonusClaimed,
				held = bonusHeld,
				locked = locked and not bonusClaimed,
				claimed = bonusClaimed,
				rerollsLeft = 0,
				progressText = `{claimedCount} / {slotCount} claimed`,
				rewardText = rewardText(state, defs.DAILY_BONUS),
			})
		end
		dailyList.setItems(items, function(it: any): string
			return it.key
		end, createDailyRow, updateDailyRow)
		if dailyClaimHint then
			dailyClaimHint:SetAttribute("HintId", nil)
			dailyClaimHint = nil
		end
		if firstReady then
			local row = dailyList.getRow(firstReady)
			if row and row.claim then
				dailyClaimHint = row.claim.instance
				Kit.hint(row.claim.instance, "Quests.DailyClaim")
			end
		end
	end

	---------------------------------------------------------------------------------------------- hints + badges
	local sideHintHolder: Instance? = nil
	local function refreshSideHint()
		local sideTab = tabs.instance:FindFirstChild("Tab_side", true)
		local target: Instance? = nil
		if selected == "side" then
			target = firstSideClaim or sideList.instance
		else
			target = sideTab
		end
		if sideHintHolder and sideHintHolder ~= target then
			sideHintHolder:SetAttribute("HintId", nil)
		end
		if target then
			target:SetAttribute("HintId", "Quests.Side")
		end
		sideHintHolder = target
	end

	local function updateBadges(dq: any)
		local tutorialBadge = if type(dq.tutorial) == "table" and dq.tutorial.ready then 1 else 0
		local sideBadge = 0
		if type(dq.lines) == "table" then
			for lineId, entry in dq.lines do
				if lineId ~= "tutorial" and type(entry) == "table" and entry.ready then
					sideBadge += 1
				end
			end
		end
		local dailyBadge = 0
		if type(dq.daily) == "table" then
			if type(dq.daily.slots) == "table" then
				for _, slot in dq.daily.slots do
					if type(slot) == "table" and slot.ready and not slot.claimed then
						dailyBadge += 1
					end
				end
			end
			if dq.daily.bonusReady then
				dailyBadge += 1
			end
		end
		tabs.setBadge("tutorial", if tutorialBadge > 0 then tutorialBadge else nil)
		tabs.setBadge("side", if sideBadge > 0 then sideBadge else nil)
		tabs.setBadge("daily", if dailyBadge > 0 then dailyBadge else nil)
	end

	local function update(state: any, _changed: AppTypes.Slices?)
		if destroyed or type(state) ~= "table" then
			return
		end
		local dq = state.derived and state.derived.quests
		if type(dq) ~= "table" then
			return
		end
		tutorialList.instance.Visible = selected == "tutorial"
		sideList.instance.Visible = selected == "side"
		dailyList.instance.Visible = selected == "daily"
		updateBadges(dq)
		if selected == "tutorial" then
			renderTutorial(state, dq)
		elseif selected == "side" then
			renderSide(state, dq)
		else
			renderDaily(state, dq)
		end
		refreshSideHint()
	end

	refresh = function()
		if not destroyed then
			local state = app.State.get()
			if state then
				update(state, nil)
			end
		end
	end

	maid:add(app.player:GetAttributeChangedSignal(PAUSE_ATTR):Connect(function()
		if selected == "tutorial" then
			refresh()
		end
	end))

	local function pickDefaultTab(state: any): string
		local dq = state and state.derived and state.derived.quests
		if type(dq) ~= "table" then
			return selected
		end
		if type(dq.tutorial) == "table" and dq.tutorial.ready then
			return "tutorial"
		end
		if type(dq.lines) == "table" then
			for lineId, entry in dq.lines do
				if lineId ~= "tutorial" and type(entry) == "table" and entry.ready then
					return "side"
				end
			end
		end
		if type(dq.daily) == "table" then
			if dq.daily.bonusReady then
				return "daily"
			end
			if type(dq.daily.slots) == "table" then
				for _, slot in dq.daily.slots do
					if type(slot) == "table" and slot.ready and not slot.claimed then
						return "daily"
					end
				end
			end
		end
		if type(dq.tutorial) == "table" then
			return "tutorial"
		end
		return if selected == "tutorial" then "side" else selected
	end

	local pendingScroll: string? = nil

	local function onOpen(params: any)
		local tab: string? = nil
		if type(params) == "table" then
			if params.tab == "tutorial" or params.tab == "side" or params.tab == "daily" then
				tab = params.tab
			end
			local questId = params.questId
			if type(questId) == "string" then
				if string.sub(questId, 1, 6) == "daily." then
					tab = "daily"
					local slot = string.sub(questId, 7)
					pendingScroll = if slot == "bonus" then "bonus" else "slot" .. slot
				elseif string.sub(questId, 1, 4) == "tut." then
					tab = "tutorial"
				else
					local quest = defs.quests[questId]
					if quest then
						tab = if quest.lineId == "tutorial" then "tutorial" else "side"
						pendingScroll = quest.lineId
					end
				end
			end
		end
		selected = tab or pickDefaultTab(app.State.get())
		tabs.setSelected(selected, true)
	end

	local function updateAndScroll(state: any, changed: AppTypes.Slices?)
		update(state, changed)
		if pendingScroll then
			local key = pendingScroll
			pendingScroll = nil
			if selected == "side" then
				sideList.scrollTo(key)
			elseif selected == "daily" then
				dailyList.scrollTo(key)
			end
		end
	end

	return {
		root = root,
		update = updateAndScroll,
		onOpen = onOpen,
		onClose = function()
			pendingScroll = nil
		end,
		defaultFocus = function(): GuiObject?
			return tabs.instance
		end,
		destroy = function()
			destroyed = true
			maid:destroy()
			root:Destroy()
		end,
	}
end

return Screen
