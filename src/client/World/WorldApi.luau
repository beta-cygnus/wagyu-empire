--!strict
-- WorldApi (G13b): the ONE public surface of the client world for screens, the tutorial and the shell.
--   local WorldApi = require(script.Parent.Parent.Parent.World.WorldApi)        -- from src/client/UI/Screens/<X>
-- Contract: never yields, never throws; unknown ids / not-ready world return false, nil or {}.
-- Returned tables and instances are read-only. Signals are Core/Lib/Signal objects (:connect / :once).
-- See design/specs/G13b_WorldClient.md.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Core = Shared:WaitForChild("Core")
local Signal = require(Core:WaitForChild("Lib"):WaitForChild("Signal"))
local Facilities = require(Core:WaitForChild("Systems"):WaitForChild("Facilities"))

local WorldCore = require(script.Parent.WorldCore)
local WorldTuning = require(script.Parent.WorldTuning)
local WorldMath = require(script.Parent.WorldMath)
local PlotData = require(script.Parent.PlotData)
local BuildingKit = require(script.Parent.BuildingKit)
local CowModels = require(script.Parent.CowModels)
local CowAnimator = require(script.Parent.CowAnimator)
local RanchRenderer = require(script.Parent.RanchRenderer)
local Ambience = require(script.Parent.Ambience)
local Nameplates = require(script.Parent.Nameplates)
local Interactions = require(script.Parent.Interactions)
local CameraDirector = require(script.Parent.CameraDirector)

export type CowLook = CowModels.CowLook
export type FocusTarget = CameraDirector.FocusTarget
export type FocusOpts = CameraDirector.FocusOpts
export type FxTarget = Ambience.FxTarget
export type Interaction = Interactions.Interaction
export type Quality = WorldCore.Quality

export type CowView = { key: string, cowId: string?, look: CowLook, stage: string, own: boolean }
export type PlotView = {
	index: number,
	ownerUserId: number,
	ownerName: string,
	isLocal: boolean,
	facilities: { [string]: number }, -- facilityId -> level (missing = 0)
	cows: { [string]: CowView }, -- rendered animals by key (cowId on the local plot)
	cowCount: number, -- herd size reported by the source
	extra: { [string]: any }, -- other plots: repTier, legacy, vip, founder
}
export type PreviewOpts = {
	spin: number?, -- degrees per second, default 18 (0 with reduced motion)
	yaw: number?, -- starting yaw, default 35
	pitch: number?, -- camera elevation, default 12
	fit: boolean?, -- default true: camera fits the model; false: framed for a scale-1 adult (calves look small)
	silhouette: boolean?, -- cows only: all sumi ink (undiscovered breeds)
	pose: string?, -- cows only: "stand" | "graze"
}
export type CowPreview = { model: Model, update: (look: CowLook) -> (), setSilhouette: (on: boolean) -> (), destroy: () -> () }
export type FacilityPreview = { model: Model, update: (level: number) -> (), destroy: () -> () }
export type WorldStats = {
	cowsLive: number, cowsPooled: number, lod0: number, lod1: number, lod2: number, frozen: number, culled: number,
	buildings: number, frameMs: number, governor: number,
}

local WorldApi = {}
WorldApi.VERSION = 1
WorldApi.order = 90

WorldApi.plotChanged = Signal.new() -- (plotIndex: number, view: PlotView?)
WorldApi.focusChanged = CameraDirector.changed -- (target: FocusTarget?)
WorldApi.hintChanged = WorldCore.hintChanged -- (hintId: string, instance: Instance?)
WorldApi.interacted = Interactions.interacted -- (info: Interaction)
WorldApi.qualityChanged = WorldCore.qualityChanged -- (quality: Quality)

local initialized = false
local readyCallbacks: { () -> () } = {}
local ready = false

local function safe<T>(fallback: T, fn: () -> T): T
	local ok, r = pcall(fn)
	if ok then
		return r
	end
	warn("[WorldApi] " .. tostring(r))
	return fallback
