--!strict
-- OfflineSummary (G12b): the "welcome back" ceremony overlay. G9b enqueues it with params = the kernel
-- `Offline.Summary` payload { awaySeconds, simulatedSeconds, yenEarned, stats = {[key]=delta}, capSeconds?,
-- efficiency?, capped? }. Shows the time away, what happened (stat deltas), the yen earned with a tick-up, and a
-- plain note on the offline cap and how to raise it: the Ranch House facility first, Legacy perks after that,
-- and the Night Shift pass mentioned once in muted text (never a button, never a prompt).
-- init(app): if the event never arrived (missed during boot), pulls `Server.GetOfflineSummary` once.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local GuiService = game:GetService("GuiService")

local Kit = require(script.Parent.Parent.Kit.Kit)
local Theme = require(script.Parent.Parent.Theme)
local AppTypes = require(script.Parent.Parent.Parent.App.Types)
type App = AppTypes.App

local Shared: any = ReplicatedStorage:WaitForChild("Shared")
local Mods: any = require(Shared.Core.Mods)
local Unlocks: any = require(Shared.Core.Unlocks)
local Facilities: any = require(Shared.Core.Systems.Facilities)

local HOUSE_ID = "ranch_house"
local PASS_ID = "offline_plus"
local FALLBACK_PULL_DELAY = 6 -- seconds after boot before asking the server for a summary we may have missed
local FALLBACK_OPEN_DELAY = 9 -- seconds after the event before opening it ourselves if nobody did

-- BEGIN PURE StatRows
-- What happened while away, in display order (plain tables, no Roblox API; loaded headlessly by
-- tests/specs/ScreensDRoundG.spec.luau). unit: nil = count, "yen", "kg".
-- Round G (orchestrator decision B, offline restock): while away, a sold pen is restocked with a calf of the same
-- breed and star row when the wallet covers it, so `cows.bought` during the gap counts restocks and the calf
-- price lands in `yen.spent`. The restock row sits right after the sales so the player reads "sold 4, restocked 4";
-- the net line tells them the gap paid off after those purchases.
local StatRows = {
	MAX = 8,
	ROWS = {
		{ key = "cows.finished", icon = "⏳", label = "animals finished" },
		{ key = "cows.sold", icon = "🔨", label = "animals sold at auction" },
		{ key = "cows.bought", icon = "🐄", label = "calves bought to restock your pens" },
		{ key = "cows.processed", icon = "🔪", label = "animals sent to the butchery" },
		{ key = "cows.born", icon = "🐣", label = "calves born" },
		{ key = "contracts.completed", icon = "🍴", label = "restaurant contracts filled" },
		{ key = "research.completed", icon = "🔬", label = "research projects finished" },
		{ key = "sales.auction.yen", icon = "🎫", label = "earned at auction", unit = "yen" },
		{ key = "sales.cuts.kg", icon = "📦", label = "of cuts sold", unit = "kg" },
		{ key = "sales.retail.yen", icon = "🏪", label = "taken at the shop counter", unit = "yen" },
		{ key = "rep.points", icon = "🏮", label = "reputation earned" },
		{ key = "care.actions", icon = "🐮", label = "care actions by your staff" },
		{ key = "yen.spent", icon = "💸", label = "spent on calves, feed, wages and running costs", unit = "yen" },
	} :: { { key: string, icon: string, label: string, unit: string? } },
}

local function statNum(v: any): number
	return if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then v else 0
end

