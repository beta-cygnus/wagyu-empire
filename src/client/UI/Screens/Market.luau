--!strict
-- Market screen (G11). The auction house: live quotes for finished / finishing cattle with sell buttons and
-- sell-all, live price indices charted locally from the pure Market.indexAt, market events with countdowns,
-- the player's own saturation ("appetite"), recent sales, and the auto-sell policy editor.
--
-- Data: state.derived.market (G3 §9), state.market (policy, history), state.herd.cows (G1).
-- Commands: Market.SellCow { cowId }, Market.SellAllFinished {}, Market.SetPolicy { enabled?, minQuality?, holdForEvent?, offlineSell?, offlineRestock? }.
-- Round E: each cow row also shows the butchery value (derived.processing.quotes[cowId].value, G4 round D) next to the
-- auction quote so the player can compare, and the auto tab edits policy.offlineSell ("also sell while I'm away").
-- The grade reveal ceremony itself is driven by the Market.CowSold event in GradeReveal.luau, not here.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Core = Shared:WaitForChild("Core")
local Market = require(Core:WaitForChild("Systems"):WaitForChild("Market")) :: any
local Cattle = require(Core:WaitForChild("Lib"):WaitForChild("Cattle")) :: any
local Unlocks = require(Core:WaitForChild("Unlocks")) :: any

local Kit = require(script.Parent.Parent.Kit.Kit) :: any
local Theme = require(script.Parent.Parent.Theme) :: any

local Screen: any = {
	id = "Market",
	title = "Market",
	icon = "🔨",
	order = 20,
	slices = { "market", "herd", "derived", "unlocks" },
	lockedText = "🔒 The market is closed right now.",
}

-- Chart ranges: label, number of points, seconds between points.
local RANGES = {
	{ id = "30m", text = "30m", points = 60, step = 30, first = "-30m" },
	{ id = "2h", text = "2h", points = 120, step = 60, first = "-2h" },
	{ id = "12h", text = "12h", points = 144, step = 300, first = "-12h" },
}
local RANGE_BY_ID: { [string]: any } = {}
for _, r in RANGES do
	RANGE_BY_ID[r.id] = r
end

local CHART_REFRESH = 15 -- seconds between local chart recomputes while the Prices tab is open
local SAT_FLOOR = 0.65 -- G3 saturation floor (display scaling only)

------------------------------------------------------------------------------------------------ helpers

local function mult(m: number): string
	return string.format("×%.2f", m)
end

local function cowsOf(state: any): { [string]: any }
	local herd = state and state.herd
	if type(herd) == "table" and type(herd.cows) == "table" then
		return herd.cows
	end
	return {}
end

local function derivedMarket(state: any): any
	local d = state and state.derived
	if type(d) == "table" and type(d.market) == "table" then
		return d.market
	end
	return nil
end

local function breedName(app: any, breedId: string?): string
	local breeds = app.Config and app.Config.Breeds
	local b = breeds and breeds.byId and breedId and breeds.byId[breedId]
	return if b then b.name else "Cattle"
end

local function stars(n: number?): string
	local k = math.clamp(math.floor(tonumber(n) or 1), 1, 5)
	return tostring(k) .. "⭐"
end

local function qualityName(app: any, q: number): string
	local grades = app.Config and app.Config.Grades
	local e = grades and grades.byQuality and grades.byQuality[q]
	if e then
		return e.name
	end
	return Theme.GradeName and Theme.GradeName[q] or ("Quality " .. q)
end

local function subScoreName(app: any, id: string?): string?
	if id == nil then
		return nil
	end
	local grades = app.Config and app.Config.Grades
	local e = grades and grades.subScoreById and grades.subScoreById[id]
	return if e then e.icon .. " " .. e.name else id
end

local function effectText(ev: any): string
	local parts = {}
	local e = ev.effect or {}
	if e.auction and e.auction ~= 1 then
		table.insert(parts, "Auction " .. mult(e.auction))
	end
	if e.cuts and e.cuts ~= 1 then
		table.insert(parts, "Cuts " .. mult(e.cuts))
	end
	if e.rep and e.rep ~= 1 then
		table.insert(parts, "Reputation " .. mult(e.rep))
	end
	if #parts == 0 then
		return ev.desc or ""
	end
	return table.concat(parts, " · ")
end

local function trendGlyph(t: number?): string
	if t == 1 then
		return "📈"
	elseif t == -1 then
		return "📉"
	end
	return "➖"
end

