--!strict
-- Achievements screen (G12b): a grid of every achievement with its tier medals (Bronze / Silver / Gold, or a
-- single Feat), the next goal, a progress bar and a Claim button (gold highlight) per claimable tier.
-- Header: tiers unlocked / total, reward bonus earned from claimed tiers (quests.rewardMult), "Claim all".
-- Filters: All / Ready / In progress / Complete, plus a category dropdown.
-- Data: state.derived.achievements (G6b §5), Config.AchievementDefs. Command: Achievements.Claim { id }.
-- init(app): toast + sound on Achievements.Unlocked (throttled; offline catch-up can unlock several at once).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Kit = require(script.Parent.Parent.Kit.Kit)
local Theme = require(script.Parent.Parent.Theme)
local AppTypes = require(script.Parent.Parent.Parent.App.Types)
type App = AppTypes.App

local Shared: any = ReplicatedStorage:WaitForChild("Shared")
local Rewards: any = require(Shared.Core.Lib.Rewards)

local CLAIM_ERRORS = {
	NotReady = "Reach the goal first — keep going!",
	Invalid = "Every tier of that achievement is already claimed.",
	NotFound = "That achievement is not available.",
}
local CLAIM_ALL_LIMIT = 40 -- commands per "Claim all" tap (client bucket is 24 burst + 10/s)

-- BEGIN PURE FilterLayout
-- Header layout as a pure function of the screen's content width in dp (plain numbers and tables, no Roblox API),
-- loaded headlessly by tests/specs/ScreensDSeams.spec.luau.
-- E2 (round D): on a 390 x 844 phone the four filter tabs shared one row with the 178-dp category dropdown and
-- were 18 dp wide ("In progress" / "Complete" crushed, untappable). When four tabs would be narrower than
-- MIN_TAB beside the dropdown, the header stacks: the tabs take a full-width row of their own with short labels,
-- the dropdown gets the next row at full width, then the summary bar with a narrower "Claim all", then the grid.
local FilterLayout = {
	MIN_TAB = 76, -- dp: "In progress" at the tab text size stays readable without shrinking
	TABS = 4,
	-- Round G (G9a, E2 touch targets): Kit.Tabs is never shorter than tabs.minHeight (50 dp segmented: 44-dp tabs
	-- + 6) and an explicitly sized sm Button never shorter than 44 + its 2-dp lip, so the rows reserve those heights.
	ROW = 50, -- tab row / dropdown row pitch is ROW + GAP
	GAP = 6,
	DROPDOWN_WIDTH = 178,
	DROPDOWN_HEIGHT = 44,
	CLAIM_WIDTH = 178,
	CLAIM_WIDTH_COMPACT = 124,
	CLAIM_HEIGHT = 46, -- sm gold Button: 44-dp face + 2-dp lip
	SUMMARY_HEIGHT = 46, -- holds the Claim all button
}

export type FilterPlan = {
	compact: boolean,
	tabsReserve: number, -- dp kept free to the right of the tab row (the dropdown when it shares the row)
	tabWidth: number, -- dp per filter tab
	dropdownFull: boolean, -- dropdown on its own full-width row
	dropdownY: number,
	headerHeight: number,
	summaryY: number,
	gridY: number,
	claimWidth: number,
	labels: { [string]: string },
}

function FilterLayout.plan(width: number): FilterPlan
	local L = FilterLayout
	local w = if type(width) == "number" and width == width and width > 0 then width else 0
	local reserve = L.DROPDOWN_WIDTH + 8
	local compact = (w - reserve) / L.TABS < L.MIN_TAB
	local pitch = L.ROW + L.GAP
	if compact then
		return {
			compact = true,
			tabsReserve = 0,
			tabWidth = w / L.TABS,
			dropdownFull = true,
			dropdownY = pitch,
			headerHeight = pitch + L.DROPDOWN_HEIGHT,
			summaryY = 2 * pitch,
			gridY = 2 * pitch + L.SUMMARY_HEIGHT + L.GAP,
			claimWidth = L.CLAIM_WIDTH_COMPACT,
			labels = { all = "All", ready = "Ready", open = "Open", done = "Done" },
		}
	end
	return {
		compact = false,
		tabsReserve = reserve,
		tabWidth = (w - reserve) / L.TABS,
		dropdownFull = false,
		dropdownY = math.floor((L.ROW - L.DROPDOWN_HEIGHT) / 2), -- centred beside the tab bar
		headerHeight = L.ROW,
		summaryY = pitch,
		gridY = pitch + L.SUMMARY_HEIGHT + L.GAP,
		claimWidth = L.CLAIM_WIDTH,
		labels = { all = "All", ready = "Ready", open = "In progress", done = "Complete" },
	}