-- Round H (ORCH decision, G1 field names in design/requests/G1.md): every offline / time-skip refill decision
-- is a run stat, read here as Offline.Summary stat deltas. A bought refill counts in "restock.bought" and its
-- price in "restock.spent" (besides cows.bought / yen.spent); a declined refill counts in "restock.declined" and
-- in exactly one reason key. Missing keys = 0 (an older server), so these rows simply stay hidden.
StatRows.RESTOCK_BOUGHT = "restock.bought"
StatRows.RESTOCK_SPENT = "restock.spent"
StatRows.RESTOCK_DECLINED = "restock.declined"
-- One plain sentence per reason: what happened and what the player can do about it. {n} = the count, {pens} =
-- "1 pen" / "N pens", {refills} = "1 refill was" / "N refills were".
StatRows.DECLINED = {
	{
		key = "restock.declined.unprofitable",
		icon = "🐮",
		text = "{pens} stayed empty: at your current grades those calves would not have paid for themselves. Better care and feed raise the grade, and trained Groomers keep the herd cared for while you are away.",
	},
	{
		key = "restock.declined.wallet",
		icon = "💸",
		text = "{pens} stayed empty: your wallet was too low for a calf. Keep some yen in hand and the ranch refills them for you.",
	},
	{
		key = "restock.declined.noPen",
		icon = "🐄",
		text = "{refills} skipped because no pen was free. Build or upgrade Pens on the Facilities screen for more room.",
	},
	{
		key = "restock.declined.noBreed",
		icon = "🔒",
		text = "{pens} stayed empty: that breed is not on offer to you right now. Unlock it again to keep restocking it.",
	},
} :: { { key: string, icon: string, text: string } }

-- Keys onOpen copies out of the payload's stats besides ROWS.
function StatRows.extraKeys(): { string }
	local keys = { StatRows.RESTOCK_BOUGHT, StatRows.RESTOCK_SPENT, StatRows.RESTOCK_DECLINED }
	for _, d in StatRows.DECLINED do
		table.insert(keys, d.key)
	end
	return keys
end

local function countOf(s: any, key: string): number
	return math.max(0, math.floor(statNum(s[key]) + 1e-6))
end

local function fill(template: string, n: number): string
	local pens = if n == 1 then "1 pen" else `{n} pens`
	local refills = if n == 1 then "1 refill was" else `{n} refills were`
	local out = string.gsub(template, "{pens}", function()
		return pens
	end)
	out = string.gsub(out, "{refills}", function()
		return refills
	end)
	out = string.gsub(out, "{n}", function()
		return tostring(n)
	end)
	return out
end

-- Rows to show for a stats delta table: positive values only (kg from half a kilogram), at most MAX, in order.
-- Round H: when the server reports bought refills ("restock.bought"), the calves row counts those refills and
-- carries what they cost (`yen`), instead of the plain cows.bought count.
function StatRows.visible(stats: any): { { key: string, icon: string, label: string, unit: string?, value: number, yen: number? } }
	local out = {}
	local s = if type(stats) == "table" then stats else {}
	local refills = countOf(s, StatRows.RESTOCK_BOUGHT)
	for _, row in StatRows.ROWS do
		local v = statNum(s[row.key])
		local threshold = if row.unit == "kg" then 0.5 else 1
		local entry: any = { key = row.key, icon = row.icon, label = row.label, unit = row.unit, value = v }
		if row.key == "cows.bought" and refills >= 1 then
			local spent = math.floor(statNum(s[StatRows.RESTOCK_SPENT]) + 0.5)
			entry = {
				key = StatRows.RESTOCK_BOUGHT,
				icon = row.icon,
				label = if refills == 1 then "empty pen refilled with a calf" else "empty pens refilled with calves",
				value = refills,
				yen = if spent >= 1 then spent else nil,
			}
			v = refills
		end
		if v >= threshold and #out < StatRows.MAX then
			table.insert(out, entry)
		end
	end
	return out
end

-- Declined refills: one sentence per reason with a count above zero, in DECLINED order; refills the server
-- counted in the total but in no reason we know get one plain line, so the numbers always add up.
function StatRows.declined(stats: any): { { key: string, icon: string, count: number, text: string } }
	local out = {}
	local s = if type(stats) == "table" then stats else {}
	local named = 0
	for _, d in StatRows.DECLINED do
		local n = countOf(s, d.key)
		if n >= 1 then
			named += n
			table.insert(out, { key = d.key, icon = d.icon, count = n, text = fill(d.text, n) })
		end
	end
	local rest = countOf(s, StatRows.RESTOCK_DECLINED) - named
	if rest >= 1 then
		table.insert(out, {
			key = StatRows.RESTOCK_DECLINED,
			icon = "🐄",
			count = rest,
			text = fill("{pens} stayed empty while you were away.", rest),
		})
	end
	return out
