--!strict
-- Herd screen (G10). The ranch at a glance: every animal with stage, progress to finished and ETA,
-- stress / health, feed plan, grade estimate, quick care and quick sell; filters, sorting, bulk actions,
-- the pen capacity meter and a call to action when the pens are empty.
--
-- Data: state.herd.cows (G1), state.derived.herd (G1: eta, limit, fallback, maintenance, progress, capacity,
-- careAllUnlocked, careAllReady, careReady...),
-- state.derived.market.quotes (G3, finisher + finished cows) and Market.quoteCow for growers;
-- HerdSys.careEffect (G1 round G) for the quick-care button's effect on THIS animal (round H).
-- Commands: Herd.Care, Herd.CareAll, Herd.SetFeed {feedId="auto", all=true}, Market.SellCow,
-- Market.SellAllFinished. HintIds: Herd.List, Herd.CareAll, Herd.SellAll, Herd.AutoFeed, Herd.BuyCalves,
-- Herd.Filter, Herd.Sort, Herd.Capacity, Herd.Empty.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Core: any = (ReplicatedStorage:WaitForChild("Shared") :: any):WaitForChild("Core")
local Lib: any = Core:WaitForChild("Lib")
local Systems: any = Core:WaitForChild("Systems")
local Market: any = require(Systems:WaitForChild("Market"))
local HerdSys: any = require(Systems:WaitForChild("Herd"))
local Grading: any = require(Lib:WaitForChild("Grading"))

local Screen: any = {
	id = "Herd",
	title = "Herd",
	icon = "🐄",
	order = 10,
	slices = { "herd", "wallet", "derived", "market", "unlocks", "runStats" },
}

local STAGE_TEXT = { calf = "Calf", grower = "Grower", finisher = "Finisher", finished = "Finished" }
local STAGE_TONE = { calf = "info", grower = "neutral", finisher = "gold", finished = "success" }
local SELLABLE = { grower = true, finisher = true, finished = true }
local LOCK_TEXT = {
	breeding = "busy breeding",
	pregnant = "expecting a calf",
	processing = "at the butchery",
}

local function starText(n: number): string
	local s = math.clamp(math.floor(tonumber(n) or 1), 1, 5)
	return string.rep("★", s) .. string.rep("·", 5 - s) -- empty slots: Latin-1 middle dot (U+2606 is not a verified engine glyph)
end

local function idNumber(id: string): number
	return tonumber(string.match(id, "%d+") or "0") or 0
end

-- Care effect on THIS animal (round H, ORCH decision D): HerdSys.careEffect(state, cowId, actionId, config)
-- raises a cared-for and an uncared-for copy for CareActions.PREVIEW_SECONDS and returns the difference.
-- Same wording as CowDetail ("+18 comfort, finishes 6s sooner"); the row shows the biggest stat on the care
-- button and the full line beside it when the row is wide enough.
local EFFECT_STATS = {
	{ key = "comfort", word = "comfort", good = 1 },
	{ key = "stress", word = "stress", good = -1 },
	{ key = "health", word = "health", good = 1 },
	{ key = "calm", word = "calm", good = 1 },
}

local function effectNumber(x: number): string
	local r = math.floor(math.abs(x) * 10 + 0.5) / 10
	local s = if r == math.floor(r) then string.format("%d", r) else string.format("%.1f", r)
	return (if x < 0 then "-" else "+") .. s
end

local function finiteOr0(x: any): number
	local n = tonumber(x)
	return if n ~= nil and n == n and n ~= math.huge and n ~= -math.huge then n else 0
end

-- full = every helpful number; otherwise only the biggest stat. nil when the effect is missing or zero.
local function careEffectText(effect: any, full: boolean, duration: (number) -> string): string?
	if type(effect) ~= "table" then
		return nil
	end
	local stats = {}
	for _, s in EFFECT_STATS do
		local v = finiteOr0(effect[s.key])
		if math.abs(v) >= 0.05 and v * s.good > 0 then
			table.insert(stats, { text = `{effectNumber(v)} {s.word}`, size = math.abs(v) })
		end
	end
	table.sort(stats, function(a: any, b: any): boolean
		return a.size > b.size
	end)
	local parts: { string } = {}
	for i, s in stats do
		if full or i == 1 then
			table.insert(parts, s.text)
		end
	end
	local eta = math.floor(finiteOr0(effect.etaSeconds))
	if full and eta >= 1 then
		table.insert(parts, `finishes {duration(eta)} sooner`)
	end
	if #parts == 0 then
		return nil
	end
	return table.concat(parts, ", ")
end