end

------------------------------------------------------------------------------------------------ lifecycle
function WorldApi.isReady(): boolean
	return ready
end

function WorldApi.onReady(callback: () -> ())
	if type(callback) ~= "function" then
		return
	end
	if ready then
		task.spawn(callback)
	else
		table.insert(readyCallbacks, callback)
	end
end

------------------------------------------------------------------------------------------------ plots
local function viewOf(index: number): PlotView?
	local rec = RanchRenderer.plot(index)
	if rec == nil or rec.ownerUserId <= 0 then
		return nil
	end
	local facilities: { [string]: number } = {}
	for id, br in rec.buildRecs do
		facilities[id] = math.max(0, br.wantLevel)
	end
	local cows: { [string]: CowView } = {}
	for key, cr in rec.cowRecs do
		cows[key] = { key = key, cowId = cr.cowId, look = table.clone(cr.look), stage = cr.stage, own = rec.isLocal }
	end
	return {
		index = index,
		ownerUserId = rec.ownerUserId,
		ownerName = rec.ownerName,
		isLocal = rec.isLocal,
		facilities = facilities,
		cows = cows,
		cowCount = rec.cowCount,
		extra = table.clone(rec.extra),
	}
end

function WorldApi.getLocalPlotIndex(): number?
	return RanchRenderer.localIndex()
end

function WorldApi.getPlot(plotIndex: number): PlotView?
	if type(plotIndex) ~= "number" then
		return nil
	end
	return safe(nil, function()
		return viewOf(plotIndex)
	end)
end

function WorldApi.getPlots(): { PlotView }
	return safe({}, function()
		local list: { PlotView } = {}
		for i = 1, PlotData.count() do
			local v = viewOf(i)
			if v then
				table.insert(list, v)
			end
		end
		return list
	end)
end

function WorldApi.getPlotGeometry(plotIndex: number): PlotData.PlotGeometry?
	if type(plotIndex) ~= "number" then
		return nil
	end
	return PlotData.geometry(plotIndex)
end

------------------------------------------------------------------------------------------------ lookup
function WorldApi.getCowPart(cowId: string): BasePart?
	if type(cowId) ~= "string" then
		return nil
	end
	local agent = RanchRenderer.localAgent(cowId)
	return if agent then agent.cow.hitbox else nil
end

function WorldApi.getCowPosition(cowId: string): Vector3?
	if type(cowId) ~= "string" then
		return nil
	end
	local agent = RanchRenderer.localAgent(cowId)
	return if agent then CowAnimator.positionOf(agent) else nil
end

function WorldApi.getFacilityModel(facilityId: string, plotIndex: number?): Model?
	if type(facilityId) ~= "string" then
		return nil
	end
	return RanchRenderer.getBuilding(plotIndex, facilityId)
end

function WorldApi.getFacilityPart(facilityId: string, plotIndex: number?): BasePart?
	local m = WorldApi.getFacilityModel(facilityId, plotIndex)
	return if m then m.PrimaryPart else nil
end

-- Visual tier 0..5 of a facility level (0 = not built); = G5 Facilities.visualTier + 1 for built levels
function WorldApi.facilityTier(facilityId: string, level: number): number
	return safe(0, function()
		local ok, maxLevel = pcall(Facilities.maxLevel, WorldCore.config(), facilityId)
		return WorldMath.tierOf(level, if ok then maxLevel else nil, WorldTuning.TIER_THRESHOLDS_FALLBACK)
	end)
end

------------------------------------------------------------------------------------------------ camera
function WorldApi.focusCow(cowId: string, opts: FocusOpts?): boolean
	if type(cowId) ~= "string" then
		return false
	end
	return safe(false, function()
		return CameraDirector.focus({ kind = "cow", id = cowId }, opts)
	end)
end

