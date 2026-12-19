--!strict
-- WorldMath (G13b): the pure decisions of the client world, unit-tested headlessly
-- (tests/specs/WorldMath.spec.luau). No Roblox API, no requires: everything is plain numbers and tables.

local WorldMath = {}

local function finite(x: any): boolean
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end
WorldMath.finite = finite

local function clamp(x: number, lo: number, hi: number): number
	if x < lo then
		return lo
	elseif x > hi then
		return hi
	end
	return x
end
WorldMath.clamp = clamp

-- djb2 string hash -> integer 0 .. 2^31-1 (deterministic on every client)
function WorldMath.hash(s: any): number
	local str = if type(s) == "string" then s else tostring(s)
	local h = 5381
	for i = 1, #str do
		h = (h * 33 + string.byte(str, i)) % 2147483648
	end
	return h
end

-- "c2" before "c10": shorter ids first, then alphabetical (same rule as PlotSummary.idLess)
function WorldMath.idLess(a: string, b: string): boolean
	if #a ~= #b then
		return #a < #b
	end
	return a < b
end

-- Visual tier 0..5 of a facility level. 0 = nothing built. Matches G5 Facilities.visualTier + 1
-- (floor((level - 1) * 5 / maxLevel) + 1) when maxLevel is known, else fixed thresholds.
function WorldMath.tierOf(level: any, maxLevel: any, thresholds: { number }?): number
	if not finite(level) or level < 1 then
		return 0
	end
	local lv = math.floor(level)
	if finite(maxLevel) and maxLevel >= 1 then
		local t = math.floor((math.min(lv, maxLevel) - 1) * 5 / maxLevel) + 1
		return clamp(t, 1, 5)
	end
	local th = thresholds or { 1, 3, 6, 10, 15 }
	local t = 0
	for _, need in th do
		if lv >= need then
			t += 1
		end
	end
	return clamp(t, 1, 5)
end

-- Growth fraction 0..1 from weight and target weight
function WorldMath.growthFraction(weight: any, target: any): number
	if not finite(weight) or not finite(target) or target <= 0 then
		return 0
	end
	return clamp(weight / target, 0, 1)
end

-- Visual scale of a cow: g = growth fraction 0..1, frame = genes.frame 0..100 (nil = average)
function WorldMath.cowScale(g: any, frame: any, minS: number?, maxS: number?, step: number?): number
	local gg = if finite(g) then clamp(g, 0, 1) else 1
	local frameK = 1
	if finite(frame) then
		frameK = 0.94 + 0.12 * clamp(frame, 0, 100) / 100
	end
	local s = (0.42 + 0.58 * gg) * frameK
	local st = step or 0.02
	s = math.floor(s / st + 0.5) * st
	return clamp(s, minS or 0.40, maxS or 1.15)
end

-- Display mood from welfare numbers
function WorldMath.moodOf(stress: any, health: any, stressedAt: number?, sickBelow: number?): string
	if finite(health) and health < (sickBelow or 40) then
		return "sick"
	end
	if finite(stress) and stress >= (stressedAt or 70) then
		return "stressed"
	end
	return "content"
end

-- LOD band for a distance: 0 near, 1 mid, 2 far, 3 frozen, 4 culled.
-- wasCulled adds hysteresis so a plot at the edge does not flicker.
function WorldMath.lodFor(distance: number, near: number, mid: number, far: number, cull: number, wasCulled: boolean?, hysteresis: number?): number
	if wasCulled and distance > cull - (hysteresis or 40) then
		return 4
	end
	if distance <= near then
		return 0
	elseif distance <= mid then
		return 1
	elseif distance <= far then
		return 2
	elseif distance <= cull then
		return 3
	end
	return 4
end

-- Smallest signed difference b - a between two angles (radians), in (-pi, pi]
function WorldMath.angleDiff(a: number, b: number): number
	local d = (b - a) % (2 * math.pi)
	if d > math.pi then
		d -= 2 * math.pi
	end
	return d
end

-- Move angle `current` toward `target` by at most maxDelta (radians)
function WorldMath.stepAngle(current: number, target: number, maxDelta: number): number
	local d = WorldMath.angleDiff(current, target)
	if math.abs(d) <= maxDelta then
		return target
	end
	return current + (if d > 0 then maxDelta else -maxDelta)