local worldApiCache: any = nil
local function worldApi(): any
	if worldApiCache == nil then
		local ok, api = pcall(function(): any
			local client = script:FindFirstAncestor("Client")
			local world = if client then client:FindFirstChild("World") else nil
			local mod = if world then world:FindFirstChild("WorldApi") else nil
			if mod and mod:IsA("ModuleScript") then
				return require(mod :: any)
			end
			return nil
		end)
		worldApiCache = if ok and type(api) == "table" then api else false
	end
	return if worldApiCache == false then nil else worldApiCache
end

-- Finished animals waiting for a decision.
function Screen.badge(state: any, _app: any): (number | boolean)?
	local herd = state and state.herd
	if type(herd) ~= "table" or type(herd.cows) ~= "table" then
		return nil
	end
	local n = 0
	for _, cow in herd.cows do
		if cow.stage == "finished" and cow.lock == nil then
			n += 1
		end
	end
	return if n > 0 then n else nil
end

-- Event feedback that must work while the screen is closed.
function Screen.init(app: any)
	app.Net.onEvent("Herd.CowFinished", function(payload: any)
		local name = if type(payload) == "table" and type(payload.name) == "string" then payload.name else "An animal"
		app.Toasts.show(`🎉 {name} is finished — ready for auction or the butchery!`, "success")
		app.Sound.play("cow.moo")
	end)
end

