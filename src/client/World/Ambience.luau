--!strict
-- Ambience (G13b): the ranch feels alive.
--   * floating yen / hearts / text, sparkles, fireworks (fx API also used by WorldApi)
--   * automatic feedback from the state (sales, contracts, A5, cows finishing / arriving / leaving, builds)
--     and from events (Market.CowSold per-cow yen, Herd.Cared hearts, Kernel.PrestigeDone)
--   * festival decorations in town while a market event is active (Market.eventsAt, pure function of time)
--   * optional ambient sounds and tutorial beacons
-- Nothing fires for the first state after join.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Core = Shared:WaitForChild("Core")
local Signal = require(Core:WaitForChild("Lib"):WaitForChild("Signal"))
local Market = require(Core:WaitForChild("Systems"):WaitForChild("Market"))

local WorldCore = require(script.Parent.WorldCore)
local WorldTuning = require(script.Parent.WorldTuning)
local WorldMath = require(script.Parent.WorldMath)
local PlotData = require(script.Parent.PlotData)
local CowAnimator = require(script.Parent.CowAnimator)
local RanchRenderer = require(script.Parent.RanchRenderer)

export type FxTarget = {
	position: Vector3?,
	cowId: string?, -- local cow; its last position is used for 3 s after it leaves
	facilityId: string?, -- top of that building on plotIndex (default local plot)
	hintId: string?,
	plotIndex: number?, -- pasture centre
}

local Ambience = {}
Ambience.order = 30
Ambience.festivalChanged = Signal.new() -- (active: boolean, event: any?)

local initialized = false
local app: any = nil
local anchor: BasePart? = nil
local floatsLive = 0
local heartsLive = 0
local lastHearts: { [string]: number } = {}
local lastCelebrate: { [number]: number } = {}
local festivalActive = false
local festivalId = ""

------------------------------------------------------------------------------------------------ anchor
local function effectsAnchor(): BasePart
	local a = anchor
	if a and a.Parent then
		return a
	end
	local p = WorldCore.part(Vector3.new(1, 1, 1), CFrame.new(0, -50, 0), Color3.new(1, 1, 1), { name = "FxAnchor", transparency = 1 })
	p.Parent = WorldCore.folder("Effects")
	anchor = p
	return p
end

local function attachmentAt(pos: Vector3): Attachment
	local att = Instance.new("Attachment")
	att.Parent = effectsAnchor()
	att.WorldPosition = pos
	return att
end

------------------------------------------------------------------------------------------------ target resolution
local function resolve(t: FxTarget?): (Vector3?, any)
	if type(t) ~= "table" then
		return nil, nil
	end
	if typeof(t.position) == "Vector3" then
		return t.position, nil
	end
	if type(t.cowId) == "string" then
		local agent = RanchRenderer.localAgent(t.cowId)
		if agent then
			local s = agent.cow.scale
			return CowAnimator.positionOf(agent) + Vector3.new(0, 4.6 * s, 0), agent
		end
		local last = RanchRenderer.recentPosition(t.cowId, 3)
		if last then
			return last + Vector3.new(0, 3.5, 0), nil
		end
		return nil, nil
	end
	if type(t.facilityId) == "string" then
		return RanchRenderer.buildingTop(t.plotIndex, t.facilityId), nil
	end
	if type(t.hintId) == "string" then
		local inst = WorldCore.getHint(t.hintId)
		if inst and inst:IsA("BasePart") then
			return inst.Position + Vector3.new(0, inst.Size.Y / 2 + 1, 0), nil
		elseif inst and inst:IsA("Model") then
			return inst:GetPivot().Position + Vector3.new(0, 4, 0), nil
		end
		return nil, nil
	end
	if type(t.plotIndex) == "number" then
		local c = RanchRenderer.pastureCenter(t.plotIndex)
		return if c then c + Vector3.new(0, 3, 0) else nil, nil
	end
	return nil, nil
end
Ambience.resolve = resolve

------------------------------------------------------------------------------------------------ floats
local KIND_COLOR = { info = "washi", yen = "gold", heart = "heart", warn = "vermilion", gold = "gold" }

