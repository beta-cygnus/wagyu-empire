--!strict
-- Prestige ("Legacy") screen (G12a). Three tabs:
--   Legacy     — what Legacy is in plain words, what resets and what stays (with this run's real numbers),
--                Legacy Points you would earn now versus by waiting (next point, ×2 and ×10 earnings, LP per
--                hour compared with your best run), the reset requirements with progress, and a deliberate
--                two-step reset: tap "Retire…" -> review dialog -> press and hold for 2 s.
--   Heirlooms  — the perk tree of Config.PrestigePerks (branch columns, row / col layout, requirement
--                connectors), ranks, next-rank cost and effect before -> after, Buy.
--   History    — past Legacy runs and records.
-- Data: state.prestige + pure Prestige.preview / pointsFor / earningsFor / canBuy / perkCost / perkModValue
-- (G6a AS-BUILT). Commands: Prestige.Reset { confirm = true }, Prestige.BuyPerk { perkId }.
-- HintIds: "Prestige.Overview" (explanation panel), "Prestige.Confirm" (Retire button),
-- "Prestige.ConfirmHold" (hold button inside the dialog), "Prestige.Tabs", "Prestige.Perks" (tree),
-- "Prestige.BuyPerk" (Buy button), "Prestige.Perk.<perkId>" (every perk node).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AppTypes = require(script.Parent.Parent.Parent.App.Types)
local Kit = require(script.Parent.Parent.Kit.Kit)
local Theme = require(script.Parent.Parent.Theme)

local Shared: any = ReplicatedStorage:WaitForChild("Shared")
local Stats = require(Shared.Core.Stats)
local Wallet = require(Shared.Core.Wallet)
local Prestige = require(Shared.Core.Systems.Prestige)

type App = AppTypes.App

local C = Theme.Color

local NODE_W = 150
local NODE_H = 64
local COL_GAP = 16
local BRANCH_GAP = 40
local ROW_GAP = 30
local HEAD_H = 40
local PAD = 14
local LINE = 3
local HOLD_SECONDS = 2

local ERRORS = {
	BadArgs = "Please confirm the reset again.",
	Locked = "Legacy unlocks at National reputation (tier 4).",
	Requirements = "You do not meet the Legacy requirements yet — see the checklist.",
	NotReady = "Your ranch is still loading — try again in a moment.",
	Limit = "That heirloom is already at its highest rank.",
	InsufficientFunds = "Not enough Legacy Points for that yet.",
	NotFound = "That heirloom does not exist.",
}

-- labels for perk modifier keys that the shared Facilities label table does not cover
local EXTRA_LABELS: { [string]: { label: string, unit: string } } = {
	["legacy.gain"] = { label = "Legacy Points", unit = "pct" },
	["prestige.startYen"] = { label = "starting yen", unit = "yen" },
	["prestige.keepRep"] = { label = "reputation kept on reset", unit = "pct" },
	["boosts.duration"] = { label = "boost duration", unit = "pct" },
	["offline.efficiency"] = { label = "offline efficiency", unit = "prob" },
}

local Screen = {
	id = "Prestige",
	title = "Legacy",
	icon = "🏯",
	order = 130,
	unlock = "sys.prestige",
	slices = { "prestige", "derived", "runStats", "stats", "unlocks", "reputation", "boosts", "wallet" },
	lockedText = "🔒 Legacy unlocks when your brand reaches National reputation (tier 4).",
}

--------------------------------------------------------------------------------------------- helpers

local function trim(x: number): string
	local r = math.round(x * 100) / 100
	local s = string.format("%.2f", r)
	s = (string.gsub(s, "0+$", ""))
	s = (string.gsub(s, "%.$", ""))
	return s
end

local function tierName(app: App, n: number): string
	local tiers = app.Config.ReputationTiers
	local t = if tiers and tiers.list then tiers.list[n] else nil
	return if t and t.name then t.name else ("tier " .. tostring(n))
end

local function perkName(app: App, id: string): string
	local p = app.Config.PrestigePerks.byId[id]
	return if p then p.name else id
end

local function needText(app: App, state: any, entry: string): string
	if entry == "unlock:sys.prestige" then
		return "Reach National reputation (tier 4)"
	elseif entry == "legacy>=1" then
		return "Earn enough this run for at least 1 Legacy Point"
	end
	local perkId, rank = string.match(entry, "^perk:(.-)>=(%d+)$")
	if perkId then
		return `{perkName(app, perkId)} rank {rank}`
	end
	local kind, rest = string.match(entry, "^(%a+):(.+)$")
	if (kind == "run" or kind == "life") and rest then
		local key, needStr = string.match(rest, "^(.-)>=(.+)$")
		if key == nil then
			return rest
		end
		local need = tonumber(needStr) or 0
		local have = if kind == "run" then Stats.getRun(state, key) else Stats.get(state, key)
		if key == "rep.tier" then
			return `Reach {tierName(app, need)} reputation (now {tierName(app, math.max(1, math.floor(have)))})`
		elseif key == "yen.earned" then
			return `Earn {app.Format.yen(need)} this run ({app.Format.yen(have)} so far)`
		end
		return `{key} {app.Format.number(need)} ({app.Format.number(have)}/{app.Format.number(need)})`
	elseif kind == "unlock" and rest then
		return "Unlock " .. rest
	end
	return entry
end

local function labelFor(app: App, key: string): (string, string)
	local extra = EXTRA_LABELS[key]
	if extra then
		return extra.label, extra.unit
	end
	local labels = app.Config.Facilities and app.Config.Facilities.MOD_LABELS
	local info = if type(labels) == "table" then labels[key] else nil
	if info then
		return info.label, info.unit
	end
	return key, "count"
end

local function modValueText(app: App, key: string, kind: string, v: number): string
	local _, unit = labelFor(app, key)
	if kind == "mult" then
		return "×" .. trim(v)
	end
	local sign = if v >= 0 then "+" else "-" -- ASCII minus: U+2212 is not yet verified on the real engine
	local a = math.abs(v)
	if kind == "pct" or unit == "pct" or unit == "prob" then
		return sign .. trim(a * 100) .. "%"
	elseif unit == "yen" then
		return sign .. app.Format.yen(a)
	elseif unit == "sec" then
		return sign .. app.Format.duration(a)
	elseif unit == "kg" then
		return sign .. trim(a) .. " kg"
	elseif unit == "strength" then
		return trim(v)
	end
	return sign .. trim(a)
end

--------------------------------------------------------------------------------------------- module

function Screen.badge(state: any, app: App): (number | boolean)?
	if type(state.unlocks) ~= "table" or not state.unlocks["sys.prestige"] then
		return nil
	end
	local d = if type(state.derived) == "table" then state.derived.prestige else nil
	if type(d) == "table" and d.canReset == true then
		return true
	end
	local cfg = app.Config.PrestigePerks
	if Prestige.points(state) <= 0 or cfg == nil then
		return nil
	end
	for _, def in cfg.list do
		local ok = Prestige.canBuy(state, def.id, app.Config)
		if ok then
			return true
		end
	end
	return nil
end

------------------------------------------------------------------------------------------------ build

function Screen.build(app: App): AppTypes.ScreenController
	Kit.init(app)
	local cfg = app.Config.PrestigePerks
	local maid = Kit.Maid.new()
	local alive = true
	local tab = "legacy"
	local selectedPerk: string? = nil
	local busy = false

	local root = Instance.new("Frame")
	root.Name = "PrestigeScreen"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)

	local pages: { [string]: Frame } = {}
	local tabs = Kit.Tabs({
		items = {
			{ id = "legacy", text = "Legacy", icon = "🏯" },
			{ id = "perks", text = "Heirlooms", icon = "🌳" },
			{ id = "history", text = "History", icon = "📜" },
		},
		selected = "legacy",
		hint = "Prestige.Tabs",
		size = UDim2.new(1, 0, 0, 50), -- resized to tabs.minHeight below
		onChanged = function(id: string)
			tab = id
			for pid, page in pages do
				page.Visible = pid == id
			end
		end,
		parent = root,
	})
	maid:add(tabs)
	-- round G (G9a): lay the tab row out at the Kit's touch minimum (50 dp segmented); pages start 6 dp below it
	local tabHeight = if type(tabs.minHeight) == "number" then tabs.minHeight else 50
	tabs.instance.Size = UDim2.new(1, 0, 0, tabHeight)
	local pageTop = tabHeight + 6

	local function makePage(id: string): Frame
		local page = Kit.frame({ name = "Page_" .. id, size = UDim2.new(1, 0, 1, -pageTop), position = UDim2.fromOffset(0, pageTop) })
		page.Visible = id == tab
		page.Parent = root
		pages[id] = page
		return page
	end

	------------------------------------------------------------------------------- Legacy page
	local legacyPage = makePage("legacy")
	local legacyList = Kit.ScrollList({ parent = legacyPage, size = UDim2.fromScale(1, 1), gap = Theme.Space.sm })
	maid:add(legacyList)

	-- 1. explanation
	local intro = Kit.Panel({ tone = "paper", elevation = 1, layout = "vertical", gap = Theme.Space.xs, padding = Theme.Space.md,
		autoSize = "y", hint = "Prestige.Overview", name = "Overview" })
	intro.instance.Size = UDim2.new(1, 0, 0, 0)
	local introTitle = Kit.text("🏯 Hand the ranch to the next generation", "heading", { autoSize = "y" })
	introTitle.LayoutOrder = 1
	introTitle.Parent = intro.content
	local introBody = Kit.text(
		"Retiring ends this run and starts a fresh ranch. In return you earn Legacy Points (LP), based on how much "
			.. "yen this run earned. Spend LP on Heirlooms — permanent bonuses that make every future run faster. "
			.. "Nothing is retired until you confirm twice, and you can keep playing this run as long as you like.",
		"body", { autoSize = "y", color = C.inkSoft })
	introBody.LayoutOrder = 2
	introBody.Parent = intro.content

	-- 2. resets vs stays
	local split = Kit.frame({ name = "ResetsStays" })
	split.Size = UDim2.new(1, 0, 0, 0)
	split.AutomaticSize = Enum.AutomaticSize.Y
	Kit.list(split, "horizontal", Theme.Space.sm)
	local resetsPanel = Kit.Panel({ tone = "paperLight", elevation = 1, layout = "vertical", gap = 2, padding = Theme.Space.sm,
		autoSize = "y", parent = split, layoutOrder = 1 })
	resetsPanel.instance.Size = UDim2.new(0.5, -4, 0, 0)
	local resetsTitle = Kit.text("🔄 Starts over", "title", { color = C.vermilion })
	resetsTitle.LayoutOrder = 0
	resetsTitle.Parent = resetsPanel.content
	local resetsBody = Kit.text("", "caption", { autoSize = "y" })
	resetsBody.LayoutOrder = 1
	resetsBody.Parent = resetsPanel.content
	local staysPanel = Kit.Panel({ tone = "paperLight", elevation = 1, layout = "vertical", gap = 2, padding = Theme.Space.sm,
		autoSize = "y", parent = split, layoutOrder = 2 })
	staysPanel.instance.Size = UDim2.new(0.5, -4, 0, 0)
	local staysTitle = Kit.text("✅ You keep", "title", { color = C.green })
	staysTitle.LayoutOrder = 0
	staysTitle.Parent = staysPanel.content
	local staysBody = Kit.text("", "caption", { autoSize = "y" })
	staysBody.LayoutOrder = 1
	staysBody.Parent = staysPanel.content
	local splitRow = { instance = split, destroy = function()
		resetsPanel.destroy()
		staysPanel.destroy()
		split:Destroy()
	end }

	-- 3. points now vs waiting
	local pointsPanel = Kit.Panel({ tone = "gold", elevation = 1, layout = "vertical", gap = Theme.Space.xs, padding = Theme.Space.md,
		autoSize = "y", name = "Points" })
	pointsPanel.instance.Size = UDim2.new(1, 0, 0, 0)
	local pointsHead = Kit.text("", "heading", { autoSize = "y" })
	pointsHead.LayoutOrder = 1
	pointsHead.Parent = pointsPanel.content
	local pointsBody = Kit.text("", "body", { autoSize = "y", rich = true })
	pointsBody.LayoutOrder = 2
	pointsBody.Parent = pointsPanel.content
	local nextBar = Kit.ProgressBar({ value = 0, height = 10, caption = "Progress to the next point", text = "", color = C.vermilion,
		parent = pointsPanel, layoutOrder = 3 })

	-- 4. requirements + reset button
	local reqPanel = Kit.Panel({ tone = "paper", elevation = 1, layout = "vertical", gap = Theme.Space.xs, padding = Theme.Space.md,
		autoSize = "y", name = "Requirements" })
	reqPanel.instance.Size = UDim2.new(1, 0, 0, 0)
	local reqTitle = Kit.text("Before you can retire", "title")
	reqTitle.LayoutOrder = 1
	reqTitle.Parent = reqPanel.content
	local reqBody = Kit.text("", "body", { autoSize = "y", rich = true })
	reqBody.LayoutOrder = 2
	reqBody.Parent = reqPanel.content

	local function doReset()
		if busy then
			return
		end
		local state = app.State.get()
		if state == nil then
			return
		end
		local pv = Prestige.preview(state, app.Config)
		if not pv.canReset then
			app.Toasts.show("You cannot retire yet — see the checklist.", "warn")
			return
		end
		-- step 2: review dialog with hold-to-confirm
		local lines = {
			`You earn +{pv.points} Legacy Points (you will have {pv.unspent + pv.points} to spend).`,
			`Your balance restarts at {app.Format.yen(pv.startYen)}; herd, buildings, staff, research, stock and contracts start over.`,
			if pv.keepRep > 0
				then `Reputation restarts at {app.Format.number(pv.keepRep)} points (Heirloom bonus).`
				else "Reputation restarts from zero.",
		}
		if pv.boostsLost > 0 then
			table.insert(lines, `{pv.boostsLost} active boost{if pv.boostsLost == 1 then "" else "s"} will end.`)
		end
		table.insert(lines, "Heirlooms, collection, achievements, lifetime stats, passes and settings stay.")
		local confirmed = Kit.confirm({
			title = `Begin Legacy {pv.count + 1}?`,
			icon = "🏯",
			body = table.concat(lines, "\n\n"),
			confirmText = "Hold to retire",
			cancelText = "Not yet",
			hold = HOLD_SECONDS,
			holdText = "Handing over the keys…",
			danger = true,
			hint = "Prestige.Dialog",
			confirmHint = "Prestige.ConfirmHold",
		})
		if not confirmed or not alive then
			return
		end
		busy = true
		local ok, result = app.Net.command("Prestige.Reset", { confirm = true }, { errors = ERRORS })
		busy = false
		if ok then
			local gained = if type(result) == "table" and type(result.points) == "number" then result.points else pv.points
			local count = if type(result) == "table" and type(result.count) == "number" then result.count else pv.count + 1
			app.Sound.play("prestige.reset")
			app.Fx.confetti({ gold = true })
			app.Toasts.show(`🏯 Legacy {count} begins! +{gained} Legacy Points to spend on Heirlooms.`, "reward", 6)
			if alive then
				tabs.setSelected("perks", false)
			end
		end
	end

	local resetBtn = Kit.Button({ text = "Retire & begin a new Legacy…", icon = "🏯", variant = "gold", sizeName = "lg",
		hint = "Prestige.Confirm", size = UDim2.new(1, 0, 0, 56), parent = reqPanel, layoutOrder = 3,
		onActivated = doReset })
	local resetSig = ""

	local function legacyKey(item: any): string
		return item.key
	end
	local function legacyCreate(item: any): any
		if item.key == "intro" then
			return intro
		elseif item.key == "split" then
			return splitRow
		elseif item.key == "points" then
			return pointsPanel
		end
		return reqPanel
	end
	local legacyItems = { { key = "intro" }, { key = "points" }, { key = "req" }, { key = "split" } }

	local function refreshLegacy(state: any)
		local pv = Prestige.preview(state, app.Config)
		local income = Wallet.incomePerMin(state)
		-- resets / stays with real numbers
		local herdCount = 0
		if type(state.herd) == "table" and type(state.herd.cows) == "table" then
			for _ in state.herd.cows do
				herdCount += 1
			end
		end
		local facilityLevels = 0
		if type(state.facilities) == "table" and type(state.facilities.levels) == "table" then
			for _, lv in state.facilities.levels do
				if type(lv) == "number" then
					facilityLevels += lv
				end
			end
		end
		local reps = if type(state.reputation) == "table" then state.reputation.points or 0 else 0
		resetsBody.Text = table.concat({
			`• Yen: {app.Format.yen(Wallet.balance(state))} » {app.Format.yen(pv.startYen)}`,
			`• Herd ({herdCount} animals), pens and every building ({facilityLevels} levels)`,
			"• Staff, research, stock, contracts and shop",
			`• Reputation: {app.Format.number(math.floor(reps))} » {app.Format.number(pv.keepRep)} points`,
			`• Active boosts: {pv.boostsLost}`,
			"• This run's quests and run statistics",
		}, "\n")
		staysBody.Text = table.concat({
			`• Legacy Points ({pv.unspent} unspent) and every Heirloom`,
			"• Bloodline collection and discoveries",
			"• Achievements and lifetime statistics",
			"• Game passes, purchases and the daily streak",
			"• Settings",
		}, "\n")

		-- points now versus waiting
		pointsHead.Text = if pv.points > 0
			then `Retire now: +{pv.points} Legacy Point{if pv.points == 1 then "" else "s"}`
			else "Retire now: no Legacy Points yet"
		local gain = pv.gainMult
		local lines: { string } = {}
		local runTime = app.Format.duration(pv.runSeconds)
		table.insert(lines, `This run earned <b>{app.Format.yen(pv.earnings)}</b> in {runTime} of play.`)
		if pv.earnings < pv.minEarnings then
			table.insert(lines, `Legacy needs at least {app.Format.yen(pv.minEarnings)} of earnings in a run.`)
		end
		local need = math.max(0, pv.nextPointAt - pv.earnings)
		local wait = if income > 0 then ` — about {app.Format.duration(need / income * 60)} at {app.Format.yen(income)}/min` else ""
		table.insert(lines, `Next point at {app.Format.yen(pv.nextPointAt)} earned ({app.Format.yen(need)} more{wait}).`)
		local base = math.max(pv.earnings, pv.minEarnings)
		local p2 = Prestige.pointsFor(base * 2, gain, app.Config)
		local p10 = Prestige.pointsFor(base * 10, gain, app.Config)
		table.insert(lines, `If you keep going: double the earnings » <b>{p2} LP</b>; ten times » <b>{p10} LP</b>. Each point needs more yen than the last.`)
		local pr = state.prestige
		if type(pr) == "table" and pv.runSeconds > 60 and pv.points > 0 then
			local rate = pv.points / (pv.runSeconds / 3600)
			local cmp = ""
			local best = pr.best
			if type(pr.history) == "table" and #pr.history > 0 then
				local last = pr.history[#pr.history]
				if type(last) == "table" and (last.seconds or 0) > 0 then
					local lastRate = (last.points or 0) / (last.seconds / 3600)
					cmp = ` Your last run made {trim(lastRate)} LP/hour.`
				end
			elseif type(best) == "table" and (best.points or 0) > 0 then
				cmp = ` Your best run gave {best.points} LP.`
			end
			table.insert(lines, `Retiring now works out at {trim(rate)} LP per hour of this run.{cmp}`)
		end
		if gain ~= 1 then
			table.insert(lines, `Legacy gain bonus: ×{trim(gain)}.`)
		end
		pointsBody.Text = table.concat(lines, "\n")
		local prevAt = if pv.points > 0 then Prestige.earningsFor(pv.points, gain, app.Config) else 0
		local span = math.max(1, pv.nextPointAt - prevAt)
		local frac = math.clamp((pv.earnings - prevAt) / span, 0, 1)
		nextBar.setValue(frac)
		nextBar.setText(app.Format.percent(frac, 0))

		-- requirements checklist
		local checks: { string } = {}
		local green = "#" .. C.green:ToHex()
		local red = "#" .. C.vermilion:ToHex()
		local missingSet: { [string]: boolean } = {}
		for _, m in pv.missing do
			missingSet[m] = true
		end
		local tierOk = not missingSet["run:rep.tier>=4"] and not missingSet["unlock:sys.prestige"]
		table.insert(checks, `<font color="{if tierOk then green else red}">{if tierOk then "✅" else "❌"}</font> National reputation (tier 4) this run`)
		local earnOk = pv.earnings >= pv.minEarnings
		table.insert(checks, `<font color="{if earnOk then green else red}">{if earnOk then "✅" else "❌"}</font> Earn {app.Format.yen(pv.minEarnings)} this run ({app.Format.yen(pv.earnings)} so far)`)
		local lpOk = pv.points >= 1
		table.insert(checks, `<font color="{if lpOk then green else red}">{if lpOk then "✅" else "❌"}</font> Worth at least 1 Legacy Point`)
		for _, m in pv.missing do
			if m ~= "run:rep.tier>=4" and m ~= "unlock:sys.prestige" and not string.match(m, "^run:yen%.earned") and m ~= "legacy>=1" then
				table.insert(checks, `<font color="{red}">❌</font> {needText(app, state, m)}`)
			end
		end
		reqBody.Text = table.concat(checks, "\n")

		local reason: string? = nil
		if not pv.canReset then
			reason = if #pv.missing > 0 then needText(app, state, pv.missing[1]) else "Not available yet"
		end
		local sig = if reason then "1" .. reason else "0"
		if sig ~= resetSig then
			resetSig = sig
			resetBtn.setDisabled(reason ~= nil, reason)
		end
		resetBtn.setSubText(if pv.canReset then `+{pv.points} Legacy Points` else "")

		legacyList.setItems(legacyItems, legacyKey, legacyCreate, nil)
	end

	------------------------------------------------------------------------------ Heirlooms page
	local perksPage = makePage("perks")
	local compact = app.Device.isCompact()
	local panelW = if compact then 236 else 290

	local branches: { any } = table.clone(cfg.branches)
	local branchIndex: { [string]: number } = {}
	for i, b in branches do
		branchIndex[b.id] = i
	end
	local maxCol: { [string]: number } = {}
	local maxRow = 1
	for _, def in cfg.list do
		maxCol[def.branch] = math.max(maxCol[def.branch] or 1, def.col or 1)
		maxRow = math.max(maxRow, def.row or 1)
	end
	local branchX: { [string]: number } = {}
	local branchW: { [string]: number } = {}
	local cx = PAD
	for _, b in branches do
		local n = maxCol[b.id] or 1
		branchX[b.id] = cx
		branchW[b.id] = n * NODE_W + (n - 1) * COL_GAP
		cx += branchW[b.id] + BRANCH_GAP
	end
	local canvasW = cx - BRANCH_GAP + PAD
	local canvasH = PAD + HEAD_H + maxRow * NODE_H + (maxRow - 1) * ROW_GAP + PAD
	local pos: { [string]: Vector2 } = {}
	for _, def in cfg.list do
		local x = (branchX[def.branch] or PAD) + ((def.col or 1) - 1) * (NODE_W + COL_GAP)
		local y = PAD + HEAD_H + ((def.row or 1) - 1) * (NODE_H + ROW_GAP)
		pos[def.id] = Vector2.new(x, y)
	end

	local lpBar = Kit.frame({ name = "LegacyBar", size = UDim2.new(1, 0, 0, 30) })
	Kit.list(lpBar, "horizontal", Theme.Space.sm, "start", "center")
	lpBar.Parent = perksPage
	local lpLabel = Kit.text("", "bodyStrong")
	lpLabel.Size = UDim2.new(1, 0, 1, 0)
	lpLabel.Parent = lpBar

	local treePanel = Kit.Panel({ tone = "paperDark", elevation = 0, padding = false, clip = true, name = "PerkTree",
		hint = "Prestige.Perks", size = UDim2.new(1, -(panelW + Theme.Space.sm), 1, -36), position = UDim2.fromOffset(0, 36) })
	treePanel.instance.Parent = perksPage
	maid:add(treePanel)
	local scroller = Instance.new("ScrollingFrame")
	scroller.Name = "PerkScroll"
	scroller.BackgroundTransparency = 1
	scroller.BorderSizePixel = 0
	scroller.Size = UDim2.fromScale(1, 1)
	scroller.CanvasSize = UDim2.fromOffset(canvasW, canvasH)
	scroller.ScrollingDirection = Enum.ScrollingDirection.XY
	scroller.ScrollBarThickness = Theme.Size.scrollBar
	scroller.ScrollBarImageColor3 = C.inkMuted
	scroller.Selectable = false
	scroller.Parent = treePanel.content
	local canvas = Instance.new("Frame")
	canvas.Name = "Canvas"
	canvas.BackgroundTransparency = 1
	canvas.Size = UDim2.fromOffset(canvasW, canvasH)
	canvas.Parent = scroller

	for _, b in branches do
		local head = Kit.text(`{b.icon} {b.name}`, "title", { align = "center" })
		head.Size = UDim2.fromOffset(branchW[b.id], HEAD_H - 8)
		head.Position = UDim2.fromOffset(branchX[b.id], PAD)
		head.Parent = canvas
		Kit.tooltip(head, b.desc or b.name)
	end

	local lineLayer = Instance.new("Frame")
	lineLayer.Name = "Connectors"
	lineLayer.BackgroundTransparency = 1
	lineLayer.Size = UDim2.fromScale(1, 1)
	lineLayer.Parent = canvas
	local connectors: { { req: any, parts: { Frame } } } = {}

	local function segment(parts: { Frame }, x1: number, y1: number, x2: number, y2: number)
		local f = Instance.new("Frame")
		f.BorderSizePixel = 0
		f.BackgroundColor3 = C.inkFaint
		if x1 == x2 then
			f.Position = UDim2.fromOffset(x1 - LINE / 2, math.min(y1, y2) - LINE / 2)
			f.Size = UDim2.fromOffset(LINE, math.abs(y2 - y1) + LINE)
		else
			f.Position = UDim2.fromOffset(math.min(x1, x2) - LINE / 2, y1 - LINE / 2)
			f.Size = UDim2.fromOffset(math.abs(x2 - x1) + LINE, LINE)
		end
		f.Parent = lineLayer
		table.insert(parts, f)
	end
	local function tip(parts: { Frame }, px: number, py: number)
		local d = Instance.new("Frame")
		d.BorderSizePixel = 0
		d.BackgroundColor3 = C.inkFaint
		d.Size = UDim2.fromOffset(8, 8)
		d.AnchorPoint = Vector2.new(0.5, 0.5)
		d.Position = UDim2.fromOffset(px, py)
		d.Rotation = 45
		d.Parent = lineLayer
		table.insert(parts, d)
	end

	for _, def in cfg.list do
		local tp = pos[def.id]
		for _, req in def.requires or {} do
			local pp = pos[req.id]
			if pp then
				local parts: { Frame } = {}
				local tcx = tp.X + NODE_W / 2
				if pp.X == tp.X and pp.Y < tp.Y then
					segment(parts, tcx, pp.Y + NODE_H, tcx, tp.Y)
					tip(parts, tcx, tp.Y - 2)
				else
					local pcy = pp.Y + NODE_H / 2
					local goRight = tp.X >= pp.X
					local x0 = if goRight then pp.X + NODE_W else pp.X
					-- route through the gap that actually borders the prerequisite on that side
					local pdef = cfg.byId[req.id]
					local pcol = if pdef then pdef.col or 1 else 1
					local pbranch = if pdef then pdef.branch else def.branch
					local gap
					if goRight then
						gap = if pcol >= (maxCol[pbranch] or 1) then BRANCH_GAP else COL_GAP
					else
						gap = if pcol <= 1 then (if (branchIndex[pbranch] or 1) <= 1 then PAD else BRANCH_GAP) else COL_GAP
					end
					local channel = if goRight then x0 + gap / 2 else x0 - gap / 2
					channel += ((#connectors % 3) - 1) * 3
					local gapY, endY
					if tp.Y > pp.Y then
						gapY = tp.Y - ROW_GAP / 2
						endY = tp.Y
					else
						gapY = tp.Y + NODE_H + ROW_GAP / 2
						endY = tp.Y + NODE_H
					end
					segment(parts, x0, pcy, channel, pcy)
					segment(parts, channel, pcy, channel, gapY)
					segment(parts, channel, gapY, tcx, gapY)
					segment(parts, tcx, gapY, tcx, endY)
					tip(parts, tcx, endY + (if endY == tp.Y then -2 else 2))
				end
				table.insert(connectors, { req = req, parts = parts })
			end
		end
	end

	local nodes: { [string]: any } = {}
	local selectPerk: (id: string) -> ()
	for _, def in cfg.list do
		local p = pos[def.id]
		local btn = Instance.new("TextButton")
		btn.Name = "Perk_" .. def.id
		btn.AutoButtonColor = false
		btn.Text = ""
		btn.BorderSizePixel = 0
		btn.BackgroundColor3 = C.paperLight
		btn.Size = UDim2.fromOffset(NODE_W, NODE_H)
		btn.Position = UDim2.fromOffset(p.X, p.Y)
		btn.ZIndex = 3
		btn:SetAttribute("HintId", "Prestige.Perk." .. def.id)
		Kit.corner(btn, Theme.Radius.md)
		Kit.selectable(btn)
		local stroke = Instance.new("UIStroke")
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Thickness = 1.5
		stroke.Color = C.paperEdge
		stroke.Parent = btn
		local title = Kit.text(`{def.icon} {def.name}`, "label")
		title.Size = UDim2.new(1, -12, 0, 22)
		title.Position = UDim2.fromOffset(6, 5)
		title.ZIndex = 4
		title.Parent = btn
		local status = Kit.text("", "caption", { color = C.inkSoft })
		status.Size = UDim2.new(1, -12, 0, 18)
		status.Position = UDim2.fromOffset(6, 28)
		status.ZIndex = 4
		status.Parent = btn
		local pips = Kit.frame({ name = "Ranks", size = UDim2.new(1, -12, 0, 6), position = UDim2.new(0, 6, 1, -11) })
		pips.ZIndex = 4
		Kit.list(pips, "horizontal", 3)
		local pipFrames: { Frame } = {}
		for r = 1, def.maxRank do
			local pip = Instance.new("Frame")
			pip.BorderSizePixel = 0
			pip.BackgroundColor3 = C.paperDeep
			pip.Size = UDim2.new(1 / def.maxRank, -3, 1, 0)
			pip.LayoutOrder = r
			pip.ZIndex = 5
			Kit.corner(pip, 3)
			pip.Parent = pips
			table.insert(pipFrames, pip)
		end
		pips.Parent = btn
		local perkId = def.id
		maid:add(btn.Activated:Connect(function()
			app.Sound.play("ui.click")
			selectPerk(perkId)
		end))
		btn.Parent = canvas
		nodes[def.id] = { button = btn, stroke = stroke, title = title, status = status, pips = pipFrames, last = "" }
	end

	-- detail panel
	local detailList = Kit.ScrollList({ parent = perksPage, size = UDim2.new(0, panelW, 1, -36), position = UDim2.new(1, -panelW, 0, 36),
		gap = Theme.Space.sm })
	maid:add(detailList)
	local detail = Kit.Card({ title = "", subtitle = "", icon = "🌳", name = "PerkDetail" })
	local detailPill = Kit.Pill({ text = "", small = true, parent = detail.trailing })
	local detailDesc = Kit.text("", "caption", { autoSize = "y", color = C.inkSoft })
	detailDesc.LayoutOrder = 1
	detailDesc.Parent = detail.content
	local detailFx = Kit.text("", "caption", { autoSize = "y", rich = true })
	detailFx.LayoutOrder = 2
	detailFx.Parent = detail.content
	local detailReq = Kit.text("", "caption", { autoSize = "y", rich = true })
	detailReq.LayoutOrder = 3
	detailReq.Parent = detail.content
	local buySig = ""
	local buyBtn = Kit.Button({ text = "Buy", icon = "🌳", variant = "gold", hint = "Prestige.BuyPerk", size = UDim2.new(1, 0, 0, 48),
		parent = detail, layoutOrder = 4,
		onActivated = function()
			local id = selectedPerk
			if id == nil then
				return
			end
			local ok, result = app.Net.command("Prestige.BuyPerk", { perkId = id }, { errors = ERRORS })
			if ok then
				app.Sound.play("prestige.perk")
				local rank = if type(result) == "table" and type(result.rank) == "number" then result.rank else nil
				app.Toasts.show(`🌳 {perkName(app, id)}{if rank then ` rank {rank}` else ""} unlocked`, "success")
				local node = nodes[id]
				if alive and node then
					app.Fx.pop(node.button)
				end
			end
		end })
	local function detailKey(item: any): string
		return item.key
	end
	local function detailCreate(_item: any): any
		return detail
	end
	local detailItems = { { key = "detail" } }

	local function refreshPerks(state: any)
		local unspent = Prestige.points(state)
		local pr = state.prestige
		local earned = if type(pr) == "table" then pr.earned or 0 else 0
		lpLabel.Text = `🏯 {unspent} Legacy Point{if unspent == 1 then "" else "s"} to spend · {earned} earned in total`

		for id, node in nodes do
			local def = cfg.byId[id]
			local rank = Prestige.rank(state, id)
			local ok, code = Prestige.canBuy(state, id, app.Config)
			local bg, strokeColor, text
			local textColor = C.inkSoft
			if rank >= def.maxRank then
				bg, strokeColor, text = C.goldTint, C.gold, "⭐ Max rank"
			elseif code == "Requirements" then
				bg, strokeColor, text = C.paperDeep, C.paperEdge, "🔒 Locked"
			else
				local cost = Prestige.perkCost(def, rank + 1)
				bg = if rank > 0 then C.greenTint else C.paperLight
				strokeColor = if ok then C.indigo else C.paperEdge
				text = `Rank {rank}/{def.maxRank} · next {cost} LP`
				if not ok then
					textColor = C.vermilion
				end
			end
			local isSel = selectedPerk == id
			local sig = `{rank}|{text}|{isSel}|{ok}`
			if node.last ~= sig then
				node.last = sig
				node.button.BackgroundColor3 = bg
				node.stroke.Color = if isSel then C.focus else strokeColor
				node.stroke.Thickness = if isSel then 3 else 1.5
				node.status.Text = text
				node.status.TextColor3 = textColor
				node.title.TextColor3 = if code == "Requirements" and rank == 0 then C.inkMuted else C.ink
				for r, pip in node.pips do
					pip.BackgroundColor3 = if r <= rank then C.gold else C.paperDeep
				end
			end
		end
		for _, conn in connectors do
			local met = Prestige.rank(state, conn.req.id) >= (conn.req.rank or 1)
			local color = if met then C.green else C.inkFaint
			for _, part in conn.parts do
				if part.BackgroundColor3 ~= color then
					part.BackgroundColor3 = color
				end
			end
		end

		-- detail
		local id = selectedPerk
		local def = if id then cfg.byId[id] else nil
		if def == nil then
			detail.setTitle("Pick an Heirloom")
			detail.setSubtitle("Tap any node of the tree.")
			detailDesc.Text = ""
			detailFx.Text = ""
			detailReq.Text = ""
			if buySig ~= "none" then
				buySig = "none"
				buyBtn.setDisabled(true, "Pick an Heirloom first")
			end
		else
			local rank = Prestige.rank(state, def.id)
			local branch = cfg.branchById and cfg.branchById[def.branch]
			detail.setIcon(def.icon)
			detail.setTitle(def.name)
			detail.setSubtitle(`{if branch then branch.name else def.branch} · Rank {rank}/{def.maxRank}`)
			detailPill.setText(if rank >= def.maxRank then "Max" elseif rank > 0 then "Owned" else "New")
			detailPill.setTone(if rank >= def.maxRank then "gold" elseif rank > 0 then "success" else "neutral")
			detailDesc.Text = def.desc or ""
			local green = "#" .. C.green:ToHex()
			local fx: { string } = {}
			for _, m in def.mods or {} do
				local label = labelFor(app, m.key)
				local nowV = Prestige.perkModValue(m, rank)
				local nowText = if rank > 0 then modValueText(app, m.key, m.kind, nowV) else "none"
				if rank < def.maxRank then
					local nextV = Prestige.perkModValue(m, rank + 1)
					table.insert(fx, `{label}: {nowText} » <font color="{green}"><b>{modValueText(app, m.key, m.kind, nextV)}</b></font>`)
				else
					table.insert(fx, `{label}: <b>{nowText}</b>`)
				end
			end
			if #(def.flags or {}) > 0 then
				table.insert(fx, if rank > 0 then "✅ Head start active in every new generation" else "Gives a head start in every new generation")
			end
			detailFx.Text = table.concat(fx, "\n")
			local reqs: { string } = {}
			for _, req in def.requires or {} do
				local have = Prestige.rank(state, req.id)
				local met = have >= req.rank
				table.insert(reqs, `{if met then "✅" else "❌"} {perkName(app, req.id)} rank {req.rank}{if met then "" else ` (now {have})`}`)
			end
			detailReq.Text = if #reqs > 0 then "Grows from: " .. table.concat(reqs, "  ") else "A root Heirloom — no requirements."

			local ok, code, val = Prestige.canBuy(state, def.id, app.Config)
			local reason: string? = nil
			if not ok then
				if code == "Limit" then
					reason = "Already at the highest rank"
				elseif code == "Requirements" then
					reason = "Buy the Heirlooms it grows from first"
				elseif code == "InsufficientFunds" then
					reason = `Needs {val} LP — you have {unspent}`
				else
					reason = "Not available yet"
				end
			end
			if rank < def.maxRank then
				buyBtn.setText(`Buy rank {rank + 1}`)
				buyBtn.setSubText(`{Prestige.perkCost(def, rank + 1)} Legacy Points`)
			else
				buyBtn.setText("Fully grown")
				buyBtn.setSubText("")
			end
			local sig = if reason then "1" .. reason else "0"
			if buySig ~= sig then
				buySig = sig
				buyBtn.setDisabled(reason ~= nil, reason)
			end
		end
		detailList.setItems(detailItems, detailKey, detailCreate, nil)
	end

	selectPerk = function(id: string)
		if cfg.byId[id] == nil then
			return
		end
		selectedPerk = id
		local state = app.State.get()
		if alive and state then
			refreshPerks(state)
		end
	end

	------------------------------------------------------------------------------- History page
	local historyPage = makePage("history")
	local historyList = Kit.ScrollList({ parent = historyPage, size = UDim2.fromScale(1, 1), gap = Theme.Space.sm,
		empty = { icon = "📜", title = "No Legacy yet", body = "Your first retirement will be recorded here." } })
	maid:add(historyList)

	local function refreshHistory(state: any)
		local pr = state.prestige
		local items: { any } = {}
		if type(pr) == "table" then
			if type(pr.best) == "table" and (pr.count or 0) > 0 then
				table.insert(items, { key = "best", best = pr.best, count = pr.count, earned = pr.earned })
			end
			if type(pr.history) == "table" then
				for i = #pr.history, 1, -1 do
					local h = pr.history[i]
					if type(h) == "table" then
						table.insert(items, { key = "run" .. tostring(h.n or i), run = h })
					end
				end
			end
		end
		historyList.setItems(items, function(item: any): string
			return item.key
		end, function(item: any): any
			if item.best then
				return Kit.Card({ icon = "🏆", title = "Records", subtitle = "", tone = "paper" })
			end
			return Kit.Card({ icon = "🏯", title = "", subtitle = "" })
		end, function(card: any, item: any)
			if item.best then
				local b = item.best
				card.setSubtitle(`{item.count} Legacy run{if item.count == 1 then "" else "s"} · {item.earned or 0} LP earned · `
					.. `best {b.points or 0} LP · biggest run {app.Format.yen(b.earnings or 0)}`
					.. (if (b.seconds or 0) > 0 then ` · fastest {app.Format.duration(b.seconds)}` else ""))
			else
				local h = item.run
				card.setTitle(`Legacy {h.n or "?"} · +{h.points or 0} LP`)
				card.setSubtitle(`Earned {app.Format.yen(h.earnings or 0)} in {app.Format.duration(h.seconds or 0)} · `
					.. `{tierName(app, math.max(1, h.tier or 1))} brand`)
			end
		end)
	end

	------------------------------------------------------------------------------------ update
	local function update(state: any, _changed: AppTypes.Slices?)
		if type(state.prestige) ~= "table" then
			return
		end
		if selectedPerk == nil then
			for _, def in cfg.list do
				if Prestige.canBuy(state, def.id, app.Config) then
					selectedPerk = def.id
					break
				end
			end
			if selectedPerk == nil and cfg.list[1] then
				selectedPerk = cfg.list[1].id
			end
		end
		refreshLegacy(state)
		refreshPerks(state)
		refreshHistory(state)
	end

	return {
		root = root,
		update = update,
		onOpen = function(params: any)
			if type(params) == "table" then
				if type(params.perkId) == "string" and cfg.byId[params.perkId] then
					selectedPerk = params.perkId
					tabs.setSelected("perks", false)
				elseif params.tab == "perks" or params.tab == "history" or params.tab == "legacy" then
					tabs.setSelected(params.tab, false)
				end
			else
				-- before the first Legacy the explanation (and the tutorial's targets) must be in view
				local state = app.State.get()
				if state and Prestige.count(state) == 0 and tab ~= "legacy" then
					tabs.setSelected("legacy", false)
				end
			end
		end,
		defaultFocus = function(): GuiObject?
			return if tab == "legacy" then resetBtn.button else buyBtn.button
		end,
		destroy = function()
			alive = false
			maid:clean()
			table.clear(nodes)
			root:Destroy()
		end,
	}
end

return Screen
