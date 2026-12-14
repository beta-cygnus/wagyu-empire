--!nonstrict
-- rbxmock world: one shared instance tree, a deterministic scheduler, realms for server and each client.
local Host = require("./Host")
local Scheduler = require("./Scheduler")
local Signal = require("./Signal")
local DataTypes = require("./DataTypes")
local Instance = require("./Instance")
local Loader = require("./Loader")
local Env = require("./Env")
local Players = require("./Players")
local RunService = require("./RunService")
local Remotes = require("./Remotes")

local Mock = {}
local World = {}
World.__index = World

Mock.DataTypes = DataTypes
Mock.Instance = Instance
Mock.Signal = Signal

local PRECREATE = {
	"Workspace", "Players", "RunService", "ReplicatedStorage", "ReplicatedFirst", "ServerScriptService",
	"ServerStorage", "StarterGui", "StarterPack", "StarterPlayer", "Lighting", "SoundService", "Teams", "Chat",
}

local SERVICE_DISPLAY_NAMES = { RunService = "Run Service" }

-- The class database (M2) is built once per process and shared by every world (it is read-only).
local defaultDB, defaultEnums = nil, nil
function Mock.defaultClasses()
	if defaultDB == nil then
		local Classes = require("./Classes")
		defaultDB = Classes.build(DataTypes, DataTypes.Enum)
		defaultEnums = Classes.enums
	end
	return defaultDB, defaultEnums
end