type Float = { gui: BillboardGui, label: TextLabel, att: Attachment, t: number, dur: number, rise: number, delay: number, heart: boolean }
local floats: { Float } = {}

local function spawnFloat(pos: Vector3, text: string, colorName: string, opts: { size: number?, rise: number?, delay: number?, heart: boolean?, offset: Vector3? }?): boolean
	local o = opts or {}
	local isHeart = o.heart == true
	if isHeart then
		if heartsLive >= WorldCore.pick(WorldTuning.HEART_MAX) then
			return false
		end
	elseif floatsLive >= WorldCore.pick(WorldTuning.FLOAT_MAX) then
		return false
	end
	local att = attachmentAt(pos + (o.offset or Vector3.zero))
	local gui = Instance.new("BillboardGui")
	gui.Name = "Float"
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.MaxDistance = 220
	gui.Size = UDim2.fromOffset(if isHeart then 36 else 220, if isHeart then 36 else 44)
	gui.ResetOnSpawn = false
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.Text = WorldCore.safeText(text, 40)
	label.TextColor3 = WorldCore.color(colorName)
	label.TextStrokeColor3 = WorldCore.color("sumi")
	label.TextStrokeTransparency = if isHeart then 1 else 0.35
	label.TextTransparency = if (o.delay or 0) > 0 then 1 else 0
	label.Parent = gui
	gui.Parent = att
	if isHeart then
		heartsLive += 1
	else
		floatsLive += 1
	end
	table.insert(floats, {
		gui = gui,
		label = label,
		att = att,
		t = 0,
		dur = WorldTuning.FLOAT_SECONDS,
		rise = if WorldCore.reducedMotion() then 0 else (o.rise or WorldTuning.FLOAT_RISE),
		delay = o.delay or 0,
		heart = isHeart,
	})
	return true
end

local function runFloats(dt: number)
	local i = 1
	while i <= #floats do
		local f = floats[i]
		f.t += dt
		local t = f.t - f.delay
		if t >= f.dur then
			f.att:Destroy()
			if f.heart then
				heartsLive -= 1
			else
				floatsLive -= 1
			end
			table.remove(floats, i)
		else
			if t >= 0 then
				local k = t / f.dur
				f.gui.StudsOffsetWorldSpace = Vector3.new(0, f.rise * WorldMath.easeInOut(k), 0)
				f.label.TextTransparency = if k < 0.6 then 0 else (k - 0.6) / 0.4
			end
			i += 1
		end
	end
end

------------------------------------------------------------------------------------------------ fx API
function Ambience.text(target: FxTarget?, text: string, kind: string?): boolean
	if type(text) ~= "string" or text == "" then
		return false
	end
	local pos = resolve(target)
	if pos == nil then
		return false
	end
	local t = if #text > 24 then string.sub(text, 1, 24) else text
	return spawnFloat(pos, t, KIND_COLOR[kind or "info"] or "washi")
end

function Ambience.yen(target: FxTarget?, amount: number): boolean
	if type(amount) ~= "number" or amount ~= amount or math.abs(amount) < 1 then
		return false
	end
	local pos = resolve(target)
	if pos == nil then
		return false
	end
	local text = (if amount < 0 then "-" else "+") .. WorldCore.formatYen(math.abs(amount))
	local ok = spawnFloat(pos, text, if amount < 0 then "vermilion" else "gold", { size = 1.2 })
	if ok and amount > 0 then
		WorldCore.sound("yen")
	end
	return ok
end

function Ambience.hearts(target: FxTarget?, count: number?): boolean
	local pos, agent = resolve(target)
	if pos == nil then
		return false
	end
	local n = math.clamp(math.floor(count or 3), 1, 8)
	local rng = Random.new()
	local shown = false
	for i = 1, n do
		local off = Vector3.new(rng:NextNumber(-1.2, 1.2), rng:NextNumber(-0.3, 0.6), rng:NextNumber(-1.2, 1.2))
		if spawnFloat(pos, "❤", "heart", { heart = true, delay = (i - 1) * 0.12, offset = off, rise = 3.2 }) then
			shown = true
		end
	end
	if agent then
		CowAnimator.react(agent, "happy")
	end
	if target and type(target.cowId) == "string" then
		lastHearts[target.cowId] = os.clock()
	end
	if shown then
		WorldCore.sound("happy")
	end
	return shown
