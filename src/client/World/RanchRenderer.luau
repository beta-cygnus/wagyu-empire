--!strict
-- RanchRenderer (G13b): turns plot data into buildings and cows for all eight ranches.
--   Local plot: app.State (state.herd.cows, Facilities.level, sys.facilities) - patch latency only.
--   Other plots: the plot Summary attribute (PlotData) - G13a publish rate.
--   Buildings: BuildingKit at five visual tiers with a construction pop; cows: CowModels + CowAnimator.
--   Spawning is budgeted per frame; the first render of a plot is instant (no pops, no arrivals, no signals
--   of the "just happened" kind).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Core = Shared:WaitForChild("Core")
local Signal = require(Core:WaitForChild("Lib"):WaitForChild("Signal"))
local Unlocks = require(Core:WaitForChild("Unlocks"))
local Facilities = require(Core:WaitForChild("Systems"):WaitForChild("Facilities"))

local WorldCore = require(script.Parent.WorldCore)
local WorldTuning = require(script.Parent.WorldTuning)
local WorldMath = require(script.Parent.WorldMath)
local PlotData = require(script.Parent.PlotData)
local BuildingKit = require(script.Parent.BuildingKit)
local CowModels = require(script.Parent.CowModels)
local CowAnimator = require(script.Parent.CowAnimator)

type Agent = CowAnimator.Agent
type CowLook = CowModels.CowLook

export type CowRec = {
	key: string,
	cowId: string?,
	agent: Agent?, -- nil while the spawn job is pending
	look: CowLook,
	stage: string,
	pending: boolean,
}

export type BuildRec = {
	facilityId: string,
	model: Model?,
	level: number,
	tier: number, -- -1 nothing, 0 empty lot (local), 1..5 building; -2 not built yet
	label: string,
	want: number, -- tier requested by the latest reconcile (a build job may be pending)
	wantLevel: number,
}

export type PlotRec = {
	index: number,
	geo: PlotData.PlotGeometry,
	folder: Folder,
	buildings: Folder,
	cows: Folder,
	isLocal: boolean,
	ownerUserId: number,
	ownerName: string,
	cowRecs: { [string]: CowRec },
	buildRecs: { [string]: BuildRec },
	rendered: boolean,
	cowCount: number,
	extra: { [string]: any },
	anchors: { [string]: BasePart },
}

local RanchRenderer = {}
RanchRenderer.order = 20

RanchRenderer.cowAdded = Signal.new() -- (plot, key, rec, arrived: boolean) arrived = walked in now (not the first render)
RanchRenderer.cowRemoved = Signal.new() -- (plot, key, lastPosition: Vector3, cowId: string?)
RanchRenderer.cowFinished = Signal.new() -- (plot, key, cowId: string?)
RanchRenderer.buildingChanged = Signal.new() -- (plot, facilityId, model?, level, tier, prevTier, prevLevel)
RanchRenderer.plotChanged = Signal.new() -- (plot)
RanchRenderer.localCowsChanged = Signal.new() -- ()

local initialized = false
local plots: { [number]: PlotRec } = {}
local localIndex: number? = nil
local recentRemoved: { [string]: { pos: Vector3, t: number } } = {}

------------------------------------------------------------------------------------------------ job queue
type Job = { kind: string, fn: () -> () }
local jobs: { Job } = {}
local jobHead = 1

local function enqueue(kind: string, fn: () -> ())
	table.insert(jobs, { kind = kind, fn = fn })
end

local function runJobs()
	if jobHead > #jobs then
		if jobHead > 1 then
			table.clear(jobs)
			jobHead = 1
		end
		return
	end
	local cowBudget = WorldCore.pick(WorldTuning.SPAWN_PER_FRAME)
	local buildBudget = WorldTuning.BUILDINGS_PER_FRAME
	while jobHead <= #jobs and (cowBudget > 0 or buildBudget > 0) do
		local job = jobs[jobHead]
		if job.kind == "building" then
			if buildBudget <= 0 then
				break
			end
			buildBudget -= 1
		else
			if cowBudget <= 0 then
				break
			end
			cowBudget -= 1
		end
		jobHead += 1
		local ok, err = pcall(job.fn)
		if not ok then
			warn("[World] render job failed: " .. tostring(err))
		end
	end