-- A row with a left-aligned list and a right-aligned list that never overlap.
local function splitRow(parent: any, height: number, order: number?): (Frame, Frame, Frame)
	local row = Kit.create("Frame", {
		Name = "Row",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, height),
		LayoutOrder = order or 0,
		Parent = parent,
	})
	local left = Kit.create("Frame", { Name = "Left", BackgroundTransparency = 1, ClipsDescendants = true, Size = UDim2.fromScale(1, 1), Parent = row })
	Kit.list(left, "horizontal", Theme.Space.sm, "start", "center")
	local right = Kit.create("Frame", {
		Name = "Right",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromScale(0, 1),
		AutomaticSize = Enum.AutomaticSize.X,
		Parent = row,
	})
	Kit.list(right, "horizontal", Theme.Space.sm, "end", "center")
	local function fit()
		local s = Kit.Responsive.scale()
		if s <= 0 then
			s = 1
		end
		local w = right.AbsoluteSize.X / s
		left.Size = UDim2.new(1, -(w + Theme.Space.sm), 1, 0)
	end
	right:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	fit()
	return row, left, right
end

local function makeScroll(parent: Instance, position: UDim2, size: UDim2): ScrollingFrame
	local s = Kit.create("ScrollingFrame", {
		Name = "Scroll",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = position,
		Size = size,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = Theme.Size.scrollBar,
		ScrollBarImageColor3 = Theme.Color.inkFaint,
		Selectable = false,
		Parent = parent,
	})
	Kit.list(s, "vertical", Theme.Space.sm)
	Kit.padding(s, { top = 2, bottom = Theme.Space.md, left = 2, right = Theme.Space.md })
	return s
end

local function sectionTitle(parent: Instance, text: string, order: number): any
	return Kit.Label({ text = text, style = "title", parent = parent, layoutOrder = order })
end

-- Finished (sellable) animals that Market.SellAllFinished would sell.
local function sellAllCandidates(state: any): { any }
	local out = {}
	for _, cow in cowsOf(state) do
		if type(cow) == "table" and cow.stage == "finished" and cow.lock == nil and cow.keep ~= true then
			table.insert(out, cow)
		end
	end
	table.sort(out, function(a, b)
		return tostring(a.id) < tostring(b.id)
	end)
	return out
end

function Screen.badge(state: any, app: any): (number | boolean)?
	local n = 0
	for _, cow in cowsOf(state) do
		if type(cow) == "table" and cow.stage == "finished" and cow.lock == nil then
			n += 1
		end
	end
	return if n > 0 then n else nil
end

------------------------------------------------------------------------------------------------ build

