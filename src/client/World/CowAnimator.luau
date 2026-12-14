--!strict
-- CowAnimator (G13b): client-local life for every rendered cow.
--   Wander inside the pasture, turn, walk with a leg swing, graze with a chewing head, idle head bobs, tail
--   swishes, glance at the local character; reactions (happy hop, deny head-shake, ready double hop, arrive
--   drop-in, leave sink). CFrame only (one workspace:BulkMoveTo per frame), anchored parts, no physics.
--   Cheap: distance-based LOD (0 full articulation every frame / 1 rigid + head at 12 Hz / 2 rigid at 3 Hz /
--   3 frozen / 4 culled = unparented), staggered LOD re-evaluation, a frame-budget governor.
-- Positions are per client and mean nothing to the server.

local RunService = game:GetService("RunService")

local WorldCore = require(script.Parent.WorldCore)
local WorldTuning = require(script.Parent.WorldTuning)
local WorldMath = require(script.Parent.WorldMath)
local CowModels = require(script.Parent.CowModels)

type CowHandle = CowModels.CowHandle

export type Bounds = { cf: CFrame, hx: number, hz: number } -- pasture centre (top surface) and half extents

export type Agent = {
	cow: CowHandle,
	plot: number,
	key: string,
	folder: Instance,
	bounds: Bounds,
	rng: Random,
	x: number,
	z: number,
	y: number,
	yaw: number,
	state: string, -- "walk" | "graze" | "idle" | "look"
	timer: number,
	tx: number,
	tz: number,
	waitT: number,
	avoidAt: number,
	speedK: number,
	phase: number,
	walkBlend: number,
	headPitch: number,
	headYaw: number,
	t: number,
	reaction: string?,
	reactT: number,
	mood: string,
	finished: boolean,
	lastT: number,
	lod: number,
	nextAt: number,
	lodAt: number,
	culled: boolean,
	leaving: boolean,
	onLeft: (() -> ())?,
	dirty: boolean,
	alive: boolean,
}

local CowAnimator = {}
CowAnimator.order = 13

local agents: { Agent } = {}
local indexOf: { [Agent]: number } = {}
local byPlot: { [number]: { [Agent]: boolean } } = {}
local frame = 0
local initialized = false
local governor = { level = 0, overFor = 0, underFor = 0, costMs = 0 }
local lastCost = 0

local partsBuf: { BasePart } = {}
local cfBuf: { CFrame } = {}
local gcf: { CFrame } = table.create(7, CFrame.identity)

local RAD = math.rad
local DEG24 = RAD(24)
local TURN = RAD(WorldTuning.COW_TURN_RATE)
local HEAD_RATE = RAD(160)

------------------------------------------------------------------------------------------------ helpers
local function localOf(a: Agent, x: number, z: number): (number, number)
	local p = a.bounds.cf:PointToObjectSpace(Vector3.new(x, a.bounds.cf.Y, z))
	return p.X, p.Z
end

local function worldOf(a: Agent, lx: number, lz: number): (number, number)
	local p = a.bounds.cf:PointToWorldSpace(Vector3.new(lx, 0, lz))
	return p.X, p.Z
end

local function inset(a: Agent): (number, number)
	local m = WorldTuning.COW_MARGIN * a.cow.scale
	return math.max(0.5, a.bounds.hx - m), math.max(0.5, a.bounds.hz - m)
end

local function pickTarget(a: Agent)
	local others: { { number } } = {}
	local set = byPlot[a.plot]
	if set then
		for o in set do
			if o ~= a then
				local ox, oz = localOf(a, o.x, o.z)
				table.insert(others, { ox, oz })
				local tx, tz = localOf(a, o.tx, o.tz)
				table.insert(others, { tx, tz })
			end
		end
	end
	local hx, hz = inset(a)
	local rng = a.rng
	local lx, lz = WorldMath.pickTarget(function()
		return rng:NextNumber()
	end, hx, hz, others, WorldTuning.COW_SPACING * a.cow.scale, 6)
	a.tx, a.tz = worldOf(a, lx, lz)
	a.state = "walk"
	a.waitT = 0
end

local function durationK(a: Agent): number
	return if a.mood == "stressed" then 0.6 else 1