end
-- END PURE FilterLayout

local function filterItems(plan: FilterPlan): { any }
	return {
		{ id = "all", text = plan.labels.all },
		{ id = "ready", text = plan.labels.ready, icon = "🎁" },
		{ id = "open", text = plan.labels.open },
		{ id = "done", text = plan.labels.done },
	}
end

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

local Screen = {
	id = "Achievements",
	title = "Achievements",
	shortTitle = "Awards", -- rail label (STUDIO round C: "Achievem..." was cut on the 56-dp rail)
	icon = "🏆",
	order = 150,
	slices = { "achievements", "derived" },
}

local function num(x: any): number
	if type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge then
		return x
	end
	return 0
end

function Screen.badge(state: any, _app: App): (number | boolean)?
	local da = state and state.derived and state.derived.achievements
	if type(da) == "table" then
		local n = math.floor(num(da.claimable))
		if n > 0 then
			return n
		end
	end
	return nil
end

local function tierName(defs: any, def: any, tier: number): string
	if #def.tiers <= 1 then
		return defs.FEAT_NAME or "Feat"
	end
	return (defs.TIER_NAMES and defs.TIER_NAMES[tier]) or `Tier {tier}`
end

local function tierIcon(defs: any, def: any, tier: number): string
	if #def.tiers <= 1 then
		return defs.FEAT_ICON or "🏅"
	end
	return (defs.TIER_ICONS and defs.TIER_ICONS[tier]) or "🏅"
end

-- Event toasts (registered once at boot).
function Screen.init(app: App)
	local defs = app.Config.AchievementDefs
	local lastAt = -math.huge
	local pending = 0
	local flushScheduled = false
	local function flush()
		flushScheduled = false
		if pending > 0 then
			app.Toasts.show(`🏆 {pending} more achievement tier{if pending == 1 then "" else "s"} unlocked — claim them in Achievements`, "reward")
			pending = 0
			lastAt = os.clock()
		end
	end
	app.Net.onEvent("Achievements.Unlocked", function(payload: any)
		if type(payload) ~= "table" or type(payload.id) ~= "string" then
			return
		end
		local def = defs.byId[payload.id]
		if def == nil then
			return
		end
		local tier = math.floor(num(payload.tier))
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
		app.Sound.play("achievement.unlock")
		app.Toasts.show(`{tierIcon(defs, def, tier)} Achievement unlocked: {def.name} ({tierName(defs, def, tier)})`, "reward")
	end)
end