end

-- Yaw (radians) facing from (x1, z1) to (x2, z2) for a model whose front is -Z
function WorldMath.yawTowards(x1: number, z1: number, x2: number, z2: number): number
	return math.atan2(-(x2 - x1), -(z2 - z1))
end

-- Best wander target among `tries` random candidates inside the rectangle [-hx, hx] x [-hz, hz]
-- (pasture-local). `others` = list of {x, z} occupied points. random() returns [0, 1).
-- Accepts a candidate at once if its clearance >= spacing.
function WorldMath.pickTarget(random: () -> number, hx: number, hz: number, others: { { number } }, spacing: number, tries: number?): (number, number)
	local bestX, bestZ, bestD = 0, 0, -1
	local n = tries or 6
	local ax = math.max(0, hx)
	local az = math.max(0, hz)
	for _ = 1, n do
		local x = (random() * 2 - 1) * ax
		local z = (random() * 2 - 1) * az
		local minD = math.huge
		for _, p in others do
			local dx, dz = p[1] - x, p[2] - z
			local d = math.sqrt(dx * dx + dz * dz)
			if d < minD then
				minD = d
			end
		end
		if minD > bestD then
			bestX, bestZ, bestD = x, z, minD
		end
		if minD >= spacing then
			break
		end
	end
	return bestX, bestZ
end

-- Which care action a world tap performs.
-- actions: ordered list of { id }, readyAt: cow.care ({[id] = unix time ready}), now: server time,
-- unlocked(action) -> boolean. Returns (actionId?, secondsUntilSomethingIsReady)
function WorldMath.chooseCare(actions: { any }, readyAt: any, now: number, unlocked: (any) -> boolean, preferred: string?): (string?, number)
	local care = if type(readyAt) == "table" then readyAt else {}
	local soonest = math.huge
	local function readyIn(id: string): number
		local t = care[id]
		if not finite(t) then
			return 0
		end
		return math.max(0, t - now)
	end
	-- preferred action first, then config order
	local ordered: { any } = {}
	for _, a in actions do
		if type(a) == "table" and type(a.id) == "string" and a.id == preferred then
			table.insert(ordered, a)
		end
	end
	for _, a in actions do
		if type(a) == "table" and type(a.id) == "string" and a.id ~= preferred then
			table.insert(ordered, a)
		end
	end
	for _, a in ordered do
		if unlocked(a) then
			local w = readyIn(a.id)
			if w <= 0 then
				return a.id, 0
			end
			if w < soonest then
				soonest = w
			end
		end
	end
	return nil, if soonest == math.huge then 0 else soonest
end

