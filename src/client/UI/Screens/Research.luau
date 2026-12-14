--!strict
-- Research screen (G12a). A real tech tree: one column per branch of Config.ResearchTree, one row per
-- tier, every prerequisite drawn as a connector (straight inside a branch, routed elbows between
-- branches through the gaps so lines never cross a node). Node states: done / in progress / queued /
-- available / locked. A side panel shows slots, queue and speed, the selected technology (effects,
-- cost, duration at current speed, prerequisites, requirement reasons, Queue button) and every queue
-- entry with progress, ETA, "Move to front" and Cancel (with the exact refund and the dependants that
-- are cancelled with it).
-- Data: state.research + state.derived.research (G5 AS-BUILT). Commands: Research.Start / Cancel /
-- Prioritize { techId }. Events (init): Research.Completed -> reward toast.
-- HintIds: "Research.Start" (Queue button of the detail panel), "Research.Tree", "Research.Queue",
-- "Research.Node.<techId>" (every node).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AppTypes = require(script.Parent.Parent.Parent.App.Types)
local Kit = require(script.Parent.Parent.Kit.Kit)
local Theme = require(script.Parent.Parent.Theme)

local Shared: any = ReplicatedStorage:WaitForChild("Shared")
local Stats = require(Shared.Core.Stats)
local Wallet = require(Shared.Core.Wallet)

type App = AppTypes.App

local C = Theme.Color

-- tree geometry (dp)
local NODE_W = 150
local NODE_H = 64
local LANE_GAP = 12
local COL_GAP = 40
local ROW_GAP = 30
local HEAD_H = 40
local GUTTER = 30
local PAD = 14
local LINE = 3

local ERRORS = {
	Locked = "Build the Research Institute to start research.",
	Invalid = "That technology is already researched.",
	Busy = "That technology is already in the queue.",
	Full = "The research queue is full — wait for a project to finish or cancel one.",
	Requirements = "Research its prerequisites first — see the details panel.",
	InsufficientFunds = "Not enough yen to fund that research yet.",
	NotFound = "That research is not in the queue any more.",
}

local Screen = {
	id = "Research",
	title = "Research",
	icon = "🔬",
	order = 100,
	unlock = "sys.research",
	slices = { "research", "derived", "wallet", "runStats", "unlocks", "facilities" },
	lockedText = "🔒 Research opens with the Research Institute — build it from the Facilities screen.",
}

--------------------------------------------------------------------------------------------- helpers

local function facilityName(app: App, id: string): string
	local f = app.Config.Facilities.byId[id]
	return if f then f.name else id
end

local function techName(app: App, id: string): string
	local t = app.Config.ResearchTree.byId[id]
	return if t then t.name else id
end

local function needText(app: App, state: any, entry: string): string
	local tech = string.match(entry, "^tech:(.+)$")
	if tech then
		return "Research " .. techName(app, tech) .. " first"
	end
	local kind, rest = string.match(entry, "^(%a+):(.+)$")
	if kind == "unlock" and rest then
		if rest == "sys.research" then
			return "Build the Research Institute"
		end
		local fac = string.match(rest, "^facility%.(.+)$")
		if fac then
			return "Build the " .. facilityName(app, fac)
		end
		return "Unlock " .. rest
	elseif (kind == "run" or kind == "life") and rest then
		local key, needStr = string.match(rest, "^(.-)>=(.+)$")
		if key == nil then
			return rest
		end
		local need = tonumber(needStr) or 0
		local have = if kind == "run" then Stats.getRun(state, key) else Stats.get(state, key)
		local fac = string.match(key, "^facility%.(.+)$")
		if fac then
			if need <= 1 then
				return "Build the " .. facilityName(app, fac)
			end
			return `{facilityName(app, fac)} level {need} (now {math.floor(have)})`
		end
		return `{key} {app.Format.number(need)} ({app.Format.number(have)}/{app.Format.number(need)})`
	end
	return entry
end

local function trim(x: number): string
	local r = math.round(x * 100) / 100
	local s = string.format("%.2f", r)
	s = (string.gsub(s, "0+$", ""))
	s = (string.gsub(s, "%.$", ""))
	return s
end