function WorldApi.focusFacility(facilityId: string, opts: FocusOpts?, plotIndex: number?): boolean
	if type(facilityId) ~= "string" then
		return false
	end
	return safe(false, function()
		return CameraDirector.focus({ kind = "facility", id = facilityId, plotIndex = plotIndex }, opts)
	end)
end

function WorldApi.focusPlot(plotIndex: number, opts: FocusOpts?): boolean
	if type(plotIndex) ~= "number" then
		return false
	end
	return safe(false, function()
		return CameraDirector.focus({ kind = "plot", plotIndex = plotIndex }, opts)
	end)
end

function WorldApi.focusHint(hintId: string, opts: FocusOpts?): boolean
	if type(hintId) ~= "string" then
		return false
	end
	return safe(false, function()
		return CameraDirector.focus({ kind = "hint", id = hintId }, opts)
	end)
end

function WorldApi.focusPoint(position: Vector3, opts: FocusOpts?): boolean
	if typeof(position) ~= "Vector3" then
		return false
	end
	return safe(false, function()
		return CameraDirector.focus({ kind = "point", position = position }, opts)
	end)
end

function WorldApi.clearFocus(instant: boolean?)
	safe(nil, function()
		CameraDirector.clear(instant)
		return nil
	end)
end

function WorldApi.isFocused(): boolean
	return CameraDirector.isFocused()
end

function WorldApi.getFocus(): FocusTarget?
	return CameraDirector.current()
end

------------------------------------------------------------------------------------------------ selection
function WorldApi.setSelectedCow(cowId: string?)
	if cowId ~= nil and type(cowId) ~= "string" then
		return
	end
	safe(nil, function()
		Nameplates.setSelected(cowId)
		return nil
	end)
end

function WorldApi.getSelectedCow(): string?
	return Nameplates.getSelected()
end

------------------------------------------------------------------------------------------------ hints
function WorldApi.getHintTarget(hintId: string): Instance?
	if type(hintId) ~= "string" then
		return nil
	end
	return WorldCore.getHint(hintId)
end

function WorldApi.listHints(): { string }
	return WorldCore.listHints()
end

-- Bobbing arrow + ground ring over a World.* hint carrier (3-D carriers only). Returns remove().
function WorldApi.showBeacon(hintId: string, opts: { text: string?, color: Color3?, focus: boolean?, timeout: number? }?): () -> ()
	if type(hintId) ~= "string" then
		return function() end
	end
	return safe(function() end, function()
		local remove = Ambience.showBeacon(hintId, opts)
		if type(opts) == "table" and opts.focus then
			CameraDirector.focus({ kind = "hint", id = hintId }, { hold = 4 })
		end
		return remove
	end)
end

function WorldApi.clearBeacons()
	safe(nil, function()
		Ambience.clearBeacons()
		return nil
	end)
end

------------------------------------------------------------------------------------------------ fx
WorldApi.fx = {
	hearts = function(target: FxTarget, count: number?): boolean
		return safe(false, function()
			return Ambience.hearts(target, count)
		end)
	end,
	yen = function(target: FxTarget, amount: number): boolean
		return safe(false, function()
			return Ambience.yen(target, amount)
		end)
	end,
	text = function(target: FxTarget, text: string, kind: string?): boolean
		return safe(false, function()
			return Ambience.text(target, text, kind)
		end)
	end,
	sparkle = function(target: FxTarget, kind: string?): boolean
		return safe(false, function()
			return Ambience.sparkle(target, kind)
		end)
	end,
	celebrate = function(where: { plotIndex: number?, userId: number? }?, kind: string?): boolean
		return safe(false, function()
			return Ambience.celebrate(where, kind)
		end)
	end,
}

------------------------------------------------------------------------------------------------ previews
function WorldApi.cowLook(cow: any): CowLook
	return safe({ breedId = "" } :: CowLook, function()
		return CowModels.lookFromCow(cow, WorldCore.config())
	end)
end