end

-- Yen left over after what the ranch spent while away (restocked calves, feed, wages). nil when nothing was
-- spent, so the caption only mentions it when it says something.
function StatRows.net(yenEarned: any, stats: any): number?
	local spent = if type(stats) == "table" then statNum(stats["yen.spent"]) else 0
	if spent < 1 then
		return nil
	end
	return math.floor(statNum(yenEarned) - spent + 0.5)
end
-- END PURE StatRows

local STAT_ROWS = StatRows.ROWS

local shownThisSession = false

-- BEGIN PURE PanelFit
-- Card height in dp from the body's content height (REVIEW 22:54: the card was much taller than its content).
-- Card = PADDING above and below + body (the content, scrolling past the cap) + FOOTER (Continue / Ranch House).
-- Plain numbers only; loaded headlessly by tests/specs/ScreensDRoundF.spec.luau.
local PanelFit = {
	MAX_WIDTH = 500,
	MAX_HEIGHT = 600,
	MIN_HEIGHT = 200, -- never a sliver while the content is still being laid out
	PADDING = 16, -- Theme.Space.lg, the panel's padding on each side
	FOOTER = 60, -- footer row (52) + gap above it
	MARGIN = 24, -- kept free around the card inside the overlay
}

-- contentDp: height of the body's list content; availableDp: room below the top bar (<= 0 or NaN = unknown).
function PanelFit.height(contentDp: number, availableDp: number): number
	local content = if type(contentDp) == "number" and contentDp == contentDp and contentDp >= 0 and contentDp ~= math.huge
		then contentDp
		else PanelFit.MAX_HEIGHT
	local cap = PanelFit.MAX_HEIGHT
	if type(availableDp) == "number" and availableDp == availableDp and availableDp > 0 then
		cap = math.min(cap, availableDp)
	end
	local want = content + PanelFit.FOOTER + 2 * PanelFit.PADDING
	return math.floor(math.clamp(want, math.min(PanelFit.MIN_HEIGHT, cap), cap) + 0.5)
end
-- END PURE PanelFit

local Screen = {
	id = "OfflineSummary",
	title = "Welcome back",
	icon = "🌙",
	order = 0,
	layer = "overlay",
	queue = true,
	chrome = false,
	closable = true,
	slices = { "facilities", "unlocks", "monetization", "derived" },
}

local function num(x: any): number
	if type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge then
		return x
	end
	return 0
end

-- Nothing to report (no yen earned, no counted event): the ceremony would only say "¥0" to a ranch where
-- nothing happened (seen in the review session: a brand-new, empty ranch got "Welcome back!"). Skip it.
function Screen.isEmptySummary(p: any): boolean
	if type(p) ~= "table" then
		return true
	end
	if num(p.yenEarned) ~= 0 then
		return false
	end
	if type(p.stats) == "table" then
		for _, v in p.stats do
			if num(v) ~= 0 then
				return false
			end
		end
	end
	return true
end

function Screen.init(app: App)
	local seen = false
	app.Net.onEvent("Offline.Summary", function(payload: any)
		seen = true
		if type(payload) ~= "table" or Screen.isEmptySummary(payload) then
			return
		end
		-- G9b enqueues the ceremony itself (G9b §9). Safety net: if it still has not been shown once boot and
		-- any earlier ceremony are over (no overlay on top), open it ourselves.
		local copy = table.clone(payload)
		task.delay(FALLBACK_OPEN_DELAY, function()
			if shownThisSession then
				return
			end
			local top = app.Screens.top()
			local info = if top then app.Screens.info(top) else nil
			if info == nil or info.layer == "main" then
				app.Screens.open("OfflineSummary", copy)
			end
		end)
	end)
	app.State.onReady(function()
		task.delay(FALLBACK_PULL_DELAY, function()
			if seen or shownThisSession then
				return
			end
			local ok, result = app.Net.command("Server.GetOfflineSummary", {}, { silent = true })
			if ok and type(result) == "table" and type(result.summary) == "table" and not seen and not shownThisSession then
				if num(result.summary.awaySeconds) >= 60 and not Screen.isEmptySummary(result.summary) then
					app.Screens.open("OfflineSummary", result.summary)
				end
			end
		end)
	end)