end

local SPARKLE = {
	finished = { colors = { "washi", "gold" }, n = 24, speed = 6, size = 0.5 },
	gold = { colors = { "gold", "paleGold" }, n = 30, speed = 8, size = 0.55 },
	build = { colors = { "hay", "washi" }, n = 26, speed = 5, size = 0.9 },
	puff = { colors = { "washi", "white" }, n = 16, speed = 4, size = 0.7 },
}

local function burst(pos: Vector3, kind: string, scale: number?)
	local def = SPARKLE[kind] or SPARKLE.finished
	local att = attachmentAt(pos)
	local e = Instance.new("ParticleEmitter")
	e.Enabled = false
	e.Color = ColorSequence.new(WorldCore.color(def.colors[1]), WorldCore.color(def.colors[2]))
	e.LightEmission = if kind == "build" or kind == "puff" then 0.1 else 0.8
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, def.size * (scale or 1)), NumberSequenceKeypoint.new(1, 0) })
	e.Transparency = NumberSequence.new(0, 1)
	e.Lifetime = NumberRange.new(0.6, 1.1)
	e.Speed = NumberRange.new(def.speed * 0.5, def.speed)
	e.SpreadAngle = Vector2.new(180, 180)
	e.Drag = 3
	e.Parent = att
	local n = def.n
	if WorldCore.perf() then
		n = math.ceil(n / 2)
	end
	e:Emit(n)
	task.delay(1.6, function()
		att:Destroy()
	end)
end

function Ambience.sparkle(target: FxTarget?, kind: string?): boolean
	local pos = resolve(target)
	if pos == nil then
		return false
	end
	burst(pos, kind or "finished")
	return true
end

-- Fireworks above a ranch. where = { plotIndex?, userId? } (nil = local plot). kind: generic | a5 | legacy
function Ambience.celebrate(where: { plotIndex: number?, userId: number? }?, kind: string?): boolean
	local index: number? = nil
	if type(where) == "table" then
		if type(where.plotIndex) == "number" then
			index = where.plotIndex
		elseif type(where.userId) == "number" then
			index = PlotData.indexOfUser(where.userId)
		end
	else
		index = RanchRenderer.localIndex()
	end
	if index == nil then
		return false
	end
	local center = RanchRenderer.pastureCenter(index)
	if center == nil then
		return false
	end
	local now = os.clock()
	if now - (lastCelebrate[index :: number] or -1e9) < WorldTuning.CELEBRATE_COOLDOWN then
		return false
	end
	lastCelebrate[index :: number] = now
	WorldCore.sound("celebrate")
	local k = kind or "generic"
	local sparkKind = if k == "generic" then "finished" else "gold"
	if WorldCore.reducedMotion() then
		burst(center + Vector3.new(0, 14, 0), sparkKind, 2)
		return true
	end
	local count = if WorldCore.perf() then 3 else 5
	task.spawn(function()
		local rng = Random.new()
		for i = 1, count do
			local pos = center + Vector3.new(rng:NextNumber(-16, 16), rng:NextNumber(18, 28), rng:NextNumber(-12, 12))
			burst(pos, sparkKind, 2.4)
			if k == "legacy" then
				burst(pos + Vector3.new(0, 2, 0), "puff", 1.6)
			end
			if i < count then
				task.wait(3 / count)
			end
		end
	end)
	return true
end

------------------------------------------------------------------------------------------------ beacons
type Beacon = { hintId: string, gui: BillboardGui, ring: BasePart, conn: any, timeoutAt: number? }
local beacons: { Beacon } = {}

local function beaconCarrier(hintId: string): BasePart?
	local inst = WorldCore.getHint(hintId)
	if inst and inst:IsA("BasePart") then
		return inst
	elseif inst and inst:IsA("Model") then
		return inst.PrimaryPart
	end
	return nil