-- Queued techs that would be cancelled together with `techId` (transitive dependants inside the queue).
local function dependantsInQueue(cfg: any, queue: { any }, techId: string): { string }
	local cancelled: { [string]: boolean } = { [techId] = true }
	local out: { string } = {}
	local changed = true
	while changed do
		changed = false
		for _, item in queue do
			if not cancelled[item.id] then
				local tech = cfg.byId[item.id]
				if tech then
					for _, p in tech.prereqs or {} do
						if cancelled[p] then
							cancelled[item.id] = true
							table.insert(out, item.id)
							changed = true
							break
						end
					end
				end
			end
		end
	end
	return out
end

--------------------------------------------------------------------------------------------- module

function Screen.init(app: App)
	app.Net.onEvent("Research.Completed", function(payload: any)
		if type(payload) ~= "table" then
			return
		end
		local tech = app.Config.ResearchTree.byId[payload.techId]
		local icon = if tech then tech.icon else "🔬"
		app.Sound.play("research.done")
		app.Toasts.show(`{icon} Research complete: {payload.name or techName(app, tostring(payload.techId))}`, "reward")
	end)
end

-- Count of technologies that can be queued right now (only while the queue has room and nothing runs).
function Screen.badge(state: any, _app: App): (number | boolean)?
	local d = if type(state.derived) == "table" then state.derived.research else nil
	if type(d) ~= "table" or not d.unlocked or d.queueFull or type(d.queue) ~= "table" or #d.queue > 0 then
		return nil
	end
	for _, t in d.techs or {} do
		if t.canStart then
			return true
		end
	end
	return nil
end

------------------------------------------------------------------------------------------------ build