end

local function chooseActivity(a: Agent)
	local r = a.rng:NextNumber() * 100
	local graze, idle = 55, 30
	if a.finished then
		graze, idle = 30, 55
	end
	local k = durationK(a)
	if r < graze then
		a.state = "graze"
		a.timer = a.rng:NextNumber(6, 14) * k
	elseif r < graze + idle then
		a.state = "idle"
		a.timer = a.rng:NextNumber(3, 8) * k
	else
		a.state = "look"
		a.timer = a.rng:NextNumber(2, 4) * k
	end
end

local function speedOf(a: Agent): number
	local s = WorldTuning.COW_WALK_SPEED * math.sqrt(a.cow.scale) * a.speedK
	if a.mood == "stressed" then
		s *= 1.3
	elseif a.mood == "sick" then
		s *= 0.6
	end
	return s
end

local function blocked(a: Agent): boolean
	local set = byPlot[a.plot]
	if set == nil then
		return false
	end
	local reach = 2.2 * a.cow.scale + 1.6
	local fx, fz = -math.sin(a.yaw), -math.cos(a.yaw)
	for o in set do
		if o ~= a and not o.leaving then
			local dx, dz = o.x - a.x, o.z - a.z
			local d = math.sqrt(dx * dx + dz * dz)
			if d > 0.01 and d < reach then
				local cosA = (dx * fx + dz * fz) / d
				if cosA > 0.766 then -- within 40 degrees ahead
					return true
				end
			end
		end
	end
	return false
end

------------------------------------------------------------------------------------------------ simulate
local function simulate(a: Agent, dt: number, now: number)
	a.t += dt
	if a.reaction then
		a.reactT += dt
		local limit = if a.reaction == "happy" then 0.45 elseif a.reaction == "deny" then 0.4 elseif a.reaction == "ready" then 0.5 elseif a.reaction == "arrive" then 0.35 else 0.45
		if a.reaction == "leave" then
			if a.reactT >= limit then
				a.reaction = nil
				local cb = a.onLeft
				a.onLeft = nil
				if cb then
					cb()
				end
				return
			end
		elseif a.reactT >= limit then
			a.reaction = nil
		end
	end
	if a.leaving then
		return
	end
	local headTarget = 0
	if a.state == "walk" then
		if a.waitT > 0 then
			a.waitT -= dt
			a.walkBlend = math.max(0, a.walkBlend - dt * 4)
			if a.waitT <= 0 then
				pickTarget(a)
			end
		else
			local dx, dz = a.tx - a.x, a.tz - a.z
			local dist = math.sqrt(dx * dx + dz * dz)
			if dist < 0.3 then
				a.walkBlend = 0
				chooseActivity(a)
			else
				local want = WorldMath.yawTowards(a.x, a.z, a.tx, a.tz)
				a.yaw = WorldMath.stepAngle(a.yaw, want, TURN * dt)
				if math.abs(WorldMath.angleDiff(a.yaw, want)) < RAD(25) then
					if now >= a.avoidAt then
						a.avoidAt = now + 0.3
						if blocked(a) then
							a.waitT = a.rng:NextNumber(0.4, 1.2)
							return
						end
					end
					local step = math.min(dist, speedOf(a) * dt)
					a.x += -math.sin(a.yaw) * step
					a.z += -math.cos(a.yaw) * step
					a.walkBlend = math.min(1, a.walkBlend + dt * 4)
					a.phase += step / math.max(0.2, 1.6 * a.cow.scale) * math.pi
				else
					a.walkBlend = math.max(0, a.walkBlend - dt * 4)
				end
			end
		end
	else
		a.walkBlend = math.max(0, a.walkBlend - dt * 4)
		a.timer -= dt
		if a.state == "graze" then
			headTarget = RAD(-48)
		end
		if a.timer <= 0 then
			pickTarget(a)
		end
	end
	if a.mood == "sick" and headTarget == 0 then
		headTarget = RAD(-20)
	end
	local diff = headTarget - a.headPitch
	local stepH = HEAD_RATE * dt
	a.headPitch += math.clamp(diff, -stepH, stepH)
	-- head yaw: glance at the local character in "look", otherwise relax
	local yawTarget = 0
	if a.state == "look" then
		local hrp = WorldCore.characterRoot()
		local pos = if hrp then hrp.Position else nil
		if pos and (Vector3.new(pos.X, 0, pos.Z) - Vector3.new(a.x, 0, a.z)).Magnitude < 24 then
			local want = WorldMath.yawTowards(a.x, a.z, pos.X, pos.Z)
			yawTarget = math.clamp(WorldMath.angleDiff(a.yaw, want), RAD(-50), RAD(50))
		else
			yawTarget = math.sin(a.t * 0.9) * RAD(35)
		end
	end
	local dy = yawTarget - a.headYaw
	a.headYaw += math.clamp(dy, -stepH, stepH)