end

local function attachBeacon(b: Beacon)
	local carrier = beaconCarrier(b.hintId)
	b.gui.Adornee = carrier
	b.gui.Enabled = carrier ~= nil
	b.ring.Transparency = if carrier then 0.45 else 1
end

local function removeBeacon(b: Beacon)
	local i = table.find(beacons, b)
	if i then
		table.remove(beacons, i)
	end
	pcall(b.conn.disconnect)
	b.gui:Destroy()
	b.ring:Destroy()
end

function Ambience.showBeacon(hintId: string, opts: { text: string?, color: Color3?, timeout: number? }?): () -> ()
	if type(hintId) ~= "string" or string.sub(hintId, 1, 6) ~= "World." then
		return function() end
	end
	local o = opts or {}
	for _, b in table.clone(beacons) do
		if b.hintId == hintId then
			removeBeacon(b)
		end
	end
	while #beacons >= WorldTuning.BEACON_MAX do
		removeBeacon(beacons[1])
	end
	local color = o.color or WorldCore.color("vermilion")
	local gui = Instance.new("BillboardGui")
	gui.Name = "Beacon"
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.Size = UDim2.fromOffset(160, 80)
	gui.StudsOffsetWorldSpace = Vector3.new(0, 4, 0)
	gui.ResetOnSpawn = false
	local arrow = Instance.new("TextLabel")
	arrow.Name = "Arrow"
	arrow.BackgroundTransparency = 1
	arrow.Size = UDim2.new(1, 0, 0.6, 0)
	arrow.Font = Enum.Font.GothamBlack
	arrow.TextScaled = true
	arrow.Text = "▼"
	arrow.TextColor3 = color
	arrow.TextStrokeTransparency = 0.2
	arrow.Parent = gui
	if type(o.text) == "string" and o.text ~= "" then
		local label = Instance.new("TextLabel")
		label.BackgroundColor3 = WorldCore.color("washi")
		label.BackgroundTransparency = 0.05
		label.Position = UDim2.fromScale(0, 0.6)
		label.Size = UDim2.new(1, 0, 0.4, 0)
		label.Font = Enum.Font.GothamBold
		label.TextScaled = true
		label.TextColor3 = WorldCore.color("sumi")
		label.Text = WorldCore.safeText(o.text, 24)
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.3, 0)
		corner.Parent = label
		label.Parent = gui
	end
	gui.Parent = WorldCore.folder("Effects")
	local ring = WorldCore.part(Vector3.new(0.2, 7, 7), CFrame.new(0, -50, 0) * CFrame.Angles(0, 0, math.rad(90)), color, { shape = "Cylinder", name = "BeaconRing", transparency = 0.45 })
	ring.Material = Enum.Material.Neon
	ring.Parent = WorldCore.folder("Effects")
	local b: Beacon = { hintId = hintId, gui = gui, ring = ring, conn = nil, timeoutAt = if type(o.timeout) == "number" then os.clock() + o.timeout else nil }
	b.conn = WorldCore.hintChanged:connect(function(id: string)
		if id == hintId then
			attachBeacon(b)
		end
	end)
	table.insert(beacons, b)
	attachBeacon(b)
	local removed = false
	return function()
		if not removed then
			removed = true
			if table.find(beacons, b) then
				removeBeacon(b)
			end
		end
	end
end

function Ambience.clearBeacons()
	for _, b in table.clone(beacons) do
		removeBeacon(b)
	end
end

local function runBeacons(now: number)
	for _, b in table.clone(beacons) do
		if b.timeoutAt and now >= (b.timeoutAt :: number) then
			removeBeacon(b)
			continue
		end
		local carrier = b.gui.Adornee
		if carrier and carrier:IsA("BasePart") and carrier.Parent then
			local bobY = if WorldCore.reducedMotion() then 0 else math.sin(now * 4) * 0.6
			b.gui.StudsOffsetWorldSpace = Vector3.new(0, carrier.Size.Y / 2 + 3 + bobY, 0)
			local pulse = if WorldCore.reducedMotion() then 1 else 1 + 0.12 * math.sin(now * 3)
			local base = carrier.Position - Vector3.new(0, carrier.Size.Y / 2 - 0.15, 0)
			local d = math.max(4, math.max(carrier.Size.X, carrier.Size.Z) + 2) * pulse
			b.ring.Size = Vector3.new(0.2, d, d)
			b.ring.CFrame = CFrame.new(base) * CFrame.Angles(0, 0, math.rad(90))
		elseif b.gui.Enabled then
			attachBeacon(b)
		end
	end