function Screen.build(app: App): AppTypes.ScreenController
	Kit.init(app)
	local cfg = app.Config.ResearchTree
	local maid = Kit.Maid.new()
	local alive = true
	local selected: string? = nil

	local compact = app.Device.isCompact()
	local panelW = if compact then 236 else 300

	local root = Instance.new("Frame")
	root.Name = "ResearchScreen"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)

	------------------------------------------------------------------------------- tree geometry
	local branches: { any } = table.clone(cfg.branches)
	table.sort(branches, function(a, b)
		return (a.order or 0) < (b.order or 0)
	end)
	local branchIndex: { [string]: number } = {}
	for i, b in branches do
		branchIndex[b.id] = i
	end
	-- lanes: techs sharing a (branch, tier) cell sit side by side
	local laneOf: { [string]: number } = {}
	local lanes: { [string]: number } = {}
	local cellCount: { [string]: number } = {}
	local maxTier = 1
	for _, tech in cfg.list do
		local cell = `{tech.branch}|{tech.tier}`
		cellCount[cell] = (cellCount[cell] or 0) + 1
		laneOf[tech.id] = cellCount[cell]
		lanes[tech.branch] = math.max(lanes[tech.branch] or 1, cellCount[cell])
		maxTier = math.max(maxTier, tech.tier or 1)
	end
	local colX: { [string]: number } = {}
	local colW: { [string]: number } = {}
	local x = PAD + GUTTER
	for _, b in branches do
		local n = lanes[b.id] or 1
		colX[b.id] = x
		colW[b.id] = n * NODE_W + (n - 1) * LANE_GAP
		x += colW[b.id] + COL_GAP
	end
	local canvasW = x - COL_GAP + PAD
	local canvasH = PAD + HEAD_H + maxTier * NODE_H + (maxTier - 1) * ROW_GAP + PAD

	local pos: { [string]: Vector2 } = {}
	for _, tech in cfg.list do
		local bx = colX[tech.branch] or (PAD + GUTTER)
		local nx = bx + (laneOf[tech.id] - 1) * (NODE_W + LANE_GAP)
		local ny = PAD + HEAD_H + ((tech.tier or 1) - 1) * (NODE_H + ROW_GAP)
		pos[tech.id] = Vector2.new(nx, ny)
	end

	------------------------------------------------------------------------------------ tree view
	local treeFrame = Kit.Panel({ tone = "paperDark", elevation = 0, padding = false, clip = true,
		size = UDim2.new(1, -(panelW + Theme.Space.sm), 1, 0), name = "Tree", hint = "Research.Tree" })
	treeFrame.instance.Parent = root
	maid:add(treeFrame)

	local scroller = Instance.new("ScrollingFrame")
	scroller.Name = "TreeScroll"
	scroller.BackgroundTransparency = 1
	scroller.BorderSizePixel = 0
	scroller.Size = UDim2.fromScale(1, 1)
	scroller.CanvasSize = UDim2.fromOffset(canvasW, canvasH)
	scroller.ScrollingDirection = Enum.ScrollingDirection.XY
	scroller.ScrollBarThickness = Theme.Size.scrollBar
	scroller.ScrollBarImageColor3 = C.inkMuted
	scroller.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
	scroller.Selectable = false
	scroller.Parent = treeFrame.content

	local canvas = Instance.new("Frame")
	canvas.Name = "Canvas"
	canvas.BackgroundTransparency = 1
	canvas.Size = UDim2.fromOffset(canvasW, canvasH)
	canvas.Parent = scroller

	-- branch headers and tier gutter
	for _, b in branches do
		local head = Kit.text(`{b.icon} {b.name}`, "title", { align = "center" })
		head.Size = UDim2.fromOffset(colW[b.id], HEAD_H - 8)
		head.Position = UDim2.fromOffset(colX[b.id], PAD)
		head.Parent = canvas
		Kit.tooltip(head, b.desc or b.name)
	end
	for t = 1, maxTier do
		local lbl = Kit.text(`T{t}`, "caption", { align = "center", color = C.inkMuted })
		lbl.Size = UDim2.fromOffset(GUTTER - 4, NODE_H)
		lbl.Position = UDim2.fromOffset(PAD - 2, PAD + HEAD_H + (t - 1) * (NODE_H + ROW_GAP))
		lbl.Parent = canvas
	end

	-- connectors
	local connectors: { { prereq: string, parts: { Frame } } } = {}
	local lineLayer = Instance.new("Frame")
	lineLayer.Name = "Connectors"
	lineLayer.BackgroundTransparency = 1
	lineLayer.Size = UDim2.fromScale(1, 1)
	lineLayer.ZIndex = 1
	lineLayer.Parent = canvas

	local function segment(parts: { Frame }, x1: number, y1: number, x2: number, y2: number)
		local f = Instance.new("Frame")
		f.BorderSizePixel = 0
		f.BackgroundColor3 = C.inkFaint
		f.ZIndex = 1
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
		d.ZIndex = 2
		d.Parent = lineLayer
		table.insert(parts, d)
	end

	for _, tech in cfg.list do
		local tp = pos[tech.id]
		for _, pid in tech.prereqs or {} do
			local pp = pos[pid]
			local ptech = cfg.byId[pid]
			if pp and ptech then
				local parts: { Frame } = {}
				local tcx = tp.X + NODE_W / 2
				local sameColumn = ptech.branch == tech.branch and laneOf[pid] == laneOf[tech.id]
				if sameColumn and (ptech.tier or 0) == (tech.tier or 0) - 1 then
					segment(parts, tcx, pp.Y + NODE_H, tcx, tp.Y)
					tip(parts, tcx, tp.Y - 2)
				else
					local pcy = pp.Y + NODE_H / 2
					local goRight = tp.X >= pp.X
					local x0 = if goRight then pp.X + NODE_W else pp.X
					local plane = laneOf[pid] or 1
					local nl = lanes[ptech.branch] or 1
					local gap
					if goRight then
						gap = if plane >= nl then COL_GAP else LANE_GAP
					else
						gap = if plane <= 1 then (if (branchIndex[ptech.branch] or 1) <= 1 then GUTTER else COL_GAP) else LANE_GAP
					end
					local channel = if goRight then x0 + gap / 2 else x0 - gap / 2
					local gapY, endY
					if (tech.tier or 0) > (ptech.tier or 0) then
						gapY = tp.Y - ROW_GAP / 2
						endY = tp.Y
					else
						gapY = tp.Y + NODE_H + ROW_GAP / 2
						endY = tp.Y + NODE_H
					end
					-- spread parallel channels a little so several cross-branch links stay readable
					local spread = ((#connectors % 3) - 1) * 4
					channel += spread
					segment(parts, x0, pcy, channel, pcy)
					segment(parts, channel, pcy, channel, gapY)
					segment(parts, channel, gapY, tcx, gapY)
					segment(parts, tcx, gapY, tcx, endY)
					tip(parts, tcx, endY + (if endY == tp.Y then -2 else 2))
				end
				table.insert(connectors, { prereq = pid, parts = parts })
			end
		end
	end

	-- nodes
	local nodes: { [string]: any } = {}
	local selectTech: (id: string, scroll: boolean) -> ()

	for _, tech in cfg.list do
		local p = pos[tech.id]
		local btn = Instance.new("TextButton")
		btn.Name = "Node_" .. tech.id
		btn.AutoButtonColor = false
		btn.Text = ""
		btn.BackgroundColor3 = C.paperLight
		btn.BorderSizePixel = 0
		btn.Size = UDim2.fromOffset(NODE_W, NODE_H)
		btn.Position = UDim2.fromOffset(p.X, p.Y)
		btn.ZIndex = 3
		btn:SetAttribute("HintId", "Research.Node." .. tech.id)
		Kit.corner(btn, Theme.Radius.md)
		Kit.selectable(btn)
		local stroke = Instance.new("UIStroke")
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Thickness = 1.5
		stroke.Color = C.paperEdge
		stroke.Parent = btn

		local title = Kit.text(`{tech.icon} {tech.name}`, "label")
		title.Size = UDim2.new(1, -12, 0, 22)
		title.Position = UDim2.fromOffset(6, 5)
		title.ZIndex = 4
		title.Parent = btn
		local status = Kit.text("", "caption", { color = C.inkSoft })
		status.Size = UDim2.new(1, -12, 0, 18)
		status.Position = UDim2.fromOffset(6, 28)
		status.ZIndex = 4
		status.Parent = btn

		local track = Instance.new("Frame")
		track.Name = "Progress"
		track.BorderSizePixel = 0
		track.BackgroundColor3 = C.paperDeep
		track.Size = UDim2.new(1, -12, 0, 5)
		track.Position = UDim2.new(0, 6, 1, -10)
		track.ZIndex = 4
		track.Visible = false
		Kit.corner(track, 3)
		track.Parent = btn
		local fill = Instance.new("Frame")
		fill.BorderSizePixel = 0
		fill.BackgroundColor3 = C.gold
		fill.Size = UDim2.fromScale(0, 1)
		fill.ZIndex = 5
		Kit.corner(fill, 3)
		fill.Parent = track

		local techId = tech.id
		maid:add(btn.Activated:Connect(function()
			app.Sound.play("ui.click")
			selectTech(techId, false)
		end))
		btn.Parent = canvas
		nodes[tech.id] = { button = btn, stroke = stroke, title = title, status = status, track = track, fill = fill, last = "" }
	end

	------------------------------------------------------------------------------------ side panel
	local side = Kit.ScrollList({ parent = root, size = UDim2.new(0, panelW, 1, 0), position = UDim2.new(1, -panelW, 0, 0),
		gap = Theme.Space.sm, name = "Side" })
	maid:add(side)

	-- status block
	local statusPanel = Kit.Panel({ tone = "paper", elevation = 1, layout = "vertical", gap = Theme.Space.xs,
		padding = Theme.Space.sm, autoSize = "y", name = "Status" })
	statusPanel.instance.Size = UDim2.new(1, 0, 0, 0)
	local statusLine = Kit.text("", "bodyStrong", { autoSize = "y" })
	statusLine.LayoutOrder = 1
	statusLine.Parent = statusPanel.content
	local statusSub = Kit.text("", "caption", { autoSize = "y", color = C.inkSoft })
	statusSub.LayoutOrder = 2
	statusSub.Parent = statusPanel.content
	local doneBar = Kit.ProgressBar({ value = 0, height = 6, parent = statusPanel, layoutOrder = 3, color = C.green })
	local bonusText = Kit.text("", "caption", { autoSize = "y", color = C.ink })
	bonusText.LayoutOrder = 4
	bonusText.Parent = statusPanel.content

	-- detail block
	local detail = Kit.Card({ title = "", subtitle = "", icon = "🔬", name = "Detail", elevation = 1 })
	local detailPill = Kit.Pill({ text = "", small = true, parent = detail.trailing })
	local detailDesc = Kit.text("", "caption", { autoSize = "y", color = C.inkSoft })
	detailDesc.LayoutOrder = 1
	detailDesc.Parent = detail.content
	local detailEffects = Kit.text("", "caption", { autoSize = "y", rich = true, color = C.ink })
	detailEffects.LayoutOrder = 2
	detailEffects.Parent = detail.content
	local detailCost = Kit.text("", "caption", { autoSize = "y", color = C.ink })
	detailCost.LayoutOrder = 3
	detailCost.Parent = detail.content
	local detailPrereq = Kit.text("", "caption", { autoSize = "y", rich = true, color = C.ink })
	detailPrereq.LayoutOrder = 4
	detailPrereq.Parent = detail.content
	local detailReq = Kit.text("", "caption", { autoSize = "y", color = C.vermilion })
	detailReq.LayoutOrder = 5
	detailReq.Parent = detail.content
	local startBtn = Kit.Button({ text = "Queue research", icon = "🔬", subText = "", hint = "Research.Start",
		size = UDim2.new(1, 0, 0, 48), parent = detail, layoutOrder = 6,
		onActivated = function()
			local id = selected
			if id == nil then
				return
			end
			local ok, result = app.Net.command("Research.Start", { techId = id }, { errors = ERRORS })
			if ok then
				app.Sound.play("research.start")
				local position = if type(result) == "table" and type(result.position) == "number" then result.position else nil
				app.Toasts.show(`🔬 {techName(app, id)} queued{if position then ` (#{position})` else ""}`, "success")
			end
		end })

	local startSub = ""
	local startSig = ""

	local queueHeader = Kit.text("Queue", "title")
	queueHeader.Size = UDim2.new(1, 0, 0, 26)
	queueHeader:SetAttribute("HintId", "Research.Queue")

	local function prioritize(id: string)
		local ok = app.Net.command("Research.Prioritize", { techId = id }, { errors = ERRORS })
		if ok then
			app.Toasts.show(`⏫ {techName(app, id)} moved to the front`, "success")
		end
	end

	local function cancel(id: string)
		local state = app.State.get()
		if state == nil or type(state.research) ~= "table" then
			return
		end
		local d = state.derived.research
		local refund, started = 0, false
		for _, q in d.queue or {} do
			if q.id == id then
				refund = q.refund or 0
				started = (q.progress or 0) > 0
			end
		end
		local deps = dependantsInQueue(cfg, state.research.queue or {}, id)
		local depNames: { string } = {}
		local depRefund = 0
		for _, dep in deps do
			table.insert(depNames, techName(app, dep))
			for _, q in d.queue or {} do
				if q.id == dep then
					depRefund += q.refund or 0
				end
			end
		end
		local body = `You get {app.Format.yen(refund)} back ({if started then "50% — it has already started" else "the full price — it has not started"}).`
		if #deps > 0 then
			body ..= `\n\nThese queued projects depend on it and are cancelled too: {table.concat(depNames, ", ")} `
				.. `(refund {app.Format.yen(depRefund)}).`
		end
		local confirmed = Kit.confirm({
			title = `Cancel {techName(app, id)}?`,
			icon = "❌",
			body = body,
			confirmText = "Cancel research",
			cancelText = "Keep it",
			danger = true,
		})
		if not confirmed then
			return
		end
		local ok, result = app.Net.command("Research.Cancel", { techId = id }, { errors = ERRORS })
		if ok then
			local got = if type(result) == "table" and type(result.refund) == "number" then result.refund else refund
			app.Toasts.show(`Research cancelled — {app.Format.yen(got)} refunded`, "info")
		end
	end

	local function createQueueRow(item: any): any
		local row: any = { last = {} }
		local card = Kit.Card({ icon = "", title = "", subtitle = "", padding = Theme.Space.sm, name = "Queue_" .. item.id,
			onActivated = function()
				selectTech(item.id, true)
			end })
		row.card = card
		row.instance = card.instance
		row.bar = Kit.ProgressBar({ value = 0, height = 8, parent = card, layoutOrder = 1 })
		local actions = Kit.frame({ size = UDim2.new(1, 0, 0, 44), layoutOrder = 2 })
		Kit.list(actions, "horizontal", Theme.Space.xs, "end", "center")
		actions.Parent = card.content
		row.up = Kit.Button({ text = "First", icon = "⏫", variant = "secondary", sizeName = "sm", parent = actions, layoutOrder = 1,
			tooltip = "Move to the front of the queue",
			onActivated = function()
				prioritize(item.id)
			end })
		row.cancel = Kit.Button({ text = "Cancel", variant = "danger", sizeName = "sm", parent = actions, layoutOrder = 2,
			onActivated = function()
				cancel(item.id)
			end })
		row.destroy = function()
			row.up.destroy()
			row.cancel.destroy()
			row.bar.destroy()
			card.destroy()
		end
		return row
	end

	local function updateQueueRow(row: any, item: any)
		local q = item.q
		row.card.setIcon(q.icon or "🔬")
		row.card.setTitle(`#{q.position} {q.name}`)
		local sub: string
		if q.active then
			sub = `Researching · {app.Format.duration(q.eta or 0)} left`
		elseif q.blocked then
			sub = "Waiting for its prerequisite to finish"
		else
			sub = "Waiting for a free research slot"
		end
		row.card.setSubtitle(sub)
		row.card.setAccent(if q.active then C.gold elseif q.blocked then C.inkFaint else C.indigo)
		row.bar.setValue(q.pct or 0)
		row.bar.setText(app.Format.percent(q.pct or 0, 0))
		local showUp = (q.position or 1) > 1
		if row.last.up ~= showUp then
			row.last.up = showUp
			row.up.instance.Visible = showUp
		end
	end

	------------------------------------------------------------------------------------ updates
	local function nodeState(t: any): (Color3, Color3, string)
		if t.status == "done" then
			return C.greenTint, C.green, "done"
		elseif t.status == "queued" then
			return C.goldTint, C.gold, "queued"
		elseif t.status == "available" then
			return C.paperLight, C.indigo, "available"
		end
		return C.paperDeep, C.paperEdge, "locked"
	end

	local function refreshTree(state: any)
		local d = state.derived.research
		local queueById: { [string]: any } = {}
		for _, q in d.queue or {} do
			queueById[q.id] = q
		end
		local yen = Wallet.balance(state)
		for id, node in nodes do
			local t = d.techs[id]
			if t then
				local bg, strokeColor, kind = nodeState(t)
				local q = queueById[id]
				local text: string
				if kind == "done" then
					text = "✅ Researched"
				elseif kind == "queued" and q then
					if q.active then
						text = `⏳ {app.Format.percent(q.pct or 0, 0)} · {app.Format.duration(q.eta or 0)}`
					elseif q.blocked then
						text = `In queue #{q.position} · waiting`
					else
						text = `In queue #{q.position}`
					end
				elseif kind == "available" then
					local costText = app.Format.yen(t.cost)
					text = `{costText} · {app.Format.duration(t.effDuration or t.duration)}`
					if yen < t.cost then
						text = "💰 " .. text
					end
				else
					text = "🔒 Locked"
				end
				local isSel = selected == id
				local sig = `{kind}|{text}|{isSel}|{if q then q.pct else -1}`
				if node.last ~= sig then
					node.last = sig
					node.button.BackgroundColor3 = bg
					node.stroke.Color = if isSel then C.focus else strokeColor
					node.stroke.Thickness = if isSel then 3 else 1.5
					node.title.TextColor3 = if kind == "locked" then C.inkMuted else C.ink
					node.status.Text = text
					node.status.TextColor3 = if kind == "available" and yen < t.cost then C.vermilion else C.inkSoft
					node.track.Visible = q ~= nil
					if q then
						node.fill.Size = UDim2.fromScale(math.clamp(q.pct or 0, 0, 1), 1)
					end
				end
			end
		end
		for _, conn in connectors do
			local pt = d.techs[conn.prereq]
			local color = if pt and pt.status == "done" then C.green elseif pt and pt.status == "queued" then C.gold else C.inkFaint
			for _, part in conn.parts do
				if part.BackgroundColor3 ~= color then
					part.BackgroundColor3 = color
				end
			end
		end
	end

	local function refreshDetail(state: any)
		local d = state.derived.research
		local id = selected
		local tech = if id then cfg.byId[id] else nil
		local t = if id then d.techs[id] else nil
		if tech == nil or t == nil then
			detail.setTitle("Pick a technology")
			detail.setSubtitle("Tap any node in the tree to see what it does.")
			detailDesc.Text = ""
			detailEffects.Text = ""
			detailCost.Text = ""
			detailPrereq.Text = ""
			detailReq.Text = ""
			if startSig ~= "none" then
				startSig = "none"
				startBtn.setDisabled(true, "Pick a technology first")
			end
			return
		end
		local branch = cfg.branchById and cfg.branchById[tech.branch]
		detail.setIcon(tech.icon)
		detail.setTitle(tech.name)
		detail.setSubtitle(`{if branch then branch.name else tech.branch} · Tier {tech.tier}`)
		detailDesc.Text = tech.desc or ""
		local green = "#" .. C.green:ToHex()
		local effects: { string } = {}
		for _, e in t.effects or {} do
			table.insert(effects, `<font color="{green}"><b>{e}</b></font>`)
		end
		-- Unlock flags as readable lines (G5 round C): derived `unlockEffects` first, else the config's
		-- `unlockText[flag]` / `unlockTextFor(flag)`; the raw flag id is never shown.
		local unlockLines: { string } = {}
		if type(t.unlockEffects) == "table" and #t.unlockEffects > 0 then
			for _, line in t.unlockEffects do
				if type(line) == "string" and line ~= "" then
					table.insert(unlockLines, line)
				end
			end
		else
			for _, flag in tech.unlocks or {} do
				local text = (type(tech.unlockText) == "table" and tech.unlockText[flag])
					or (type(cfg.unlockTextFor) == "function" and cfg.unlockTextFor(flag))
					or "A new feature"
				table.insert(unlockLines, text)
			end
		end
		for _, line in unlockLines do
			local safe = string.gsub(string.gsub(string.gsub(line, "&", "&amp;"), "<", "&lt;"), ">", "&gt;")
			table.insert(effects, `🔓 {safe}`)
		end
		detailEffects.Text = if #effects > 0 then "Gives: " .. table.concat(effects, " · ") else ""
		local speedText = if (d.speed or 1) ~= 1 then ` (research speed ×{trim(d.speed or 1)})` else ""
		detailCost.Text = `Cost {app.Format.yen(t.cost)} · Takes {app.Format.duration(t.effDuration or t.duration)}{speedText}`

		local prereqs: { string } = {}
		for _, pid in tech.prereqs or {} do
			local pt = d.techs[pid]
			local mark = if pt and pt.status == "done" then "✅" elseif pt and pt.status == "queued" then "⏳" else "❌"
			table.insert(prereqs, `{mark} {techName(app, pid)}`)
		end
		detailPrereq.Text = if #prereqs > 0 then "Needs: " .. table.concat(prereqs, "  ") else "No prerequisites."

		local reasons: { string } = {}
		for _, m in t.missing or {} do
			table.insert(reasons, needText(app, state, m))
		end
		detailReq.Text = if #reasons > 0 then "🔒 " .. table.concat(reasons, " · ") else ""
		detailReq.Visible = #reasons > 0

		local pillText, pillTone
		if t.status == "done" then
			pillText, pillTone = "Done", "success"
		elseif t.status == "queued" then
			pillText, pillTone = "Queued", "gold"
		elseif t.status == "available" then
			pillText, pillTone = "Available", "info"
		else
			pillText, pillTone = "Locked", "neutral"
		end
		detailPill.setText(pillText)
		detailPill.setTone(pillTone)

		local reason: string? = nil
		if not d.unlocked then
			reason = "Build the Research Institute first"
		elseif t.status == "done" then
			reason = "Already researched"
		elseif t.status == "queued" then
			reason = "Already in the queue"
		elseif #reasons > 0 then
			reason = reasons[1]
		elseif d.queueFull then
			reason = `The queue is full ({d.queueMax}/{d.queueMax})`
		elseif not t.canAfford then
			reason = `Need {app.Format.yen(t.cost - Wallet.balance(state))} more`
		end
		local sub = app.Format.yen(t.cost)
		if startSub ~= sub then
			startSub = sub
			startBtn.setSubText(sub)
		end
		local sig = (if reason then "1" .. reason else "0")
		if startSig ~= sig then
			startSig = sig
			startBtn.setDisabled(reason ~= nil, reason)
		end
	end

	local function refreshStatus(state: any)
		local d = state.derived.research
		local active = 0
		for _, q in d.queue or {} do
			if q.active then
				active += 1
			end
		end
		statusLine.Text = `Slots {active}/{d.slots} active · Queue {#(d.queue or {})}/{d.queueMax}`
		statusSub.Text = `Speed ×{trim(d.speed or 1)} · {d.completed}/{d.total} researched. Paid up front; progress runs offline too.`
		doneBar.setValue((d.completed or 0) / math.max(1, d.total or 1))
		local fx = d.activeEffects or {}
		bonusText.Text = if #fx > 0 then "Researched bonuses: " .. table.concat(fx, " · ") else "No research finished yet."
	end

	local function keyOf(item: any): string
		return item.key
	end
	local function createSide(item: any): any
		if item.key == "_status" then
			return statusPanel
		elseif item.key == "_detail" then
			return detail
		elseif item.key == "_qhead" then
			return queueHeader
		elseif item.key == "_qempty" then
			local e = Kit.EmptyState({ icon = "📭", title = "Nothing queued", body = "Pick an available technology and queue it.", compact = true })
			return e
		end
		return createQueueRow(item)
	end
	local function updateSide(row: any, item: any)
		if item.q then
			updateQueueRow(row, item)
		end
	end

	local function firstAvailable(state: any): string?
		local d = state.derived.research
		local best: any = nil
		for _, tech in cfg.list do
			local t = d.techs[tech.id]
			if t and t.status == "available" then
				if best == nil or tech.tier < best.tier or (tech.tier == best.tier and (branchIndex[tech.branch] or 99) < (branchIndex[best.branch] or 99)) then
					best = tech
				end
			end
		end
		return if best then best.id else nil
	end

	local function render(state: any)
		local d = if type(state.derived) == "table" then state.derived.research else nil
		if type(d) ~= "table" or type(d.techs) ~= "table" then
			return
		end
		if selected == nil then
			selected = firstAvailable(state) or (if d.queue and d.queue[1] then d.queue[1].id else nil) or (cfg.list[1] and cfg.list[1].id)
		end
		refreshTree(state)
		refreshStatus(state)
		refreshDetail(state)
		local items: { any } = { { key = "_status" }, { key = "_detail" }, { key = "_qhead" } }
		if #(d.queue or {}) == 0 then
			table.insert(items, { key = "_qempty" })
		end
		for _, q in d.queue or {} do
			table.insert(items, { key = "q:" .. q.id, id = q.id, q = q })
		end
		side.setItems(items, keyOf, createSide, updateSide)
	end

	local function scrollToNode(id: string)
		local p = pos[id]
		if p == nil then
			return
		end
		local view = scroller.AbsoluteWindowSize
		local scale = if canvas.AbsoluteSize.X > 0 then canvas.AbsoluteSize.X / canvasW else 1
		local viewW, viewH = view.X / scale, view.Y / scale
		local tx = math.clamp(p.X + NODE_W / 2 - viewW / 2, 0, math.max(0, canvasW - viewW))
		local ty = math.clamp(p.Y + NODE_H / 2 - viewH / 2, 0, math.max(0, canvasH - viewH))
		scroller.CanvasPosition = Vector2.new(tx * scale, ty * scale)
	end

	selectTech = function(id: string, scroll: boolean)
		if cfg.byId[id] == nil then
			return
		end
		selected = id
		if scroll then
			scrollToNode(id)
		end
		local state = app.State.get()
		if alive and state then
			render(state)
		end
		side.scrollTo("_detail")
	end

	local function update(state: any, _changed: AppTypes.Slices?)
		render(state)
	end

	return {
		root = root,
		update = update,
		onOpen = function(params: any)
			if type(params) == "table" and type(params.techId) == "string" and cfg.byId[params.techId] then
				selected = params.techId
				task.defer(function()
					if alive and selected then
						scrollToNode(selected)
					end
				end)
			elseif selected then
				local id = selected
				task.defer(function()
					if alive then
						scrollToNode(id)
					end
				end)
			end
		end,
		defaultFocus = function(): GuiObject?
			local id = selected
			local node = if id then nodes[id] else nil
			return if node then node.button else nil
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