end

------------------------------------------------------------------------------------------------ pose
local function pose(a: Agent, lod: number)
	local cow = a.cow
	local s = cow.scale
	local lift = 0
	local shake = 0
	local r = a.reaction
	if r then
		local rt = a.reactT
		if r == "happy" then
			lift = math.sin(math.pi * math.clamp(rt / 0.45, 0, 1)) * 0.6 * s
		elseif r == "ready" then
			lift = math.abs(math.sin(2 * math.pi * math.clamp(rt / 0.5, 0, 1))) * 0.45 * s
		elseif r == "deny" then
			shake = math.sin(rt / 0.4 * 3 * 2 * math.pi) * RAD(15)
		elseif r == "arrive" then
			lift = (1 - WorldMath.easeInOut(rt / 0.35)) * 2.2 * s
		elseif r == "leave" then
			lift = -WorldMath.easeInOut(rt / 0.45) * 6 * s
		end
	end
	local bob = 0
	if lod == 0 then
		bob = math.abs(math.sin(a.phase)) * 0.05 * s * a.walkBlend
	end
	local root = CFrame.new(a.x, a.y + lift + bob, a.z) * CFrame.Angles(0, a.yaw, 0)
	table.insert(partsBuf, cow.hitbox)
	table.insert(cfBuf, root * cow.hitOffset)
	local parts = cow.parts
	if lod >= 2 then
		local rest = cow.rest
		for i, p in parts do
			table.insert(partsBuf, p)
			table.insert(cfBuf, root * rest[i])
		end
		return
	end
	local piv = cow.pivots
	local pitch = a.headPitch
	if a.state == "graze" and lod == 0 then
		pitch += math.sin(a.t * 4 * math.pi) * RAD(3)
	elseif a.state == "idle" and lod == 0 then
		pitch += math.sin(a.t * 0.8 * math.pi) * RAD(4)
	end
	if r == "happy" then
		pitch += RAD(12)
	end
	gcf[1] = root
	gcf[2] = root * piv[2] * CFrame.Angles(0, a.headYaw + shake, 0) * CFrame.Angles(pitch, 0, 0)
	if lod == 0 then
		local swing = math.sin(a.phase) * DEG24 * a.walkBlend
		gcf[3] = root * piv[3] * CFrame.Angles(swing, 0, 0)
		gcf[4] = root * piv[4] * CFrame.Angles(-swing, 0, 0)
		gcf[5] = root * piv[5] * CFrame.Angles(-swing, 0, 0)
		gcf[6] = root * piv[6] * CFrame.Angles(swing, 0, 0)
		gcf[7] = root * piv[7] * CFrame.Angles(RAD(-10), 0, math.sin(a.t * 3) * RAD(20))
	else
		gcf[3] = root * piv[3]
		gcf[4] = root * piv[4]
		gcf[5] = root * piv[5]
		gcf[6] = root * piv[6]
		gcf[7] = root * piv[7]
	end
	local group = cow.group
	local offs = cow.offs
	for i, p in parts do
		table.insert(partsBuf, p)
		table.insert(cfBuf, gcf[group[i]] * offs[i])
	end
end

------------------------------------------------------------------------------------------------ loop
local function lodLimits(): (number, number, number, number)
	local f = WorldTuning.GOVERNOR_DISTANCE[governor.level + 1]
	return WorldCore.pick(WorldTuning.LOD_NEAR) * f,
		WorldCore.pick(WorldTuning.LOD_MID) * f,
		WorldCore.pick(WorldTuning.LOD_FAR) * f,
		WorldCore.pick(WorldTuning.LOD_CULL) * f