end

------------------------------------------------------------------------------------------------ festival
local festivalModel: Model? = nil
local swayParts: { BasePart } = {}
local swayRest: { CFrame } = {}
local swayBuf: { CFrame } = {}
local swayAt = 0

local function clearFestival()
	local m = festivalModel
	if m then
		m:Destroy()
	end
	festivalModel = nil
	table.clear(swayParts)
	table.clear(swayRest)
end

local function buildFestival(event: any)
	clearFestival()
	local town = PlotData.town()
	if town == nil then
		return
	end
	local id = if type(event) == "table" and type(event.id) == "string" then event.id else "festival"
	local set = WorldTuning.FESTIVAL_SETS[WorldMath.festivalSet(id, #WorldTuning.FESTIVAL_SETS)]
	local c1, c2 = WorldCore.color(set[1]), WorldCore.color(set[2])
	local model = Instance.new("Model")
	model.Name = "Decorations"
	local center = town.center
	local r = town.radius * 0.8
	local lanterns = WorldCore.pick(WorldTuning.FESTIVAL_LANTERNS)
	local lights = if WorldCore.perf() then 0 else 4
	for i = 1, lanterns do
		local a = (i - 1) / lanterns * math.pi * 2
		local p = center + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r)
		WorldCore.part(Vector3.new(0.35, 6, 0.35), CFrame.new(p + Vector3.new(0, 3, 0)), WorldCore.color("darkWood"), { name = "Pole" }).Parent = model
		local lanternCF = CFrame.new(p + Vector3.new(0, 5.4, 0))
		local lantern = WorldCore.part(Vector3.new(1.1, 1.4, 1.1), lanternCF, if i % 2 == 0 then c1 else c2, { name = "Lantern", shape = "Ball" })
		lantern.Material = Enum.Material.Neon
		lantern.Parent = model
		table.insert(swayParts, lantern)
		table.insert(swayRest, lanternCF)
		if lights > 0 and i % math.max(1, lanterns // lights) == 0 then
			local light = Instance.new("PointLight")
			light.Color = c2
			light.Range = 14
			light.Brightness = 1.2
			light.Parent = lantern
			lights -= 1
		end
	end
	local banners = WorldCore.pick(WorldTuning.FESTIVAL_BANNERS)
	for i = 1, banners do
		local a = (i - 0.5) / banners * math.pi * 2
		local p = center + Vector3.new(math.cos(a) * (r - 3), 0, math.sin(a) * (r - 3))
		local face = CFrame.lookAt(p, Vector3.new(center.X, p.Y, center.Z))
		WorldCore.part(Vector3.new(0.3, 9, 0.3), face * CFrame.new(0, 4.5, 0), WorldCore.color("darkWood"), { name = "BannerPole" }).Parent = model
		local cloth = WorldCore.part(Vector3.new(1.6, 5, 0.1), face * CFrame.new(0.95, 5.6, 0), if i % 2 == 0 then c2 else c1, { name = "Banner" })
		cloth.Material = Enum.Material.Fabric
		cloth.Parent = model
	end
	-- plaza banner with the event name
	local sign = WorldCore.part(Vector3.new(1, 1, 1), CFrame.new(center + Vector3.new(0, 11, 0)), c1, { name = "BannerAnchor", transparency = 1 })
	sign.Parent = model
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(320, 64)
	gui.LightInfluence = 0
	gui.MaxDistance = 260
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundColor3 = c1
	label.BackgroundTransparency = 0.1
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.TextColor3 = WorldCore.color("washi")
	local icon = if type(event) == "table" and type(event.icon) == "string" then event.icon else "🏮"
	local name = if type(event) == "table" and type(event.name) == "string" then event.name else "Market festival"
	label.Text = WorldCore.safeText(icon .. " " .. name, 32)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.25, 0)
	corner.Parent = label
	label.Parent = gui
	gui.Parent = sign
	if not WorldCore.perf() then
		local petals = WorldCore.part(Vector3.new(r * 2, 1, r * 2), CFrame.new(center + Vector3.new(0, 18, 0)), c2, { name = "Petals", transparency = 1 })
		local e = Instance.new("ParticleEmitter")
		e.Color = ColorSequence.new(WorldCore.color("pink"))
		e.Size = NumberSequence.new(0.35)
		e.Lifetime = NumberRange.new(5, 7)
		e.Rate = 10
		e.Speed = NumberRange.new(1, 2)
		e.EmissionDirection = Enum.NormalId.Bottom
		e.Acceleration = Vector3.new(0.6, -0.8, 0.3)
		e.RotSpeed = NumberRange.new(-90, 90)
		e.Rotation = NumberRange.new(0, 360)
		e.Parent = petals
		petals.Parent = model
	end
	local folder = WorldCore.folder("Town")
	local fest = folder:FindFirstChild("Festival")
	if fest == nil then
		fest = Instance.new("Folder")
		fest.Name = "Festival"
		fest.Parent = folder
	end
	model.Parent = fest
	festivalModel = model
	if (WorldCore.cameraPosition() - center).Magnitude < 250 then
		WorldCore.sound("festival")
	end
end

local function setFestivalAttrs()
	local folder = WorldCore.folder("Town")
	local fest = folder:FindFirstChild("Festival")
	if fest == nil then
		fest = Instance.new("Folder")
		fest.Name = "Festival"
		fest.Parent = folder
	end
	fest:SetAttribute("Active", festivalActive)
	fest:SetAttribute("EventId", festivalId)
end

local function pollFestival()
	local ok, events = pcall(Market.eventsAt, WorldCore.serverNow(), WorldCore.config())
	local first = if ok and type(events) == "table" then events[1] else nil
	local active = first ~= nil
	local id = if type(first) == "table" and type(first.id) == "string" then first.id else (if active then "festival" else "")
	if active == festivalActive and id == festivalId then
		return
	end
	festivalActive = active
	festivalId = id
	if active then
		buildFestival(first)
	else
		clearFestival()
	end
	setFestivalAttrs()
	WorldCore.fire(Ambience.festivalChanged, active, first)
end

local function runSway(now: number)
	if #swayParts == 0 or WorldCore.reducedMotion() or now < swayAt then
		return
	end
	swayAt = now + 1 / 15
	local town = PlotData.town()
	if town == nil or (WorldCore.cameraPosition() - town.center).Magnitude > WorldTuning.FESTIVAL_SWAY_DISTANCE then
		return
	end
	table.clear(swayBuf)
	for i, rest in swayRest do
		table.insert(swayBuf, rest * CFrame.Angles(math.sin(now * 1.3 + i) * math.rad(5), 0, math.cos(now * 1.1 + i) * math.rad(5)))
	end
	workspace:BulkMoveTo(swayParts, swayBuf, Enum.BulkMoveMode.FireCFrameChanged)
end

function Ambience.festivalActive(): boolean
	return festivalActive
end

------------------------------------------------------------------------------------------------ automatic feedback
local shadow: { [string]: number } = {}
local shadowReady = false
local pending = { auction = 0, cuts = 0, retail = 0 }
local flushAt = { auction = 0, cuts = 0, retail = 0 }
local explained = 0 -- yen of auction sales already shown per cow from Market.CowSold
local explainedAt = 0

local STAT_KEYS = { "sales.auction.yen", "sales.cuts.yen", "sales.retail.yen", "contracts.completed", "cows.graded.A5" }

local function firstBuilding(ids: { string }): string?
	for _, id in ids do
		if RanchRenderer.getBuilding(nil, id) then
			return id
		end
	end
	return nil
end

local function placeFor(ids: { string }): FxTarget
	local id = firstBuilding(ids)
	if id then
		return { facilityId = id }
	end
	return { plotIndex = RanchRenderer.localIndex() }
end

local function onStats(state: any)
	local stats = if type(state) == "table" and type(state.stats) == "table" then state.stats else {}
	if not shadowReady then
		for _, key in STAT_KEYS do
			shadow[key] = if type(stats[key]) == "number" then stats[key] else 0
		end
		shadowReady = true
		return
	end
	local now = os.clock()
	for _, key in STAT_KEYS do
		local v = if type(stats[key]) == "number" then stats[key] else 0
		local d = v - (shadow[key] or 0)
		shadow[key] = v
		if d > 0 then
			if key == "sales.auction.yen" then
				pending.auction += d
				flushAt.auction = now + WorldTuning.YEN_WINDOW_AUCTION
			elseif key == "sales.cuts.yen" then
				if pending.cuts == 0 then
					flushAt.cuts = now + WorldTuning.YEN_WINDOW_CUTS
				end
				pending.cuts += d
			elseif key == "sales.retail.yen" then
				if pending.retail == 0 then
					flushAt.retail = now + WorldCore.pick(WorldTuning.YEN_WINDOW_RETAIL)
				end
				pending.retail += d
			elseif key == "contracts.completed" then
				local target = placeFor({ "sales_office", "butchery", "barn" })
				Ambience.text(target, "📜 Contract!", "gold")
				Ambience.sparkle(target, "gold")
			elseif key == "cows.graded.A5" then
				Ambience.celebrate(nil, "a5")
			end
		end
	end
end

local function flushYen(now: number)
	if pending.auction > 0 and now >= flushAt.auction then
		local rest = pending.auction
		if now - explainedAt < 3 then
			rest -= explained
		end
		explained = 0
		pending.auction = 0
		if rest >= 1 then
			Ambience.yen(placeFor({ "barn", "pens" }), rest)
		end
	end
	if pending.cuts > 0 and now >= flushAt.cuts then
		Ambience.yen(placeFor({ "butchery", "cold_storage", "barn" }), pending.cuts)
		pending.cuts = 0
	end
	if pending.retail > 0 and now >= flushAt.retail then
		Ambience.yen(placeFor({ "farm_shop", "butchery", "barn" }), pending.retail)
		pending.retail = 0
	end
end

------------------------------------------------------------------------------------------------ ambient sounds
local nextMoo = 0
local nextBirds = 0

local function ambientSounds(now: number)
	if now >= nextMoo then
		local r = WorldTuning.MOO_INTERVAL
		nextMoo = now + math.random(r[1], r[2])
		local idx = RanchRenderer.localIndex()
		local rec = if idx then RanchRenderer.plot(idx) else nil
		if rec then
			local cam = WorldCore.cameraPosition()
			for _, cr in rec.cowRecs do
				local agent = cr.agent
				if agent and (CowAnimator.positionOf(agent) - cam).Magnitude < WorldTuning.MOO_RANGE then
					WorldCore.sound("moo")
					break
				end
			end
		end
	end
	if now >= nextBirds then
		local r = WorldTuning.BIRDS_INTERVAL
		nextBirds = now + math.random(r[1], r[2])
		WorldCore.sound("birds")
	end
end

------------------------------------------------------------------------------------------------ init
function Ambience.init(a: any)
	if initialized then
		return
	end
	initialized = true
	app = a
	WorldCore.init(a)
	RanchRenderer.init(a)
	local now0 = os.clock()
	nextMoo = now0 + 12
	nextBirds = now0 + 20
	setFestivalAttrs()

	RanchRenderer.cowFinished:connect(function(plot: number, _key: string, cowId: string?)
		if plot ~= RanchRenderer.localIndex() or cowId == nil then
			return
		end
		Ambience.sparkle({ cowId = cowId }, "finished")
		Ambience.text({ cowId = cowId }, "Ready!", "gold")
		WorldCore.sound("ready")
	end)
	RanchRenderer.cowAdded:connect(function(plot: number, _key: string, cr: any, arrived: boolean)
		if arrived and plot == RanchRenderer.localIndex() then
			local geo = PlotData.geometry(plot)
			if geo then
				burst(geo.gate + Vector3.new(0, 1, 0), "build", 1)
			end
			WorldCore.sound("arrive")
		end
	end)
	RanchRenderer.cowRemoved:connect(function(plot: number, _key: string, pos: Vector3)
		if (WorldCore.cameraPosition() - pos).Magnitude < WorldTuning.POP_DISTANCE then
			burst(pos + Vector3.new(0, 2, 0), "puff", 1)
		end
	end)
	RanchRenderer.buildingChanged:connect(function(plot: number, facilityId: string, model: Model?, level: number, tier: number, prevTier: number, prevLevel: number)
		if plot ~= RanchRenderer.localIndex() then
			return
		end
		local target: FxTarget = { facilityId = facilityId }
		local config = WorldCore.config()
		local entry = if config and config.Facilities and type(config.Facilities.byId) == "table" then config.Facilities.byId[facilityId] else nil
		local icon = if type(entry) == "table" and type(entry.icon) == "string" then entry.icon else "🏠"
		local name = if type(entry) == "table" and type(entry.name) == "string" then entry.name else facilityId
		if tier >= 1 and prevTier < 1 then
			Ambience.text(target, icon .. " " .. name .. " built!", "gold")
			Ambience.sparkle(target, "build")
			WorldCore.sound("pop")
		elseif tier > prevTier and tier >= 1 then
			Ambience.text(target, icon .. " Lv " .. tostring(level), "gold")
			Ambience.sparkle(target, "build")
			WorldCore.sound("pop")
		elseif tier == prevTier and level > prevLevel and level >= 1 then
			Ambience.text(target, "Lv " .. tostring(level), "info")
			WorldCore.sound("bump")
		elseif tier < prevTier and model then
			Ambience.sparkle(target, "puff")
		end
	end)

	pcall(function()
		a.State.observe("stats", function(state: any)
			onStats(state)
		end)
	end)
	pcall(function()
		a.Net.onEvent("Market.CowSold", function(payload: any)
			if type(payload) ~= "table" or type(payload.total) ~= "number" or payload.total < 1 then
				return
			end
			local cowId = if type(payload.cowId) == "string" then payload.cowId elseif type(payload.cow) == "table" then payload.cow.id else nil
			local target: FxTarget = if type(cowId) == "string" then { cowId = cowId } else placeFor({ "barn" })
			if not Ambience.yen(target, payload.total) then
				Ambience.yen(placeFor({ "barn", "pens" }), payload.total)
			end
			local now = os.clock()
			if now - explainedAt >= 3 then
				explained = 0
			end
			explained += payload.total
			explainedAt = now
		end)
	end)
	pcall(function()
		a.Net.onEvent("Herd.Cared", function(payload: any)
			if type(payload) ~= "table" or type(payload.cowId) ~= "string" then
				return
			end
			local last = lastHearts[payload.cowId]
			if last and os.clock() - last < WorldTuning.HEART_MERGE then
				return
			end
			Ambience.hearts({ cowId = payload.cowId }, if payload.auto then 2 else 3)
		end)
	end)
	pcall(function()
		a.Net.onEvent("Kernel.PrestigeDone", function()
			local idx = RanchRenderer.localIndex()
			local center = if idx then RanchRenderer.pastureCenter(idx) else nil
			if center then
				burst(center + Vector3.new(0, 6, 0), "puff", 3)
			end
			task.delay(0.8, function()
				Ambience.celebrate(nil, "legacy")
			end)
		end)
	end)

	RunService.Heartbeat:Connect(function(dt: number)
		local now = os.clock()
		runFloats(dt)
		flushYen(now)
		runBeacons(now)
		runSway(now)
		ambientSounds(now)
	end)
	task.spawn(function()
		while true do
			pollFestival()
			task.wait(WorldTuning.FESTIVAL_POLL)
		end
	end)
end

return Ambience