end

------------------------------------------------------------------------------------------------ animations
type Anim = { t: number, dur: number, step: (k: number) -> (), done: (() -> ())? }
local anims: { Anim } = {}
local popsRunning = 0

local function animate(dur: number, step: (k: number) -> (), done: (() -> ())?)
	table.insert(anims, { t = 0, dur = dur, step = step, done = done })
end

local function runAnims(dt: number)
	local i = 1
	while i <= #anims do
		local a = anims[i]
		a.t += dt
		local k = math.clamp(a.t / a.dur, 0, 1)
		local ok, err = pcall(a.step, k)
		if not ok then
			warn("[World] animation failed: " .. tostring(err))
			k = 1
		end
		if k >= 1 then
			table.remove(anims, i)
			if a.done then
				pcall(a.done)
			end
		else
			i += 1
		end
	end
end

local function modelParts(model: Model): { BasePart }
	local list: { BasePart } = {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d.Name ~= "Hitbox" then
			table.insert(list, d)
		end
	end
	return list
end

-- Parts grow bottom-up with an overshoot (construction pop)
local function popIn(model: Model)
	local parts = modelParts(model)
	local base = model:GetPivot().Y
	local height = math.max(1, BuildingKit.heightOf(model))
	local sizes: { Vector3 } = {}
	local stagger: { number } = {}
	for i, p in parts do
		sizes[i] = p.Size
		stagger[i] = math.clamp((p.Position.Y - base) / height, 0, 1) * WorldTuning.POP_STAGGER
		p.Size = Vector3.new(0.05, 0.05, 0.05)
	end
	popsRunning += 1
	local total = WorldTuning.POP_DURATION
	local part = total - WorldTuning.POP_STAGGER
	animate(total, function(k: number)
		local t = k * total
		for i, p in parts do
			local local01 = math.clamp((t - stagger[i]) / part, 0, 1)
			local s = if k >= 1 then 1 else math.max(0.01, WorldMath.easeOutBack(local01))
			p.Size = sizes[i] * s
		end
	end, function()
		popsRunning -= 1
	end)
end

local function shrinkOut(model: Model, dur: number)
	local parts = modelParts(model)
	local sizes: { Vector3 } = {}
	for i, p in parts do
		sizes[i] = p.Size
	end
	animate(dur, function(k: number)
		local s = math.max(0.01, 1 - WorldMath.easeInOut(k))
		for i, p in parts do
			p.Size = Vector3.new(sizes[i].X, sizes[i].Y * s, sizes[i].Z)
		end
	end, function()
		model:Destroy()
	end)
end

local function pulse(model: Model)
	local parts = modelParts(model)
	local sizes: { Vector3 } = {}
	for i, p in parts do
		sizes[i] = p.Size
	end
	animate(0.25, function(k: number)
		local s = if k >= 1 then 1 else 1 + 0.05 * math.sin(k * math.pi)
		for i, p in parts do
			p.Size = sizes[i] * s
		end
	end)
end

-- Collidable parts stay off while the local character stands inside a building that just appeared
type Deferred = { model: Model, center: Vector3, radius: number }
local deferred: { Deferred } = {}
local deferAt = 0

local function deferSolids(model: Model, pad: PlotData.Pad)
	local hrp = WorldCore.characterRoot()
	if hrp == nil then
		return
	end
	local rel = pad.cframe:PointToObjectSpace(hrp.Position)
	if math.abs(rel.X) <= pad.size.X / 2 + 2 and math.abs(rel.Z) <= pad.size.Y / 2 + 2 then
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") and d.Name == "Solid" then
				d.CanCollide = false
			end
		end
		table.insert(deferred, { model = model, center = pad.cframe.Position, radius = math.max(pad.size.X, pad.size.Y) / 2 + 3 })
	end
end

local function checkDeferred()
	if #deferred == 0 then
		return
	end
	local hrp = WorldCore.characterRoot()
	local i = 1
	while i <= #deferred do
		local d = deferred[i]
		local outside = hrp == nil or (Vector3.new(hrp.Position.X, 0, hrp.Position.Z) - Vector3.new(d.center.X, 0, d.center.Z)).Magnitude > d.radius
		if d.model.Parent == nil or outside then
			if d.model.Parent ~= nil then
				for _, p in d.model:GetDescendants() do
					if p:IsA("BasePart") and p.Name == "Solid" then
						p.CanCollide = true
					end
				end
			end
			table.remove(deferred, i)
		else
			i += 1
		end
	end
end

------------------------------------------------------------------------------------------------ plots
local function plotRec(index: number): PlotRec?
	local existing = plots[index]
	if existing then
		return existing
	end
	local geo = PlotData.geometry(index)
	if geo == nil then
		return nil
	end
	local folder = Instance.new("Folder")
	folder.Name = "Plot" .. tostring(index)
	folder:SetAttribute("PlotIndex", index)
	folder:SetAttribute("OwnerUserId", 0)
	folder:SetAttribute("IsLocal", false)
	folder:SetAttribute("CowCount", 0)
	local buildings = Instance.new("Folder")
	buildings.Name = "Buildings"
	buildings.Parent = folder
	local cows = Instance.new("Folder")
	cows.Name = "Cows"
	cows.Parent = folder
	folder.Parent = WorldCore.folder("Plots")
	local rec: PlotRec = {
		index = index,
		geo = geo,
		folder = folder,
		buildings = buildings,
		cows = cows,
		isLocal = false,
		ownerUserId = 0,
		ownerName = "",
		cowRecs = {},
		buildRecs = {},
		rendered = false,
		cowCount = 0,
		extra = {},
		anchors = {},
	}
	plots[index] = rec
	return rec
end

local function boundsOf(rec: PlotRec): CowAnimator.Bounds
	local p = rec.geo.pasture
	return { cf = p.cframe, hx = p.size.X / 2, hz = p.size.Y / 2 }
end

local function cameraDistance(pos: Vector3): number
	return (WorldCore.cameraPosition() - pos).Magnitude
end

------------------------------------------------------------------------------------------------ cows
local function updateHints()
	local idx = localIndex
	local rec = if idx then plots[idx] else nil
	if rec == nil then
		WorldCore.setHint(WorldTuning.HINT.Cow, nil)
		WorldCore.setHint(WorldTuning.HINT.CowReady, nil)
		return
	end
	local state = WorldCore.state()
	local cows = if state and type(state.herd) == "table" then state.herd.cows else nil
	local ids: { string } = {}
	for key, cr in rec.cowRecs do
		if cr.agent ~= nil and cr.cowId then
			table.insert(ids, key)
		end
	end
	table.sort(ids, WorldMath.idLess)
	local careable, ready = WorldMath.hintCows(ids, cows)
	local function carrier(id: string?): Instance?
		if id == nil then
			return nil
		end
		local cr = rec.cowRecs[id]
		local agent = if cr then cr.agent else nil
		return if agent then agent.cow.hitbox else nil
	end
	WorldCore.setHint(WorldTuning.HINT.Cow, carrier(careable))
	WorldCore.setHint(WorldTuning.HINT.CowReady, carrier(ready))
	WorldCore.fire(RanchRenderer.localCowsChanged)
end

local function spawnCow(rec: PlotRec, cr: CowRec, animate: boolean)
	if rec.cowRecs[cr.key] ~= cr or not cr.pending then
		return
	end
	cr.pending = false
	local handle = CowModels.acquire(cr.look, WorldCore.quality().detail)
	local model = handle.model
	model.Name = cr.key
	model:SetAttribute("CowKey", cr.key)
	model:SetAttribute("CowId", cr.cowId)
	model:SetAttribute("Stage", cr.stage)
	model:SetAttribute("Own", rec.isLocal)
	handle.hitbox.CanQuery = rec.isLocal
	handle.hitbox:SetAttribute("CowId", if rec.isLocal then cr.cowId else nil)
	local arrive = animate and cameraDistance(rec.geo.gate) < WorldTuning.POP_DISTANCE
	cr.agent = CowAnimator.add(handle, rec.index, cr.key, {
		bounds = boundsOf(rec),
		folder = rec.cows,
		seed = WorldMath.hash(cr.key .. ":" .. tostring(rec.index)),
		spawnAt = if animate then rec.geo.gate else nil,
		arrive = arrive,
		mood = cr.look.mood,
		finished = cr.look.finished == true,
	})
	WorldCore.fire(RanchRenderer.cowAdded, rec.index, cr.key, cr, animate)
	if rec.isLocal then
		updateHints()
	end
end

local function removeCow(rec: PlotRec, key: string, animate: boolean)
	local cr = rec.cowRecs[key]
	if cr == nil then
		return
	end
	rec.cowRecs[key] = nil
	local agent = cr.agent
	if agent == nil then
		return
	end
	local pos = CowAnimator.positionOf(agent)
	if cr.cowId then
		recentRemoved[cr.cowId] = { pos = pos, t = os.clock() }
	end
	CowAnimator.remove(agent, animate, function()
		CowModels.release(agent.cow)
	end)
	if animate then
		WorldCore.fire(RanchRenderer.cowRemoved, rec.index, key, pos, cr.cowId)
	end
end

type Desired = { key: string, cowId: string?, look: CowLook, stage: string }

local function reconcileCows(rec: PlotRec, desired: { Desired }, first: boolean)
	local wanted: { [string]: boolean } = {}
	for _, d in desired do
		wanted[d.key] = true
	end
	for key in rec.cowRecs do
		if not wanted[key] then
			removeCow(rec, key, not first)
		end
	end
	local detail = WorldCore.quality().detail
	for _, d in desired do
		local cr = rec.cowRecs[d.key]
		if cr == nil then
			local newRec: CowRec = { key = d.key, cowId = d.cowId, agent = nil, look = d.look, stage = d.stage, pending = true }
			rec.cowRecs[d.key] = newRec
			local animateIt = not first
			enqueue("cow", function()
				spawnCow(rec, newRec, animateIt)
			end)
		else
			local wasFinished = cr.look.finished == true
			if CowModels.differs(cr.look, d.look) then
				cr.look = d.look
				local agent = cr.agent
				if agent then
					CowModels.apply(agent.cow, d.look, detail)
					CowAnimator.refresh(agent)
				end
			else
				cr.look.mood = d.look.mood
			end
			cr.stage = d.stage
			local agent = cr.agent
			if agent then
				CowAnimator.setMood(agent, d.look.mood or "content", d.look.finished == true)
				agent.cow.model:SetAttribute("Stage", d.stage)
				if not wasFinished and d.look.finished == true and not first then
					CowAnimator.react(agent, "ready")
					WorldCore.fire(RanchRenderer.cowFinished, rec.index, d.key, cr.cowId)
				end
			end
		end
	end
end

------------------------------------------------------------------------------------------------ buildings
local function facilityEntry(id: string): any
	local config = WorldCore.config()
	if config and config.Facilities and type(config.Facilities.byId) == "table" then
		return config.Facilities.byId[id]
	end
	return nil
end

local function labelOf(id: string, level: number): (string, string)
	local entry = facilityEntry(id)
	if type(entry) ~= "table" then
		return id, "🏠"
	end
	local name = if type(entry.name) == "string" then entry.name else id
	if level >= 1 and type(entry.levels) == "table" then
		local lv = entry.levels[level]
		if type(lv) == "table" and type(lv.name) == "string" then
			name = lv.name
		end
	end
	return name, if type(entry.icon) == "string" then entry.icon else "🏠"
end

local function bareModel(id: string, pad: PlotData.Pad, own: boolean): Model
	local m = Instance.new("Model")
	m.Name = id
	local hitbox = WorldCore.part(Vector3.new(pad.size.X, 4, pad.size.Y), pad.cframe * CFrame.new(0, 2, 0), Color3.new(0, 0, 0), { name = "Hitbox", transparency = 1, query = own })
	hitbox.Parent = m
	m.PrimaryPart = hitbox
	m:SetAttribute("FacilityId", id)
	m:SetAttribute("Tier", -1)
	m:SetAttribute("Own", own)
	m:SetAttribute("Height", 4)
	return m
end

local function placeBuilding(rec: PlotRec, br: BuildRec, tier: number, level: number, first: boolean)
	local pad = rec.geo.pads[br.facilityId]
	if pad == nil then
		return
	end
	local prevTier = br.tier
	local prevLevel = br.level
	local label, icon = labelOf(br.facilityId, level)
	local old = br.model
	local model: Model? = nil
	if tier >= 0 then
		model = BuildingKit.build(br.facilityId, tier, pad.cframe, pad.size, {
			detail = WorldCore.quality().detail,
			own = rec.isLocal,
			label = label,
			icon = icon,
		})
	elseif rec.isLocal then
		model = bareModel(br.facilityId, pad, true)
	end
	local near = cameraDistance(pad.cframe.Position) < WorldTuning.POP_DISTANCE
	local animateIt = not first and near and not WorldCore.reducedMotion()
	if old then
		if animateIt then
			shrinkOut(old, if tier < prevTier then 0.3 else 0.12)
		else
			old:Destroy()
		end
	end
	if model then
		model:SetAttribute("Level", level)
		model.Parent = rec.buildings
		if animateIt and tier >= 0 and popsRunning < WorldTuning.POP_MAX_CONCURRENT then
			popIn(model)
		end
		if rec.isLocal and tier >= 1 then
			deferSolids(model, pad)
		end
		if rec.isLocal then
			WorldCore.setHint(WorldTuning.HINT.FacilityPrefix .. br.facilityId, model.PrimaryPart)
		end
	end
	br.model = model
	br.tier = tier
	br.level = level
	br.label = label
	if not first then
		WorldCore.fire(RanchRenderer.buildingChanged, rec.index, br.facilityId, model, level, tier, prevTier, prevLevel)
	end
end

local function reconcileBuildings(rec: PlotRec, levels: { [string]: number }, tiers: { [string]: number }, first: boolean)
	for _, id in rec.geo.padOrder do
		local level = levels[id] or 0
		local tier = tiers[id] or -1
		local br = rec.buildRecs[id]
		if br == nil then
			br = { facilityId = id, model = nil, level = -1, tier = -2, label = id, want = -2, wantLevel = -1 }
			rec.buildRecs[id] = br
		end
		local b = br :: BuildRec
		b.wantLevel = level
		if tier ~= b.want then
			-- queue one rebuild; the job reads the newest wanted tier / level when it runs
			local firstHere = first
			b.want = tier
			enqueue("building", function()
				if rec.buildRecs[id] == b and (b.want ~= b.tier or b.wantLevel ~= b.level) then
					placeBuilding(rec, b, b.want, b.wantLevel, firstHere)
				end
			end)
		elseif tier == b.tier and level ~= b.level then
			local prevLevel = b.level
			b.level = level
			if b.model then
				b.model:SetAttribute("Level", level)
				if not first then
					if not WorldCore.reducedMotion() and cameraDistance(b.model:GetPivot().Position) < WorldTuning.POP_DISTANCE then
						pulse(b.model)
					end
					WorldCore.fire(RanchRenderer.buildingChanged, rec.index, id, b.model, level, tier, tier, prevLevel)
				end
			end
		end
	end
end

------------------------------------------------------------------------------------------------ sources
local function clearPlot(rec: PlotRec)
	for key in rec.cowRecs do
		removeCow(rec, key, false)
	end
	for _, br in rec.buildRecs do
		if br.model then
			br.model:Destroy()
		end
	end
	table.clear(rec.buildRecs)
	for _, a in rec.anchors do
		a:Destroy()
	end
	table.clear(rec.anchors)
	rec.rendered = false
	rec.cowCount = 0
	rec.extra = {}
	rec.folder:SetAttribute("CowCount", 0)
end

local function ensureAnchors(rec: PlotRec)
	if rec.anchors.Pasture then
		return
	end
	local mk = function(name: string, pos: Vector3, hint: string)
		local p = WorldCore.part(Vector3.new(1, 1, 1), CFrame.new(pos + Vector3.new(0, 3, 0)), Color3.new(1, 1, 1), { name = name, transparency = 1 })
		p.Parent = rec.folder
		rec.anchors[name] = p
		WorldCore.setHint(hint, p)
	end
	mk("Pasture", rec.geo.pasture.cframe.Position, WorldTuning.HINT.Pasture)
	mk("Gate", rec.geo.gate, WorldTuning.HINT.Gate)
end

local function renderLocal()
	local idx = localIndex
	if idx == nil then
		return
	end
	local rec = plotRec(idx)
	local state = WorldCore.state()
	if rec == nil or state == nil then
		return
	end
	local config = WorldCore.config()
	local first = not rec.rendered
	rec.isLocal = true
	rec.folder:SetAttribute("IsLocal", true)
	local info = PlotData.owner(idx)
	rec.ownerUserId = if info then info.userId else Players.LocalPlayer.UserId
	rec.ownerName = if info then info.name else Players.LocalPlayer.DisplayName
	rec.folder:SetAttribute("OwnerUserId", rec.ownerUserId)
	ensureAnchors(rec)
	-- cows
	local cows = if type(state.herd) == "table" then state.herd.cows else nil
	local ids = WorldMath.localCowIds(cows, WorldTuning.MAX_COWS_LOCAL)
	local desired: { Desired } = {}
	for _, id in ids do
		local cow = (cows :: any)[id]
		table.insert(desired, { key = id, cowId = id, look = CowModels.lookFromCow(cow, config), stage = tostring(cow.stage) })
	end
	local count = 0
	if type(cows) == "table" then
		for _ in cows do
			count += 1
		end
	end
	rec.cowCount = count
	rec.folder:SetAttribute("CowCount", count)
	reconcileCows(rec, desired, first)
	-- buildings
	local levels: { [string]: number } = {}
	local tiers: { [string]: number } = {}
	local open = Unlocks.has(state, "sys.facilities")
	for _, id in rec.geo.padOrder do
		local okL, level = pcall(Facilities.level, state, id)
		local lv = if okL and type(level) == "number" then level else 0
		levels[id] = lv
		local okM, maxLevel = pcall(Facilities.maxLevel, config, id)
		local tier = WorldMath.tierOf(lv, if okM then maxLevel else nil, WorldTuning.TIER_THRESHOLDS_FALLBACK)
		if tier == 0 then
			tier = if open then 0 else -1
		end
		tiers[id] = tier
	end
	reconcileBuildings(rec, levels, tiers, first)
	rec.rendered = true
	updateHints()
	WorldCore.fire(RanchRenderer.plotChanged, idx)
end

local function renderOther(index: number)
	if index == localIndex then
		return
	end
	local rec = plotRec(index)
	if rec == nil then
		return
	end
	local info = PlotData.owner(index)
	if info == nil then
		if rec.ownerUserId ~= 0 or rec.rendered then
			clearPlot(rec)
			rec.ownerUserId = 0
			rec.ownerName = ""
			rec.folder:SetAttribute("OwnerUserId", 0)
			WorldCore.fire(RanchRenderer.plotChanged, index)
		end
		return
	end
	if rec.ownerUserId ~= info.userId and rec.rendered then
		clearPlot(rec) -- a different player took the plot: start fresh
	end
	rec.isLocal = false
	rec.folder:SetAttribute("IsLocal", false)
	rec.ownerUserId = info.userId
	rec.ownerName = info.name
	rec.folder:SetAttribute("OwnerUserId", info.userId)
	local summary = info.summary
	if summary == nil then
		return
	end
	local first = not rec.rendered
	local cap = WorldCore.pick(WorldTuning.MAX_COWS_OTHER)
	local desired: { Desired } = {}
	if type(summary.cows) == "table" then
		for i, entry in summary.cows do
			if i > cap then
				break
			end
			if type(entry) == "table" then
				local key = if type(entry.id) == "string" and entry.id ~= "" then entry.id else "i" .. tostring(i)
				table.insert(desired, { key = key, cowId = nil, look = CowModels.lookFromSummary(entry), stage = tostring(entry.stage) })
			end
		end
	end
	rec.cowCount = if type(summary.cowCount) == "number" then summary.cowCount else #desired
	rec.folder:SetAttribute("CowCount", rec.cowCount)
	rec.extra = {
		repTier = summary.repTier,
		legacy = summary.legacy,
		vip = summary.vip,
		founder = summary.founder,
	}
	reconcileCows(rec, desired, first)
	local levels: { [string]: number } = {}
	local tiers: { [string]: number } = {}
	for _, id in rec.geo.padOrder do
		local lv = if type(summary.facilities) == "table" and type(summary.facilities[id]) == "number" then summary.facilities[id] else 0
		levels[id] = lv
		local vt = if type(summary.tiers) == "table" then summary.tiers[id] else nil
		if lv <= 0 then
			tiers[id] = -1
		elseif type(vt) == "number" then
			tiers[id] = math.clamp(math.floor(vt) + 1, 1, 5)
		else
			tiers[id] = WorldMath.tierOf(lv, nil, WorldTuning.TIER_THRESHOLDS_FALLBACK)
		end
	end
	reconcileBuildings(rec, levels, tiers, first)
	rec.rendered = true
	WorldCore.fire(RanchRenderer.plotChanged, index)
end

local function setLocal(newIndex: number?)
	if newIndex == localIndex then
		return
	end
	local old = localIndex
	localIndex = newIndex
	if old then
		local rec = plots[old]
		if rec then
			clearPlot(rec)
			rec.isLocal = false
			rec.folder:SetAttribute("IsLocal", false)
			for _, hintKey in { WorldTuning.HINT.Pasture, WorldTuning.HINT.Gate } do
				WorldCore.setHint(hintKey, nil)
			end
		end
		renderOther(old)
	end
	if newIndex then
		local rec = plots[newIndex]
		if rec and rec.rendered then
			clearPlot(rec) -- was drawn from its Summary; redraw from the state
		end
		renderLocal()
	else
		updateHints()
	end
end

local function rebuildAll()
	for _, rec in plots do
		for _, br in rec.buildRecs do
			br.want = -2 -- forces a rebuild at the new detail
		end
		local detail = WorldCore.quality().detail
		for _, cr in rec.cowRecs do
			local agent = cr.agent
			if agent and agent.cow.detail ~= detail then
				CowModels.apply(agent.cow, cr.look, detail)
				CowAnimator.refresh(agent)
			end
		end
	end
	if localIndex then
		local rec = plots[localIndex :: number]
		if rec then
			rec.rendered = false
		end
		renderLocal()
	end
	for i in plots do
		if i ~= localIndex then
			local rec = plots[i]
			rec.rendered = false
			renderOther(i)
		end
	end
end

------------------------------------------------------------------------------------------------ public
function RanchRenderer.localIndex(): number?
	return localIndex
end

function RanchRenderer.plot(index: number): PlotRec?
	return plots[index]
end

function RanchRenderer.plots(): { [number]: PlotRec }
	return plots
end

function RanchRenderer.getBuilding(index: number?, facilityId: string): Model?
	local i = index or localIndex
	if i == nil then
		return nil
	end
	local rec = plots[i :: number]
	if rec == nil then
		return nil
	end
	local br = rec.buildRecs[facilityId]
	return if br then br.model else nil
end

function RanchRenderer.buildingLevel(index: number?, facilityId: string): number
	local i = index or localIndex
	local rec = if i then plots[i :: number] else nil
	local br = if rec then rec.buildRecs[facilityId] else nil
	return if br then math.max(0, br.level) else 0
end

-- World point above a building's roof (or the pad centre when nothing stands there)
function RanchRenderer.buildingTop(index: number?, facilityId: string): Vector3?
	local i = index or localIndex
	if i == nil then
		return nil
	end
	local rec = plots[i :: number]
	if rec == nil then
		return nil
	end
	local pad = rec.geo.pads[facilityId]
	if pad == nil then
		return nil
	end
	local model = RanchRenderer.getBuilding(i, facilityId)
	local h = if model then BuildingKit.heightOf(model) else 2
	return pad.cframe.Position + Vector3.new(0, h + 1.5, 0)
end

-- Local cow by state id
function RanchRenderer.localCow(cowId: string): CowRec?
	local i = localIndex
	if i == nil then
		return nil
	end
	local rec = plots[i]
	return if rec then rec.cowRecs[cowId] else nil
end

function RanchRenderer.localAgent(cowId: string): Agent?
	local cr = RanchRenderer.localCow(cowId)
	local agent = if cr then cr.agent else nil
	if agent and CowAnimator.isAlive(agent) then
		return agent
	end
	return nil
end

-- Last known position of a local cow that left the pasture within `maxAge` seconds
function RanchRenderer.recentPosition(cowId: string, maxAge: number): Vector3?
	local r = recentRemoved[cowId]
	if r and os.clock() - r.t <= maxAge then
		return r.pos
	end
	return nil
end

function RanchRenderer.pastureCenter(index: number?): Vector3?
	local i = index or localIndex
	local geo = if i then PlotData.geometry(i :: number) else nil
	return if geo then geo.pasture.cframe.Position else nil
end

function RanchRenderer.buildingCount(): number
	local n = 0
	for _, rec in plots do
		for _, br in rec.buildRecs do
			if br.model then
				n += 1
			end
		end
	end
	return n
end

function RanchRenderer.init(app: any)
	if initialized then
		return
	end
	initialized = true
	WorldCore.init(app)
	PlotData.init(app)
	CowModels.init(app)
	CowAnimator.init(app)
	if not PlotData.isReady() then
		return
	end
	for i = 1, PlotData.count() do
		plotRec(i)
	end
	RunService.Heartbeat:Connect(function(dt: number)
		runJobs()
		runAnims(dt)
		local now = os.clock()
		if now >= deferAt then
			deferAt = now + 0.5
			checkDeferred()
			for id, r in recentRemoved do
				if now - r.t > 10 then
					recentRemoved[id] = nil
				end
			end
		end
	end)
	PlotData.changed:connect(function(index: number)
		if index == localIndex then
			local rec = plots[index]
			local info = PlotData.owner(index)
			if rec and info then
				rec.ownerName = info.name
			end
		else
			renderOther(index)
		end
	end)
	PlotData.localChanged:connect(function(index: number?)
		setLocal(index)
	end)
	local lastDetail = WorldCore.quality().detail
	WorldCore.qualityChanged:connect(function(q: any)
		if q.detail ~= lastDetail then
			lastDetail = q.detail
			rebuildAll()
		end
	end)
	pcall(function()
		app.State.observe({ "herd", "facilities", "unlocks" }, function()
			if localIndex then
				renderLocal()
			end
		end)
	end)
	for i = 1, PlotData.count() do
		if PlotData.owner(i) then
			renderOther(i)
		end
	end
	setLocal(PlotData.localIndex())
	WorldCore.root():SetAttribute("Ready", true)
end

return RanchRenderer
