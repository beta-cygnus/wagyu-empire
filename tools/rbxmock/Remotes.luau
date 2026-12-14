--!nonstrict
-- RemoteEvent / UnreliableRemoteEvent / RemoteFunction / BindableEvent / BindableFunction.
-- Network sends cross realms through Marshal and arrive at the next resumption point (or after
-- world.latency virtual seconds). Events sent before anyone listens are queued, like Roblox.
local Signal = require("./Signal")
local Marshal = require("./Marshal")
local Instance = require("./Instance")

local Remotes = {}

local QUEUE_LIMIT = 256

local function isClientRealm(r)
	return type(r) == "string" and string.sub(r, 1, 7) == "client:"
end

local function hasListener(sig, realm)
	for _, c in ipairs(sig._conns) do
		if c._realm == realm and Signal.connLive(c) then
			return true
		end
	end
	for _, w in ipairs(sig._waiters) do
		if w.realm == realm and not sig._sched.cancelled[w.co] then
			return true
		end
	end
	return false
end

function Remotes.install(world)
	local lib = world.lib
	local sched = world.scheduler
	local game = world.game

	local function ctx(remote, method, network)
		return {
			report = world.report,
			where = lib.rec(remote).class .. " " .. lib.fullName(remote) .. ":" .. method,
			network = network,
			isInstance = lib.is,
			inGame = function(i)
				return i == game or i:IsDescendantOf(game)
			end,
		}
	end

	-- run fn in `realm` at the next resumption point (or after the configured latency)
	local function net(realm, fn, ...)
		local lat = world.latency or 0
		if lat > 0 then
			sched:delayRealm(realm, lat, fn, ...)
		else
			sched:deferRealm(realm, fn, ...)
		end
	end

	local function playerRealm(player)
		return "client:" .. tostring(player.UserId)
	end

	local function checkPlayer(player, method)
		if not (lib.is(player) and lib.rec(player).class == "Player") then
			error(method .. ": argument #1 must be a Player", 3)
		end
	end

	---------------------------------------------------------------- RemoteEvent
	local function queueFor(remote, realm)
		local internal = lib.rec(remote).internal
		internal.queues = internal.queues or {}
		local q = internal.queues[realm]
		if q == nil then
			q = {}
			internal.queues[realm] = q
		end
		return q
	end

	local function deliver(remote, eventName, realm, args)
		if sched:isDead(realm) then
			return
		end
		local sig = lib.signal(remote, eventName)
		if not hasListener(sig, realm) then
			local q = queueFor(remote, realm)
			if #q >= QUEUE_LIMIT then
				lib.warnOnce("queue:" .. lib.fullName(remote) .. realm, "Remote event invocation queue exhausted for " .. lib.fullName(remote) .. "; did you forget to implement " .. eventName .. "?")
				return
			end
			table.insert(q, args)
			return
		end
		Signal.fireRealm(sig, realm, table.unpack(args, 1, args.n))
	end

	local function flushQueue(remote, eventName, realm)
		local internal = lib.rec(remote).internal
		local q = internal.queues and internal.queues[realm]
		if q and #q > 0 then
			internal.queues[realm] = {}
			net(realm, function()
				for _, args in ipairs(q) do
					deliver(remote, eventName, realm, args)
				end
			end)
		end
	end

	local function initRemoteEvent(self)
		for _, ev in ipairs({ "OnServerEvent", "OnClientEvent" }) do
			local sig = lib.signal(self, ev)
			Signal.onConnect(sig, function(_s, conn)
				local realm = conn and conn._realm or sched:currentRealm()
				flushQueue(self, ev, realm)
			end)
		end
	end
	lib.registerInit("RemoteEvent", initRemoteEvent)
	lib.registerInit("UnreliableRemoteEvent", initRemoteEvent)

	local function packWithPlayer(player, packed)
		local out = { n = packed.n + 1, player }
		for i = 1, packed.n do
			out[i + 1] = packed[i]
		end
		return out
	end

	local remoteEventMethods = {
		FireServer = function(self, ...)
			local realm = sched:currentRealm()
			if not isClientRealm(realm) then
				error("FireServer can only be called from the client", 2)
			end
			local player = world:playerForRealm(realm)
			local packed = Marshal.args(ctx(self, "FireServer", true), ...)
			net("server", function()
				deliver(self, "OnServerEvent", "server", packWithPlayer(player, packed))
			end)
		end,
		FireClient = function(self, player, ...)
			if sched:currentRealm() ~= "server" then
				error("FireClient can only be called from the server", 2)
			end
			checkPlayer(player, "FireClient")
			local realm = playerRealm(player)
			local packed = Marshal.args(ctx(self, "FireClient", true), ...)
			net(realm, function()
				deliver(self, "OnClientEvent", realm, packed)
			end)
		end,
		FireAllClients = function(self, ...)
			if sched:currentRealm() ~= "server" then
				error("FireAllClients can only be called from the server", 2)
			end
			local packed = Marshal.args(ctx(self, "FireAllClients", true), ...)
			for _, player in ipairs(world.players) do
				local realm = playerRealm(player)
				net(realm, function()
					deliver(self, "OnClientEvent", realm, packed)
				end)
			end
		end,
	}
	lib.registerMethods("RemoteEvent", remoteEventMethods)
	lib.registerMethods("UnreliableRemoteEvent", remoteEventMethods)

	---------------------------------------------------------------- RemoteFunction
	local function runInvoke(remote, cbName, cb, callArgs, callerCo, callerRealm, handlerRealm)
		local r = table.pack(pcall(cb, table.unpack(callArgs, 1, callArgs.n)))
		if r[1] then
			local out = Marshal.args(ctx(remote, cbName .. " return", true), table.unpack(r, 2, r.n))
			net(callerRealm, function()
				sched:resume(callerCo, true, table.unpack(out, 1, out.n))
			end)
		else
			local msg = tostring(r[2])
			world:_error(msg, msg, handlerRealm)
			net(callerRealm, function()
				sched:resume(callerCo, false, msg)
			end)
		end
	end

	local function invoke(remote, cbName, handlerRealm, callArgs, callerCo, callerRealm)
		net(handlerRealm, function()
			local cb = lib.rawGet(remote, cbName)
			if type(cb) ~= "function" then
				local internal = lib.rec(remote).internal
				internal.pending = internal.pending or {}
				table.insert(internal.pending, { cbName = cbName, handlerRealm = handlerRealm, args = callArgs, co = callerCo, realm = callerRealm })
				return
			end
			runInvoke(remote, cbName, cb, callArgs, callerCo, callerRealm, handlerRealm)
		end)
	end

	local function awaitResult(...)
		local ok = ...
		if not ok then
			local _, msg = ...
			error(msg, 0)
		end
		return select(2, ...)
	end

	lib.registerMethods("RemoteFunction", {
		InvokeServer = function(self, ...)
			local realm = sched:currentRealm()
			if not isClientRealm(realm) then
				error("InvokeServer can only be called from the client", 2)
			end
			local co = sched:yieldable("InvokeServer")
			local player = world:playerForRealm(realm)
			local packed = Marshal.args(ctx(self, "InvokeServer", true), ...)
			invoke(self, "OnServerInvoke", "server", packWithPlayer(player, packed), co, realm)
			return awaitResult(coroutine.yield())
		end,
		InvokeClient = function(self, player, ...)
			local realm = sched:currentRealm()
			if realm ~= "server" then
				error("InvokeClient can only be called from the server", 2)
			end
			checkPlayer(player, "InvokeClient")
			local co = sched:yieldable("InvokeClient")
			local packed = Marshal.args(ctx(self, "InvokeClient", true), ...)
			invoke(self, "OnClientInvoke", playerRealm(player), packed, co, realm)
			return awaitResult(coroutine.yield())
		end,
	})

	local function callbackSetter(cbName, needServer)
		return function(self, fn)
			local realm = sched:currentRealm()
			if needServer == true and realm ~= "server" then
				error(cbName .. " can only be set on the server", 2)
			elseif needServer == false and not isClientRealm(realm) then
				error(cbName .. " can only be set on the client", 2)
			end
			if fn ~= nil and type(fn) ~= "function" then
				error(cbName .. " must be a function", 2)
			end
			Instance.rawSet(self, cbName, fn)
			local internal = lib.rec(self).internal
			if fn and internal.pending and #internal.pending > 0 then
				local keep = {}
				local pending = internal.pending
				internal.pending = keep
				for _, p in ipairs(pending) do
					if p.cbName == cbName then
						sched:deferRealm(p.handlerRealm, runInvoke, self, cbName, fn, p.args, p.co, p.realm, p.handlerRealm)
					else
						table.insert(keep, p)
					end
				end
			end
		end
	end
	lib.registerSetters("RemoteFunction", {
		OnServerInvoke = callbackSetter("OnServerInvoke", true),
		OnClientInvoke = callbackSetter("OnClientInvoke", false),
	})

	---------------------------------------------------------------- Bindables (same realm, no network)
	lib.registerMethods("BindableEvent", {
		Fire = function(self, ...)
			local packed = Marshal.args(ctx(self, "Fire", false), ...)
			lib.fire(self, "Event", table.unpack(packed, 1, packed.n))
		end,
	})
	lib.registerMethods("BindableFunction", {
		Invoke = function(self, ...)
			local packed = Marshal.args(ctx(self, "Invoke", false), ...)
			local cb = lib.rawGet(self, "OnInvoke")
			while type(cb) ~= "function" do
				local co = sched:yieldable("BindableFunction:Invoke")
				local internal = lib.rec(self).internal
				internal.waiting = internal.waiting or {}
				table.insert(internal.waiting, co)
				coroutine.yield()
				cb = lib.rawGet(self, "OnInvoke")
			end
			local r = table.pack(cb(table.unpack(packed, 1, packed.n)))
			local out = Marshal.args(ctx(self, "OnInvoke return", false), table.unpack(r, 1, r.n))
			return table.unpack(out, 1, out.n)
		end,
	})
	lib.registerSetters("BindableFunction", {
		OnInvoke = function(self, fn)
			if fn ~= nil and type(fn) ~= "function" then
				error("OnInvoke must be a function", 2)
			end
			Instance.rawSet(self, "OnInvoke", fn)
			local internal = lib.rec(self).internal
			if fn and internal.waiting then
				local w = internal.waiting
				internal.waiting = nil
				for _, co in ipairs(w) do
					sched:resumeLater(co)
				end
			end
		end,
	})
end

return Remotes