function Screen.build(app: any): any
	local Kit = app.Kit
	local Theme = app.Theme
	local Config = app.Config
	local Format = app.Format
	local maid = Kit.Maid.new()

	local root = Instance.new("Frame")
	root.Name = "HerdScreen"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)
	Kit.list(root, "vertical", Theme.Space.sm)

	-- state kept between updates (plain values only; never state sub-tables)
	local filter = "all"
	local sortKey = "progress"
	local lastState: any = nil
	local refresh: () -> () = function() end

	---------------------------------------------------------------------------------------- header row 1
	local row1 = Instance.new("ScrollingFrame")
	row1.Name = "Toolbar"
	row1.BackgroundTransparency = 1
	row1.BorderSizePixel = 0
	row1.Size = UDim2.new(1, 0, 0, 48)
	row1.CanvasSize = UDim2.new()
	row1.AutomaticCanvasSize = Enum.AutomaticSize.X
	row1.ScrollingDirection = Enum.ScrollingDirection.X
	row1.ScrollBarThickness = 3
	row1.LayoutOrder = 1
	Kit.list(row1, "horizontal", Theme.Space.sm, "start", "center")
	row1.Parent = root

	local meterHolder = Kit.create("Frame", {
		Name = "Capacity",
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(170, 44),
		LayoutOrder = 1,
		HintId = "Herd.Capacity",
		Parent = row1,
	})
	local meter = maid:add(Kit.ProgressBar({
		parent = meterHolder,
		caption = "🏠 Pens",
		value = 0,
		text = "0 / 0",
		height = 10,
		color = Theme.Color.green,
	}))

	local buyBtn = maid:add(Kit.Button({
		parent = row1,
		layoutOrder = 2,
		text = "Calf market",
		icon = "🐮",
		variant = "secondary",
		sizeName = "sm",
		hint = "Herd.BuyCalves",
		onActivated = function()
			app.Screens.open("CalfShop")
		end,
	}))

	local careAllBtn = maid:add(Kit.Button({
		parent = row1,
		layoutOrder = 3,
		text = "Care for all",
		icon = "🤲",
		variant = "secondary",
		sizeName = "sm",
		hint = "Herd.CareAll",
		onActivated = function()
			local ok, result = app.Net.command("Herd.CareAll", {}, {
				errors = {
					Locked = Config.CattleTuning.CARE_ALL_HINT,
					Cooldown = "Every animal was just cared for — give them a moment.",
				},
			})
			if ok and type(result) == "table" then
				app.Sound.play("cow.happy")
				app.Toasts.show(`🤲 Cared for {tonumber(result.count) or 0} animals`, "success")
			end
		end,
	}))

	local sellAllBtn = maid:add(Kit.Button({
		parent = row1,
		layoutOrder = 4,
		text = "Sell finished",
		icon = "🔨",
		variant = "gold",
		sizeName = "sm",
		hint = "Herd.SellAll",
		onActivated = function()
			local s = app.State.get()
			local quotes = s.derived and s.derived.market and s.derived.market.quotes or {}
			local n, total = 0, 0
			for id, cow in s.herd.cows do
				if cow.stage == "finished" and cow.lock == nil and cow.keep ~= true then
					n += 1
					local q = quotes[id]
					total += if q and tonumber(q.total) then q.total else 0
				end
			end
			if n == 0 then
				app.Toasts.show("No finished animals to sell. Animals marked Keep are skipped.", "warn")
				return
			end
			local confirmed = Kit.confirm({
				title = `Send {n} finished {if n == 1 then "animal" else "animals"} to auction?`,
				body = `Estimated total {Format.yen(total)} at today's prices. Animals marked Keep stay on the ranch.`,
				icon = "🔨",
				confirmText = "Sell all",
				confirmHint = "Herd.SellAllConfirm",
			})
			if not confirmed then
				return
			end
			local ok, result = app.Net.command("Market.SellAllFinished", {}, {
				errors = { NotReady = "No finished animals are ready to sell (kept or busy animals are skipped)." },
			})
			if ok and type(result) == "table" then
				app.Sound.play("sale.auction")
				app.Toasts.show(`🔨 Sold {tonumber(result.count) or 0} animals for {Format.yen(tonumber(result.total) or 0)}`, "success")
			end
		end,
	}))

	local autoFeedBtn = maid:add(Kit.Button({
		parent = row1,
		layoutOrder = 5,
		text = "Best feed for all",
		icon = "🥣",
		variant = "secondary",
		sizeName = "sm",
		hint = "Herd.AutoFeed",
		tooltip = "Lets the ranch pick the best affordable feed for every animal (unpins your choices).",
		onActivated = function()
			local ok, result = app.Net.command("Herd.SetFeed", { feedId = "auto", all = true }, {
				errors = { NotFound = "There are no animals to feed yet." },
			})
			if ok and type(result) == "table" then
				app.Sound.play("cow.feed")
				app.Toasts.show(`🥣 Feed plans set for {tonumber(result.count) or 0} animals`, "success")
			end
		end,
	}))

	local feedCostLabel = Kit.text("", "caption", { autoSize = "x", color = Theme.Color.inkMuted })
	feedCostLabel.LayoutOrder = 6
	feedCostLabel.Size = UDim2.fromOffset(0, 44)
	feedCostLabel.Parent = row1

	---------------------------------------------------------------------------------------- header row 2
	local row2 = Kit.create("Frame", {
		Name = "Filters",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 46),
		LayoutOrder = 2,
		Parent = root,
	})
	-- Filters: a segmented tab row when the window is wide enough for four readable tabs (each >= 88 dp
	-- beside the 168 dp sort field), otherwise (phones, E2 round C: tabs were 21 px wide) a filter
	-- Dropdown that shares the row 50/50 with the sort field. Both controls stay in sync; only one is
	-- visible. Option texts carry the counts the tab badges show.
	local FILTER_ITEMS = {
		{ id = "all", text = "All", icon = "🐄" },
		{ id = "growing", text = "Growing", icon = "📈" },
		{ id = "ready", text = "Ready", icon = "✅" },
		{ id = "care", text = "Needs care", icon = "🤲" },
	}
	local filterDrop: any = nil
	local tabs = maid:add(Kit.Tabs({
		parent = row2,
		size = UDim2.new(1, -176, 1, 0),
		hint = "Herd.Filter",
		items = FILTER_ITEMS,
		selected = "all",
		onChanged = function(id: string)
			filter = id
			if filterDrop then
				filterDrop.setSelected(id, true)
			end
			refresh()
		end,
	}))
	-- Round G (G9a touch targets): Kit.Tabs never renders shorter than tabs.minHeight (50 dp segmented), so the
	-- filter row is laid out at that height and the list below reserves it.
	local filterRowHeight = math.max(46, tonumber(tabs.minHeight) or 50)
	row2.Size = UDim2.new(1, 0, 0, filterRowHeight)
	filterDrop = maid:add(Kit.Dropdown({
		parent = row2,
		name = "FilterPicker",
		size = UDim2.new(0.5, -4, 0, 44),
		position = UDim2.fromOffset(0, 1),
		hint = "Herd.Filter",
		visible = false,
		options = FILTER_ITEMS,
		selected = "all",
		onChanged = function(id: string)
			filter = id
			tabs.setSelected(id, true)
			refresh()
		end,
	}))
	local sortDrop = maid:add(Kit.Dropdown({
		parent = row2,
		size = UDim2.fromOffset(168, 44),
		position = UDim2.new(1, 0, 0, 1),
		anchorPoint = Vector2.new(1, 0),
		hint = "Herd.Sort",
		options = {
			{ id = "progress", text = "Finish first", icon = "⏳" },
			{ id = "value", text = "Highest value", icon = "💴" },
			{ id = "stars", text = "Best genes", icon = "⭐" },
			{ id = "stress", text = "Most stressed", icon = "😣" },
			{ id = "newest", text = "Newest first", icon = "🆕" },
			{ id = "name", text = "Name A-Z", icon = "🔤" },
		},
		selected = "progress",
		onChanged = function(id: string)
			sortKey = id
			refresh()
		end,
	}))

	local FILTER_TABS_MIN_DP = 176 + 4 * 88 -- sort field + gap, four tabs of at least 88 dp
	local filtersCompact: boolean? = nil
	local function layoutFilters()
		local scale = math.max(0.01, tonumber(app.Device.scale()) or 1)
		local widthDp = row2.AbsoluteSize.X / scale
		if widthDp <= 0 then
			return -- not laid out yet; the AbsoluteSize signal calls again
		end
		local compact = widthDp < FILTER_TABS_MIN_DP
		if compact == filtersCompact then
			return
		end
		filtersCompact = compact
		if compact then
			tabs.instance.Visible = false
			filterDrop.setSelected(filter, true)
			filterDrop.instance.Visible = true
			sortDrop.instance.Size = UDim2.new(0.5, -4, 0, 44)
		else
			filterDrop.close()
			filterDrop.instance.Visible = false
			tabs.setSelected(filter, true)
			tabs.instance.Visible = true
			sortDrop.instance.Size = UDim2.fromOffset(168, 44)
		end
	end
	maid:add(row2:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutFilters))
	layoutFilters()

	-- Dropdown option texts mirror the tab badges; setOptions only when a count changed.
	local filterOptionsKey = ""
	local function setFilterCounts(growing: number, ready: number, care: number)
		local key = `{growing}|{ready}|{care}`
		if key == filterOptionsKey then
			return
		end
		filterOptionsKey = key
		local counts: { [string]: number } = { growing = growing, ready = ready, care = care }
		local options = {}
		for _, item in FILTER_ITEMS do
			local n = counts[item.id]
			table.insert(options, {
				id = item.id,
				icon = item.icon,
				text = if n and n > 0 then `{item.text} ({n})` else item.text,
			})
		end
		filterDrop.setOptions(options)
		filterDrop.setSelected(filter, true)
	end

	---------------------------------------------------------------------------------------------- list
	local list = maid:add(Kit.ScrollList({
		parent = root,
		layoutOrder = 3,
		size = UDim2.new(1, 0, 1, -(48 + filterRowHeight + 2 * Theme.Space.sm)),
		hint = "Herd.List",
		gap = Theme.Space.sm,
		empty = {
			icon = "🐄",
			title = "No cattle here",
			body = "Nothing matches this filter.",
		},
	}))

	-- Full-size call to action when the pens are empty.
	local emptyHerd = maid:add(Kit.EmptyState({
		parent = root,
		layoutOrder = 4,
		size = UDim2.new(1, 0, 1, -(48 + filterRowHeight + 2 * Theme.Space.sm)),
		visible = false,
		hint = "Herd.Empty",
		icon = "🌾",
		title = "Your pens are empty",
		body = "Every great herd starts with one calf. Visit the calf market — there is always a starter calf you can afford.",
		action = {
			text = "Visit the calf market",
			icon = "🐮",
			hint = "Herd.EmptyBuy",
			onActivated = function()
				app.Screens.open("CalfShop")
			end,
		},
	}))

	------------------------------------------------------------------------------------------ row logic
	local careOrder = table.clone(Config.CareActions.list)
	table.sort(careOrder, function(a: any, b: any): boolean
		return (a.order or 0) < (b.order or 0)
	end)

	local function pickCare(state: any, cow: any, now: number): (any, number)
		local best, wait = nil, math.huge
		for _, action in careOrder do
			if not HerdSys.careUnlocked(state, action) then
				continue
			end
			local readyAt = if type(cow.care) == "table" then tonumber(cow.care[action.id]) or 0 else 0
			if readyAt <= now then
				return action, 0
			end
			if readyAt - now < wait then
				best, wait = action, readyAt - now
			end
		end
		return best, wait
	end

	-- careEffect simulates two copies for a minute of game time, so each (cow, action) is cached for a few
	-- seconds; the numbers move slowly and the row refreshes on every state change.
	local EFFECT_TTL = 4
	local effectCache: { [string]: { at: number, effect: any } } = {}
	local effectCacheSize = 0
	local function careEffectFor(state: any, id: string, actionId: string): any
		local key = `{id}|{actionId}`
		local clock = os.clock()
		local hit = effectCache[key]
		if hit and clock - hit.at < EFFECT_TTL then
			return hit.effect
		end
		local ok, effect = pcall(HerdSys.careEffect, state, id, actionId, Config)
		local value = if ok and type(effect) == "table" then effect else nil
		if hit == nil then
			effectCacheSize += 1
			if effectCacheSize > 512 then -- sold / released animals: drop the stale entries now and then
				for k, entry in effectCache do
					if clock - entry.at >= EFFECT_TTL then
						effectCache[k] = nil
						effectCacheSize -= 1
					end
				end
			end
		end
		effectCache[key] = { at = clock, effect = value }
		return value
	end

	local function sellCow(id: string)
		local s = app.State.get()
		local cow = s.herd.cows[id]
		if cow == nil then
			return
		end
		if cow.stage ~= "finished" then
			local d = s.derived and s.derived.herd and s.derived.herd.cows and s.derived.herd.cows[id]
			local eta = if d and tonumber(d.eta) and d.eta > 0 then `about {Format.duration(d.eta)}` else "a while"
			local confirmed = Kit.confirm({
				title = `Sell {cow.name} early?`,
				body = `{cow.name} is not finished yet and will grade lower now. It finishes in {eta}. Sell anyway?`,
				icon = "❗",
				confirmText = "Sell now",
				danger = true,
			})
			if not confirmed then
				return
			end
		end
		local ok = app.Net.command("Market.SellCow", { cowId = id }, {
			errors = {
				Busy = `{cow.name} is busy right now (breeding, expecting or at the butchery).`,
				NotReady = "Calves are too young to sell — wait until it is a grower.",
				NotFound = "That animal has already left the ranch.",
			},
		})
		if ok then
			app.Sound.play("sale.auction")
		end
	end

	local function careCow(id: string, actionId: string)
		local ok = app.Net.command("Herd.Care", { cowId = id, actionId = actionId }, {
			errors = {
				Cooldown = "That care action is still recovering.",
				Busy = "This animal is at the butchery.",
				Locked = "That care action is not unlocked yet.",
				NotFound = "That animal has already left the ranch.",
			},
		})
		if ok then
			app.Sound.play(if actionId == "massage" then "cow.massage" else "cow.brush")
		end
	end

	local function createRow(view: any): any
		local id = view.id
		local card = Kit.Card({
			title = "",
			subtitle = "",
			icon = "🐄",
			onActivated = function()
				app.Screens.open("CowDetail", { cowId = id })
			end,
		})
		local gradePill = Kit.Pill({ parent = card.trailing, text = "—", small = true, tone = "neutral" })
		local pricePill = Kit.Pill({ parent = card.trailing, text = "", small = true, tone = "paperDark" })

		local bar = Kit.ProgressBar({ parent = card, value = 0, height = 14, text = "", color = Theme.Color.green })

		local info = Kit.create("Frame", {
			Name = "Info",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 26),
			LayoutOrder = 2,
		})
		Kit.list(info, "horizontal", Theme.Space.xs, "start", "center")
		local stagePill = Kit.Pill({ parent = info, text = "", small = true, layoutOrder = 1 })
		local feedPill = Kit.Pill({ parent = info, text = "", small = true, layoutOrder = 2, tone = "paperDark" })
		local welfare = Kit.text("", "caption", { autoSize = "x", color = Theme.Color.inkSoft })
		welfare.LayoutOrder = 3
		welfare.Size = UDim2.fromOffset(0, 22)
		welfare.Parent = info
		local limitLabel = Kit.text("", "caption", { autoSize = "x", color = Theme.Color.inkMuted })
		limitLabel.LayoutOrder = 4
		limitLabel.Size = UDim2.fromOffset(0, 22)
		limitLabel.Parent = info
		info.Parent = card.content

		local actions = Kit.create("Frame", {
			Name = "Actions",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 44),
			LayoutOrder = 3,
		})
		Kit.list(actions, "horizontal", Theme.Space.sm, "start", "center")
		local careActionId = "brush"
		local careBtn = Kit.Button({
			parent = actions,
			layoutOrder = 1,
			text = "Brush",
			icon = "🧽",
			variant = "secondary",
			sizeName = "sm",
			onActivated = function()
				careCow(id, careActionId)
			end,
		})
		local sellBtn = Kit.Button({
			parent = actions,
			layoutOrder = 2,
			text = "Sell",
			icon = "🔨",
			variant = "gold",
			sizeName = "sm",
			onActivated = function()
				sellCow(id)
			end,
		})
		local locateBtn = Kit.IconButton({
			parent = actions,
			layoutOrder = 3,
			icon = "📍",
			variant = "ghost",
			label = "Show on the ranch",
			onActivated = function()
				local api = worldApi()
				local ok, found = false, false
				if api and type(api.focusCow) == "function" then
					ok, found = pcall(api.focusCow, id, { hold = 5 })
				end
				if ok and found then
					app.Screens.close("Herd")
				else
					app.Toasts.show("That animal is not out on the pasture right now.", "info")
				end
			end,
		})
		-- what the shown care action does for THIS animal (full line; hidden when the row is too narrow,
		-- the care button's second line still carries the biggest number)
		local effectLabel = Kit.text("", "caption", { autoSize = "x", color = Theme.Color.green })
		effectLabel.Name = "CareEffect"
		effectLabel.LayoutOrder = 4
		effectLabel.Size = UDim2.fromOffset(0, 22)
		effectLabel.Parent = actions
		local detailsBtn = Kit.Button({
			parent = actions, layoutOrder = 4, text = "Details", variant = "secondary", sizeName = "sm",
			onActivated = function() app.Screens.open("CowDetail", {cowId = id}) end,
		})
		effectLabel.LayoutOrder = 5
		local effectFits = true
		local function fitEffect()
			-- care + sell + locate need about 300 dp; the full effect line needs about 190 more
			detailsBtn.instance.Visible = actions.AbsoluteSize.X >= 410
			effectFits = actions.AbsoluteSize.X >= 640
			effectLabel.Visible = effectFits and effectLabel.Text ~= ""
		end
		local fitConn = actions:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitEffect)
		actions.Parent = card.content
		fitEffect()

		local row: any = { instance = card.instance }
		function row.setCareEffect(short: string?, fullText: string?)
			careBtn.setSubText(short or "")
			effectLabel.Text = fullText or ""
			effectLabel.Visible = effectFits and effectLabel.Text ~= ""
		end
		function row.setCareAction(actionId: string)
			careActionId = actionId
		end
		row.card, row.bar, row.gradePill, row.pricePill = card, bar, gradePill, pricePill
		row.stagePill, row.feedPill, row.welfare, row.limitLabel = stagePill, feedPill, welfare, limitLabel
		row.careBtn, row.sellBtn, row.locateBtn = careBtn, sellBtn, locateBtn
		function row.destroy()
			fitConn:Disconnect()
			detailsBtn.destroy()
			careBtn.destroy()
			sellBtn.destroy()
			locateBtn.destroy()
			stagePill.destroy()
			feedPill.destroy()
			gradePill.destroy()
			pricePill.destroy()
			bar.destroy()
			card.destroy()
		end
		return row
	end

	local function updateRow(row: any, view: any)
		local cow = view.cow
		local card = row.card
		card.setTitle(cow.name .. (if cow.keep then "  📌" else ""))
		local breedName = if view.breed then view.breed.name else cow.breedId
		local sex = if cow.sex == "F" then "heifer" else "bull"
		card.setSubtitle(`{breedName} · {starText(cow.stars)} · {sex}`)
		card.setIcon(if view.breed and view.breed.icon then view.breed.icon else "🐄")
		card.setAccent(if view.quality then Theme.gradeColor(view.quality) else nil)

		-- progress + ETA
		local d = view.d
		local progress = if d and tonumber(d.progress) then d.progress else 0
		row.bar.setValue(progress)
		if cow.stage == "finished" then
			row.bar.setText(if cow.keep then "Kept" elseif cow.lock then "Busy" else "Ready to sell")
			row.bar.setColor(Theme.Color.gold)
		elseif cow.lock ~= nil then
			row.bar.setText(`{math.floor(progress * 100)}% · {LOCK_TEXT[cow.lock] or "busy"}`)
			row.bar.setColor(Theme.Color.inkFaint)
		elseif d and tonumber(d.eta) and d.eta > 0 then
			row.bar.setText(`{math.floor(progress * 100)}% · {Format.duration(d.eta)}`)
			row.bar.setColor(Theme.Color.green)
		else
			row.bar.setText(`{math.floor(progress * 100)}% · not growing`)
			row.bar.setColor(Theme.Color.vermilion)
		end

		row.stagePill.setText(STAGE_TEXT[cow.stage] or tostring(cow.stage))
		row.stagePill.setTone(STAGE_TONE[cow.stage] or "neutral")

		local feed = Config.Feeds.byId[cow.feedId]
		if d and d.fallback then
			row.feedPill.setText("Pasture · Free")
			row.feedPill.setTone("warn")
		elseif d and d.maintenance == true then
			-- G1 round D: finished and unpinned, resting on the cheap maintenance ration (keeps its condition)
			local rest = Config.Feeds.byId[Config.CattleTuning.MAINTENANCE_FEED]
			row.feedPill.setText(if rest then `{rest.icon} {rest.name} · resting` else "Resting")
			row.feedPill.setTone("info")
		else
			local feedName = if feed then `{feed.icon} {feed.name}` else tostring(cow.feedId)
			row.feedPill.setText(feedName .. (if cow.feedPinned then "" else " · auto"))
			row.feedPill.setTone("paperDark")
		end

		local stress = math.floor((tonumber(cow.stress) or 0) + 0.5)
		local health = math.floor((tonumber(cow.health) or 0) + 0.5)
		row.welfare.Text = `😣 {stress}  💗 {health}`
		row.welfare.TextColor3 = if stress >= Config.CattleTuning.HIGH_STRESS or health < Config.CattleTuning.LOW_HEALTH
			then Theme.Color.vermilion
			else Theme.Color.inkSoft

		local limit = d and Config.CattleTuning.LIMITS[d.limit]
		row.limitLabel.Text = if limit then `{limit.icon} {limit.title}` else ""

		-- grade + value
		if view.label then
			row.gradePill.setText(view.label)
			row.gradePill.setColor(Theme.gradeColor(view.quality or 1))
		else
			row.gradePill.setText("Too young")
			row.gradePill.setTone("neutral")
		end
		row.gradePill.instance.Visible = view.label ~= nil
		row.pricePill.instance.Visible = view.value > 0
		row.welfare.Visible = stress >= Config.CattleTuning.HIGH_STRESS or health < Config.CattleTuning.LOW_HEALTH
		row.pricePill.setText(if view.value > 0 then Format.yen(view.value) else "—")

		-- quick care
		local care = view.careAction
		if cow.lock == "processing" then
			row.careBtn.setText("Care")
			row.careBtn.setIcon("🤲")
			row.careBtn.setDisabled(true, "This animal is at the butchery.")
			row.setCareEffect(nil, nil)
		elseif care == nil then
			row.careBtn.setText("Care")
			row.careBtn.setIcon("🤲")
			row.careBtn.setDisabled(true, "No care actions are available.")
			row.setCareEffect(nil, nil)
		else
			row.setCareAction(care.id)
			row.careBtn.setIcon(care.icon)
			local effect = careEffectFor(app.State.get(), view.id, care.id)
			local fullText = careEffectText(effect, true, Format.duration)
			row.setCareEffect(careEffectText(effect, false, Format.duration),
				if fullText then `{care.icon} {care.name}: {fullText}` else nil)
			if view.careWait > 0 then
				row.careBtn.setText(`{math.ceil(view.careWait)}s`)
				row.careBtn.setDisabled(true, `{care.name} is ready again in {Format.duration(math.ceil(view.careWait))}.`)
			else
				row.careBtn.setText(care.name)
				row.careBtn.setDisabled(false)
			end
		end

		-- quick sell
		row.sellBtn.setText(if cow.stage == "finished" then "Sell" else "Sell early")
		row.sellBtn.setVariant(if cow.stage == "finished" then "gold" else "secondary")
		row.sellBtn.setDisabled(view.sellReason ~= nil, view.sellReason)
		row.sellBtn.setHighlight(cow.stage == "finished" and cow.lock == nil)
	end

	-------------------------------------------------------------------------------------------- update
	local function buildViews(state: any): { any }
		local now = app.State.serverNow()
		local ctx = app.State.ctx()
		local derivedHerd = state.derived and state.derived.herd
		local dcows = if derivedHerd and type(derivedHerd.cows) == "table" then derivedHerd.cows else {}
		local quotes = state.derived and state.derived.market and state.derived.market.quotes or {}
		local views = {}
		for id, cow in state.herd.cows do
			local d = dcows[id]
			local view: any = {
				id = id,
				cow = cow,
				d = d,
				breed = Config.Breeds.byId[cow.breedId],
				value = 0,
			}
			local q = quotes[id]
			if q and q.label then
				view.label = q.label
				view.quality = tonumber(q.quality) or tonumber(string.sub(q.label, 2)) or 1
				view.value = tonumber(q.total) or 0
			elseif cow.stage == "grower" then
				local ok, quote = pcall(Market.quoteCow, state, cow, ctx)
				if ok and type(quote) == "table" and type(quote.estimate) == "table" then
					view.label = quote.estimate.label
					view.quality = tonumber(quote.estimate.grade and quote.estimate.grade.quality) or 1
					view.value = tonumber(quote.total) or 0
				else
					local ok2, est = pcall(Grading.estimate, cow, state, ctx)
					if ok2 and type(est) == "table" then
						view.label = est.label
						view.quality = tonumber(est.grade and est.grade.quality) or 1
					end
				end
			end
			if cow.lock ~= nil then
				view.sellReason = `{cow.name} is {LOCK_TEXT[cow.lock] or "busy"} and cannot be sold right now.`
			elseif not SELLABLE[cow.stage] then
				view.sellReason = "Calves are too young to sell. Wait until it becomes a grower."
			end
			view.careAction, view.careWait = pickCare(state, cow, now)
			local limit = d and d.limit
			view.needsCare = cow.lock ~= "processing"
				and (limit == "stress" or limit == "health" or limit == "comfort" or limit == "hungry"
					or (tonumber(cow.stress) or 0) >= Config.CattleTuning.HIGH_STRESS)
			table.insert(views, view)
		end
		return views
	end

	local function passes(view: any): boolean
		if filter == "growing" then
			return view.cow.stage ~= "finished"
		elseif filter == "ready" then
			return view.cow.stage == "finished"
		elseif filter == "care" then
			return view.needsCare
		end
		return true
	end

	local function sorter(a: any, b: any): boolean
		local ca, cb = a.cow, b.cow
		if sortKey == "value" then
			if a.value ~= b.value then
				return a.value > b.value
			end
		elseif sortKey == "stars" then
			if ca.stars ~= cb.stars then
				return ca.stars > cb.stars
			end
		elseif sortKey == "stress" then
			local sa, sb = tonumber(ca.stress) or 0, tonumber(cb.stress) or 0
			if math.abs(sa - sb) > 0.5 then
				return sa > sb
			end
		elseif sortKey == "newest" then
			return idNumber(a.id) > idNumber(b.id)
		elseif sortKey == "name" then
			if ca.name ~= cb.name then
				return ca.name < cb.name
			end
		else
			local pa = if a.d and tonumber(a.d.progress) then a.d.progress else 0
			local pb = if b.d and tonumber(b.d.progress) then b.d.progress else 0
			if pa ~= pb then
				return pa > pb
			end
		end
		return idNumber(a.id) < idNumber(b.id)
	end

	local function update(state: any, _changed: any?)
		lastState = state
		if type(state.herd) ~= "table" or type(state.herd.cows) ~= "table" then
			return
		end
		local dh = state.derived and state.derived.herd or {}
		local capacity = tonumber(dh.capacity) or 0
		local count = tonumber(dh.count) or 0
		local free = tonumber(dh.free) or math.max(0, capacity - count)
		meter.setValue(if capacity > 0 then count / capacity else 0)
		meter.setText(`{count} / {capacity}`)
		meter.setColor(if free == 0 then Theme.Color.vermilion else Theme.Color.green)
		feedCostLabel.Text = `Feed {Format.yen(tonumber(dh.feedCostPerMin) or 0)}/min`

		buyBtn.setText(if free > 0 then `Calf market ({free} free)` else "Calf market")
		buyBtn.setHighlight(free > 0 and count == 0)

		-- G1 round D: careAllReady (Care All would do something now) and careReady (animals with a ready action)
		local careAllOk = dh.careAllUnlocked == true
		local careReady = math.max(0, math.floor(tonumber(dh.careReady) or 0))
		local careAllReady = if dh.careAllReady == nil then careAllOk else dh.careAllReady == true
		careAllBtn.setText(if careAllOk and careReady > 0 then `Care for all ({careReady})` else "Care for all")
		careAllBtn.setDisabled(not careAllOk or count == 0 or not careAllReady,
			if not careAllOk then Config.CattleTuning.CARE_ALL_HINT
				elseif count == 0 then "You have no animals to care for."
				else "Every animal was just cared for. Care for all lights up when a care action is ready again.")
		autoFeedBtn.setDisabled(count == 0, "You have no animals to feed.")

		local views = buildViews(state)
		local ready, growing, care = 0, 0, 0
		for _, v in views do
			if v.cow.stage == "finished" then
				ready += 1
			else
				growing += 1
			end
			if v.needsCare then
				care += 1
			end
		end
		local sellable = 0
		for _, v in views do
			if v.cow.stage == "finished" and v.cow.lock == nil and v.cow.keep ~= true then
				sellable += 1
			end
		end
		sellAllBtn.setText(if sellable > 0 then `Sell finished ({sellable})` else "Sell finished")
		sellAllBtn.setDisabled(sellable == 0, "No finished animals are ready to sell. Animals marked Keep are skipped.")
		tabs.setBadge("growing", if growing > 0 then growing else nil)
		tabs.setBadge("ready", if ready > 0 then ready else nil)
		tabs.setBadge("care", if care > 0 then care else nil)
		setFilterCounts(growing, ready, care)

		emptyHerd.instance.Visible = count == 0
		list.instance.Visible = count > 0

		local shown = {}
		for _, v in views do
			if passes(v) then
				table.insert(shown, v)
			end
		end
		table.sort(shown, sorter)
		list.setItems(shown, function(v: any): string
			return v.id
		end, createRow, updateRow)
	end

	refresh = function()
		local s = lastState or app.State.get()
		if s then
			update(s, nil)
		end
	end

	return {
		root = root,
		update = update,
		onOpen = function(_params: any) end,
		onClose = function()
			Kit.hideTooltip()
		end,
		defaultFocus = function(): GuiObject?
			return if filtersCompact then filterDrop.instance else tabs.instance
		end,
		destroy = function()
			maid:destroy()
			root:Destroy()
		end,
	}
end

return Screen