end

function Screen.build(app: App): AppTypes.ScreenController
	Kit.init(app)
	local maid = Kit.Maid.new()
	local config = app.Config
	local balance = config.Balance
	local destroyed = false

	-- the summary being shown (plain values copied from params)
	local summary = { away = 0, simulated = 0, yen = 0, cap = 0, efficiency = 0, capped = false, stats = {} :: { [string]: number } }
	local cancelTick: (() -> ())? = nil

	local root = Instance.new("Frame")
	root.Name = "OfflineSummaryScreen"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)

	local holder = Kit.create("Frame", {
		Name = "Holder",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, -24, 1, -24),
		Parent = root,
	})
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = Vector2.new(PanelFit.MAX_WIDTH, PanelFit.MAX_HEIGHT)
	limit.Parent = holder

	-- STUDIO (round C): the overlay layer may use DeviceSafeInsets, which does not reserve Roblox's own top bar
	-- (logo, menu, chat buttons), so on short screens the card's top sat under them. Centre the card in the area
	-- below GuiService.TopbarInset (screen px; the full-bleed scrim layer's origin is the screen's top-left)
	-- unless the layer already avoids the core UI.
	local function topbarDp(): number
		local gui = root:FindFirstAncestorOfClass("ScreenGui")
		if gui then
			local okI, insets = pcall(function()
				return (gui :: ScreenGui).ScreenInsets
			end)
			if okI and (insets == Enum.ScreenInsets.CoreUISafeInsets or insets == Enum.ScreenInsets.TopbarSafeInsets) then
				return 0
			end
		end
		local ok, dp = pcall(function(): number
			local bottomPx = GuiService.TopbarInset.Max.Y
			if type(bottomPx) ~= "number" or bottomPx ~= bottomPx or bottomPx <= 0 then
				return 0
			end
			local originY = 0
			local scrim = (app.Layers :: any).scrim
			if typeof(scrim) == "Instance" and scrim:IsA("GuiObject") then
				originY = root.AbsolutePosition.Y - (scrim :: GuiObject).AbsolutePosition.Y
			end
			local s = Kit.Responsive.scale()
			return (bottomPx - originY) / (if type(s) == "number" and s > 0 then s else 1)
		end)
		if not ok or type(dp) ~= "number" or dp ~= dp or dp <= 0 then
			return 0
		end
		local s = Kit.Responsive.scale()
		local rootH = root.AbsoluteSize.Y / (if type(s) == "number" and s > 0 then s else 1)
		if rootH > 0 then
			dp = math.min(dp, rootH / 3) -- never give away more than a third of the layer to the bar
		end
		return math.floor(dp + 0.5)
	end
	-- REVIEW 22:54: the card always filled the 600-dp maximum, so a short summary sat at the top of a mostly
	-- empty panel. The card is now as tall as its content (PanelFit.height), up to the space below the top bar;
	-- longer summaries scroll inside the body. Re-fitted when the content, the window or the top bar changes.
	local bodyLayout: UIListLayout? = nil
	local function fitBelowTopbar()
		local top = topbarDp()
		local s = Kit.Responsive.scale()
		local scale = if type(s) == "number" and s > 0 then s else 1
		local rootH = root.AbsoluteSize.Y / scale
		local contentDp = if bodyLayout then bodyLayout.AbsoluteContentSize.Y / scale else PanelFit.MAX_HEIGHT
		local height = PanelFit.height(contentDp, rootH - PanelFit.MARGIN - top)
		holder.Position = UDim2.new(0.5, 0, 0.5, math.floor(top / 2))
		holder.Size = UDim2.new(1, -PanelFit.MARGIN, 0, height)
	end
	pcall(function()
		maid:add(GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(fitBelowTopbar))
	end)
	maid:add(root:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitBelowTopbar))
	maid:add(root:GetPropertyChangedSignal("AbsolutePosition"):Connect(fitBelowTopbar))
	fitBelowTopbar()

	local panel = Kit.Panel({ tone = "paper", elevation = 3, padding = PanelFit.PADDING, size = UDim2.fromScale(1, 1), hint = "OfflineSummary.Panel", parent = holder })
	maid:add(panel)

	local body = Kit.create("ScrollingFrame", {
		Name = "Body",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 1, -PanelFit.FOOTER),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = Theme.Size.scrollBar,
		ScrollBarImageColor3 = Theme.Color.inkFaint,
		Parent = panel.content,
	})
	bodyLayout = Kit.list(body, "vertical", Theme.Space.sm, "center", "start")
	Kit.padding(body, { right = Theme.Space.sm })
	maid:add((bodyLayout :: UIListLayout):GetPropertyChangedSignal("AbsoluteContentSize"):Connect(fitBelowTopbar))

	local title = Kit.Label({ text = "🌙 Welcome back!", style = "display", align = "center", autoSize = "y", layoutOrder = 1, parent = body })
	local awayLabel = Kit.Label({ text = "", style = "body", align = "center", color = Theme.Color.inkSoft, autoSize = "y", layoutOrder = 2, parent = body })
	local yenTicker = Kit.NumberTicker({
		value = 0,
		style = "hero",
		color = Theme.Color.goldDark,
		align = "center",
		duration = 1.4,
		size = UDim2.new(1, 0, 0, 56),
		layoutOrder = 3,
		parent = body,
	})
	local yenCaption = Kit.Label({ text = "earned while you were away", style = "caption", align = "center", color = Theme.Color.inkSoft, autoSize = "y", layoutOrder = 4, parent = body })
	local happenedTitle = Kit.Label({ text = "While you were away", style = "title", autoSize = "y", layoutOrder = 5, parent = body })
	local statsBox = Kit.create("Frame", {
		Name = "Stats",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 6,
		Parent = body,
	})
	Kit.list(statsBox, "vertical", Theme.Space.xxs, "start", "start")

	local capPanel = Kit.Panel({ tone = "paperLight", elevation = 0, padding = Theme.Space.md, autoSize = "y", size = UDim2.new(1, 0, 0, 0), layout = "vertical", gap = Theme.Space.xs, layoutOrder = 7, hint = "OfflineSummary.Cap", parent = body })
	local capTitle = Kit.Label({ text = "⏳ Offline progress", style = "bodyStrong", autoSize = "y", layoutOrder = 1, parent = capPanel })
	local capText = Kit.Label({ text = "", style = "body", autoSize = "y", layoutOrder = 2, parent = capPanel })
	local raiseText = Kit.Label({ text = "", style = "body", autoSize = "y", layoutOrder = 3, parent = capPanel })
	local passText = Kit.Label({ text = "", style = "caption", color = Theme.Color.inkMuted, autoSize = "y", layoutOrder = 4, parent = capPanel })
	for _, c in { title, awayLabel, yenTicker, yenCaption, happenedTitle, capTitle, capText, raiseText, passText } do
		maid:add(c)
	end

	local footer = Kit.create("Frame", {
		Name = "Footer",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, 52),
		Parent = panel.content,
	})
	Kit.list(footer, "horizontal", Theme.Space.sm, "end", "center")
	local houseButton = Kit.Button({
		text = "Ranch House",
		icon = "🏡",
		variant = "secondary",
		hint = "OfflineSummary.RanchHouse",
		layoutOrder = 1,
		parent = footer,
		onActivated = function()
			app.Screens.close("OfflineSummary")
			app.Screens.open("Facilities", { facilityId = HOUSE_ID })
		end,
	})
	local continueButton = Kit.Button({
		text = "Continue",
		icon = "🐄",
		variant = "primary",
		hint = "OfflineSummary.Continue",
		layoutOrder = 2,
		parent = footer,
		onActivated = function()
			app.Screens.close("OfflineSummary")
		end,
	})
	maid:add(houseButton)
	maid:add(continueButton)

	-- The panel's content list would stack Body and Footer; position them manually instead.
	local contentLayout = panel.content:FindFirstChildOfClass("UIListLayout")
	if contentLayout then
		contentLayout:Destroy()
	end

	local statRows: { Instance } = {}

	local function statLine(row: { key: string, icon: string, label: string, unit: string?, yen: number? }, value: number): string
		if row.unit == "yen" then
			return `{app.Format.yen(value)} {row.label}`
		elseif row.unit == "kg" then
			return `{app.Format.kg(value)} {row.label}`
		end
		local line = `{app.Format.number(math.floor(value + 0.5))} {row.label}`
		if row.yen then
			line ..= ` (for {app.Format.yen(row.yen)})`
		end
		return line
	end

	local function renderStats()
		for _, inst in statRows do
			inst:Destroy()
		end
		table.clear(statRows)
		local rows = StatRows.visible(summary.stats)
		for i, row in rows do
			local line = Kit.text(`{row.icon}  {statLine(row, row.value)}`, "body", { autoSize = "y" })
			line.Size = UDim2.new(1, 0, 0, 0)
			line.LayoutOrder = i
			line.Parent = statsBox
			table.insert(statRows, line)
		end
		-- Round H (ORCH): why pens stayed empty, one sentence per reason, after the counts (hidden when zero)
		local declined = StatRows.declined(summary.stats)
		for i, d in declined do
			local line = Kit.text(`{d.icon}  {d.text}`, "body", { autoSize = "y", color = Theme.Color.inkSoft })
			line.Size = UDim2.new(1, 0, 0, 0)
			line.TextWrapped = true
			line.LayoutOrder = #rows + i
			line.Parent = statsBox
			table.insert(statRows, line)
		end
		if #rows == 0 and #declined == 0 then
			local line = Kit.text("🌾  Your cattle grazed peacefully and kept growing.", "body", { autoSize = "y", color = Theme.Color.inkSoft })
			line.Size = UDim2.new(1, 0, 0, 0)
			line.Parent = statsBox
			table.insert(statRows, line)
		end
	end

	local function renderCap(state: any)
		local capBase = num(balance and balance.OFFLINE_CAP_BASE)
		local cap = summary.cap
		if cap <= 0 then
			cap = Mods.get(state, "offline.capSeconds", if capBase > 0 then capBase else 7200)
		end
		local eff = summary.efficiency
		if eff <= 0 then
			eff = math.clamp(Mods.get(state, "offline.efficiency", num(balance and balance.OFFLINE_EFFICIENCY_BASE)), 0, 1)
		end
		local worked = math.min(summary.away, cap)
		local capped = summary.capped or summary.away > cap + 1
		local effText = app.Format.percent(eff, 0)
		if capped then
			capText.setText(`Your ranch worked for the first {app.Format.duration(worked)} of your {app.Format.duration(summary.away)} away — that is your offline cap — at {effText} of full speed.`)
		else
			capText.setText(`Your ranch kept working the whole time you were away, at {effText} of full speed (offline cap: {app.Format.duration(cap)}).`)
		end

		-- How to raise it: the Ranch House first.
		local houseDef = config.Facilities and config.Facilities.byId and config.Facilities.byId[HOUSE_ID]
		local houseName = if houseDef then houseDef.name else "Ranch House"
		local houseIcon = if houseDef then houseDef.icon else "🏡"
		local perLevel = 0
		if houseDef and type(houseDef.levels) == "table" and type(houseDef.levels[1]) == "table" then
			for _, m in houseDef.levels[1].mods or {} do
				if m.key == "offline.capSeconds" then
					perLevel = num(m.value)
				end
			end
		end
		local level = Facilities.level(state, HOUSE_ID)
		local maxLevel = Facilities.maxLevel(config, HOUSE_ID)
		local facilitiesOpen = Unlocks.has(state, "sys.facilities")
		local perText = if perLevel > 0 then ` adds +{app.Format.duration(perLevel)} to the cap per level` else " raises the cap with every level"
		local canUpgrade = facilitiesOpen and maxLevel > 0 and level < maxLevel
		if maxLevel > 0 and level >= maxLevel then
			raiseText.setText(`Your {houseIcon} {houseName} is fully upgraded. Legacy perks (Night Watchman) can stretch the cap even further.`)
		elseif not facilitiesOpen then
			raiseText.setText(`To raise the cap: once Facilities open (after your first sale), the {houseIcon} {houseName}{perText}.`)
		elseif level <= 0 then
			raiseText.setText(`To raise the cap: build the {houseIcon} {houseName} — it{perText}.`)
		else
			raiseText.setText(`To raise the cap: upgrade the {houseIcon} {houseName} (level {level} of {maxLevel}) — it{perText}.`)
		end
		houseButton.instance.Visible = canUpgrade

		-- The pass is mentioned once, quietly, and only when the player does not own it.
		local passDef = config.Products and config.Products.passById and config.Products.passById[PASS_ID]
		local m = state.monetization
		local owned = type(m) == "table" and type(m.passes) == "table" and m.passes[PASS_ID] ~= nil
		if passDef and not owned then
			passText.setText(`The {passDef.name} pass also extends offline progress (up to 12h).`)
			passText.instance.Visible = true
		elseif passDef and owned then
			passText.setText(`{passDef.icon} {passDef.name} is active on your ranch.`)
			passText.instance.Visible = true
		else
			passText.instance.Visible = false
		end
	end

	local function update(state: any, _changed: AppTypes.Slices?)
		if destroyed or type(state) ~= "table" then
			return
		end
		renderCap(state)
	end

	local function onOpen(params: any)
		shownThisSession = true
		fitBelowTopbar()
		local p = if type(params) == "table" then params else {}
		summary.away = math.max(0, num(p.awaySeconds))
		summary.simulated = math.max(0, num(p.simulatedSeconds))
		summary.yen = math.max(0, math.floor(num(p.yenEarned)))
		summary.cap = math.max(0, num(p.capSeconds))
		summary.efficiency = math.clamp(num(p.efficiency), 0, 1)
		summary.capped = p.capped == true
		local stats: { [string]: number } = {}
		if type(p.stats) == "table" then
			for _, row in STAT_ROWS do
				local v = p.stats[row.key]
				if type(v) == "number" then
					stats[row.key] = num(v)
				end
			end
			for _, key in StatRows.extraKeys() do
				local v = p.stats[key]
				if type(v) == "number" then
					stats[key] = num(v)
				end
			end
		end
		summary.stats = stats

		awayLabel.setText(`You were away for {app.Format.duration(summary.away)}.`)
		renderStats()
		body.CanvasPosition = Vector2.zero

		if cancelTick then
			cancelTick()
			cancelTick = nil
		end
		yenTicker.setValue(0, true)
		if summary.yen > 0 then
			local net = StatRows.net(summary.yen, summary.stats)
			if net and net >= 0 then
				yenCaption.setText(`earned while you were away ({app.Format.yen(net)} kept after calves and running costs)`)
			else
				yenCaption.setText("earned while you were away")
			end
			local cancelled = false
			cancelTick = function()
				cancelled = true
			end
			task.delay(0.35, function()
				if cancelled or destroyed then
					return
				end
				app.Sound.play("yen.big")
				yenTicker.setValue(summary.yen)
				task.delay(1.5, function()
					if cancelled or destroyed or not app.Screens.isOpen("OfflineSummary") then
						return
					end
					app.Fx.coinBurst(yenTicker.instance, { count = 12 })
				end)
			end)
		else
			yenCaption.setText("Running costs balanced out your earnings this time.")
		end
	end

	return {
		root = root,
		update = update,
		onOpen = onOpen,
		onClose = function()
			if cancelTick then
				cancelTick()
				cancelTick = nil
			end
		end,
		defaultFocus = function(): GuiObject?
			return continueButton.button
		end,
		destroy = function()
			destroyed = true
			if cancelTick then
				cancelTick()
			end
			for _, inst in statRows do
				inst:Destroy()
			end
			maid:destroy()
			root:Destroy()
		end,
	}
end

return Screen
