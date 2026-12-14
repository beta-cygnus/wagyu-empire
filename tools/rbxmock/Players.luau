--!nonstrict
-- Players service and Player objects.
local Instance = require("./Instance")

local Players = {}

local function child(lib, parent, className, name)
	local c = lib.create(className)
	lib.rec(c).name = name or className
	Instance.setParent(c, parent)
	return c
end

function Players.realmOf(player): string
	return "client:" .. tostring(player.UserId)
end

-- Respawn GUI reset (Roblox): LayerCollectors in PlayerGui with ResetOnSpawn = true are destroyed, then the
-- StarterGui children with ResetOnSpawn = true are cloned in again and their LocalScripts run. Gated by
-- StarterGui.ResetPlayerGuiOnSpawn. Called only on a respawn while the player's client runs.
function Players.resetGui(world, player, realm)
	local lib = world.lib
	local sg = world.services.StarterGui
	local pg = lib.findChild(player, "PlayerGui")
	if pg == nil or (sg and sg.ResetPlayerGuiOnSpawn == false) then
		return
	end
	local function resets(inst)
		if not lib.isA(lib.rec(inst).class, "LayerCollector") then
			return false
		end
		return inst.ResetOnSpawn ~= false
	end
	for _, c in ipairs(pg:GetChildren()) do
		if resets(c) then
			c:Destroy()
		end
	end
	if sg == nil then
		return
	end
	for _, c in ipairs(sg:GetChildren()) do
		if resets(c) then
			local cl = c:Clone()
			if cl then
				Instance.setParent(cl, pg)
				for _, s in ipairs(world:_scriptsIn(cl, true)) do
					if lib.rec(s).class == "LocalScript" then
						world:_runScriptIn(s, realm)
					end
				end
			end
		end
	end
end

-- Builds a minimal R15-ish character (Model + HumanoidRootPart + Head + Humanoid) and parents it to Workspace.
function Players.loadCharacter(world, player)
	local lib = world.lib
	local D = world.D
	local old = lib.rawGet(player, "Character")
	if old then
		lib.fire(player, "CharacterRemoving", old)
		old:Destroy()
	end
	local char = lib.create("Model")
	lib.rec(char).name = player.Name
	local spawnAt = world.spawnPosition or D.Vector3.new(0, 5, 0)
	local hrp = lib.create("Part")
	lib.rec(hrp).name = "HumanoidRootPart"
	Instance.rawSet(hrp, "Size", D.Vector3.new(2, 2, 1))
	Instance.rawSet(hrp, "CFrame", D.CFrame.new(spawnAt))
	Instance.rawSet(hrp, "Position", spawnAt)
	Instance.rawSet(hrp, "Transparency", 1)
	Instance.setParent(hrp, char)
	local head = lib.create("Part")
	lib.rec(head).name = "Head"
	Instance.rawSet(head, "Size", D.Vector3.new(2, 1, 1))
	Instance.rawSet(head, "CFrame", D.CFrame.new(spawnAt + D.Vector3.new(0, 1.5, 0)))
	Instance.rawSet(head, "Position", spawnAt + D.Vector3.new(0, 1.5, 0))
	Instance.setParent(head, char)
	local hum = lib.create("Humanoid")
	-- R15 values (HipHeight about 2), so code that lifts characters onto plots computes real offsets.
	for k, v in pairs({ Health = 100, MaxHealth = 100, WalkSpeed = 16, JumpPower = 50, JumpHeight = 7.2, HipHeight = 2,
		RigType = D.Enum.HumanoidRigType.R15, DisplayName = player.DisplayName }) do
		Instance.rawSet(hum, k, v)
	end
	Instance.setParent(hum, char)
	Instance.rawSet(char, "PrimaryPart", hrp)
	local scs = world.services.StarterPlayer and world.lib.findChild(world.services.StarterPlayer, "StarterCharacterScripts")
	local toRun = {}
	if scs then
		for _, c in ipairs(scs:GetChildren()) do
			local cl = c:Clone()
			if cl then
				Instance.setParent(cl, char)
				table.insert(toRun, cl)
			end
		end
	end
	Instance.setParent(char, world.workspace)
	Instance.rawSet(player, "Character", char)
	local realm = world.clients[player.UserId]
	if old and realm then
		Players.resetGui(world, player, realm)
	end
	lib.fire(player, "CharacterAdded", char)
	for _, s in ipairs(toRun) do
		for _, inst in ipairs(world:_scriptsIn(s, true)) do
			local cls = lib.rec(inst).class
			if cls == "LocalScript" and realm then
				world:_runScriptIn(inst, realm)
			elseif cls == "Script" then
				world:_runScriptIn(inst, "server")
			end
		end
	end
	lib.fire(player, "CharacterAppearanceLoaded", char)
	return char
end

