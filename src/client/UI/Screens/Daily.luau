--!strict
-- Daily screen (G12b): the seven-day login streak calendar and the session playtime gifts.
--   Calendar: streak / best / week bonus, seven day cells (claimed, today's gift pulsing, upcoming), the Claim
--   button (HintId Daily.Claim) or a countdown to the next UTC day, and a clear note when the streak restarts.
--   Playtime gifts: one row per gift with progress, a live countdown and Claim.
-- Data: state.derived.daily (+ derived.quests.rewardMult), Config.DailyRewards. Commands: Daily.Claim {},
-- Daily.ClaimPlaytime { giftId }. init(app): toast on Daily.PlaytimeReady.
-- autoOpen: when today's login gift is claimable and this is not the player's first login (G9b §6.7).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Kit = require(script.Parent.Parent.Kit.Kit)
local Theme = require(script.Parent.Parent.Theme)
local AppTypes = require(script.Parent.Parent.Parent.App.Types)
type App = AppTypes.App

local Shared: any = ReplicatedStorage:WaitForChild("Shared")
local Rewards: any = require(Shared.Core.Lib.Rewards)

local DAY_SECONDS = 86400

local CLAIM_ERRORS = {
	Cooldown = "Today's gift is already claimed — come back tomorrow!",
}
local GIFT_ERRORS = {
	NotReady = "Keep playing — that gift is not ready yet.",
	Invalid = "You already opened that gift this session.",
	NotFound = "That gift is not available.",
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

-- BEGIN PURE DayTile
-- Calendar tile geometry in dp (REVIEW 23:03: reward icons drew at about 8 px). Rows stack vertically inside a
-- tile with Theme.Space.xs (4 dp) padding on each side; tests/specs/ScreensDRoundF.spec.luau checks that the
-- icon is at least 20 dp and that the rows fit the tile.
local DayTile = {
	HEIGHT = 104, -- tile (and calendar row) height
	PADDING = 4, -- Theme.Space.xs, each side
	TITLE = 16, -- "Day 1"
	ICON_BOX = 40, -- disc behind the icon
	ICON_SIZE = 28, -- emoji text size
	DISC_TRANSPARENCY = 0.35,
	AMOUNT = 14, -- yen amount
	MARK = 16, -- Today! / Claimed / Tomorrow
}
-- END PURE DayTile

local Screen = {
	id = "Daily",
	title = "Daily Gifts",
	shortTitle = "Daily", -- rail label (round C: no rail label may truncate)
	icon = "🎁",
	order = 140,
	slices = { "daily", "derived" },
}

local function num(x: any): number
	if type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge then
		return x
	end
	return 0
end

local function derivedDaily(state: any): any?
	local d = state and state.derived and state.derived.daily
	if type(d) == "table" then
		return d
	end
	return nil
end

function Screen.badge(state: any, _app: App): (number | boolean)?
	local d = derivedDaily(state)
	if d == nil then
		return nil
	end
	local n = (if d.canClaim then 1 else 0) + math.floor(num(d.giftsReady))
	if n > 0 then
		return n
	end
	return nil
end

function Screen.autoOpen(state: any, _app: App): boolean
	local d = derivedDaily(state)
	local logins = if type(state) == "table" and type(state.stats) == "table" then num(state.stats.logins) else 0
	return d ~= nil and d.canClaim == true and logins > 1
end

function Screen.init(app: App)
	local gifts = app.Config.DailyRewards.playtime.byId
	app.Net.onEvent("Daily.PlaytimeReady", function(payload: any)
		if type(payload) ~= "table" or type(payload.giftId) ~= "string" then
			return
		end
		local gift = gifts[payload.giftId]
		if gift then
			app.Toasts.show(`{gift.icon} Playtime gift ready ({gift.name}) — open Daily Gifts to claim it`, "reward")
		end
	end)
end

function Screen.build(app: App): AppTypes.ScreenController
	Kit.init(app)
	local maid = Kit.Maid.new()
	local config = app.Config
	local defs = config.DailyRewards
	local destroyed = false

	local root = Instance.new("Frame")
	root.Name = "DailyScreen"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)

	local list = Kit.ScrollList({ parent = root, size = UDim2.fromScale(1, 1), gap = Theme.Space.md })
	maid:add(list)

	local refresh: () -> () = function() end

	local function rewardMult(state: any): number
		local dq = state.derived and state.derived.quests
		local m = if type(dq) == "table" then num(dq.rewardMult) else 1
		return if m > 0 then m else 1
	end

	-- What a claim pays: × mult with yenMinutes capped at DailyRewards.MAX_CLAIM_YEN_MINUTES, applied at each step
	-- exactly as the server does (week bonus in Daily.preview, then quests.rewardMult in the claim).
	local claimCap = RewardPreview.cap(defs)
	local function scaled(reward: any, mult: number): any
		return RewardPreview.scale(reward, mult, claimCap)
	end

	local function yenOf(state: any, reward: any): number
		local ok, v = pcall(Rewards.yenValue, state, reward, config)
		return if ok and type(v) == "number" then v else 0
	end

	local function describe(reward: any): string
		local ok, text = pcall(Rewards.describe, reward, config)
		return if ok and type(text) == "string" then text else ""
	end

	local function centreOf(gui: GuiObject?): Vector2?
		if gui and gui.Parent then
			return gui.AbsolutePosition + gui.AbsoluteSize / 2
		end
		return nil
	end

	local function rewardToast(prefix: string, result: any, at: Vector2?, big: boolean)
		local yen = if type(result) == "table" then num(result.yen) else 0
		local rep = if type(result) == "table" then num(result.rep) else 0
		local parts: { string } = {}
		if yen >= 1 then
			table.insert(parts, "+" .. app.Format.yen(yen))
		end
		if rep >= 1 then
			table.insert(parts, `+{app.Format.number(math.floor(rep))} reputation`)
		end
		local reward = if type(result) == "table" then result.reward else nil
		if type(reward) == "table" and type(reward.boost) == "table" then
			local def = config.BoostDefs and config.BoostDefs.byId and config.BoostDefs.byId[reward.boost.id]
			local name = if def and type(def.name) == "string" then def.name else tostring(reward.boost.id)
			table.insert(parts, `{name} boost {app.Format.duration(num(reward.boost.seconds))}`)
		end
		if at and yen >= 1 then
			app.Fx.coinBurst(at, { text = "+" .. app.Format.yen(yen) })
		end
		if big then
			app.Fx.confetti({ gold = true, origin = at })
		end
		app.Toasts.show(prefix .. (if #parts > 0 then " — " .. table.concat(parts, " · ") else ""), "reward")
	end

	---------------------------------------------------------------------------------------------- calendar row
	local function createCalendar(): any
		local row: any = {}
		local panel = Kit.Panel({ tone = "paperLight", layout = "vertical", gap = Theme.Space.sm, autoSize = "y", size = UDim2.new(1, 0, 0, 0) })
		row.instance = panel.instance
		row.headline = Kit.Label({ text = "", style = "title", autoSize = "y", layoutOrder = 1, parent = panel })
		row.sub = Kit.Label({ text = "", style = "caption", color = Theme.Color.inkSoft, autoSize = "y", layoutOrder = 2, parent = panel })

		local cellsRow = Kit.create("Frame", {
			Name = "Days",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, DayTile.HEIGHT),
			LayoutOrder = 3,
			Parent = panel.content,
		})
		Kit.list(cellsRow, "horizontal", Theme.Space.xs, "center", "center")
		row.cells = {}
		local count = #defs.list
		for i, day in defs.list do
			local cell = Kit.create("Frame", {
				Name = "Day" .. i,
				Size = UDim2.new(1 / count, -Theme.Space.xs, 1, 0),
				BackgroundColor3 = Theme.Color.paper,
				LayoutOrder = i,
				Parent = cellsRow,
			})
			Kit.corner(cell, Theme.Radius.md)
			local stroke = Kit.stroke(cell, Theme.Color.paperEdge, 1.5, 0)
			Kit.padding(cell, Theme.Space.xs)
			Kit.list(cell, "vertical", 0, "center", "center")
			local title = Kit.text(day.name, "caption", { align = "center" })
			title.Size = UDim2.new(1, 0, 0, DayTile.TITLE)
			title.LayoutOrder = 1
			title.Parent = cell
			-- REVIEW 23:03: the reward icon drew at about 8 px (TextScaled emoji inside a 28-dp box) and Day 1's
			-- rice ball read as a dark dot on the cream tile. The icon now has a fixed text size on a tinted disc,
			-- so pale emoji keep their outline; the disc is what pulses on today's tile.
			local disc = Kit.create("Frame", {
				Name = "IconDisc",
				Size = UDim2.fromOffset(DayTile.ICON_BOX, DayTile.ICON_BOX),
				BackgroundColor3 = Theme.Color.paperEdge,
				BackgroundTransparency = DayTile.DISC_TRANSPARENCY,
				BorderSizePixel = 0,
				LayoutOrder = 2,
				Parent = cell,
			})
			Kit.corner(disc, DayTile.ICON_BOX / 2)
			local icon = Kit.text(day.icon, "title", { align = "center", autoShrink = false })
			icon.Name = "Icon"
			icon.TextScaled = false
			icon.TextTruncate = Enum.TextTruncate.None
			icon.TextSize = DayTile.ICON_SIZE
			icon.Size = UDim2.fromScale(1, 1)
			icon.Parent = disc
			local amount = Kit.text("", "micro", { align = "center" })
			amount.Size = UDim2.new(1, 0, 0, DayTile.AMOUNT)
			amount.LayoutOrder = 3
			amount.Parent = cell
			local mark = Kit.text("", "caption", { align = "center" })
			mark.Size = UDim2.new(1, 0, 0, DayTile.MARK)
			mark.LayoutOrder = 4
			mark.Parent = cell
			row.cells[i] = { frame = cell, stroke = stroke, amount = amount, mark = mark, icon = disc, stopPulse = nil }
		end

		local actions = Kit.create("Frame", {
			Name = "Actions",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 52),
			LayoutOrder = 4,
			Parent = panel.content,
		})
		Kit.list(actions, "horizontal", Theme.Space.md, "start", "center")
		row.claim = Kit.Button({
			text = "Claim",
			icon = "🎁",
			variant = "gold",
			sizeName = "md",
			hint = "Daily.Claim",
			layoutOrder = 1,
			parent = actions,
			onActivated = function()
				local at = centreOf(row.claim.instance)
				local ok, result = app.Net.command("Daily.Claim", {}, { errors = CLAIM_ERRORS })
				if ok and not destroyed then
					app.Sound.play("daily.claim")
					local day = if type(result) == "table" then math.floor(num(result.day)) else 0
					local streak = if type(result) == "table" then math.floor(num(result.streak)) else 0
					local prefix = `Day {day} gift claimed · 🔥 {streak}-day streak`
					rewardToast(prefix, result, at, day >= #defs.list)
					refresh()
				end
			end,
		})
		row.countdown = Kit.Countdown({
			prefix = "Next gift in ",
			format = "duration",
			doneText = "A new gift is ready!",
			style = "bodyStrong",
			urgentBelow = 0,
			size = UDim2.new(1, 0, 0, 28),
			layoutOrder = 2,
			parent = actions,
		})
		row.note = Kit.Label({ text = "", style = "caption", color = Theme.Color.inkSoft, autoSize = "y", layoutOrder = 5, parent = panel })
		row.destroy = function()
			for _, c in row.cells do
				if c.stopPulse then
					c.stopPulse()
				end
			end
			row.claim.destroy()
			row.countdown.destroy()
			panel.destroy()
		end
		return row
	end

	local function updateCalendar(row: any, item: any)
		row.headline.setText(item.headline)
		row.sub.setText(item.sub)
		for i, c in row.cells do
			local info = item.cells[i]
			if info == nil then
				continue
			end
			c.amount.Text = info.amount
			local status = info.status
			if status == "claimed" then
				c.frame.BackgroundColor3 = Theme.Color.greenTint
				c.stroke.Color = Theme.Color.green
				c.mark.Text = "✅ Claimed"
				c.mark.TextColor3 = Theme.Color.greenDark
			elseif status == "today" then
				c.frame.BackgroundColor3 = Theme.Color.goldTint
				c.stroke.Color = Theme.Color.gold
				c.mark.Text = "Today!"
				c.mark.TextColor3 = Theme.Color.vermilion
			elseif status == "tomorrow" then
				c.frame.BackgroundColor3 = Theme.Color.paper
				c.stroke.Color = Theme.Color.goldLight
				c.mark.Text = "Tomorrow"
				c.mark.TextColor3 = Theme.Color.inkSoft
			else
				c.frame.BackgroundColor3 = Theme.Color.paper
				c.stroke.Color = Theme.Color.paperEdge
				c.mark.Text = ""
				c.mark.TextColor3 = Theme.Color.inkMuted
			end
			c.stroke.Thickness = if status == "today" then 3 else 1.5
			if status == "today" and c.stopPulse == nil then
				if not app.Fx.reducedMotion() then
					local glow = game:GetService("TweenService"):Create(c.stroke,
						TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
						{ Transparency = 0.5 })
					glow:Play()
					c.stopPulse = function()
						glow:Cancel()
						c.stroke.Transparency = 0
					end
				end
			elseif status ~= "today" and c.stopPulse then
				c.stopPulse()
				c.stopPulse = nil
			end
		end
		row.claim.instance.Visible = item.canClaim
		row.claim.setHighlight(item.canClaim)
		row.claim.setText(item.claimText)
		row.claim.setSubText(item.claimSub)
		row.countdown.instance.Visible = not item.canClaim
		row.countdown.setEndsAt(if item.canClaim then nil else item.nextAt)
		row.note.setText(item.note)
	end

	---------------------------------------------------------------------------------------------- gift rows
	local function createGiftsHeader(): any
		local holder = Kit.create("Frame", { Name = "GiftsHeader", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 44) })
		local title = Kit.Label({ text = "🎁 Playtime gifts", style = "title", size = UDim2.new(1, 0, 0, 24), parent = holder })
		local sub = Kit.Label({ text = "", style = "caption", color = Theme.Color.inkSoft, size = UDim2.new(1, 0, 0, 18), position = UDim2.fromOffset(0, 24), parent = holder })
		return {
			instance = holder,
			sub = sub,
			destroy = function()
				title.destroy()
				sub.destroy()
				holder:Destroy()
			end,
		}
	end

	local function createGift(_item: any): any
		local row: any = {}
		local card = Kit.Card({ title = "", icon = "🎁" })
		row.card = card
		row.instance = card.instance
		row.status = Kit.Pill({ text = "", tone = "success", small = true, visible = false, parent = card.trailing })
		row.reward = Kit.Label({ text = "", style = "caption", color = Theme.Color.inkSoft, autoSize = "y", layoutOrder = 1, parent = card })
		row.bar = Kit.ProgressBar({ value = 0, text = "", layoutOrder = 2, parent = card })
		local actions = Kit.create("Frame", {
			Name = "Actions",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 46),
			LayoutOrder = 3,
			Parent = card.content,
		})
		Kit.list(actions, "horizontal", Theme.Space.md, "end", "center")
		row.countdown = Kit.Countdown({
			prefix = "⏰ ",
			format = "duration",
			doneText = "Almost ready…",
			style = "bodyStrong",
			urgentBelow = 0,
			size = UDim2.new(1, 0, 0, 28),
			align = "right",
			layoutOrder = 1,
			parent = actions,
		})
		row.claim = Kit.Button({
			text = "Open gift",
			icon = "🎁",
			variant = "gold",
			sizeName = "sm",
			layoutOrder = 2,
			parent = actions,
			onActivated = function()
				local it = row.item
				if not it then
					return
				end
				local at = centreOf(row.claim.instance)
				local ok, result = app.Net.command("Daily.ClaimPlaytime", { giftId = it.id }, { errors = GIFT_ERRORS })
				if ok and not destroyed then
					app.Sound.play("daily.claim")
					rewardToast(`{it.icon} Playtime gift opened`, result, at, false)
					refresh()
				end
			end,
		})
		row.destroy = function()
			row.countdown.destroy()
			row.claim.destroy()
			card.destroy()
		end
		return row
	end

	local function updateGift(row: any, item: any)
		row.item = item
		row.card.setIcon(item.icon)
		row.card.setTitle(item.title)
		row.card.setSubtitle(item.subtitle)
		row.card.setAccent(if item.ready then Theme.Color.gold else nil)
		row.reward.setText(item.rewardText)
		row.bar.setValue(item.fraction, true)
		row.bar.setText(item.progressText)
		row.bar.setColor(if item.ready or item.claimed or item.held then Theme.Color.green else Theme.Color.gold)
		row.claim.instance.Visible = item.ready
		row.claim.setHighlight(item.ready)
		local waiting = not item.ready and not item.claimed and not item.held
		row.countdown.instance.Visible = waiting
		row.countdown.setEndsAt(if waiting then item.readyAt else nil)
		if item.claimed then
			row.status.setText("✅ Opened")
			row.status.instance.Visible = true
		else
			row.status.instance.Visible = false
		end
	end

	---------------------------------------------------------------------------------------------- update
	local function buildCalendarItem(state: any, d: any): any
		local mult = rewardMult(state)
		local nextInfo = if type(d.next) == "table" then d.next else {}
		local streak = math.floor(num(d.streak))
		local best = math.floor(num(d.best))
		local count = #defs.list
		local canClaim = d.canClaim == true
		local nextDay = math.clamp(math.floor(num(nextInfo.day)), 1, count)
		local weekMult = num(nextInfo.weekMult)
		if weekMult <= 0 then
			weekMult = 1
		end
		local continues = nextInfo.continues == true

		-- Which calendar days of this week are already claimed?
		-- Claimed today: days 1..(calendar day of the streak). Claimable: the days before the next one, unless the
		-- streak restarts (then the week starts fresh at Day 1).
		local claimedUpTo = 0
		if not canClaim and streak > 0 then
			claimedUpTo = ((streak - 1) % count) + 1
		elseif canClaim and continues then
			claimedUpTo = nextDay - 1
		end

		local cells = {}
		for i, day in defs.list do
			local reward = scaled(scaled(day.reward, weekMult), mult)
			local yen = yenOf(state, reward)
			local amount = if yen >= 1 then app.Format.yen(yen) else ""
			if type(day.reward.boost) == "table" then
				amount = if amount ~= "" then amount .. " ⚡" else "⚡ Boost"
			end
			local status = "future"
			if i <= claimedUpTo then
				status = "claimed"
			end
			if canClaim and i == nextDay then
				status = "today"
			elseif not canClaim and i == nextDay and claimedUpTo < count then
				status = "tomorrow"
			end
			cells[i] = { amount = amount, status = status }
		end

		local headline = if streak > 0 then `🔥 {streak}-day streak` else "🔥 Start your streak today"
		local subParts: { string } = { `Best streak: {best} day{if best == 1 then "" else "s"}` }
		if weekMult > 1.0001 then
			table.insert(subParts, `Week bonus +{app.Format.percent(weekMult - 1, 0)} on yen`)
		end
		if mult > 1.0001 then
			table.insert(subParts, `Achievement bonus +{app.Format.percent(mult - 1, 1)}`)
		end

		local nextReward = scaled(if type(nextInfo.reward) == "table" then nextInfo.reward else defs.list[nextDay].reward, mult)
		local note: string
		if canClaim and not continues and streak > 0 then
			note = "You missed a few days, so the streak starts again at Day 1 — welcome back!"
		elseif canClaim then
			note = "Claim once per day (resets at 00:00 UTC). Missing a single day keeps your streak alive."
		else
			note = `Tomorrow: Day {nextDay} — {describe(nextReward)}. Missing a single day keeps your streak alive.`
		end
		local today = math.floor(num(d.today))
		return {
			key = "calendar",
			kind = "calendar",
			headline = headline,
			sub = table.concat(subParts, "  ·  "),
			cells = cells,
			canClaim = canClaim,
			claimText = `Claim Day {nextDay}`,
			claimSub = describe(nextReward),
			nextAt = (today + 1) * DAY_SECONDS,
			note = note,
		}
	end

	local function update(state: any, _changed: AppTypes.Slices?)
		if destroyed or type(state) ~= "table" then
			return
		end
		local d = derivedDaily(state)
		if d == nil then
			return
		end
		local mult = rewardMult(state)
		local items: { any } = { buildCalendarItem(state, d) }
		local session = num(d.sessionSeconds)
		table.insert(items, {
			key = "giftsHeader",
			kind = "giftsHeader",
			text = `Online this session: {app.Format.duration(session)}  ·  Gifts reset after {app.Format.duration(num(defs.SESSION_GAP_SECONDS))} away`,
		})
		local gifts = if type(d.gifts) == "table" then d.gifts else {}
		local stamp = app.State.stamp()
		for _, gift in defs.playtime.list do
			local g = gifts[gift.id]
			local claimed = type(g) == "table" and g.claimed == true
			local ready = type(g) == "table" and g.ready == true
			-- round H (G6b): a gift staged by the first-ten-minutes rule (held) is shown as next, never as ready
			local held = type(g) == "table" and g.held == true and not ready and not claimed
			local remaining = if type(g) == "table" then num(g.remaining) else gift.seconds
			local reward = scaled(gift.reward, mult)
			local yen = yenOf(state, reward)
			local rewardLine = describe(reward)
			if yen >= 1 then
				rewardLine ..= `  (about {app.Format.yen(yen)} now)`
			end
			table.insert(items, {
				key = "gift:" .. gift.id,
				kind = "gift",
				id = gift.id,
				icon = gift.icon,
				title = `Play {gift.name}`,
				subtitle = if claimed then "Opened this session"
					elseif ready then "Ready to open!"
					elseif held then "Earned — it opens up shortly"
					else "Keep the ranch busy to earn it",
				held = held,
				rewardText = "🎁 " .. rewardLine,
				fraction = if gift.seconds > 0 then math.clamp(session / gift.seconds, 0, 1) else 1,
				progressText = `{app.Format.duration(math.min(session, gift.seconds))} / {app.Format.duration(gift.seconds)}`,
				ready = ready,
				claimed = claimed,
				readyAt = stamp + remaining,
			})
		end
		list.setItems(items, function(it: any): string
			return it.key
		end, function(it: any): any
			if it.kind == "calendar" then
				return createCalendar()
			elseif it.kind == "giftsHeader" then
				return createGiftsHeader()
			end
			return createGift(it)
		end, function(row: any, it: any)
			if it.kind == "calendar" then
				updateCalendar(row, it)
			elseif it.kind == "giftsHeader" then
				row.sub.setText(it.text)
			else
				updateGift(row, it)
			end
		end)
	end

	refresh = function()
		if not destroyed then
			local state = app.State.get()
			if state then
				update(state, nil)
			end
		end
	end

	return {
		root = root,
		update = update,
		onOpen = function(_params: any)
			list.scrollToTop()
		end,
		defaultFocus = function(): GuiObject?
			local row = list.getRow("calendar")
			if row and row.claim and row.claim.instance.Visible then
				return row.claim.button
			end
			return nil
		end,
		destroy = function()
			destroyed = true
			maid:destroy()
			root:Destroy()
		end,
	}
end

return Screen
