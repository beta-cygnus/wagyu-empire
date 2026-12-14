--!nonstrict
-- M3b Workspace: GetServerTimeNow / DistributedGameTime on the virtual clock, Raycast / Spherecast /
-- Blockcast and GetPartBoundsInBox / InRadius / GetPartsInPart over parts treated as axis-aligned boxes
-- (the world-space AABB of each oriented part), legacy FindPartOnRay*, Camera (per-realm ViewportSize,
-- projection helpers), Terrain as a no-op BasePart.
return function(world, Instance, D, Enum)
	local m3b = world.m3b or {}
	world.m3b = m3b
	if m3b.Workspace then
		return m3b.Workspace
	end
	local Parts = require("./Parts")(world, Instance, D, Enum)
	local U = Parts.util
	local lib = Instance
	local M = {}
	m3b.Workspace = M
	local V3, V2, CF = D.Vector3, D.Vector2, D.CFrame
	local sched = world.scheduler

	---------------------------------------------------------------- RaycastResult
	local RR = { __type = "RaycastResult" }
	RR.__index = function(_, k)
		error(tostring(k) .. " is not a valid member of RaycastResult", 2)
	end
	RR.__tostring = function()
		return "RaycastResult"
	end
	local function result(part, pos, normal, dist)
		return table.freeze(setmetatable({
			Instance = part,
			Position = pos,
			Normal = normal,
			Material = U.P(part, "Material", Enum.Material.Plastic),
			Distance = dist,
		}, RR))
	end

	---------------------------------------------------------------- filtering
	local function filterFn(params)
		if params == nil then
			return function(p)
				return U.P(p, "CanQuery", true) ~= false
			end
		end
		local list = params.FilterDescendantsInstances or {}
		local include = params.FilterType == Enum.RaycastFilterType.Include
			or (params.FilterType ~= nil and params.FilterType.Name == "Whitelist")
		local respect = params.RespectCanCollide == true
		return function(p)
			if U.P(p, "CanQuery", true) == false then
				return false
			end
			if respect and U.P(p, "CanCollide", true) == false then
				return false
			end
			local inList = false
			for _, inst in ipairs(list) do
				if lib.is(inst) and (p == inst or p:IsDescendantOf(inst)) then
					inList = true
					break
				end
			end
			if include then
				return inList
			end
			return not inList
		end
	end
	M.filterFn = filterFn

	local function candidates(root)
		return Parts.partsIn(root or world.workspace)
	end

	---------------------------------------------------------------- ray vs AABB (slab test)
	-- Returns t in [0,1], axis (1..3), sign of the face normal; nil on miss or when origin starts inside.
	local function rayBox(o, d, mn, mx)
		local tmin, tmax = 0, 1
		local axis, sign = nil, 0
		for i = 1, 3 do
			local oi, di = o[i], d[i]
			if math.abs(di) < 1e-12 then
				if oi < mn[i] or oi > mx[i] then
					return nil
				end
			else
				local t1, t2 = (mn[i] - oi) / di, (mx[i] - oi) / di
				local s = -1
				if t1 > t2 then
					t1, t2 = t2, t1
					s = 1
				end
				if t1 > tmin then
					tmin = t1
					axis = i
					sign = s
				end
				if t2 < tmax then
					tmax = t2
				end
				if tmin > tmax then
					return nil
				end
			end
		end
		if axis == nil then
			return nil -- origin inside the box: Roblox ignores it
		end
		return tmin, axis, sign
	end

	local function cast(origin, direction, params, inflate)
		if D.typeof(origin) ~= "Vector3" or D.typeof(direction) ~= "Vector3" then
			error("Raycast: origin and direction must be Vector3", 3)
		end
		local keep = filterFn(params)
		local o = { origin.X, origin.Y, origin.Z }
		local d = { direction.X, direction.Y, direction.Z }
		local best, bestT, bestAxis, bestSign = nil, math.huge, nil, 0
		for _, p in ipairs(candidates()) do
			if keep(p) then
				local a, b, c, e, f, g = Parts.aabb(p)
				local ix, iy, iz = 0, 0, 0
				if inflate then
					ix, iy, iz = inflate.X, inflate.Y, inflate.Z
				end
				local t, axis, sign = rayBox(o, d, { a - ix, b - iy, c - iz }, { e + ix, f + iy, g + iz })
				if t and t < bestT then
					best, bestT, bestAxis, bestSign = p, t, axis, sign
				end
			end
		end
		if best == nil then
			return nil
		end
		local pos = origin + direction * bestT
		local n = { 0, 0, 0 }
		n[bestAxis] = bestSign
		return result(best, pos, V3.new(n[1], n[2], n[3]), direction.Magnitude * bestT)
	end
	M.cast = cast

	---------------------------------------------------------------- overlap queries
	local function overlaps(a1, b1, c1, d1, e1, f1, a2, b2, c2, d2, e2, f2)
		return a1 <= d2 and d1 >= a2 and b1 <= e2 and e1 >= b2 and c1 <= f2 and f1 >= c2
	end
	local function boxQuery(mnx, mny, mnz, mxx, mxy, mxz, params, exclude)
		local keep = filterFn(params)
		local maxParts = params and tonumber(params.MaxParts) or 0
		local out = {}
		for _, p in ipairs(candidates()) do
			if p ~= exclude and keep(p) then
				local a, b, c, d, e, f = Parts.aabb(p)
				if overlaps(mnx, mny, mnz, mxx, mxy, mxz, a, b, c, d, e, f) then
					table.insert(out, p)
					if maxParts > 0 and #out >= maxParts then
						break
					end
				end
			end
		end
		return out
	end

	local function legacyIgnore(ignore, include)
		local p = D.RaycastParams.new()
		local list = {}
		if lib.is(ignore) then
			list = { ignore }
		elseif type(ignore) == "table" then
			list = ignore
		end
		p.FilterDescendantsInstances = list
		if include then
			p.FilterType = Enum.RaycastFilterType.Include
		end
		return p
	end

	local function findPartOnRay(ray, params)
		local r = cast(ray.Origin, ray.Direction, params, nil)
		if r == nil then
			return nil, ray.Origin + ray.Direction, V3.zero, Enum.Material.Air
		end
		return r.Instance, r.Position, r.Normal, r.Material
	end

	lib.registerMethods("WorldRoot", {
		Raycast = function(_self, origin, direction, params)
			return cast(origin, direction, params, nil)
		end,
		Spherecast = function(_self, position, radius, direction, params)
			local r = tonumber(radius) or 0
			return cast(position, direction, params, V3.new(r, r, r))
		end,
		Shapecast = function(_self, part, direction, params)
			local s = Parts.sizeOf(part) / 2
			return cast(Parts.cfOf(part).Position, direction, params, s)
		end,
		Blockcast = function(_self, cframe, size, direction, params)
			local a, b, c, d, e, f = Parts.boxAabb(cframe, size)
			return cast(cframe.Position, direction, params, V3.new((d - a) / 2, (e - b) / 2, (f - c) / 2))
		end,
		GetPartBoundsInBox = function(_self, cframe, size, params)
			local a, b, c, d, e, f = Parts.boxAabb(cframe, size)
			return boxQuery(a, b, c, d, e, f, params, nil)
		end,
		GetPartBoundsInRadius = function(_self, position, radius, params)
			local r = tonumber(radius) or 0
			local keep = filterFn(params)
			local out = {}
			for _, p in ipairs(candidates()) do
				if keep(p) then
					local a, b, c, d, e, f = Parts.aabb(p)
					local cx = math.clamp(position.X, a, d)
					local cy = math.clamp(position.Y, b, e)
					local cz = math.clamp(position.Z, c, f)
					local dx, dy, dz = position.X - cx, position.Y - cy, position.Z - cz
					if dx * dx + dy * dy + dz * dz <= r * r then
						table.insert(out, p)
					end
				end
			end
			return out
		end,
		GetPartsInPart = function(_self, part, params)
			local a, b, c, d, e, f = Parts.aabb(part)
			return boxQuery(a, b, c, d, e, f, params, part)
		end,
		FindPartsInRegion3 = function(_self, region, ignore, maxParts)
			local p = legacyIgnore(ignore, false)
			p.MaxParts = tonumber(maxParts) or 20
			local a, b, c, d, e, f = Parts.boxAabb(region.CFrame, region.Size)
			return boxQuery(a, b, c, d, e, f, p, nil)
		end,
		FindPartsInRegion3WithIgnoreList = function(_self, region, ignore, maxParts)
			local p = legacyIgnore(ignore, false)
			p.MaxParts = tonumber(maxParts) or 20
			local a, b, c, d, e, f = Parts.boxAabb(region.CFrame, region.Size)
			return boxQuery(a, b, c, d, e, f, p, nil)
		end,
		FindPartsInRegion3WithWhiteList = function(_self, region, list, maxParts)
			local p = legacyIgnore(list, true)
			p.MaxParts = tonumber(maxParts) or 20
			local a, b, c, d, e, f = Parts.boxAabb(region.CFrame, region.Size)
			return boxQuery(a, b, c, d, e, f, p, nil)
		end,
		FindPartOnRay = function(_self, ray, ignore)
			return findPartOnRay(ray, legacyIgnore(ignore, false))
		end,
		FindPartOnRayWithIgnoreList = function(_self, ray, ignore)
			return findPartOnRay(ray, legacyIgnore(ignore, false))
		end,
		FindPartOnRayWithWhitelist = function(_self, ray, list)
			return findPartOnRay(ray, legacyIgnore(list, true))
		end,
		IsRegion3Empty = function(_self, region, ignore)
			local a, b, c, d, e, f = Parts.boxAabb(region.CFrame, region.Size)
			return #boxQuery(a, b, c, d, e, f, legacyIgnore(ignore, false), nil) == 0
		end,
		ArePartsTouchingOthers = function(_self, partList, overlapIgnored)
			local pad = tonumber(overlapIgnored) or 0.000001
			local set = {}
			for _, p in ipairs(partList) do
				set[p] = true
			end
			for _, p in ipairs(partList) do
				local a, b, c, d, e, f = Parts.aabb(p)
				for _, q in ipairs(boxQuery(a + pad, b + pad, c + pad, d - pad, e - pad, f - pad, nil, p)) do
					if not set[q] then
						return true
					end
				end
			end
			return false
		end,
		BulkMoveTo = function(_self, partList, cframeList)
			for i, p in ipairs(partList) do
				local c = cframeList[i]
				if c then
					Parts.setCFrame(p, c)
				end
			end
		end,
	})

	lib.registerMethods("Workspace", {
		GetServerTimeNow = function()
			return sched:now()
		end,
		GetRealPhysicsFPS = function()
			return 60
		end,
		GetNumAwakeParts = function()
			return 0
		end,
		GetPhysicsThrottling = function()
			return 100
		end,
		PGSIsEnabled = function()
			return true
		end,
		SetInsertPoint = function() end,
		JoinToOutsiders = function() end,
		UnjoinFromOutsiders = function() end,
	})
	U.readonly("Workspace", {
		DistributedGameTime = function()
			return sched:elapsed()
		end,
	})
	U.defineProps("Workspace", {
		Gravity = { "number", 196.2 },
		FallenPartsDestroyHeight = { "number", -500 },
		AirDensity = { "number", 0.0012 },
		GlobalWind = { "Vector3", V3.zero },
		StreamingEnabled = { "boolean", false },
		FilteringEnabled = { "boolean", true },
		CurrentCamera = { "Instance" },
	})

	---------------------------------------------------------------- Camera
	local function viewportFor(realm)
		local p = world:playerForRealm(realm)
		local vp = world.viewport
		if p then
			local o = world.playerOpts[p.UserId]
			if o and type(o.viewport) == "table" then
				vp = o.viewport
			end
		end
		return V2.new(vp[1], vp[2])
	end
	M.viewportFor = viewportFor

	local function insetTop()
		local gs = m3b.GuiService
		if gs then
			return gs.insetTop()
		end
		return 58
	end

	U.defineProps("Camera", {
		CFrame = { "CFrame", CF.new(0, 20, 20) },
		Focus = { "CFrame", CF.identity },
		FieldOfView = { "number", 70, min = 1, max = 120 },
		CameraType = { "Enum.CameraType", Enum.CameraType.Custom },
		CameraSubject = { "Instance" },
		HeadLocked = { "boolean", true },
		HeadScale = { "number", 1 },
		DiagonalFieldOfView = { "number", 88.88 },
		MaxAxisFieldOfView = { "number", 70 },
		FieldOfViewMode = { "Enum.FieldOfViewMode", Enum.FieldOfViewMode.Vertical },
	})
	U.readonly("Camera", {
		ViewportSize = function()
			return viewportFor(sched:currentRealm())
		end,
		NearPlaneZ = function()
			return -0.1
		end,
		CoordinateFrame = function(self)
			return U.P(self, "CFrame", CF.identity)
		end,
	})

	local function project(cam, pos)
		local c = U.P(cam, "CFrame", CF.identity)
		local vp = viewportFor(sched:currentRealm())
		local p = c:PointToObjectSpace(pos)
		local depth = -p.Z
		local f = (vp.Y / 2) / math.tan(math.rad(U.P(cam, "FieldOfView", 70)) / 2)
		local x, y
		if math.abs(depth) < 1e-9 then
			x, y = vp.X / 2, vp.Y / 2
		else
			x = vp.X / 2 + (p.X / depth) * f
			y = vp.Y / 2 - (p.Y / depth) * f
		end
		local onScreen = depth > 0 and x >= 0 and x <= vp.X and y >= 0 and y <= vp.Y
		return x, y, depth, onScreen
	end
	local function unproject(cam, x, y, depth)
		local c = U.P(cam, "CFrame", CF.identity)
		local vp = viewportFor(sched:currentRealm())
		local f = (vp.Y / 2) / math.tan(math.rad(U.P(cam, "FieldOfView", 70)) / 2)
		local dirLocal = V3.new((x - vp.X / 2) / f, -(y - vp.Y / 2) / f, -1).Unit
		local dir = c:VectorToWorldSpace(dirLocal)
		local origin = c.Position + dir * 0.1
		return D.Ray.new(origin, dir * (tonumber(depth) or 1))
	end

	lib.registerMethods("Camera", {
		WorldToViewportPoint = function(self, pos)
			local x, y, depth, on = project(self, pos)
			return V3.new(x, y, depth), on
		end,
		WorldToScreenPoint = function(self, pos)
			local x, y, depth, on = project(self, pos)
			return V3.new(x, y - insetTop(), depth), on
		end,
		ViewportPointToRay = function(self, x, y, depth)
			return unproject(self, x, y, depth)
		end,
		ScreenPointToRay = function(self, x, y, depth)
			return unproject(self, x, y + insetTop(), depth)
		end,
		GetPartsObscuringTarget = function()
			return {}
		end,
		GetRenderCFrame = function(self)
			return U.P(self, "CFrame", CF.identity)
		end,
		GetRoll = function(self)
			return lib.rec(self).internal.roll or 0
		end,
		SetRoll = function(self, r)
			lib.rec(self).internal.roll = tonumber(r) or 0
		end,
		Interpolate = function(self, endPos, endFocus)
			self.CFrame = endPos
			self.Focus = endFocus
		end,
		ZoomToExtents = function() end,
		PanUnits = function() end,
		TiltUnits = function()
			return true
		end,
	})

	---------------------------------------------------------------- Terrain (no-op voxel API)
	local terrainNoop = {}
	for _, n in ipairs({
		"FillBlock", "FillBall", "FillCylinder", "FillRegion", "FillWedge", "Clear", "ReplaceMaterial",
		"WriteVoxels", "WriteVoxelChannels", "PasteRegion", "ConvertToSmooth",
	}) do
		terrainNoop[n] = function() end
	end
	terrainNoop.ReadVoxels = function()
		return {}, {}
	end
	terrainNoop.ReadVoxelChannels = function()
		return {}
	end
	terrainNoop.CopyRegion = function()
		return nil
	end
	terrainNoop.CountCells = function()
		return 0
	end
	terrainNoop.SetMaterialColor = function(self, material, color)
		local i = lib.rec(self).internal
		i.matColors = i.matColors or {}
		i.matColors[material] = color
	end
	terrainNoop.GetMaterialColor = function(self, material)
		local i = lib.rec(self).internal
		return (i.matColors and i.matColors[material]) or D.Color3.fromRGB(128, 128, 128)
	end
	terrainNoop.CellCenterToWorld = function(_self, x, y, z)
		return V3.new(x * 4 + 2, y * 4 + 2, z * 4 + 2)
	end
	terrainNoop.CellCornerToWorld = function(_self, x, y, z)
		return V3.new(x * 4, y * 4, z * 4)
	end
	terrainNoop.WorldToCell = function(_self, p)
		return V3.new(math.floor(p.X / 4), math.floor(p.Y / 4), math.floor(p.Z / 4))
	end
	terrainNoop.WorldToCellPreferSolid = terrainNoop.WorldToCell
	terrainNoop.WorldToCellPreferEmpty = terrainNoop.WorldToCell
	lib.registerMethods("Terrain", terrainNoop)

	local ws = world.workspace
	if ws and lib.findChild(ws, "Terrain") == nil then
		local t = lib.create("Terrain")
		lib.rec(t).name = "Terrain"
		Instance.rawSet(t, "Anchored", true)
		lib.rec(t).parent = nil
		require("../Instance").setParent(t, ws)
	end

	world.physics = M
	U.retrofit()
	return M
end