function WorldApi.breedLook(breedId: string, stars: number?): CowLook
	return CowModels.breedLook(if type(breedId) == "string" then breedId else "", stars)
end

type Preview = { viewport: ViewportFrame, cam: Camera, model: Model, yaw: number, pitch: number, spin: number, dist: number, center: Vector3, alive: boolean }
local previews: { Preview } = {}
local previewConn: RBXScriptConnection? = nil

local function placeCamera(p: Preview)
	local yaw = math.rad(p.yaw)
	local pitch = math.rad(p.pitch)
	local dir = Vector3.new(math.sin(yaw) * math.cos(pitch), math.sin(pitch), -math.cos(yaw) * math.cos(pitch))
	p.cam.CFrame = CFrame.lookAt(p.center + dir * p.dist, p.center)
end

local function frame(p: Preview, fit: boolean)
	local cf, size = p.model:GetBoundingBox()
	local radius = if fit then size.Magnitude / 2 else math.max(size.Magnitude / 2, 4.7)
	p.center = if fit then cf.Position else Vector3.new(cf.Position.X, 2.45, cf.Position.Z)
	local fov = math.rad(p.cam.FieldOfView)
	p.dist = radius / math.sin(fov / 2) * 1.02
	placeCamera(p)
end

local function ensurePreviewLoop()
	if previewConn then
		return
	end
	previewConn = RunService.RenderStepped:Connect(function(dt: number)
		local i = 1
		while i <= #previews do
			local p = previews[i]
			if not p.alive or p.viewport.Parent == nil then
				table.remove(previews, i)
			else
				if p.spin ~= 0 and not WorldCore.reducedMotion() and p.viewport.Visible then
					p.yaw = (p.yaw + p.spin * dt) % 360
					placeCamera(p)
				end
				i += 1
			end
		end
		if #previews == 0 then
			local c = previewConn
			if c then
				c:Disconnect()
			end
			previewConn = nil
		end
	end)
end

local function setupViewport(viewport: ViewportFrame): Camera
	local cam = Instance.new("Camera")
	cam.FieldOfView = 40
	cam.Parent = viewport
	viewport.CurrentCamera = cam
	viewport.Ambient = Color3.fromRGB(170, 160, 150)
	viewport.LightColor = WorldCore.color("washi")
	viewport.LightDirection = Vector3.new(-1, -2, -1)
	return cam
end

function WorldApi.mountCowPreview(viewport: ViewportFrame, look: CowLook, opts: PreviewOpts?): CowPreview
	local o: PreviewOpts = if type(opts) == "table" then opts else {}
	local cam = setupViewport(viewport)
	local currentLook = if type(look) == "table" then look else { breedId = "" }
	local silhouette = o.silhouette == true
	local model = CowModels.buildStatic(currentLook, { pose = o.pose, silhouette = silhouette })
	model.Parent = viewport
	local p: Preview = {
		viewport = viewport,
		cam = cam,
		model = model,
		yaw = o.yaw or 35,
		pitch = o.pitch or 12,
		spin = if WorldCore.reducedMotion() then 0 else (o.spin or 18),
		dist = 10,
		center = Vector3.zero,
		alive = true,
	}
	local fit = o.fit ~= false
	frame(p, fit)
	table.insert(previews, p)
	ensurePreviewLoop()
	local handle: CowPreview
	local function rebuild()
		if not p.alive then
			return
		end
		p.model:Destroy()
		p.model = CowModels.buildStatic(currentLook, { pose = o.pose, silhouette = silhouette })
		p.model.Parent = viewport
		handle.model = p.model
		frame(p, fit)
	end
	handle = {
		model = model,
		update = function(newLook: CowLook)
			if type(newLook) == "table" then
				currentLook = newLook
				rebuild()
			end
		end,
		setSilhouette = function(on: boolean)
			if (on == true) ~= silhouette then
				silhouette = on == true
				rebuild()
			end
		end,
		destroy = function()
			if p.alive then
				p.alive = false
				p.model:Destroy()
				cam:Destroy()
			end
		end,
	}
	return handle