end

local function detach(a: Agent)
	local i = indexOf[a]
	if i then
		local last = agents[#agents]
		agents[i] = last
		indexOf[last] = i
		agents[#agents] = nil
		indexOf[a] = nil
	end
	local set = byPlot[a.plot]
	if set then
		set[a] = nil
	end
	a.alive = false
end

local function onHeartbeat(frameDt: number)
	local t0 = os.clock()
	frame += 1
	local now = os.clock()
	local cam = WorldCore.cameraPosition()
	local near, mid, far, cull = lodLimits()
	local rateK = WorldTuning.GOVERNOR_RATE[governor.level + 1]
	local nearEvery = WorldCore.pick(WorldTuning.NEAR_EVERY_FRAMES)
	if governor.level >= 2 then
		nearEvery = math.max(nearEvery, 2)
	end
	local midInt = WorldCore.pick(WorldTuning.MID_INTERVAL) / rateK
	local farInt = WorldCore.pick(WorldTuning.FAR_INTERVAL) / rateK
	table.clear(partsBuf)
	table.clear(cfBuf)
	local i = 1
	while i <= #agents do
		local a = agents[i]
		local before = #agents
		if now >= a.lodAt then
			a.lodAt = now + WorldTuning.LOD_REEVAL
			local dx, dy, dz = a.x - cam.X, a.y - cam.Y, a.z - cam.Z
			local lod = WorldMath.lodFor(math.sqrt(dx * dx + dy * dy + dz * dz), near, mid, far, cull, a.culled, WorldTuning.CULL_HYSTERESIS)
			if lod == 4 and not a.culled then
				a.culled = true
				a.cow.model.Parent = nil
			elseif lod < 4 and a.culled then
				a.culled = false
				a.dirty = true
				a.cow.model.Parent = a.folder
			end
			a.lod = lod
		end
		if a.culled then
			if a.leaving then
				a.reaction = "leave"
				a.reactT = 1
				simulate(a, 0, now)
			end
		else
			local forced = a.dirty or a.reaction ~= nil or a.leaving
			local lod = a.lod
			local doIt = false
			if lod == 0 then
				doIt = forced or (frame + i) % nearEvery == 0
			elseif lod == 1 or lod == 2 then
				if forced or now >= a.nextAt then
					doIt = true
					a.nextAt = now + (if lod == 1 then midInt else farInt)
				end
			else
				doIt = forced
			end
			if doIt then
				local dt = math.min(now - a.lastT, 2)
				a.lastT = now
				a.dirty = false
				if lod <= 2 or a.reaction ~= nil then
					simulate(a, dt, now)
				end
				if a.alive then
					pose(a, if a.reaction ~= nil then math.min(lod, 1) else lod)
				end
			end
		end
		if #agents == before then
			i += 1
		end
	end
	if #partsBuf > 0 then
		workspace:BulkMoveTo(partsBuf, cfBuf, Enum.BulkMoveMode.FireCFrameChanged)
	end
	lastCost = (os.clock() - t0) * 1000
	local lvl = WorldMath.governorStep(governor, lastCost, math.clamp(frameDt, 0, 0.25),WorldTuning.BUDGET_UP_MS, WorldTuning.BUDGET_DOWN_MS, WorldTuning.GOVERNOR_UP_SECONDS, WorldTuning.GOVERNOR_DOWN_SECONDS)
	WorldCore.setGovernor(lvl)
end

------------------------------------------------------------------------------------------------ public
export type AddOpts = {
	bounds: Bounds,
	folder: Instance,
	seed: number,
	spawnAt: Vector3?, -- start here (gate) instead of a random pasture spot
	arrive: boolean?, -- play the drop-in
	mood: string?,
	finished: boolean?,
}

function CowAnimator.add(cow: CowHandle, plot: number, key: string, opts: AddOpts): Agent
	local rng = Random.new(opts.seed)
	local now = os.clock()
	local a: Agent = {
		cow = cow,
		plot = plot,
		key = key,
		folder = opts.folder,
		bounds = opts.bounds,
		rng = rng,
		x = 0,
		z = 0,
		y = opts.bounds.cf.Y,
		yaw = rng:NextNumber(-math.pi, math.pi),
		state = "idle",
		timer = rng:NextNumber(0.5, 4),
		tx = 0,
		tz = 0,
		waitT = 0,
		avoidAt = 0,
		speedK = rng:NextNumber(0.85, 1.15),
		phase = 0,
		walkBlend = 0,
		headPitch = 0,
		headYaw = 0,
		t = rng:NextNumber(0, 10),
		reaction = if opts.arrive then "arrive" else nil,
		reactT = 0,
		mood = opts.mood or "content",
		finished = opts.finished == true,
		lastT = now,
		lod = 2,
		nextAt = 0,
		lodAt = now + rng:NextNumber(0, WorldTuning.LOD_REEVAL),
		culled = false,
		leaving = false,
		onLeft = nil,
		dirty = true,
		alive = true,
	}
	if opts.spawnAt then
		local sp = opts.spawnAt :: Vector3
		a.x, a.z = sp.X, sp.Z
	else
		local hx, hz = inset(a)
		a.x, a.z = worldOf(a, rng:NextNumber(-hx, hx), rng:NextNumber(-hz, hz))
	end
	a.tx, a.tz = a.x, a.z
	if opts.spawnAt then
		pickTarget(a)
	end
	-- place at rest immediately so the first frame never shows a model at the origin
	CowModels.placeRest(cow, CFrame.new(a.x, a.y, a.z) * CFrame.Angles(0, a.yaw, 0))
	cow.model.Parent = opts.folder
	table.insert(agents, a)
	indexOf[a] = #agents
	local set = byPlot[plot]
	if set == nil then
		set = {}
		byPlot[plot] = set
	end
	set[a] = true
	return a
end

-- Remove an agent. animate = play the sink-out first. onDone runs once the model may be released.
function CowAnimator.remove(a: Agent, animate: boolean, onDone: (() -> ())?)
	if not a.alive then
		return
	end
	local function finish()
		detach(a)
		if onDone then
			onDone()
		end
	end
	if animate and not a.culled and a.lod <= 2 and not WorldCore.reducedMotion() then
		a.leaving = true
		a.reaction = "leave"
		a.reactT = 0
		a.onLeft = finish
	else
		finish()
	end
end

function CowAnimator.react(a: Agent, kind: string)
	if not a.alive or a.leaving then
		return
	end
	if WorldCore.reducedMotion() and kind ~= "deny" then
		return
	end
	a.reaction = kind
	a.reactT = 0
	a.dirty = true
end

function CowAnimator.setMood(a: Agent, mood: string, finished: boolean)
	a.mood = mood
	a.finished = finished
end

-- Call after CowModels.apply changed the model (re-poses frozen cows)
function CowAnimator.refresh(a: Agent)
	a.dirty = true
	if a.culled then
		return
	end
	CowModels.placeRest(a.cow, CFrame.new(a.x, a.y, a.z) * CFrame.Angles(0, a.yaw, 0))
end

function CowAnimator.positionOf(a: Agent): Vector3
	return Vector3.new(a.x, a.y, a.z)
end

function CowAnimator.isAlive(a: Agent): boolean
	return a.alive
end

export type AnimStats = { live: number, lod0: number, lod1: number, lod2: number, frozen: number, culled: number, frameMs: number, governor: number }

function CowAnimator.stats(): AnimStats
	local st: AnimStats = { live = #agents, lod0 = 0, lod1 = 0, lod2 = 0, frozen = 0, culled = 0, frameMs = lastCost, governor = governor.level }
	for _, a in agents do
		if a.culled then
			st.culled += 1
		elseif a.lod == 0 then
			st.lod0 += 1
		elseif a.lod == 1 then
			st.lod1 += 1
		elseif a.lod == 2 then
			st.lod2 += 1
		else
			st.frozen += 1
		end
	end
	return st
end

function CowAnimator.init(app: any)
	if initialized then
		return
	end
	initialized = true
	WorldCore.init(app)
	RunService.Heartbeat:Connect(onHeartbeat)
end

return CowAnimator