-- opts.classes: nil / true = the default class database (validation per opts.strict, default "warn"),
-- false = permissive (no database), or a ClassDB table. opts.enums: enum data (defaults with the database).
function Mock.new(opts)
	opts = opts or {}
	local self = setmetatable({}, World)
	self.opts = opts
	self.root = opts.root or "."
	self.projectFile = opts.projectFile or "default.project.json"
	self.strict = opts.strict or "warn"
	if opts.classes == nil or opts.classes == true then
		local db, enums = Mock.defaultClasses()
		self.classes = db
		if opts.enums == nil then
			DataTypes.setEnums(enums)
		end
	elseif opts.classes == false then
		self.classes = nil
	else
		self.classes = opts.classes
	end
	self.studio = opts.studio == true
	self.storage = opts.storage or {}
	self.viewport = opts.viewport or { 1280, 720 }
	self.latency = opts.latency or 0
	self.echo = opts.echo == true
	self.seed = opts.seed or 1
	self.files = opts.files
	self.report = { errors = {}, warnings = {}, output = {}, unknown = {}, unimplemented = {}, marshal = {} }
	self.scheduler = Scheduler.new({
		now = opts.now or 1765000000,
		deferSignals = opts.signalBehavior == "deferred",
		onError = function(msg, tb, realm)
			self:_error(msg, tb, realm)
		end,
	})
	self.services = {}
	self.singletons = {}
	self.closeCallbacks = {}
	self.players = {}
	self.playerOpts = {}
	self.kicked = {}
	self.clients = {} -- userId -> realm
	self.clientOrder = {} -- players with a running client, join order
	self.moduleCache = {} -- realm -> { [ModuleScript] = entry }
	self.realmGlobals = {}
	self.fileIndex = {}
	self.stepHooks = {}
	self.D = DataTypes
	self.Enum = DataTypes.Enum
	if opts.enums then
		DataTypes.setEnums(opts.enums)
	end
	self.lib = Instance.lib(self)
	DataTypes.onUnknownEnum = function(enumName, itemName)
		self.lib.unknown("enum", enumName, itemName)
	end

	local game = self.lib.create("DataModel")
	self.lib.rec(game).name = opts.placeName or "Game"
	self.game = game
	for k, v in pairs({
		PlaceId = opts.placeId or 1,
		GameId = opts.gameId or 1,
		JobId = opts.jobId or "headless-1",
		CreatorId = opts.creatorId or 0,
		PlaceVersion = 1,
		PrivateServerId = "",
		PrivateServerOwnerId = 0,
	}) do
		Instance.rawSet(game, k, v)
	end

	Players.install(self)
	RunService.install(self)
	Remotes.install(self)
	self.lib.registerMethods("UserSettings", {
		GetService = function(us, name)
			local c = self.lib.findChild(us, name)
			if c == nil then
				c = self.lib.create(name)
				Instance.setParent(c, us)
			end
			return c
		end,
	})

	for _, name in ipairs(PRECREATE) do
		self:_createService(name)
	end
	self.workspace = self.services.Workspace
	for _, n in ipairs({ "StarterPlayerScripts", "StarterCharacterScripts" }) do
		local c = self.lib.create(n)
		Instance.setParent(c, self.services.StarterPlayer)
	end
	local cam = self.lib.create("Camera")
	Instance.rawSet(cam, "ViewportSize", DataTypes.Vector2.new(self.viewport[1], self.viewport[2]))
	Instance.rawSet(cam, "CFrame", DataTypes.CFrame.new(0, 20, 20))
	Instance.rawSet(cam, "FieldOfView", 70)
	Instance.setParent(cam, self.workspace)
	Instance.rawSet(self.workspace, "CurrentCamera", cam)

	self.envBase = Env.base(self)

	-- Service modules: InstallPlatform (M3a) and InstallVisual (M3b), each function(world, Instance, D, Enum).
	-- loadServices = false leaves both out (the core's own unit tests); platform / visual = false leave one out.
	local platform, visual = opts.platform, opts.visual
	if platform == nil then
		platform = opts.loadServices ~= false
	end
	if visual == nil then
		visual = opts.loadServices ~= false
	end
	if platform then
		self:use(require("./Services/InstallPlatform"))
	end
	if visual then
		self:use(require("./Services/InstallVisual"))
	end
	if opts.services then
		for _, fn in ipairs(opts.services) do
			self:use(fn)
		end
	end

	if opts.project ~= nil or opts.projectFile ~= false then
		local ok, err = pcall(Loader.build, self, opts.project)
		if not ok then
			self:_error("rbxmock: project load failed: " .. tostring(err), "", "mock")
		end
	end
	return self
end

---------------------------------------------------------------- internals
function World:use(fn)
	local ok, err = pcall(fn, self, self.lib, DataTypes, DataTypes.Enum)
	if not ok then
		self:_error("rbxmock: extension failed: " .. tostring(err), "", "mock")
	end
end

function World:_warn(msg)
	table.insert(self.report.warnings, msg)
	if self.echo then
		warn(msg)
	end
end

function World:_error(msg, tb, realm)
	table.insert(self.report.errors, { message = tostring(msg), traceback = tb or "", realm = realm or "?" })
	if self.echo then
		print("[" .. tostring(realm) .. "] ERROR " .. tostring(tb or msg))
	end
end

function World:_createService(name)
	local existing = self.services[name]
	if existing then
		return existing
	end
	local inst = self.lib.create(name)
	self.lib.rec(inst).name = SERVICE_DISPLAY_NAMES[name] or name
	self.services[name] = inst
	Instance.setParent(inst, self.game)
	return inst
end

function World:_singleton(className)
	local s = self.singletons[className]
	if s == nil then
		s = self.lib.create(className)
		self.singletons[className] = s
	end
	return s
end

function World:now(): number
	return self.scheduler:now()
end

function World:playerForRealm(realm)
	if type(realm) ~= "string" or string.sub(realm, 1, 7) ~= "client:" then
		return nil
	end
	local uid = tonumber(string.sub(realm, 8))
	for _, p in ipairs(self.players) do
		if p.UserId == uid then
			return p
		end
	end
	return nil
end

function World:realmOf(player): string
	return "client:" .. tostring(player.UserId)
end

function World:addStepHook(fn)
	table.insert(self.stepHooks, fn)
end

-- Every script under `root` (optionally including root itself), tree order.
function World:_scriptsIn(root, includeSelf)
	local out = {}
	local lib = self.lib
	local list = lib.descendants(root)
	if includeSelf then
		table.insert(list, 1, root)
	end
	for _, inst in ipairs(list) do
		local rec = lib.rec(inst)
		if rec.class == "Script" or rec.class == "LocalScript" then
			local disabled = lib.rawGet(inst, "Disabled") == true or lib.rawGet(inst, "Enabled") == false
			if not disabled then
				table.insert(out, inst)
			end
		end
	end
	return out
end

function World:_runScriptIn(inst, realm)
	self.scheduler:spawnRealm(realm, function()
		Loader.runScript(self, inst)
	end)
end

---------------------------------------------------------------- public API
function World:startServer()
	if self.serverStarted then
		return
	end
	self.serverStarted = true
	for _, svcName in ipairs({ "ServerScriptService", "Workspace" }) do
		local svc = self.services[svcName]
		if svc then
			for _, s in ipairs(self:_scriptsIn(svc, false)) do
				if self.lib.rec(s).class == "Script" and self.lib.rawGet(s, "RunContext") ~= "Client" then
					self:_runScriptIn(s, "server")
				end
			end
		end
	end
	self:flush()
end

function World:addPlayer(opts)
	local p = Players.add(self, opts)
	self:flush()
	return p
end

function World:startClient(player)
	local uid = player.UserId
	if self.clients[uid] then
		return
	end
	local realm = "client:" .. tostring(uid)
	self.scheduler:reviveRealm(realm)
	self.realmGlobals[realm] = nil
	self.clients[uid] = realm
	table.insert(self.clientOrder, player)
	local lib = self.lib
	local playerGui = lib.findChild(player, "PlayerGui")
	local playerScripts = lib.findChild(player, "PlayerScripts")
	local sg = self.services.StarterGui
	if sg and playerGui then
		for _, c in ipairs(sg:GetChildren()) do
			local cl = c:Clone()
			if cl then
				Instance.setParent(cl, playerGui)
			end
		end
	end
	local sps = lib.findChild(self.services.StarterPlayer, "StarterPlayerScripts")
	if sps and playerScripts then
		for _, c in ipairs(sps:GetChildren()) do
			local cl = c:Clone()
			if cl then
				Instance.setParent(cl, playerScripts)
			end
		end
	end
	local roots = { self.services.ReplicatedFirst, playerScripts, playerGui, lib.rawGet(player, "Character"), lib.findChild(player, "Backpack") }
	for i = 1, 5 do
		local r = roots[i]
		if r then
			for _, s in ipairs(self:_scriptsIn(r, false)) do
				local rec = lib.rec(s)
				if rec.class == "LocalScript" or (rec.class == "Script" and lib.rawGet(s, "RunContext") == "Client") then
					self:_runScriptIn(s, realm)
				end
			end
		end
	end
	self:flush()
	return realm
end

function World:removePlayer(player)
	Players.remove(self, player)
	self:flush()
end

function World:flush()
	self.scheduler:runDeferred()
end

function World:step(dt)
	dt = dt or (1 / 30)
	self.scheduler:advance(dt)
	RunService.frame(self, dt)
	for _, hook in ipairs(self.stepHooks) do
		local ok, err = pcall(hook, dt)
		if not ok then
			self:_error("step hook: " .. tostring(err), "", "mock")
		end
	end
	self.scheduler:runDeferred()
end

function World:advance(seconds, dt)
	dt = dt or (1 / 30)
	local n = math.floor(seconds / dt + 1e-6)
	for _ = 1, n do
		self:step(dt)
	end
	local rest = seconds - n * dt
	if rest > 1e-9 then
		self:step(rest)
	end
end

-- opts.keepPlayers = true (E4): like a Roblox server shutdown, the BindToClose callbacks start while the
-- players are still connected (Players:GetPlayers() still lists them, remotes still reach their clients);
-- the players are removed once the callbacks finished (or 30 s passed). Default: players are removed first.
function World:shutdown(opts)
	local keepPlayers = type(opts) == "table" and opts.keepPlayers == true
	if not keepPlayers then
		for _, p in ipairs(table.clone(self.players)) do
			Players.remove(self, p)
		end
	end
	self:flush()
	local pending = 0
	for _, fn in ipairs(self.closeCallbacks) do
		pending = pending + 1
		self.scheduler:spawnRealm("server", function()
			local ok, err = pcall(fn)
			if not ok then
				self:_error("BindToClose: " .. tostring(err), "", "server")
			end
			pending = pending - 1
		end)
	end
	self:flush()
	local t = 0
	while pending > 0 and t < 30 do
		self:step(0.1)
		t = t + 0.1
	end
	if keepPlayers then
		for _, p in ipairs(table.clone(self.players)) do
			Players.remove(self, p)
		end
		self:flush()
	end
	return pending == 0
end

-- Input helpers: the interaction services (Gui, UserInputService, ProximityPromptService) install
-- world.input.click / type / key / trigger; the fallbacks below serve worlds built without them.

-- Call fn tagged as `realm`. From the main (test) thread it runs in a new scheduler thread and the world
-- is stepped (up to 60 virtual seconds) until fn returns, so fn may yield (InvokeServer, task.wait, ...).
function World:inRealm(realm, fn, ...)
	local sched = self.scheduler
	if sched:isManaged() then
		local co = coroutine.running()
		local prev = sched.realmOf[co]
		sched.realmOf[co] = realm
		local res = table.pack(pcall(fn, ...))
		sched.realmOf[co] = prev
		if not res[1] then
			error(res[2], 0)
		end
		return table.unpack(res, 2, res.n)
	end
	local result = nil
	sched:spawnRealm(realm, function(...)
		result = table.pack(pcall(fn, ...))
	end, ...)
	self:flush()
	local guard = 0
	while result == nil and guard < 1800 do
		self:step(1 / 30)
		guard = guard + 1
	end
	if result == nil then
		error("inRealm: function still yielding after 60 virtual seconds", 2)
	end
	if not result[1] then
		error(result[2], 0)
	end
	return table.unpack(result, 2, result.n)
end

-- require a ModuleScript (or relative string from `from`) in a realm, from test code.
function World:require(target, realm, from)
	return self:inRealm(realm or "server", function()
		return Loader.require(self, target, from)
	end)
end

local function guiRealm(self, inst)
	local a = inst
	while a do
		local rec = self.lib.rec(a)
		if rec.class == "Player" then
			return "client:" .. tostring(a.UserId)
		end
		a = rec.parent
	end
	return self.scheduler:currentRealm()
end

local function guiVisible(self, inst)
	local lib = self.lib
	local a = inst
	while a do
		local rec = lib.rec(a)
		if lib.isA(rec.class, "GuiObject") and a.Visible == false then
			return false
		end
		if lib.isA(rec.class, "LayerCollector") and a.Enabled == false then
			return false
		end
		a = rec.parent
	end
	return true
end

local function inputObject(self, props)
	local io = self.lib.create("InputObject")
	for k, v in pairs(props) do
		Instance.rawSet(io, k, v)
	end
	return io
end

function World:click(button, opts)
	if self.input and self.input.click then
		return self.input.click(button, opts)
	end
	if not guiVisible(self, button) then
		self:_warn("click ignored: " .. self.lib.fullName(button) .. " is not visible")
		return false
	end
	local E = DataTypes.Enum
	local io = inputObject(self, { UserInputType = E.UserInputType.MouseButton1, UserInputState = E.UserInputState.End, Position = DataTypes.Vector3.zero })
	local lib = self.lib
	lib.fire(button, "MouseButton1Down", 0, 0)
	lib.fire(button, "MouseButton1Up", 0, 0)
	lib.fire(button, "MouseButton1Click")
	lib.fire(button, "Activated", io, 1)
	self:flush()
	return true
end

function World:type(textBox, text, opts)
	if self.input and self.input.type then
		return self.input.type(textBox, text, opts)
	end
	local lib = self.lib
	lib.fire(textBox, "Focused")
	textBox.Text = text
	lib.fire(textBox, "FocusLost", true, nil)
	self:flush()
end

function World:key(player, keyCode, down)
	if self.input and self.input.key then
		return self.input.key(player, keyCode, down)
	end
	local E = DataTypes.Enum
	local uis = self.game:GetService("UserInputService")
	local realm = "client:" .. tostring(player.UserId)
	local isDown = down ~= false
	local io = inputObject(self, {
		KeyCode = keyCode,
		UserInputType = E.UserInputType.Keyboard,
		UserInputState = isDown and E.UserInputState.Begin or E.UserInputState.End,
	})
	Signal.fireRealm(self.lib.signal(uis, isDown and "InputBegan" or "InputEnded"), realm, io, false)
	self:flush()
end

function World:trigger(prompt, player)
	if self.input and self.input.trigger then
		return self.input.trigger(prompt, player)
	end
	local lib = self.lib
	if lib.rawGet(prompt, "Enabled") == false then
		return false
	end
	local pps = self.game:GetService("ProximityPromptService")
	lib.fire(prompt, "Triggered", player)
	lib.fire(pps, "PromptTriggered", prompt, player)
	lib.fire(prompt, "TriggerEnded", player)
	lib.fire(pps, "PromptTriggerEnded", prompt, player)
	self:flush()
	return true
end

Mock.World = World
Mock.guiRealm = guiRealm
return Mock