function Players.install(world)
	local lib = world.lib
	local sched = world.scheduler

	lib.registerMethods("Players", {
		GetPlayers = function(_self)
			return table.clone(world.players)
		end,
		GetPlayerByUserId = function(_self, userId)
			for _, p in ipairs(world.players) do
				if p.UserId == userId then
					return p
				end
			end
			return nil
		end,
		GetPlayerFromCharacter = function(_self, model)
			if model == nil then
				return nil
			end
			for _, p in ipairs(world.players) do
				if lib.rawGet(p, "Character") == model then
					return p
				end
			end
			return nil
		end,
	})
	lib.registerGetters("Players", {
		LocalPlayer = function(_self)
			return world:playerForRealm(sched:currentRealm())
		end,
	})

	lib.registerMethods("Player", {
		Kick = function(self, message)
			world:_warn("Player " .. self.Name .. " was kicked: " .. tostring(message or ""))
			world.kicked[self.UserId] = message or ""
			sched:deferRealm("server", function()
				if table.find(world.players, self) then
					world:removePlayer(self)
				end
			end)
		end,
		LoadCharacter = function(self)
			if sched:currentRealm() ~= "server" then
				error("LoadCharacter can only be called by the backend server", 2)
			end
			Players.loadCharacter(world, self)
		end,
		GetMouse = function(self)
			local rec = lib.rec(self)
			local m = rec.internal.mouse
			if m == nil then
				m = lib.create("PlayerMouse")
				Instance.rawSet(m, "Hit", world.D.CFrame.new())
				Instance.rawSet(m, "X", 0)
				Instance.rawSet(m, "Y", 0)
				rec.internal.mouse = m
			end
			return m
		end,
		GetJoinData = function()
			return { LaunchData = "", Members = {} }
		end,
		IsInGroup = function()
			return false
		end,
		GetRankInGroup = function()
			return 0
		end,
		GetRoleInGroup = function()
			return "Guest"
		end,
		IsFriendsWith = function()
			return false
		end,
		HasAppearanceLoaded = function()
			return true
		end,
		GetNetworkPing = function()
			return world.latency or 0
		end,
		DistanceFromCharacter = function(self, point)
			local char = lib.rawGet(self, "Character")
			local hrp = char and lib.findChild(char, "HumanoidRootPart")
			local pos = hrp and lib.rawGet(hrp, "Position")
			if pos == nil then
				return 0
			end
			return (pos - point).Magnitude
		end,
		RequestStreamAroundAsync = function() end,
		ClearCharacterAppearance = function() end,
		GetFriendsOnline = function()
			return {}
		end,
	})
end

-- world:addPlayer implementation.
function Players.add(world, opts)
	opts = opts or {}
	local lib = world.lib
	local D = world.D
	local svc = world.services.Players
	world.nextUserId = (world.nextUserId or 100) + 1
	local userId = opts.userId or world.nextUserId
	local name = opts.name or ("Player" .. tostring(userId))
	local p = lib.create("Player")
	lib.rec(p).name = name
	local membership = D.Enum.MembershipType.None
	if opts.membership == "Premium" or opts.membership == D.Enum.MembershipType.Premium then
		membership = D.Enum.MembershipType.Premium
	end
	local props = {
		UserId = userId,
		DisplayName = opts.displayName or name,
		AccountAge = opts.accountAge or 400,
		LocaleId = opts.locale or "en-us",
		MembershipType = membership,
		FollowUserId = 0,
		Neutral = true,
		CharacterAppearanceId = userId,
	}
	for k, v in pairs(props) do
		Instance.rawSet(p, k, v)
	end
	Instance.rawSet(p, "Character", nil)
	Instance.rawSet(p, "Team", nil)
	world.playerOpts[userId] = opts
	child(lib, p, "Backpack")
	child(lib, p, "PlayerGui")
	child(lib, p, "PlayerScripts")
	table.insert(world.players, p)
	Instance.setParent(p, svc)
	lib.fire(svc, "PlayerAdded", p)
	if svc.CharacterAutoLoads ~= false then
		world.scheduler:deferRealm("server", function()
			if table.find(world.players, p) then
				Players.loadCharacter(world, p)
			end
		end)
	end
	return p
end

function Players.remove(world, player)
	local lib = world.lib
	local svc = world.services.Players
	local idx = table.find(world.players, player)
	if idx == nil then
		return
	end
	lib.fire(svc, "PlayerRemoving", player)
	table.remove(world.players, table.find(world.players, player) or idx)
	local uid = player.UserId
	local realm = world.clients[uid]
	if realm then
		world.scheduler:killRealm(realm)
		world.clients[uid] = nil
		for i, p in ipairs(world.clientOrder) do
			if p == player then
				table.remove(world.clientOrder, i)
				break
			end
		end
		world.moduleCache[realm] = nil
		world.realmGlobals[realm] = nil
		if world.renderBinds then
			world.renderBinds[realm] = nil
		end
		-- remote events queued for the departed client are dropped (a rejoin is a new client)
		for _, d in ipairs(lib.descendants(world.game)) do
			local q = lib.rec(d).internal.queues
			if q then
				q[realm] = nil
			end
		end
	end
	local char = lib.rawGet(player, "Character")
	if char then
		lib.fire(player, "CharacterRemoving", char)
		char:Destroy()
	end
	player:Destroy()
end

return Players