end

function WorldApi.mountFacilityPreview(viewport: ViewportFrame, facilityId: string, level: number, opts: PreviewOpts?): FacilityPreview
	local o: PreviewOpts = if type(opts) == "table" then opts else {}
	local cam = setupViewport(viewport)
	local config = WorldCore.config()
	local entry = if config and config.Facilities and type(config.Facilities.byId) == "table" then config.Facilities.byId[facilityId] else nil
	local function build(lv: number): Model
		local tier = WorldApi.facilityTier(facilityId, lv)
		local name = if type(entry) == "table" and type(entry.name) == "string" then entry.name else facilityId
		if type(entry) == "table" and type(entry.levels) == "table" and type(entry.levels[lv]) == "table" and type(entry.levels[lv].name) == "string" then
			name = entry.levels[lv].name
		end
		local m = BuildingKit.build(facilityId, tier, CFrame.new(), Vector2.new(20, 20), {
			detail = 1,
			own = false,
			label = name,
			icon = if type(entry) == "table" and type(entry.icon) == "string" then entry.icon else "🏠",
		})
		m.Parent = viewport
		return m
	end
	local currentLevel = if type(level) == "number" then level else 0
	local model = build(currentLevel)
	local p: Preview = {
		viewport = viewport,
		cam = cam,
		model = model,
		yaw = o.yaw or 35,
		pitch = o.pitch or 22,
		spin = if WorldCore.reducedMotion() then 0 else (o.spin or 18),
		dist = 30,
		center = Vector3.zero,
		alive = true,
	}
	frame(p, true)
	table.insert(previews, p)
	ensurePreviewLoop()
	local handle: FacilityPreview
	handle = {
		model = model,
		update = function(newLevel: number)
			if not p.alive or type(newLevel) ~= "number" then
				return
			end
			if WorldApi.facilityTier(facilityId, newLevel) == WorldApi.facilityTier(facilityId, currentLevel) then
				currentLevel = newLevel
				return
			end
			currentLevel = newLevel
			p.model:Destroy()
			p.model = build(newLevel)
			handle.model = p.model
			frame(p, true)
		end,
		destroy = function()
			if p.alive then
				p.alive = false
				p.model:Destroy()
				cam:Destroy()
			end
		end,
	}
	return handle
end

------------------------------------------------------------------------------------------------ input, quality, stats
function WorldApi.setInputEnabled(enabled: boolean, reason: string?)
	Interactions.setEnabled(enabled == true, if type(reason) == "string" then reason else nil)
end

function WorldApi.isInputEnabled(): boolean
	return Interactions.isEnabled()
end

function WorldApi.getQuality(): Quality
	return table.clone(WorldCore.quality())
end

function WorldApi.getStats(): WorldStats
	local a = CowAnimator.stats()
	return {
		cowsLive = a.live,
		cowsPooled = CowModels.poolSize(),
		lod0 = a.lod0,
		lod1 = a.lod1,
		lod2 = a.lod2,
		frozen = a.frozen,
		culled = a.culled,
		buildings = RanchRenderer.buildingCount(),
		frameMs = a.frameMs,
		governor = a.governor,
	}
end

function WorldApi.init(app: any)
	if initialized then
		return
	end
	initialized = true
	WorldCore.init(app)
	PlotData.init(app)
	RanchRenderer.init(app)
	Ambience.init(app)
	Nameplates.init(app)
	Interactions.init(app)
	CameraDirector.init(app)
	RanchRenderer.plotChanged:connect(function(index: number)
		WorldCore.fire(WorldApi.plotChanged, index, viewOf(index))
	end)
	ready = PlotData.isReady()
	if ready then
		local list = readyCallbacks
		readyCallbacks = {}
		for _, cb in list do
			task.spawn(cb)
		end
	end
end

return WorldApi
