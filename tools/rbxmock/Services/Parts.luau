--!nonstrict
-- M3b Parts: BasePart Position / CFrame / Size / Orientation / Rotation coupling, Color <-> BrickColor,
-- PVInstance pivots (BasePart + Model), Model bounding boxes, Touched / TouchEnded fired by a test hook:
--   world.parts.touch(a, b)   world.parts.untouch(a, b)   world.parts.touchCharacter(player, part)
-- Also hosts M.util, the small helper set shared by every M3b module (typed property bags, notify, ...).
-- Shape: function(world, Instance(lib), D, Enum) -> module table; idempotent per world.
local Signal = require("../Signal")

return function(world, Instance, D, Enum)
	local m3b = world.m3b or {}
	world.m3b = m3b
	if m3b.Parts then
		return m3b.Parts
	end
	local lib = Instance
	local M = {}
	m3b.Parts = M
	local NIL = lib.NIL
	local V3, CF = D.Vector3, D.CFrame
	local abs, rad, deg = math.abs, math.rad, math.deg

	---------------------------------------------------------------- shared util
	local U = {}
	M.util = U

	-- Raw property read: stored value, else class default, else fb. Never resolves children or getters.
	function U.P(inst, key, fb)
		local rec = lib.rec(inst)
		local v = rec.props[key]
		if v == NIL then
			return fb
		end
		if v == nil then
			v = lib.defaultFor(rec, key)
		end
		if v == nil then
			return fb
		end
		return v
	end

	-- Fire Changed(key) and GetPropertyChangedSignal(key) for a value the engine computed.
	function U.notify(inst, key)
		local rec = lib.rec(inst)
		if rec.signals and rec.signals.Changed then
			Signal.fire(rec.signals.Changed, key)
		end
		if rec.propSignals and rec.propSignals[key] then
			Signal.fire(rec.propSignals[key])
		end
	end

	function U.coerce(value, want)
		local tv = D.typeof(value)
		if want == nil or want == "any" then
			return true, value
		elseif want == "number" then
			if tv == "number" then
				return true, value
			end
			if tv == "string" and tonumber(value) then
				return true, tonumber(value)
			end
			return false
		elseif want == "string" then
			if tv == "string" then
				return true, value
			end
			if tv == "number" then
				return true, tostring(value)
			end
			return false
		elseif want == "boolean" then
			return tv == "boolean", value
		elseif want == "Instance" then
			return value == nil or tv == "Instance", value
		elseif string.sub(want, 1, 5) == "Enum." then
			local en = Enum[string.sub(want, 6)]
			if tv == "EnumItem" then
				return value.EnumType == en, value
			elseif tv == "string" then
				local it = en:FromName(value)
				return it ~= nil, it
			elseif tv == "number" then
				local it = en:FromValue(value)
				return it ~= nil, it
			end
			return false
		end
		return tv == want, value
	end

	function U.typeError(key, want, value, level)
		local w = want
		if string.sub(w, 1, 5) == "Enum." then
			w = "EnumItem"
		end
		error("Unable to assign property " .. tostring(key) .. ". " .. w .. " expected, got " .. D.typeof(value), level or 3)
	end

	local defaults = {} -- className -> { key -> default }
	U.defaults = defaults

	function U.applyDefaults(inst, className)
		local d = defaults[className]
		if not d then
			return
		end
		local rec = lib.rec(inst)
		local def = lib.classDef(rec.class)
		for k, v in pairs(d) do
			if rec.props[k] == nil then
				local pd = def and def.props[k]
				if not (pd and pd.default ~= nil) then
					rec.props[k] = v
				end
			end
		end
	end

	-- spec[key] = { want, default, min = n?, max = n?, readonly = bool?, set = fn(self, v) -> v? }
	-- `set` may return a replacement value; returning nil keeps v. onSet(self, key, v) runs after storing.
	function U.defineProps(className, spec, onSet)
		local d = defaults[className] or {}
		defaults[className] = d
		local setters = {}
		for key, s in pairs(spec) do
			if s[2] ~= nil then
				d[key] = s[2]
			end
			setters[key] = function(self, value)
				if s.readonly then
					error("Unable to assign property " .. key .. ". Property is read only", 3)
				end
				local ok, v = U.coerce(value, s[1])
				if not ok then
					U.typeError(key, s[1], value, 4)
				end
				if type(v) == "number" and v == v then
					if s.min and v < s.min then
						v = s.min
					end
					if s.max and v > s.max then
						v = s.max
					end
				end
				if s.set then
					local r = s.set(self, v)
					if r ~= nil then
						v = r
					end
				end
				lib.rawSet(self, key, v)
				if onSet then
					onSet(self, key, v)
				end
			end
		end
		lib.registerSetters(className, setters)
		lib.registerInit(className, function(self)
			U.applyDefaults(self, className)
		end)
	end

	-- Read-only computed properties: getter plus a setter that refuses writes like Roblox.
	function U.readonly(className, getters)
		local setters = {}
		for key in pairs(getters) do
			setters[key] = function()
				error("Unable to assign property " .. key .. ". Property is read only", 3)
			end
		end
		lib.registerGetters(className, getters)
		lib.registerSetters(className, setters)
	end

	-- Apply registered defaults to instances that already exist (services, project-loaded trees).
	function U.retrofit()
		local list = lib.descendants(world.game)
		table.insert(list, 1, world.game)
		for _, inst in ipairs(list) do
			local c = lib.rec(inst).class
			for cls in pairs(defaults) do
				if lib.isA(c, cls) then
					U.applyDefaults(inst, cls)
				end
			end
		end
	end

	function U.isLive(inst)
		local rec = lib.rec(inst)
		return rec ~= nil and not rec.destroyed
	end

	function U.inWorkspace(inst)
		return inst == world.workspace or inst:IsDescendantOf(world.workspace)
	end

	---------------------------------------------------------------- geometry helpers
	local function cfOf(part)
		return U.P(part, "CFrame", CF.identity)
	end
	local function sizeOf(part)
		return U.P(part, "Size", V3.new(4, 1, 2))
	end
	M.cfOf = cfOf
	M.sizeOf = sizeOf

	-- World-space axis-aligned bounds of a part's oriented box: minx, miny, minz, maxx, maxy, maxz.
	function M.aabb(part)
		return M.boxAabb(cfOf(part), sizeOf(part))
	end
	function M.boxAabb(c, size)
		local hx, hy, hz = size.X / 2, size.Y / 2, size.Z / 2
		local ex = abs(c[1]) * hx + abs(c[2]) * hy + abs(c[3]) * hz
		local ey = abs(c[4]) * hx + abs(c[5]) * hy + abs(c[6]) * hz
		local ez = abs(c[7]) * hx + abs(c[8]) * hy + abs(c[9]) * hz
		return c.X - ex, c.Y - ey, c.Z - ez, c.X + ex, c.Y + ey, c.Z + ez
	end

	function M.isPart(inst)
		local c = lib.rec(inst).class
		return lib.isA(c, "BasePart") and c ~= "Terrain"
	end

	function M.partsIn(root)
		local out = {}
		if M.isPart(root) then
			table.insert(out, root)
		end
		for _, d in ipairs(lib.descendants(root)) do
			if M.isPart(d) then
				table.insert(out, d)
			end
		end
		return out
	end

	local function orientationOf(c)
		local rx, ry, rz = c:ToOrientation()
		return V3.new(deg(rx), deg(ry), deg(rz))
	end
	local function rotationOf(c)
		local rx, ry, rz = c:ToEulerAnglesXYZ()
		return V3.new(deg(rx), deg(ry), deg(rz))
	end

	-- Canonical CFrame write: keeps Position / Orientation / Rotation in step (each fires its own Changed).
	local function setCFrame(part, c)
		lib.rawSet(part, "CFrame", c)
		lib.rawSet(part, "Position", c.Position)
		lib.rawSet(part, "Orientation", orientationOf(c))
		lib.rawSet(part, "Rotation", rotationOf(c))
	end
	M.setCFrame = setCFrame

	---------------------------------------------------------------- BasePart properties
	U.defineProps("BasePart", {
		CFrame = {
			"CFrame",
			CF.identity,
			set = function(self, c)
				setCFrame(self, c)
			end,
		},
		Position = {
			"Vector3",
			V3.zero,
			set = function(self, p)
				local c = cfOf(self)
				setCFrame(self, CF.new(p) * c.Rotation)
			end,
		},
		Orientation = {
			"Vector3",
			V3.zero,
			set = function(self, o)
				local c = cfOf(self)
				setCFrame(self, CF.new(c.Position) * CF.fromOrientation(rad(o.X), rad(o.Y), rad(o.Z)))
				return orientationOf(cfOf(self))
			end,
		},
		Rotation = {
			"Vector3",
			V3.zero,
			set = function(self, o)
				local c = cfOf(self)
				setCFrame(self, CF.new(c.Position) * CF.fromEulerAnglesXYZ(rad(o.X), rad(o.Y), rad(o.Z)))
				return rotationOf(cfOf(self))
			end,
		},
		Size = {
			"Vector3",
			V3.new(4, 1, 2),
			set = function(_self, s)
				local function c(x)
					if x ~= x then
						return 0.001
					end
					return math.clamp(x, 0.001, 2048)
				end
				return V3.new(c(s.X), c(s.Y), c(s.Z))
			end,
		},
		PivotOffset = { "CFrame", CF.identity },
		Color = {
			"Color3",
			D.Color3.fromRGB(163, 162, 165),
			set = function(self, col)
				lib.rawSet(self, "BrickColor", D.BrickColor.new(col))
			end,
		},
		BrickColor = {
			"BrickColor",
			nil,
			set = function(self, bc)
				lib.rawSet(self, "Color", bc.Color)
			end,
		},
		Anchored = { "boolean", false },
		CanCollide = { "boolean", true },
		CanTouch = { "boolean", true },
		CanQuery = { "boolean", true },
		Massless = { "boolean", false },
		CastShadow = { "boolean", true },
		Locked = { "boolean", false },
		Transparency = { "number", 0 },
		Reflectance = { "number", 0 },
		Material = { "Enum.Material", Enum.Material.Plastic },
		CollisionGroup = { "string", "Default" },
		AssemblyLinearVelocity = { "Vector3", V3.zero },
		AssemblyAngularVelocity = { "Vector3", V3.zero },
	})
	U.defineProps("Part", { Shape = { "Enum.PartType", Enum.PartType.Block } })

	local function massOf(part)
		if U.P(part, "Massless", false) then
			return 0
		end
		local s = sizeOf(part)
		return s.X * s.Y * s.Z * 0.7
	end
	U.readonly("BasePart", {
		Mass = function(self)
			return massOf(self)
		end,
		AssemblyMass = function(self)
			return massOf(self)
		end,
		AssemblyRootPart = function(self)
			return self
		end,
		ExtentsCFrame = function(self)
			return cfOf(self)
		end,
		ExtentsSize = function(self)
			return sizeOf(self)
		end,
	})

	---------------------------------------------------------------- touches
	local touching = setmetatable({}, { __mode = "k" }) -- part -> { [other] = true }
	M.touching = touching

	local function canTouch(p)
		return U.isLive(p) and U.P(p, "CanTouch", true) ~= false
	end
	local function humanoidOf(part)
		local model = lib.rec(part).parent
		if model and lib.rec(model).class == "Model" then
			for _, c in ipairs(lib.rec(model).children) do
				if lib.isA(lib.rec(c).class, "Humanoid") then
					return c
				end
			end
		end
		return nil
	end

	-- Test hook: a and b start touching. Fires a.Touched(b), b.Touched(a) (+ Humanoid.Touched for limbs).
	function M.touch(a, b)
		if not (canTouch(a) and canTouch(b)) then
			return false
		end
		touching[a] = touching[a] or {}
		touching[b] = touching[b] or {}
		touching[a][b] = true
		touching[b][a] = true
		lib.fire(a, "Touched", b)
		lib.fire(b, "Touched", a)
		local ha, hb = humanoidOf(a), humanoidOf(b)
		if ha then
			lib.fire(ha, "Touched", b, a)
		end
		if hb then
			lib.fire(hb, "Touched", a, b)
		end
		world:flush()
		return true
	end

	function M.untouch(a, b)
		local was = touching[a] and touching[a][b]
		if touching[a] then
			touching[a][b] = nil
		end
		if touching[b] then
			touching[b][a] = nil
		end
		if was then
			lib.fire(a, "TouchEnded", b)
			lib.fire(b, "TouchEnded", a)
			world:flush()
		end
		return was == true
	end

	-- Touch `part` with the player's HumanoidRootPart.
	function M.touchCharacter(player, part)
		local char = lib.rawGet(player, "Character")
		local hrp = char and lib.findChild(char, "HumanoidRootPart")
		if hrp == nil then
			error("touchCharacter: player has no character / HumanoidRootPart", 2)
		end
		return M.touch(hrp, part)
	end

	lib.destroyHooks[#lib.destroyHooks + 1] = function(inst)
		local t = touching[inst]
		if t then
			for other in pairs(t) do
				if touching[other] then
					touching[other][inst] = nil
				end
			end
			touching[inst] = nil
		end
	end

	---------------------------------------------------------------- BasePart methods
	local function partPivot(self)
		return cfOf(self) * U.P(self, "PivotOffset", CF.identity)
	end

	lib.registerMethods("BasePart", {
		GetPivot = function(self)
			return partPivot(self)
		end,
		PivotTo = function(self, target)
			if D.typeof(target) ~= "CFrame" then
				error("invalid argument #1 to 'PivotTo' (CFrame expected, got " .. D.typeof(target) .. ")", 2)
			end
			setCFrame(self, target * U.P(self, "PivotOffset", CF.identity):Inverse())
		end,
		GetTouchingParts = function(self)
			local out = {}
			for other in pairs(touching[self] or {}) do
				table.insert(out, other)
			end
			return out
		end,
		GetMass = function(self)
			return massOf(self)
		end,
		GetConnectedParts = function(self)
			return { self }
		end,
		GetJoints = function()
			return {}
		end,
		GetRootPart = function(self)
			return self
		end,
		GetNoCollisionConstraints = function()
			return {}
		end,
		IsGrounded = function(self)
			return U.P(self, "Anchored", false) == true
		end,
		CanSetNetworkOwnership = function(self)
			if U.P(self, "Anchored", false) then
				return false, "Cannot change the network owner of an anchored part"
			end
			return true
		end,
		SetNetworkOwner = function(self, player)
			if world.scheduler:currentRealm() ~= "server" then
				error("Network Ownership API can only be called from the Server.", 2)
			end
			if U.P(self, "Anchored", false) then
				error("Network Ownership API cannot be called on Anchored parts or parts welded to Anchored parts.", 2)
			end
			lib.rec(self).internal.networkOwner = player
		end,
		GetNetworkOwner = function(self)
			return lib.rec(self).internal.networkOwner
		end,
		SetNetworkOwnershipAuto = function(self)
			lib.rec(self).internal.networkOwner = nil
		end,
		GetNetworkOwnershipAuto = function()
			return true
		end,
		ApplyImpulse = function() end,
		ApplyImpulseAtPosition = function() end,
		ApplyAngularImpulse = function() end,
		GetVelocityAtPosition = function(self)
			return U.P(self, "AssemblyLinearVelocity", V3.zero)
		end,
		BreakJoints = function() end,
		MakeJoints = function() end,
		Resize = function(self, normalId, deltaAmount)
			local s = sizeOf(self)
			local n = D.typeof(normalId) == "EnumItem" and normalId.Name or tostring(normalId)
			local d = tonumber(deltaAmount) or 0
			local axis = (n == "Right" or n == "Left") and "X" or (n == "Top" or n == "Bottom") and "Y" or "Z"
			local sign = (n == "Right" or n == "Top" or n == "Back") and 1 or -1
			local ns = V3.new(axis == "X" and s.X + d or s.X, axis == "Y" and s.Y + d or s.Y, axis == "Z" and s.Z + d or s.Z)
			self.Size = ns
			local local_ = V3.new(axis == "X" and sign * d / 2 or 0, axis == "Y" and sign * d / 2 or 0, axis == "Z" and sign * d / 2 or 0)
			setCFrame(self, cfOf(self) * CF.new(local_))
			return true
		end,
	})

	---------------------------------------------------------------- Model
	local function primaryOf(model)
		local pp = lib.rawGet(model, "PrimaryPart")
		if pp and U.isLive(pp) and pp:IsDescendantOf(model) then
			return pp
		end
		return nil
	end

	-- Bounding box of all descendant parts in the frame `orient` (rotation only): (CFrame, Vector3).
	local function boundingBox(model, orient)
		local parts = M.partsIn(model)
		if #parts == 0 then
			return nil
		end
		orient = orient or CF.identity
		local inv = orient:Inverse()
		local mnx, mny, mnz = math.huge, math.huge, math.huge
		local mxx, mxy, mxz = -math.huge, -math.huge, -math.huge
		for _, p in ipairs(parts) do
			local c = inv * cfOf(p)
			local a, b, cc, d, e, f = M.boxAabb(c, sizeOf(p))
			mnx, mny, mnz = math.min(mnx, a), math.min(mny, b), math.min(mnz, cc)
			mxx, mxy, mxz = math.max(mxx, d), math.max(mxy, e), math.max(mxz, f)
		end
		local centerLocal = V3.new((mnx + mxx) / 2, (mny + mxy) / 2, (mnz + mxz) / 2)
		local center = orient * centerLocal
		return CF.new(center) * orient, V3.new(mxx - mnx, mxy - mny, mxz - mnz)
	end
	M.boundingBox = boundingBox

	local function modelPivot(model)
		local pp = primaryOf(model)
		if pp then
			return partPivot(pp)
		end
		local wp = lib.rec(model).internal.worldPivot
		if wp then
			return wp
		end
		local cf = boundingBox(model, nil)
		return cf or CF.identity
	end
	M.modelPivot = modelPivot

	local function moveModel(model, target)
		local cur = modelPivot(model)
		local delta = target * cur:Inverse()
		for _, p in ipairs(M.partsIn(model)) do
			setCFrame(p, delta * cfOf(p))
		end
		if primaryOf(model) == nil then
			lib.rec(model).internal.worldPivot = target
		end
	end

	lib.registerGetters("Model", {
		WorldPivot = function(self)
			return modelPivot(self)
		end,
	})
	lib.registerSetters("Model", {
		WorldPivot = function(self, v)
			if D.typeof(v) ~= "CFrame" then
				U.typeError("WorldPivot", "CFrame", v)
			end
			local pp = primaryOf(self)
			if pp then
				lib.rawSet(pp, "PivotOffset", cfOf(pp):Inverse() * v)
			else
				lib.rec(self).internal.worldPivot = v
			end
			U.notify(self, "WorldPivot")
		end,
	})

	lib.registerMethods("Model", {
		GetPivot = function(self)
			return modelPivot(self)
		end,
		PivotTo = function(self, target)
			if D.typeof(target) ~= "CFrame" then
				error("invalid argument #1 to 'PivotTo' (CFrame expected, got " .. D.typeof(target) .. ")", 2)
			end
			moveModel(self, target)
		end,
		GetBoundingBox = function(self)
			local orient = modelPivot(self).Rotation
			local cf, size = boundingBox(self, orient)
			if cf == nil then
				return modelPivot(self), V3.zero
			end
			return cf, size
		end,
		GetExtentsSize = function(self)
			local pp = primaryOf(self)
			local _, size = boundingBox(self, pp and cfOf(pp).Rotation or nil)
			return size or V3.zero
		end,
		GetModelSize = function(self)
			local _, size = boundingBox(self, nil)
			return size or V3.zero
		end,
		GetModelCFrame = function(self)
			return modelPivot(self)
		end,
		MoveTo = function(self, position)
			local cur = modelPivot(self)
			moveModel(self, cur + (position - cur.Position))
		end,
		TranslateBy = function(self, delta)
			moveModel(self, modelPivot(self) + delta)
		end,
		SetPrimaryPartCFrame = function(self, target)
			local pp = primaryOf(self)
			if pp == nil then
				error("Model:SetPrimaryPartCFrame() failed because no PrimaryPart has been set, or the PrimaryPart no longer exists. Please set Model.PrimaryPart before using this.", 2)
			end
			local delta = target * cfOf(pp):Inverse()
			for _, p in ipairs(M.partsIn(self)) do
				setCFrame(p, delta * cfOf(p))
			end
		end,
		GetPrimaryPartCFrame = function(self)
			local pp = primaryOf(self)
			if pp == nil then
				error("Model:GetPrimaryPartCFrame() failed because no PrimaryPart has been set, or the PrimaryPart no longer exists. Please set Model.PrimaryPart before using this.", 2)
			end
			return cfOf(pp)
		end,
		GetScale = function(self)
			return lib.rec(self).internal.scale or 1
		end,
		ScaleTo = function(self, s)
			s = tonumber(s)
			if s == nil or s <= 0 then
				error("Model:ScaleTo() scale factor must be positive", 2)
			end
			local internal = lib.rec(self).internal
			local factor = s / (internal.scale or 1)
			local pivot = modelPivot(self)
			for _, p in ipairs(M.partsIn(self)) do
				local rel = pivot:ToObjectSpace(cfOf(p))
				local newRel = CF.new(rel.Position * factor) * rel.Rotation
				lib.rawSet(p, "Size", sizeOf(p) * factor)
				setCFrame(p, pivot * newRel)
			end
			internal.scale = s
		end,
		BreakJoints = function() end,
		MakeJoints = function() end,
	})

	-- ParticleEmitter: no rendering; Emit / Clear keep a live particle count tests can read
	-- (world.parts.particles(emitter)).
	lib.registerMethods("ParticleEmitter", {
		Emit = function(self, count)
			local internal = lib.rec(self).internal
			internal.particles = (internal.particles or 0) + math.max(0, math.floor(tonumber(count) or 16))
			internal.emitted = (internal.emitted or 0) + 1
		end,
		Clear = function(self)
			lib.rec(self).internal.particles = 0
		end,
	})
	function M.particles(emitter)
		return lib.rec(emitter).internal.particles or 0
	end

	world.parts = M
	U.retrofit()
	return M
end