function Screen.build(app: App): AppTypes.ScreenController
	Kit.init(app)
	local maid = Kit.Maid.new()
	local config = app.Config
	local defs = config.AchievementDefs
	local destroyed = false

	local filter = "all"
	local category = "all"

	local root = Instance.new("Frame")
	root.Name = "AchievementsScreen"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)

	local refresh: () -> () = function() end

	local function unitValue(unit: string?, n: number): string
		if unit == "yen" then
			return app.Format.yen(n)
		elseif unit == "kg" then
			return app.Format.kg(n)
		elseif unit == "time" then
			return app.Format.duration(n)
		elseif unit == "bms" then
			return "BMS " .. app.Format.number(math.floor(n))
		elseif unit == "tier" then
			return "tier " .. app.Format.number(math.floor(n))
		end
		return app.Format.number(math.floor(n))
	end

	local function goalText(def: any, target: number): string
		local value = unitValue(def.unit, target)
		local escaped = string.gsub(value, "%%", "%%%%")
		local text = string.gsub(def.desc, "{n}", escaped)
		return text
	end

	local function centreOf(gui: GuiObject?): Vector2?
		if gui and gui.Parent then
			return gui.AbsolutePosition + gui.AbsoluteSize / 2
		end
		return nil
	end

	-- What claiming the tier pays (G6b round D): × quests.rewardMult, yenMinutes capped at
	-- AchievementDefs.MAX_CLAIM_YEN_MINUTES, with the yen it is worth at the current income.
	local claimCap = RewardPreview.cap(defs)
	local function rewardText(state: any, reward: any): string
		if type(reward) ~= "table" then
			return ""
		end
		local dq = state.derived and state.derived.quests
		local mult = if type(dq) == "table" then num(dq.rewardMult) else 1
		if mult <= 0 then
			mult = 1
		end
		local scaled = RewardPreview.scale(reward, mult, claimCap)
		local ok, text = pcall(Rewards.describe, scaled, config)
		if not (ok and type(text) == "string" and text ~= "") then
			return ""
		end
		local okYen, yen = pcall(Rewards.yenValue, state, scaled, config)
		if okYen and type(yen) == "number" and yen >= 1 then
			text ..= `  (about {app.Format.yen(yen)} now)`
		end
		return "🎁 " .. text
	end

	---------------------------------------------------------------------------------------------- header
	local regularPlan = FilterLayout.plan(1000)
	local top = Kit.create("Frame", { Name = "Top", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, regularPlan.headerHeight), Parent = root })
	local tabs = Kit.Tabs({
		items = filterItems(regularPlan),
		selected = filter,
		size = UDim2.new(1, -regularPlan.tabsReserve, 0, FilterLayout.ROW),
		onChanged = function(id: string)
			filter = id
			refresh()
		end,
		parent = top,
	})
	maid:add(tabs)
	local categoryOptions: { any } = { { id = "all", text = "All categories", icon = "🏆" } }
	for _, c in defs.CATEGORIES do
		table.insert(categoryOptions, { id = c.id, text = c.name, icon = c.icon })
	end
	local dropdown = Kit.Dropdown({
		options = categoryOptions,
		selected = category,
		size = UDim2.new(0, FilterLayout.DROPDOWN_WIDTH, 0, FilterLayout.DROPDOWN_HEIGHT),
		position = UDim2.new(1, 0, 0, regularPlan.dropdownY),
		anchorPoint = Vector2.new(1, 0),
		onChanged = function(id: string)
			category = id
			refresh()
		end,
		parent = top,
	})
	maid:add(dropdown)

	local summary = Kit.create("Frame", {
		Name = "Summary",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, regularPlan.summaryY),
		Size = UDim2.new(1, 0, 0, FilterLayout.SUMMARY_HEIGHT),
		Parent = root,
	})
	local totalBar = Kit.ProgressBar({
		value = 0,
		caption = "Achievement tiers",
		text = "",
		size = UDim2.new(1, -190, 0, 30),
		position = UDim2.fromOffset(0, 6),
		parent = summary,
	})
	maid:add(totalBar)
	local bonusLabel = Kit.Label({
		text = "",
		style = "caption",
		color = Theme.Color.inkSoft,
		size = UDim2.new(1, -190, 0, 14),
		position = UDim2.fromOffset(0, 32),
		parent = summary,
	})
	maid:add(bonusLabel)

	local claimAll: any
	claimAll = Kit.Button({
		text = "Claim all",
		icon = "🎁",
		variant = "gold",
		sizeName = "sm",
		hint = "Achievements.ClaimAll",
		size = UDim2.new(0, FilterLayout.CLAIM_WIDTH, 0, FilterLayout.CLAIM_HEIGHT),
		position = UDim2.new(1, 0, 0, 0),
		anchorPoint = Vector2.new(1, 0),
		parent = summary,
		onActivated = function()
			local at = centreOf(claimAll.instance)
			local state = app.State.get()
			local da = state and state.derived and state.derived.achievements
			if type(da) ~= "table" or type(da.list) ~= "table" then
				return
			end
			local ids: { any } = {}
			for _, def in defs.list do
				local e = da.list[def.id]
				if type(e) == "table" and e.ready then
					table.insert(ids, def)
				end
			end
			table.sort(ids, function(a: any, b: any): boolean
				return num(a.order) < num(b.order)
			end)
			local count, yen, rep, sent = 0, 0, 0, 0
			local gold = false
			for _, def in ids do
				local remaining = 1
				while remaining > 0 and sent < CLAIM_ALL_LIMIT and not destroyed do
					sent += 1
					local ok, result = app.Net.command("Achievements.Claim", { id = def.id }, { errors = CLAIM_ERRORS })
					if not ok or type(result) ~= "table" then
						remaining = 0
						break
					end
					count += 1
					yen += num(result.yen)
					rep += num(result.rep)
					if num(result.tier) >= #def.tiers then
						gold = true
					end
					remaining = math.floor(num(result.remaining))
				end
				if sent >= CLAIM_ALL_LIMIT or destroyed then
					break
				end
			end
			if count > 0 then
				app.Sound.play("quest.claim")
				if at and yen >= 1 then
					app.Fx.coinBurst(at, { text = "+" .. app.Format.yen(yen), count = math.min(24, 6 + count) })
				end
				if gold then
					app.Fx.confetti({ gold = true, origin = at })
				end
				local parts: { string } = {}
				if yen >= 1 then
					table.insert(parts, "+" .. app.Format.yen(yen))
				end
				if rep >= 1 then
					table.insert(parts, `+{app.Format.number(math.floor(rep))} reputation`)
				end
				app.Toasts.show(`Claimed {count} achievement reward{if count == 1 then "" else "s"}` ..
					(if #parts > 0 then " — " .. table.concat(parts, " · ") else ""), "reward")
				refresh()
			end
		end,
	})
	maid:add(claimAll)

	local grid = Kit.Grid({
		parent = root,
		position = UDim2.fromOffset(0, regularPlan.gridY),
		size = UDim2.new(1, 0, 1, -regularPlan.gridY),
		minCellWidth = 230,
		cellHeight = 214,
		gap = Theme.Space.sm,
		hint = "Achievements.List",
		empty = { icon = "🏆", title = "Nothing here yet", body = "Try another filter — every achievement is on the All tab." },
	})
	maid:add(grid)

	-- E2 (round D): re-plan the header whenever the window's width changes (rotation, phone vs desktop slot).
	local compactNow: boolean? = nil
	local function relayout()
		if destroyed then
			return
		end
		local scale = math.max(0.01, app.Device.scale())
		local width = root.AbsoluteSize.X / scale
		if width < 1 then
			return
		end
		local plan = FilterLayout.plan(width)
		if plan.compact == compactNow then
			return
		end
		compactNow = plan.compact
		top.Size = UDim2.new(1, 0, 0, plan.headerHeight)
		tabs.instance.Size = UDim2.new(1, -plan.tabsReserve, 0, FilterLayout.ROW)
		tabs.setItems(filterItems(plan))
		tabs.setSelected(filter, true)
		if plan.dropdownFull then
			dropdown.instance.AnchorPoint = Vector2.new(0, 0)
			dropdown.instance.Position = UDim2.fromOffset(0, plan.dropdownY)
			dropdown.instance.Size = UDim2.new(1, 0, 0, FilterLayout.DROPDOWN_HEIGHT)
		else
			dropdown.instance.AnchorPoint = Vector2.new(1, 0)
			dropdown.instance.Position = UDim2.new(1, 0, 0, plan.dropdownY)
			dropdown.instance.Size = UDim2.new(0, FilterLayout.DROPDOWN_WIDTH, 0, FilterLayout.DROPDOWN_HEIGHT)
		end
		summary.Position = UDim2.fromOffset(0, plan.summaryY)
		totalBar.instance.Size = UDim2.new(1, -(plan.claimWidth + 12), 0, 30)
		bonusLabel.instance.Size = UDim2.new(1, -(plan.claimWidth + 12), 0, 14)
		claimAll.instance.Size = UDim2.new(0, plan.claimWidth, 0, FilterLayout.CLAIM_HEIGHT)
		grid.instance.Position = UDim2.fromOffset(0, plan.gridY)
		grid.instance.Size = UDim2.new(1, 0, 1, -plan.gridY)
		refresh() -- Tabs.setItems rebuilt the tab buttons: repaint the Ready badge
	end
	maid:add(root:GetPropertyChangedSignal("AbsoluteSize"):Connect(relayout))
	maid:add(app.Device.changed:connect(relayout))

	---------------------------------------------------------------------------------------------- cells
	local firstClaim: Instance? = nil

	local function createCell(_item: any): any
		local row: any = {}
		local card = Kit.Card({ fitTitle = true, title = "", icon = "🏆", size = UDim2.fromScale(1, 1) })
		row.card = card
		row.instance = card.instance
		row.medals = Kit.Label({ text = "", style = "body", autoSize = "x", parent = card.trailing })
		row.goal = Kit.Label({ text = "", style = "body", autoSize = "y", layoutOrder = 1, parent = card })
		row.bar = Kit.ProgressBar({ value = 0, text = "", layoutOrder = 2, parent = card })
		row.reward = Kit.Label({ text = "", style = "caption", color = Theme.Color.inkSoft, autoSize = "y", layoutOrder = 3, parent = card })
		row.claim = Kit.Button({
			text = "Claim",
			icon = "🎁",
			variant = "gold",
			sizeName = "sm",
			layoutOrder = 4,
			parent = card,
			onActivated = function()
				local it = row.item
				if not it then
					return
				end
				local at = centreOf(row.claim.instance)
				local ok, result = app.Net.command("Achievements.Claim", { id = it.id }, { errors = CLAIM_ERRORS })
				if ok and type(result) == "table" and not destroyed then
					local def = defs.byId[it.id]
					local tier = math.floor(num(result.tier))
					app.Sound.play("quest.claim")
					local yen = num(result.yen)
					if at and yen >= 1 then
						app.Fx.coinBurst(at, { text = "+" .. app.Format.yen(yen) })
					end
					if def and tier >= #def.tiers then
						app.Fx.confetti({ gold = true, origin = at })
					end
					local parts: { string } = {}
					if yen >= 1 then
						table.insert(parts, "+" .. app.Format.yen(yen))
					end
					if num(result.rep) >= 1 then
						table.insert(parts, `+{app.Format.number(math.floor(num(result.rep)))} reputation`)
					end
					local name = if def then def.name else it.id
					local label = if def then `{tierIcon(defs, def, tier)} {name} ({tierName(defs, def, tier)})` else name
					app.Toasts.show(label .. (if #parts > 0 then " — " .. table.concat(parts, " · ") else ""), "reward")
					refresh()
				end
			end,
		})
		row.destroy = function()
			card.destroy()
		end
		return row
	end

	local function updateCell(row: any, item: any)
		row.item = item
		row.card.setIcon(item.icon)
		row.card.setTitle(item.name)
		row.card.setSubtitle(item.subtitle)
		row.card.setAccent(if item.ready then Theme.Color.gold elseif item.complete then Theme.Color.green else nil)
		row.medals.setText(item.medals)
		row.goal.setText(item.goal)
		row.bar.setValue(item.fraction)
		row.bar.setText(item.progressText)
		row.bar.setColor(if item.complete then Theme.Color.green else Theme.Color.gold)
		row.reward.setText(item.rewardText)
		row.reward.instance.Visible = item.rewardText ~= ""
		row.claim.instance.Visible = item.ready
		row.claim.setHighlight(item.ready)
		row.claim.setText(item.claimText)
	end

	local function update(state: any, _changed: AppTypes.Slices?)
		if destroyed or type(state) ~= "table" then
			return
		end
		local da = state.derived and state.derived.achievements
		if type(da) ~= "table" or type(da.list) ~= "table" then
			return
		end
		local unlocked = math.floor(num(da.unlockedTiers))
		local total = math.max(1, math.floor(num(da.totalTiers)))
		local claimable = math.floor(num(da.claimable))
		totalBar.setValue(math.clamp(unlocked / total, 0, 1))
		totalBar.setText(`{unlocked} / {total}`)
		bonusLabel.setText(`Claimed tiers: {math.floor(num(da.claimedTiers))}  ·  Quest & daily rewards +{app.Format.percent(num(da.bonusPct), 1)}`)
		claimAll.setText(if claimable > 0 then `Claim all ({claimable})` else "Claim all")
		claimAll.setHighlight(claimable > 0)
		claimAll.setDisabled(claimable <= 0, "No achievement rewards are waiting right now.")
		tabs.setBadge("ready", if claimable > 0 then claimable else nil)

		local items: { any } = {}
		for _, def in defs.list do
			local e = da.list[def.id]
			if type(e) ~= "table" then
				continue
			end
			if category ~= "all" and def.category ~= category then
				continue
			end
			local ready = e.ready == true
			local complete = e.complete == true
			if filter == "ready" and not ready then
				continue
			elseif filter == "open" and complete then
				continue
			elseif filter == "done" and not complete then
				continue
			end
			local tier = math.floor(num(e.tier))
			local claimed = math.floor(num(e.claimed))
			local nTiers = #def.tiers
			local medals = ""
			for k = 1, nTiers do
				medals ..= if k <= tier then tierIcon(defs, def, k) else "⚪"
			end
			local target = num(e.target)
			local value = num(e.value)
			local nextTier = math.min(tier + 1, nTiers)
			-- round H (G6b): a tier staged by the first-ten-minutes rule (held) is shown as next, never as ready
			local held = e.held == true and not ready
			local subtitle = if held
				then `{tierName(defs, def, math.min(claimed + 1, nTiers))} earned — reward opens up shortly`
				elseif complete then (if nTiers > 1 then "All tiers reached" else "Feat achieved")
				else `Next: {tierName(defs, def, nextTier)}`
			local claimTier = math.min(claimed + 1, nTiers)
			local rewardDef = def.tiers[if ready then claimTier else nextTier]
			local rewardLine = ""
			if rewardDef and (ready or not complete) then
				rewardLine = rewardText(state, rewardDef.reward)
			end
			table.insert(items, {
				key = def.id,
				id = def.id,
				order = num(def.order),
				icon = def.icon,
				name = def.name,
				subtitle = subtitle,
				medals = medals,
				goal = goalText(def, target),
				fraction = if complete then 1 elseif target > 0 then math.clamp(value / target, 0, 1) else 0,
				progressText = if complete then "Complete" else `{unitValue(def.unit, value)} / {unitValue(def.unit, target)}`,
				rewardText = rewardLine,
				ready = ready,
				complete = complete,
				claimText = `Claim {tierName(defs, def, claimTier)}`,
			})
		end
		table.sort(items, function(a: any, b: any): boolean
			if a.ready ~= b.ready then
				return a.ready
			end
			return a.order < b.order
		end)
		grid.setItems(items, function(it: any): string
			return it.key
		end, createCell, updateCell)

		if firstClaim then
			firstClaim:SetAttribute("HintId", nil)
			firstClaim = nil
		end
		if items[1] and items[1].ready then
			local row = grid.getRow(items[1].key)
			if row and row.claim then
				firstClaim = row.claim.instance
				Kit.hint(row.claim.instance, "Achievements.Claim")
			end
		end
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
		onOpen = function(params: any)
			local state = app.State.get()
			local da = state and state.derived and state.derived.achievements
			local wantReady = type(params) == "table" and params.filter == "ready"
			if wantReady or (type(da) == "table" and num(da.claimable) > 0 and filter == "all") then
				filter = "ready"
				tabs.setSelected("ready", true)
			end
			if type(params) == "table" and type(params.category) == "string" then
				for _, c in defs.CATEGORIES do
					if c.id == params.category then
						category = c.id
						dropdown.setSelected(c.id, true)
					end
				end
			end
		end,
		onClose = function()
			if filter == "ready" then
				filter = "all"
				tabs.setSelected("all", true)
			end
		end,
		destroy = function()
			destroyed = true
			maid:destroy()
			root:Destroy()
		end,
	}
end

return Screen
