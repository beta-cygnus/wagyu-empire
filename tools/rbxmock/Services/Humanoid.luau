--!nonstrict
-- M3b Humanoid: behaviour for the minimal character the core builds in Players.loadCharacter (Model +
-- HumanoidRootPart + Head + Humanoid). Health clamped to [0, MaxHealth] with HealthChanged, Died once at 0
-- (state Dead, respawn after Players.RespawnTime when CharacterAutoLoads, disable with
-- Mock.new{ autoRespawn = false }), TakeDamage (ForceField aware), MoveTo walking the character on the
-- virtual clock at WalkSpeed over the XZ plane with MoveToFinished(true) on arrival / (false) after 8 s,
-- Running, ChangeState / GetState / StateChanged, EquipTool / UnequipTools, Animator + AnimationTrack stubs.
-- world.input.moveCharacter(player, position) teleports the character (and refreshes prompt visibility).
return function(world, Instance, D, Enum)
	local m3b = world.m3b or {}
	world.m3b = m3b
	if m3b.Humanoid then
		return m3b.Humanoid
	end
	local Parts = require("./Parts")(world, Instance, D, Enum)
	local PlayersCore = require("../Players")
	local U = Parts.util
	local lib = Instance
	local M = {}
	m3b.Humanoid = M
	local V3, CF = D.Vector3, D.CFrame
	local sched = world.scheduler
	local moving = {} -- ordered humanoids with a MoveTo goal

	local function st(h)
		local i = lib.rec(h).internal
		if i.hum == nil then
			i.hum = { state = Enum.HumanoidStateType.Running, dead = false, disabled = {}, tracks = {} }
		end
		return i.hum
	end
	local function charOf(h)
		local p = lib.rec(h).parent
		if p and lib.isA(lib.rec(p).class, "Model") then
			return p
		end
		return nil
	end
	local function rootOf(h)
		local c = charOf(h)
		return c and lib.findChild(c, "HumanoidRootPart") or nil
	end
	local function playerOf(h)
		local c = charOf(h)
		if c == nil then
			return nil
		end
		for _, p in ipairs(world.players) do
			if lib.rawGet(p, "Character") == c then
				return p
			end
		end
		return nil
	end

	local function setState(h, new)
		local s = st(h)
		if s.state ~= new then
			local old = s.state
			s.state = new
			lib.fire(h, "StateChanged", old, new)
		end
	end

	local function stopMove(h, reached)
		local i = table.find(moving, h)
		if i then
			table.remove(moving, i)
			local s = st(h)
			s.goal = nil
			lib.rawSet(h, "MoveDirection", V3.zero)
			lib.fire(h, "Running", 0)
			lib.fire(h, "MoveToFinished", reached)
		end
	end

	local function die(h)
		local s = st(h)
		if s.dead then
			return
		end
		s.dead = true
		stopMove(h, false)
		setState(h, Enum.HumanoidStateType.Dead)
		lib.fire(h, "Died")
		local player = playerOf(h)
		local char = charOf(h)
		local players = world.services.Players
		if player and world.opts.autoRespawn ~= false and players and U.P(players, "CharacterAutoLoads", true) ~= false then
			local delay = U.P(players, "RespawnTime", 5)
			sched:delayRealm("server", delay, function()
				if table.find(world.players, player) and lib.rawGet(player, "Character") == char then
					PlayersCore.loadCharacter(world, player)
				end
			end)
		end
	end
	M.die = die

	U.defineProps("Humanoid", {
		Health = {
			"number",
			100,
			set = function(self, v)
				if v ~= v then
					v = 0
				end
				return math.clamp(v, 0, U.P(self, "MaxHealth", 100))
			end,
		},
		MaxHealth = { "number", 100, min = 0 },
		WalkSpeed = { "number", 16, min = 0 },
		JumpPower = { "number", 50, min = 0 },
		JumpHeight = { "number", 7.2, min = 0 },
		UseJumpPower = { "boolean", true },
		HipHeight = { "number", 2 },
		AutoRotate = { "boolean", true },
		AutoJumpEnabled = { "boolean", true },
		Jump = { "boolean", false },
		Sit = { "boolean", false },
		PlatformStand = { "boolean", false },
		BreakJointsOnDeath = { "boolean", true },
		RequiresNeck = { "boolean", true },
		DisplayName = { "string", "" },
		NameDisplayDistance = { "number", 100 },
		HealthDisplayDistance = { "number", 100 },
		MaxSlopeAngle = { "number", 89, min = 0, max = 89 },
		WalkToPoint = { "Vector3", V3.zero },
		WalkToPart = { "Instance" },
		CameraOffset = { "Vector3", V3.zero },
		EvaluateStateMachine = { "boolean", true },
		RigType = { "Enum.HumanoidRigType", Enum.HumanoidRigType.R15 },
		HealthDisplayType = { "Enum.HumanoidHealthDisplayType", Enum.HumanoidHealthDisplayType.DisplayWhenDamaged },
		DisplayDistanceType = { "Enum.HumanoidDisplayDistanceType", Enum.HumanoidDisplayDistanceType.Viewer },
	}, function(self, key, v)
		local s = st(self)
		if key == "Health" then
			if s.lastHealth ~= v then
				s.lastHealth = v
				lib.fire(self, "HealthChanged", v)
			end
			if v <= 0 then
				die(self)
			end
		elseif key == "MaxHealth" then
			if U.P(self, "Health", 100) > v then
				self.Health = v
			end
		elseif key == "Jump" and v == true and not s.dead then
			lib.fire(self, "Jumping", true)
			lib.rawSet(self, "Jump", false)
		elseif key == "Sit" then
			setState(self, v and Enum.HumanoidStateType.Seated or Enum.HumanoidStateType.Running)
		end
	end)
	U.readonly("Humanoid", {
		RootPart = function(self)
			return rootOf(self)
		end,
		MoveDirection = function(self)
			return U.P(self, "MoveDirection", V3.zero)
		end,
		FloorMaterial = function(self)
			return rootOf(self) and Enum.Material.Plastic or Enum.Material.Air
		end,
		SeatPart = function()
			return nil
		end,
	})

	---------------------------------------------------------------- walking
	function M.step(dt)
		if #moving == 0 then
			return
		end
		for _, h in ipairs(table.clone(moving)) do
			local s = st(h)
			local root = rootOf(h)
			local char = charOf(h)
			if not U.isLive(h) or root == nil or char == nil or s.dead or s.goal == nil then
				stopMove(h, false)
			else
				s.timer = s.timer + dt
				local pos = Parts.cfOf(root).Position
				local goal = s.goal
				if s.goalPart and U.isLive(s.goalPart) then
					goal = Parts.cfOf(s.goalPart).Position + s.goalOffset
				end
				local flat = V3.new(goal.X - pos.X, 0, goal.Z - pos.Z)
				local dist = flat.Magnitude
				local speed = U.P(h, "WalkSpeed", 16)
				local stepLen = speed * dt
				if dist <= math.max(stepLen, 0.05) then
					local pivot = Parts.modelPivot(char)
					char:PivotTo(pivot + V3.new(goal.X - pos.X, 0, goal.Z - pos.Z))
					stopMove(h, true)
				elseif s.timer >= 8 then
					stopMove(h, false)
				else
					local dir = flat.Unit
					lib.rawSet(h, "MoveDirection", dir)
					local pivot = Parts.modelPivot(char)
					char:PivotTo(pivot + dir * stepLen)
				end
			end
		end
	end
	world:addStepHook(M.step)

	---------------------------------------------------------------- animation stubs
	local function newTrack(owner, anim)
		local tr = lib.create("AnimationTrack")
		lib.rec(tr).name = anim and lib.rec(anim).name or "AnimationTrack"
		for k, v in pairs({ Animation = anim, IsPlaying = false, Length = 0, Speed = 1, TimePosition = 0, Looped = false, WeightCurrent = 0, WeightTarget = 1, Priority = Enum.AnimationPriority.Core }) do
			lib.rawSet(tr, k, v)
		end
		table.insert(st(owner).tracks, tr)
		return tr
	end
	lib.registerMethods("AnimationTrack", {
		Play = function(self, _fade, _weight, speed)
			if speed then
				lib.rawSet(self, "Speed", speed)
			end
			lib.rawSet(self, "IsPlaying", true)
		end,
		Stop = function(self)
			if lib.rawGet(self, "IsPlaying") then
				lib.rawSet(self, "IsPlaying", false)
				lib.fire(self, "Stopped")
				lib.fire(self, "Ended")
			end
		end,
		AdjustSpeed = function(self, s)
			lib.rawSet(self, "Speed", tonumber(s) or 1)
		end,
		AdjustWeight = function(self, w)
			lib.rawSet(self, "WeightTarget", tonumber(w) or 1)
		end,
		GetMarkerReachedSignal = function(self, name)
			return lib.signal(self, "Marker:" .. tostring(name))
		end,
		GetTimeOfKeyframe = function()
			return 0
		end,
	})
	local function playingTracks(owner)
		local out = {}
		for _, tr in ipairs(st(owner).tracks) do
			if lib.rawGet(tr, "IsPlaying") then
				table.insert(out, tr)
			end
		end
		return out
	end
	local animMethods = {
		LoadAnimation = function(self, anim)
			if not (lib.is(anim) and lib.rec(anim).class == "Animation") then
				error("invalid argument #1 to 'LoadAnimation' (Animation expected)", 2)
			end
			return newTrack(self, anim)
		end,
		GetPlayingAnimationTracks = function(self)
			return playingTracks(self)
		end,
	}
	lib.registerMethods("Animator", animMethods)
	lib.registerMethods("AnimationController", animMethods)

	---------------------------------------------------------------- Humanoid methods
	lib.registerMethods("Humanoid", {
		TakeDamage = function(self, amount)
			local c = charOf(self)
			if c and c:FindFirstChildOfClass("ForceField") then
				return
			end
			self.Health = U.P(self, "Health", 100) - (tonumber(amount) or 0)
		end,
		MoveTo = function(self, position, part)
			if D.typeof(position) ~= "Vector3" then
				error("invalid argument #1 to 'MoveTo' (Vector3 expected, got " .. D.typeof(position) .. ")", 2)
			end
			local s = st(self)
			if s.dead then
				return
			end
			s.goal = position
			s.goalPart = part
			s.goalOffset = part and (position - Parts.cfOf(part).Position) or nil
			s.timer = 0
			lib.rawSet(self, "WalkToPoint", position)
			if not table.find(moving, self) then
				table.insert(moving, self)
				lib.fire(self, "Running", U.P(self, "WalkSpeed", 16))
			end
		end,
		Move = function(self, direction)
			lib.rawSet(self, "MoveDirection", (direction and direction.Magnitude > 0) and direction.Unit or V3.zero)
		end,
		ChangeState = function(self, state)
			local s = st(self)
			if s.disabled[state] then
				return
			end
			setState(self, state)
			if state == Enum.HumanoidStateType.Dead then
				lib.rawSet(self, "Health", 0)
				die(self)
			end
		end,
		GetState = function(self)
			return st(self).state
		end,
		SetStateEnabled = function(self, state, enabled)
			st(self).disabled[state] = enabled == false or nil
		end,
		GetStateEnabled = function(self, state)
			return not st(self).disabled[state]
		end,
		EquipTool = function(self, tool)
			local c = charOf(self)
			if c and lib.is(tool) and lib.isA(lib.rec(tool).class, "Tool") then
				self:UnequipTools()
				tool.Parent = c
				lib.fire(tool, "Equipped")
			end
		end,
		UnequipTools = function(self)
			local c = charOf(self)
			local player = playerOf(self)
			local bp = player and lib.findChild(player, "Backpack")
			if c then
				for _, t in ipairs(c:GetChildren()) do
					if lib.isA(lib.rec(t).class, "Tool") then
						t.Parent = bp
						lib.fire(t, "Unequipped")
					end
				end
			end
		end,
		LoadAnimation = function(self, anim)
			return newTrack(self, anim)
		end,
		GetPlayingAnimationTracks = function(self)
			return playingTracks(self)
		end,
		GetAccessories = function(self)
			local c = charOf(self)
			local out = {}
			if c then
				for _, a in ipairs(c:GetChildren()) do
					if lib.isA(lib.rec(a).class, "Accessory") then
						table.insert(out, a)
					end
				end
			end
			return out
		end,
		AddAccessory = function(self, acc)
			local c = charOf(self)
			if c then
				acc.Parent = c
			end
		end,
		RemoveAccessories = function(self)
			for _, a in ipairs(self:GetAccessories()) do
				a:Destroy()
			end
		end,
		GetMoveVelocity = function(self)
			return U.P(self, "MoveDirection", V3.zero) * U.P(self, "WalkSpeed", 16)
		end,
		GetLimb = function()
			return Enum.Limb.Unknown
		end,
		GetBodyPartR15 = function()
			return Enum.BodyPartR15.Unknown
		end,
		BuildRigFromAttachments = function() end,
		ApplyDescription = function(self, desc)
			lib.rec(self).internal.description = desc
		end,
		ApplyDescriptionReset = function(self, desc)
			lib.rec(self).internal.description = desc
		end,
		GetAppliedDescription = function(self)
			local d = lib.rec(self).internal.description
			if d == nil then
				d = lib.create("HumanoidDescription")
				lib.rec(self).internal.description = d
			end
			return d
		end,
	})

	-- Give every Humanoid that gets parented an Animator (clones already carry theirs).
	table.insert(lib.parentHooks, function(inst, _old, new)
		if new ~= nil and lib.rec(inst).class == "Humanoid" and lib.findChild(inst, "Animator") == nil then
			local a = lib.create("Animator")
			lib.rec(a).name = "Animator"
			require("../Instance").setParent(a, inst)
		end
	end)

	world.input = world.input or {}
	function world.input.moveCharacter(player, position)
		local char = lib.rawGet(player, "Character")
		if char == nil then
			error("moveCharacter: " .. player.Name .. " has no character", 2)
		end
		local pivot = Parts.modelPivot(char)
		char:PivotTo(CF.new(position) * pivot.Rotation)
		if world.input.refreshPrompts then
			world.input.refreshPrompts(player)
		end
		world:flush()
	end

	world.humanoids = M
	U.retrofit()
	return M
end