function Screen.build(app: any): any
	Kit.init(app)
	local F = app.Format
	local maid = Kit.Maid.new()

	local root = Kit.create("Frame", { Name = "MarketScreen", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })

	local currentTab = "sell"
	local chartChannel = "auction"
	local chartRange = "2h"
	local chartAge = math.huge
	local pendingPolicy: { [string]: boolean } = {}
	local lastState: any = nil

	local pages: { [string]: Frame } = {}
	local setTab: (id: string) -> ()
	local refreshChart: () -> ()

	local tabs = maid:add(Kit.Tabs({
		parent = root,
		size = UDim2.new(1, 0, 0, 46),
		items = {
			{ id = "sell", text = "Sell", icon = "🐄", hint = "Market.TabSell" },
			{ id = "prices", text = "Prices", icon = "📈", hint = "Market.TabPrices" },
			{ id = "auto", text = "Auto-sell", icon = "🤖", hint = "Market.TabAuto" },
		},
		onChanged = function(id: string)
			setTab(id)
		end,
	}))

	-- Round G (G9a): Kit.Tabs raises its row to tabs.minHeight (50 dp segmented); the body starts below
	-- that reserved height plus a 6 dp gap so it never sits under the tab row.
	local tabsTop = math.max(46, tonumber(tabs.minHeight) or 46) + 6
	local body = Kit.create("Frame", {
		Name = "Body",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, tabsTop),
		Size = UDim2.new(1, 0, 1, -tabsTop),
		Parent = root,
	})

	--------------------------------------------------------------------------------------------- Sell page
	local sellPage = Kit.create("Frame", { Name = "SellPage", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = body })
	pages.sell = sellPage

	local _, sumLeft, sumRight = splitRow(sellPage, 48, 0)
	local indexPill = maid:add(Kit.Pill({ text = "🔨 Auction ×1.00", tone = "paperDark", parent = sumLeft, layoutOrder = 1 }))
	local appetitePill = maid:add(Kit.Pill({ text = "Appetite 100%", tone = "neutral", parent = sumLeft, layoutOrder = 2 }))
	local eventPill = maid:add(Kit.Pill({ text = "", tone = "gold", parent = sumLeft, layoutOrder = 3, visible = false }))
	Kit.tooltip(appetitePill.instance, "Every animal you sell crowds the auction a little and lowers your next price. It recovers by half every 5 minutes (never below ×0.65).")

	local sellAll: any
	sellAll = maid:add(Kit.Button({
		text = "Sell all finished",
		icon = "💴",
		sizeName = "sm",
		variant = "gold",
		hint = "Market.SellAll",
		parent = sumRight,
		onActivated = function()
			local state = app.State.get()
			local list = sellAllCandidates(state)
			if #list == 0 then
				return
			end
			local dm = derivedMarket(state)
			local est = 0
			for _, cow in list do
				local q = dm and dm.quotes and dm.quotes[cow.id]
				est += if q then q.total else 0
			end
			local ok = Kit.confirm({
				title = "Sell " .. #list .. " finished " .. (if #list == 1 then "animal" else "animals") .. "?",
				body = "Estimated total " .. F.yen(est) .. " at today's prices. Each sale lowers the next price a little (market appetite). Animals marked Keep are skipped.",
				icon = "🔨",
				confirmText = "Sell all",
			})
			if not ok then
				return
			end
			local done, result = app.Net.command("Market.SellAllFinished", {}, {
				errors = { NotReady = "No finished cattle to sell — kept and busy animals are skipped." },
			})
			if done and type(result) == "table" then
				app.Sound.play("sale.auction")
				app.Fx.coinBurst(sellAll.instance, { text = "+" .. F.yen(result.total or 0), count = 14 })
			end
		end,
	}))

	local cowList = maid:add(Kit.ScrollList({
		parent = sellPage,
		position = UDim2.fromOffset(0, 54),
		size = UDim2.new(1, 0, 1, -54),
		hint = "Market.List",
		empty = {
			icon = "🐄",
			title = "Nothing to sell yet",
			body = "Cattle appear here once they reach the finishing stage. Raise calves from the Herd screen.",
			action = {
				text = "Open herd",
				icon = "🐄",
				onActivated = function()
					app.Screens.open("Herd")
				end,
			},
		},
	}))

	local function sellCow(cowId: string)
		local state = app.State.get()
		local cow = cowsOf(state)[cowId]
		if cow == nil then
			return
		end
		if cow.stage ~= "finished" then
			local progress = 0
			local okP, p = pcall(Cattle.finishProgress, cow, app.Config)
			if okP and type(p) == "number" then
				progress = p
			end
			local go = Kit.confirm({
				title = "Sell before finishing?",
				body = cow.name .. " is only " .. F.percent(progress, 0) .. " finished. Selling early usually costs firmness, weight and grade. You can still sell now.",
				icon = "⏳",
				confirmText = "Sell now",
				danger = true,
			})
			if not go then
				return
			end
		end
		local ok = app.Net.command("Market.SellCow", { cowId = cowId }, {
			errors = {
				Busy = "That animal is busy (breeding or at the butchery) and cannot be sold.",
				NotReady = "Calves cannot go to auction yet — let it grow first.",
				NotFound = "That animal is no longer in your herd.",
			},
		})
		if ok then
			app.Sound.play("sale.auction")
		end
	end

	local function createCowRow(item: any): any
		local row: any = { cowId = item.id }
		local card = Kit.Card({ icon = "🐄", title = item.name or "", subtitle = "", hint = "Market.Cow" })
		row.card = card
		row.instance = card.instance
		row.pill = Kit.GradePill({ label = "?", quality = 1, small = true, parent = card.trailing })
		local left = Kit.create("Frame", { Name = "Quote", BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 32), LayoutOrder = 1, Parent = card.content })
		local right = Kit.create("Frame", { Name = "Actions", BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 46), LayoutOrder = 3, Parent = card.content })
		Kit.list(right, "horizontal", Theme.Space.sm, "end", "center")
		row.price = Kit.NumberTicker({ value = 0, style = "number", size = UDim2.new(0.45, -3, 1, 0), format = F.yen, parent = left })
		row.perKg = Kit.Label({ text = "", style = "caption", color = Theme.Color.inkMuted, align = "right",
			size = UDim2.new(0.55, -3, 1, 0), position = UDim2.new(0.45, 3, 0, 0), parent = left })
		for index, label in { row.price.instance, row.perKg.instance } do
			label.TextScaled = true
			local cap = label:FindFirstChildOfClass("UITextSizeConstraint") or Instance.new("UITextSizeConstraint")
			cap.MinTextSize, cap.MaxTextSize = 7, if index == 1 then 22 else 15
			cap.Parent = label
		end
		row.details = Kit.Button({
			size = UDim2.new(0.45, -Theme.Space.sm, 0, 44),
			text = "Details",
			variant = "secondary",
			sizeName = "sm",
			parent = right,
			layoutOrder = 1,
			onActivated = function()
				app.Screens.open("CowDetail", { cowId = row.cowId })
			end,
		})
		row.sell = Kit.Button({
			size = UDim2.new(0.55, 0, 0, 44),
			text = "Sell",
			icon = "🔨",
			sizeName = "sm",
			parent = right,
			layoutOrder = 2,
			onActivated = function()
				sellCow(row.cowId)
			end,
		})
		row.note = Kit.Label({ text = "", style = "caption", color = Theme.Color.inkMuted, autoSize = "y", wrap = true, parent = card.content, layoutOrder = 2 })
		function row.destroy()
			row.sell.destroy()
			row.details.destroy()
			row.price.destroy()
			card.destroy()
		end
		return row
	end

	local function updateCowRow(row: any, item: any)
		local cow = item.cow
		local q = item.quote
		row.cowId = cow.id
		local ready = cow.stage == "finished" and not cow.keep and not cow.lock
		Kit.hint(row.sell, if ready then "Market.Sell" else nil)
		row.sell.setText(if cow.stage == "finished" then "Sell" else "Sell early")
		row.card.setTitle(cow.name or cow.id)
		local stageText
		if cow.stage == "finished" then
			stageText = "Finished"
		else
			local okP, p = pcall(Cattle.finishProgress, cow, app.Config)
			stageText = "Finishing " .. F.percent(if okP and type(p) == "number" then p else 0, 0)
		end
		row.card.setSubtitle(breedName(app, cow.breedId) .. " · " .. stars(cow.stars) .. " · " .. stageText)
		if q then
			local quality = q.quality or 1
			local label = if q.labelMin and q.labelMax and q.labelMin ~= q.labelMax then q.labelMin .. "–" .. q.labelMax else (q.label or "?")
			row.pill.setText(label)
			row.pill.setColor(Theme.gradeColor(quality))
			row.card.setAccent(Theme.gradeColor(quality))
			row.price.setValue(q.total or 0)
			row.perKg.setText(F.yen(q.pricePerKg or 0) .. "/kg · BMS " .. tostring(q.bmsMin) .. (if q.bmsMax ~= q.bmsMin then "–" .. tostring(q.bmsMax) else ""))
			local lim = subScoreName(app, q.limiting)
			local noteParts = {}
			if lim and quality < 5 then
				table.insert(noteParts, "Held back by " .. lim)
			end
			if cow.keep == true then
				table.insert(noteParts, "📌 Kept: auto-sell skips it")
			elseif item.butchery == true then
				table.insert(noteParts, "🔪 Your butcher will take it: auto-sell leaves it")
			end
			local bq = item.butcheryQuote
			if type(bq) == "table" and type(bq.value) == "number" and bq.value == bq.value and bq.value > 0 then
				local diff = bq.value - (tonumber(q.total) or 0)
				table.insert(noteParts, "🔪 Butchery ~" .. F.yen(bq.value) .. (if diff >= 1 then " (+" .. F.yen(diff) .. " in cuts)" else ""))
			end
			if cow.stage ~= "finished" then
				table.insert(noteParts, "Still finishing: waiting usually grades higher")
			end
			row.note.setText(table.concat(noteParts, " · "))
		else
			row.pill.setText("?")
			row.price.setValue(0, true)
			row.perKg.setText("Quote updating…")
			row.note.setText("")
		end
		if cow.lock ~= nil then
			local why = if cow.lock == "pregnant"
				then "She is pregnant — wait for the calf."
				elseif cow.lock == "breeding" then "Busy breeding right now."
				elseif cow.lock == "processing" then "Already at the butchery."
				else "This animal is busy."
			row.sell.setDisabled(true, why)
		else
			row.sell.setDisabled(false)
		end
	end

	--------------------------------------------------------------------------------------------- Prices page
	local pricesPage = Kit.create("Frame", { Name = "PricesPage", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Visible = false, Parent = body })
	pages.prices = pricesPage
	local prices = makeScroll(pricesPage, UDim2.new(), UDim2.fromScale(1, 1))

	-- The chart's segmented tabs are held at tabs.minHeight (50 dp) by Kit; the row grows to fit them
	-- below (its left half clips descendants, so a shorter row would cut the tabs off).
	local chRow, chLeft, chRight = splitRow(prices, 50, 1)
	local channelTabs = maid:add(Kit.Tabs({
		parent = chLeft,
		size = UDim2.fromOffset(250, 50),
		variant = "segmented",
		items = {
			{ id = "auction", text = "Auction", icon = "🔨" },
			{ id = "cuts", text = "Cuts", icon = "🥩" },
		},
		onChanged = function(id: string)
			chartChannel = id
			chartAge = math.huge
			refreshChart()
		end,
	}))
	local rangeTabs = maid:add(Kit.Tabs({
		parent = chRight,
		size = UDim2.fromOffset(180, 44),
		variant = "segmented",
		selected = chartRange,
		items = (function()
			local out = {}
			for _, r in RANGES do
				table.insert(out, { id = r.id, text = r.text })
			end
			return out
		end)(),
		onChanged = function(id: string)
			chartRange = id
			chartAge = math.huge
			refreshChart()
		end,
	}))
	chRow.Size = UDim2.new(1, 0, 0, math.max(50, tonumber(channelTabs.minHeight) or 50, tonumber(rangeTabs.minHeight) or 50))

	local statsRow = Kit.create("Frame", { Name = "Stats", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 56), LayoutOrder = 2, Parent = prices })
	Kit.list(statsRow, "horizontal", Theme.Space.lg, "start", "center")
	local statNow = maid:add(Kit.Stat({ label = "Index now", icon = "📈", value = "×1.00", parent = statsRow, layoutOrder = 1 }))
	local statBase = maid:add(Kit.Stat({ label = "Trend", icon = "🌊", value = "×1.00", parent = statsRow, layoutOrder = 2 }))
	local statEvent = maid:add(Kit.Stat({ label = "Events", icon = "🏮", value = "×1.00", parent = statsRow, layoutOrder = 3 }))

	local chart = maid:add(Kit.LineChart({ height = 150, baseline = 1, xFirst = "-2h", xLast = "now", color = Theme.Color.vermilion, parent = prices, layoutOrder = 3, hint = "Market.Chart" }))

	local satBar = maid:add(Kit.ProgressBar({ caption = "Your market appetite", value = 1, text = "×1.00", color = Theme.Color.green, parent = prices, layoutOrder = 4 }))
	maid:add(Kit.Label({
		text = "Each animal you sell crowds the market a little; prices recover by half every 5 minutes and never drop below ×0.65. Spreading sales out pays more.",
		style = "caption",
		color = Theme.Color.inkMuted,
		autoSize = "y",
		wrap = true,
		parent = prices,
		layoutOrder = 5,
	}))

	maid:add(sectionTitle(prices, "🏮 Market events", 6))
	local eventsList = maid:add(Kit.ScrollList({
		parent = prices,
		scroll = false,
		layoutOrder = 7,
		empty = { icon = "📅", title = "No events in the next 6 hours", compact = true },
	}))

	maid:add(sectionTitle(prices, "📒 Recent sales", 8))
	local historyList = maid:add(Kit.ScrollList({
		parent = prices,
		scroll = false,
		layoutOrder = 9,
		empty = { icon = "🔨", title = "No sales yet this run", compact = true },
	}))

	refreshChart = function()
		local range = RANGE_BY_ID[chartRange] or RANGES[2]
		local now = app.State.serverNow()
		local pts = table.create(range.points)
		for i = 0, range.points - 1 do
			local t = now - (range.points - 1 - i) * range.step
			local ok, v = pcall(Market.indexAt, chartChannel, t, app.Config)
			pts[i + 1] = if ok and type(v) == "number" then v else 1
		end
		chart.setValues(pts)
		chart.setXLabels(range.first, "now")
		chartAge = 0
	end

	local function createEventRow(item: any): any
		local row: any = {}
		local card = Kit.Card({ icon = item.ev.icon or "🏮", title = item.ev.name or "Market event", subtitle = "" })
		row.card = card
		row.instance = card.instance
		row.countdown = Kit.Countdown({ endsAt = item.at, prefix = "", style = "bodyStrong", autoSize = "x", doneText = "Now", parent = card.trailing })
		row.desc = Kit.Label({ text = "", style = "caption", color = Theme.Color.inkMuted, autoSize = "y", wrap = true, parent = card.content })
		function row.destroy()
			row.countdown.destroy()
			card.destroy()
		end
		return row
	end

	local function updateEventRow(row: any, item: any)
		local ev = item.ev
		row.card.setTitle((ev.name or "Market event") .. (if item.active then "  · LIVE" else ""))
		row.card.setSubtitle(effectText(ev))
		row.card.setAccent(if item.active then Theme.Color.gold else Theme.Color.indigo)
		row.countdown.setEndsAt(item.at)
		row.desc.setText((if item.active then "Ends in the countdown above. " else "Starts in the countdown above. ") .. (ev.desc or ev.description or ""))
	end

	local function createHistoryRow(item: any): any
		local row: any = {}
		local card = Kit.Card({ icon = "🔨", title = "", subtitle = "" })
		row.card = card
		row.instance = card.instance
		row.pill = Kit.GradePill({ label = "?", quality = 1, small = true, parent = card.trailing })
		function row.destroy()
			card.destroy()
		end
		return row
	end

	local function updateHistoryRow(row: any, rec: any)
		local label = tostring(rec.label or "?")
		local q = tonumber(string.match(label, "%d")) or 1
		row.card.setTitle((rec.name or "Animal") .. " · " .. F.yen(rec.total or 0))
		local ago = math.max(0, app.State.serverNow() - (rec.at or 0))
		row.card.setSubtitle(breedName(app, rec.breedId) .. " · " .. stars(rec.stars) .. " · BMS " .. tostring(rec.bms or "?") .. " · " .. F.duration(ago) .. " ago" .. (if rec.auto then " · auto-sold" else ""))
		row.pill.setText(label)
		row.pill.setColor(Theme.gradeColor(q))
		row.card.setAccent(Theme.gradeColor(q))
	end

	--------------------------------------------------------------------------------------------- Auto page
	local autoPage = Kit.create("Frame", { Name = "AutoPage", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Visible = false, Parent = body })
	pages.auto = autoPage
	local auto = makeScroll(autoPage, UDim2.new(), UDim2.fromScale(1, 1))

	local statusPanel = maid:add(Kit.Panel({ parent = auto, layoutOrder = 1, tone = "paperLight", elevation = 0, padding = Theme.Space.md, autoSize = "y", size = UDim2.new(1, 0, 0, 0), layout = "vertical", gap = Theme.Space.xs }))
	local statusTitle = maid:add(Kit.Label({ text = "", style = "bodyStrong", autoSize = "y", wrap = true, parent = statusPanel }))
	local statusBody = maid:add(Kit.Label({ text = "", style = "caption", color = Theme.Color.inkMuted, autoSize = "y", wrap = true, parent = statusPanel }))

	local refreshPolicy: (state: any) -> ()

	local function setPolicy(field: string, value: any)
		pendingPolicy[field] = true
		local ok = app.Net.command("Market.SetPolicy", { [field] = value }, {
			errors = { BadArgs = "That auto-sell setting could not be saved — please try again." },
		})
		if ok then
			-- keep the control as the player set it until the patch carrying the new policy arrives
			app.State.waitFor(function(s: any): boolean
				local pol = s.market and s.market.policy
				return type(pol) == "table" and pol[field] == value
			end, 2)
		end
		pendingPolicy[field] = nil
		local s = app.State.get()
		if s then
			refreshPolicy(s)
		end
	end

	local enabledToggle = maid:add(Kit.Toggle({
		label = "Auto-sell finished cattle",
		description = "Use these rules for staff and the Auto Sell pass.",
		parent = auto,
		layoutOrder = 2,
		hint = "Market.AutoToggle",
		onChanged = function(v: boolean)
			setPolicy("enabled", v)
		end,
	}))

	local qualityOptions = {}
	for q = 1, 5 do
		table.insert(qualityOptions, {
			id = tostring(q),
			text = if q == 1 then "Any grade" else ("Quality " .. q .. "+ · " .. qualityName(app, q)),
			desc = if q == 1 then "Sell every finished animal." else ("Keep animals whose worst-case grade is below quality " .. q .. "."),
		})
	end
	maid:add(Kit.Label({ text = "Minimum grade to auto-sell", style = "label", parent = auto, layoutOrder = 3 }))
	local minQualityDrop = maid:add(Kit.Dropdown({
		options = qualityOptions,
		selected = "1",
		parent = auto,
		layoutOrder = 4,
		size = UDim2.new(1, 0, 0, 44),
		hint = "Market.MinQuality",
		onChanged = function(id: string)
			local q = tonumber(id)
			if q then
				setPolicy("minQuality", math.floor(q))
			end
		end,
	}))

	local holdToggle = maid:add(Kit.Toggle({
		label = "Hold for better prices",
		description = "Wait out a market glut, or wait for an Auction Festival starting within 15 minutes.",
		parent = auto,
		layoutOrder = 5,
		onChanged = function(v: boolean)
			setPolicy("holdForEvent", v)
		end,
	}))
	local holdLabel = maid:add(Kit.Label({ text = "", style = "caption", color = Theme.Color.indigo, autoSize = "y", wrap = true, parent = auto, layoutOrder = 6 }))
	-- G3 round D: offline catch-up (and purchased time skips) sell under the same rules, one animal per 2 s away.
	local offlineToggle = maid:add(Kit.Toggle({
		label = "Also sell while I'm away",
		description = "When you come back, finished animals that meet these rules have been sold at auction, about one every 2 seconds you were gone.",
		parent = auto,
		layoutOrder = 7,
		hint = "Market.OfflineToggle",
		onChanged = function(v: boolean)
			setPolicy("offlineSell", v)
		end,
	}))
	-- Round G (ORCH decision B, G3 policy.offlineRestock, default on): every animal sold while away asks the herd
	-- system to refill its pen; the calf is bought from the proceeds, so the ranch keeps earning while you are gone.
	local restockToggle = maid:add(Kit.Toggle({
		label = "Restock pens while I'm away",
		description = "Each animal sold while you are away is replaced by a calf of the same breed and star row at list price, or the best row your wallet still covers after the sale.",
		parent = auto,
		layoutOrder = 8,
		hint = "Market.RestockToggle",
		onChanged = function(v: boolean)
			setPolicy("offlineRestock", v)
		end,
	}))
	maid:add(Kit.Label({
		text = "📌 Animals marked Keep on their detail page are never auto-sold. Busy animals (breeding, pregnant, at the butchery) are skipped.",
		style = "caption",
		color = Theme.Color.inkMuted,
		autoSize = "y",
		wrap = true,
		parent = auto,
		layoutOrder = 9,
	}))

	refreshPolicy = function(state: any)
		local pol = (state.market and state.market.policy) or {}
		local dm = derivedMarket(state)
		local as = dm and dm.autoSell or {}
		if not pendingPolicy.enabled then
			enabledToggle.setValue(pol.enabled ~= false, true)
		end
		if not pendingPolicy.minQuality then
			minQualityDrop.setSelected(tostring(math.clamp(math.floor(tonumber(pol.minQuality) or 1), 1, 5)), true)
		end
		if not pendingPolicy.holdForEvent then
			holdToggle.setValue(pol.holdForEvent == true, true)
		end
		if not pendingPolicy.offlineSell then
			offlineToggle.setValue(pol.offlineSell ~= false, true)
		end
		offlineToggle.setDisabled(pol.enabled == false, "Switch auto-sell on first: sales while you are away follow the same rules.")
		if not pendingPolicy.offlineRestock then
			restockToggle.setValue(pol.offlineRestock ~= false, true)
		end
		restockToggle.setDisabled(pol.enabled == false or pol.offlineSell == false, "Pens are restocked only from animals sold while you are away: switch auto-sell and \"Also sell while I'm away\" on first.")
		if as.active then
			local n = math.max(1, math.floor(tonumber(as.strength) or 1))
			if pol.enabled == false then
				statusTitle.setText("💤 Auto-sell is paused")
				statusBody.setText("Switch on to auction up to " .. n .. " finished " .. (if n == 1 then "animal" else "animals") .. " every 2 seconds.")
			else
				statusTitle.setText("✅ Auto-sell is on")
				statusBody.setText("Auto Sell auctions up to " .. n .. " finished " .. (if n == 1 then "animal" else "animals") .. " every 2 seconds that meet the rules below.")
			end
		else
			statusTitle.setText("🔒 Hire a Sales Agent or enable Auto Sell")
			statusBody.setText("Find staff in Staff or the permanent pass in Store. "
				.. (if pol.enabled ~= false and pol.offlineSell ~= false then "While you are away, finished animals that meet these rules are already sold for you." else "You can set the rules now; they apply as soon as someone is hired."))
		end
		if pol.holdForEvent == true and as.holding then
			holdLabel.setText("⏳ Holding: " .. tostring(as.holdReason or ""))
		elseif pol.holdForEvent == true then
			holdLabel.setText("No reason to wait right now — selling normally.")
		else
			holdLabel.setText("")
		end
	end

	--------------------------------------------------------------------------------------------- update

	local function updateSell(state: any)
		local dm = derivedMarket(state)
		local quotes = (dm and dm.quotes) or {}
		-- G4 round D: butchery value per finisher/finished cow (empty until sys.processing).
		local dproc = type(state.derived) == "table" and state.derived.processing
		local butcheryQuotes = if type(dproc) == "table" and type(dproc.quotes) == "table" then dproc.quotes else {}
		local items = {}
		-- G3: auto-sell leaves cows the butchery auto-queue claims (autoSellEligible reason "butchery").
		-- Market.butcheryClaims is pure given a display ctx (G9b State.ctx), so the row can say so.
		local claimCtx: any = nil
		if Unlocks.has(state, "sys.processing") and type(app.State.ctx) == "function" then
			local okC, c = pcall(app.State.ctx)
			if okC then
				claimCtx = c
			end
		end
		for id, cow in cowsOf(state) do
			if type(cow) == "table" and (cow.stage == "finished" or cow.stage == "finisher") then
				local claimed = false
				if claimCtx ~= nil and cow.stage == "finished" and cow.lock == nil then
					local okB, b = pcall(Market.butcheryClaims, state, cow, claimCtx)
					claimed = okB and b == true
				end
				table.insert(items, { id = id, cow = cow, quote = quotes[id], butchery = claimed, butcheryQuote = butcheryQuotes[id] })
			end
		end
		table.sort(items, function(a, b)
			local fa = if a.cow.stage == "finished" then 0 else 1
			local fb = if b.cow.stage == "finished" then 0 else 1
			if fa ~= fb then
				return fa < fb
			end
			local ta = if a.quote then a.quote.total or 0 else 0
			local tb = if b.quote then b.quote.total or 0 else 0
			if ta ~= tb then
				return ta > tb
			end
			return tostring(a.id) < tostring(b.id)
		end)
		cowList.setItems(items, function(it)
			return it.id
		end, createCowRow, updateCowRow)

		local idx = dm and dm.index and dm.index.auction or Market.indexAt("auction", app.State.serverNow(), app.Config)
		local tr = dm and dm.trend and dm.trend.auction or 0
		indexPill.setText("🔨 Auction " .. mult(idx) .. " " .. trendGlyph(tr))
		indexPill.setTone(if tr == 1 then "success" elseif tr == -1 then "warn" else "paperDark")
		local sat = dm and dm.saturation and dm.saturation.auction or 1
		appetitePill.setText("Appetite " .. F.percent(sat, 0))
		appetitePill.setTone(if sat >= 0.95 then "neutral" elseif sat >= 0.8 then "warn" else "danger")
		local events = dm and dm.events or {}
		local evText = nil
		for _, ev in events do
			if ev.effect and ev.effect.auction and ev.effect.auction ~= 1 then
				evText = (ev.icon or "🏮") .. " " .. (ev.name or "Event") .. " " .. mult(ev.effect.auction)
				break
			end
		end
		eventPill.instance.Visible = evText ~= nil
		if evText then
			eventPill.setText(evText)
		end

		local candidates = sellAllCandidates(state)
		local est = 0
		for _, cow in candidates do
			local q = quotes[cow.id]
			est += if q then q.total or 0 else 0
		end
		sellAll.setSubText(if #candidates > 0 then (#candidates .. " · " .. F.yen(est)) else nil)
		if #candidates == 0 then
			sellAll.setDisabled(true, "No finished animals ready. Kept and busy animals are skipped.")
		else
			sellAll.setDisabled(false)
		end
	end

	local function updatePrices(state: any)
		local dm = derivedMarket(state)
		local now = app.State.serverNow()
		local processingOpen = Unlocks.has(state, "sys.processing")
		channelTabs.setDisabled("cuts", not processingOpen, "Wholesale cut prices matter once you build the Butchery.")
		if not processingOpen and chartChannel == "cuts" then
			chartChannel = "auction"
			channelTabs.setSelected("auction", true)
			chartAge = math.huge
		end
		if chartAge >= CHART_REFRESH then
			refreshChart()
		end

		local idx = Market.indexAt(chartChannel, now, app.Config)
		local base = Market.baseIndexAt(chartChannel, now, app.Config)
		local evm = Market.eventMult(chartChannel, now, app.Config)
		statNow.setValue(mult(idx))
		statBase.setValue(mult(base))
		statEvent.setValue(mult(evm))
		local tr = dm and dm.trend and dm.trend[chartChannel] or 0
		statNow.setDelta(nil, trendGlyph(tr) .. (if tr == 1 then " rising" elseif tr == -1 then " falling" else " steady"))

		local sat = dm and dm.saturation and dm.saturation[chartChannel] or 1
		local load = dm and dm.load and dm.load[chartChannel] or 0
		satBar.setCaption("Your market appetite · " .. (if chartChannel == "cuts" then "wholesale cuts" else "auction"))
		satBar.setValue(math.clamp((sat - SAT_FLOOR) / (1 - SAT_FLOOR), 0, 1))
		satBar.setText(mult(sat) .. " · " .. F.kg(load) .. " recently sold")
		satBar.setColor(if sat >= 0.95 then Theme.Color.green elseif sat >= 0.8 then Theme.Color.gold else Theme.Color.vermilion)

		local events = (dm and dm.events) or Market.eventsAt(now, app.Config)
		local upcoming = (dm and dm.upcoming) or Market.upcomingEvents(now, 21600, app.Config)
		local evItems = {}
		for _, ev in events do
			table.insert(evItems, { key = "a:" .. tostring(ev.id) .. ":" .. tostring(ev.startsAt), ev = ev, active = true, at = ev.endsAt })
		end
		for _, ev in upcoming do
			table.insert(evItems, { key = "u:" .. tostring(ev.id) .. ":" .. tostring(ev.startsAt), ev = ev, active = false, at = ev.startsAt })
		end
		eventsList.setItems(evItems, function(it)
			return it.key
		end, createEventRow, updateEventRow)

		local hist = (state.market and state.market.history) or {}
		local hItems = {}
		for i, rec in hist do
			if type(rec) == "table" then
				table.insert(hItems, rec)
			end
			if i >= 20 then
				break
			end
		end
		historyList.setItems(hItems, function(rec, i)
			return tostring(rec.cowId) .. ":" .. tostring(rec.at)
		end, createHistoryRow, updateHistoryRow)
	end

	local function update(state: any, changed: any?)
		lastState = state
		if currentTab == "sell" then
			updateSell(state)
		elseif currentTab == "prices" then
			updatePrices(state)
		else
			refreshPolicy(state)
		end
		local finished = 0
		for _, cow in cowsOf(state) do
			if type(cow) == "table" and cow.stage == "finished" then
				finished += 1
			end
		end
		tabs.setBadge("sell", if finished > 0 then finished else nil)
		local dm = derivedMarket(state)
		tabs.setBadge("prices", if dm and dm.events and #dm.events > 0 then true else nil)
	end

	setTab = function(id: string)
		currentTab = id
		for pid, page in pages do
			page.Visible = pid == id
		end
		if id == "prices" then
			chartAge = math.huge
		end
		local s = app.State.get()
		if s then
			update(s, nil)
		end
	end

	local function tick(dt: number)
		chartAge += dt
		if currentTab == "prices" and chartAge >= CHART_REFRESH then
			refreshChart()
		end
	end

	return {
		root = root,
		update = update,
		tick = tick,
		onOpen = function(params: any)
			-- Tolerates { facilityId, source } from world buildings; { tab = "sell"|"prices"|"auto" } selects a tab.
			local tab = type(params) == "table" and params.tab or "sell"
			if tab == "sell" or tab == "prices" or tab == "auto" then
				tabs.setSelected(tab, true)
				currentTab = tab
				for pid, page in pages do
					page.Visible = pid == tab
				end
			end
			chartAge = math.huge
		end,
		onClose = function()
			lastState = nil
		end,
		defaultFocus = function(): GuiObject?
			return tabs.instance
		end,
		destroy = function()
			maid:destroy()
			root:Destroy()
		end,
	}
end

return Screen