-- Cooldown bubble text: "⏳ 12s", "⏳ 1m 05s", or "⏳" when unknown
function WorldMath.waitText(seconds: number?): string
	if not finite(seconds) or (seconds :: number) <= 0 then
		return "⏳"
	end
	local s = math.ceil(seconds :: number)
	if s < 60 then
		return string.format("⏳ %ds", s)
	end
	return string.format("⏳ %dm %02ds", s // 60, s % 60)
end

-- World label text clipped to at most maxChars characters (code points) without ever splitting a multi-byte
-- UTF-8 sequence (a cut byte draws a missing-glyph box on the real engine, STUDIO round C). A clipped text ends
-- in "…" (counted in maxChars, trailing spaces before it dropped). Invalid UTF-8 keeps only its ASCII bytes.
-- Non-strings are tostring'd; a non-finite or missing maxChars means no limit.
function WorldMath.clipText(text: any, maxChars: number?): string
	local s = if type(text) == "string" then text else tostring(text)
	local n = utf8.len(s)
	if n == nil then
		s = (string.gsub(s, "[\128-\255]", ""))
		n = #s
	end
	local count = n :: number
	if not finite(maxChars) then
		return s
	end
	local cap = math.max(1, math.floor(maxChars :: number))
	if count <= cap then
		return s
	end
	local cut = utf8.offset(s, cap) or (#s + 1)
	local head = string.match(string.sub(s, 1, cut - 1), "^(.-)%s*$") or ""
	return head .. "…"
end

-- Ordered ids of the local cows to render: drop non-tables and lock == "processing", sort by idLess, cap.
function WorldMath.localCowIds(cows: any, cap: number): { string }
	local ids: { string } = {}
	if type(cows) ~= "table" then
		return ids
	end
	for id, cow in cows do
		if type(id) == "string" and type(cow) == "table" and cow.lock ~= "processing" then
			table.insert(ids, id)
		end
	end
	table.sort(ids, WorldMath.idLess)
	while #ids > cap do
		table.remove(ids)
	end
	return ids
end

-- Hint carriers: (World.Cow id?, World.CowReady id?) from an ordered id list and the cow table
function WorldMath.hintCows(ids: { string }, cows: any): (string?, string?)
	if type(cows) ~= "table" then
		return nil, nil
	end
	local careable: string? = nil
	local ready: string? = nil
	for _, id in ids do
		local cow = cows[id]
		if type(cow) == "table" then
			if careable == nil and cow.lock == nil and cow.stage ~= "finished" then
				careable = id
			end
			if ready == nil and cow.lock == nil and not cow.keep and cow.stage == "finished" then
				ready = id
			end
		end
	end
	if careable == nil then
		careable = ids[1]
	end
	return careable, ready
end

-- Screen a building opens. screenUnlocked(id) -> boolean. Returns (screenId?, params-free reason)
-- reason: "screen" | "facilities" | "locked"
function WorldMath.buildingRoute(facilityId: string, level: number, map: { [string]: string }, screenUnlocked: (string) -> boolean): (string?, string)
	local screen = map[facilityId]
	if level >= 1 and screen ~= nil and screenUnlocked(screen) then
		return screen, "screen"
	end
	if screenUnlocked("Facilities") then
		return "Facilities", "facilities"
	end
	return nil, "locked"
end

-- Festival colour set index 1..sets for an event id
function WorldMath.festivalSet(eventId: any, sets: number): number
	if sets < 1 then
		return 1
	end
	return WorldMath.hash(eventId) % sets + 1
end

-- Frame-budget governor. g = { level, overFor, underFor, costMs }. Returns the new level (0..2).
function WorldMath.governorStep(g: { level: number, overFor: number, underFor: number, costMs: number }, sampleMs: number, dt: number, upMs: number, downMs: number, upSeconds: number, downSeconds: number): number
	if not finite(sampleMs) or not finite(dt) or dt <= 0 then
		return g.level
	end
	local k = 1 - 0.5 ^ math.min(dt, 1) -- half-life 1 s smoothing
	g.costMs += (sampleMs - g.costMs) * k
	if g.costMs > upMs then
		g.overFor += dt
		g.underFor = 0
		if g.overFor >= upSeconds and g.level < 2 then
			g.level += 1
			g.overFor = 0
		end
	elseif g.costMs < downMs then
		g.underFor += dt
		g.overFor = 0
		if g.underFor >= downSeconds and g.level > 0 then
			g.level -= 1
			g.underFor = 0
		end
	else
		g.overFor = 0
		g.underFor = 0
	end
	return g.level
end

-- Ease helpers (t in 0..1)
function WorldMath.easeOutBack(t: number): number
	local x = clamp(t, 0, 1)
	local c1 = 1.70158
	local c3 = c1 + 1
	return 1 + c3 * (x - 1) ^ 3 + c1 * (x - 1) ^ 2
end

function WorldMath.easeInOut(t: number): number
	local x = clamp(t, 0, 1)
	return x * x * (3 - 2 * x)
end

-- Hex "#RRGGBB" -> r, g, b (0..255) or nil
function WorldMath.parseHex(hex: any): (number?, number?, number?)
	if type(hex) ~= "string" then
		return nil, nil, nil
	end
	local h = string.match(hex, "^#?(%x%x%x%x%x%x)$")
	if h == nil then
		return nil, nil, nil
	end
	return tonumber(string.sub(h, 1, 2), 16), tonumber(string.sub(h, 3, 4), 16), tonumber(string.sub(h, 5, 6), 16)
end

WorldMath.order = 2
function WorldMath.init(_app: any) end

return WorldMath
