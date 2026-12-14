--!nonstrict
-- TeleportService (honest minimal): teleports are recorded in world.teleports and nobody leaves the world
-- (a test can call world:removePlayer itself). In Studio (world.studio) teleports fail like Roblox's.
--   world.teleports = { {method, placeId, userIds, data, realm, at} }   world.teleport = { failNext(n, msg?), settings }
return function(world, _Instance, _D, _Enum)
	world._m3a = world._m3a or {}
	if world._m3a.TeleportService then
		return
	end
	world._m3a.TeleportService = true

	local lib = world.lib
	local sched = world.scheduler
	world.teleports = world.teleports or {}
	local tp = { settings = {}, failures = {}, reserved = 0 }
	world.teleport = tp

	function tp.failNext(_self, n, message)
		table.insert(tp.failures, { left = math.max(1, math.floor(tonumber(n) or 1)), message = message or "Teleport failed: HTTP 500" })
	end

	local function svc()
		return world:_createService("TeleportService")
	end

	local function userIds(players)
		local out = {}
		if lib.is(players) then
			players = { players }
		end
		for _, p in ipairs(players or {}) do
			if lib.is(p) then
				table.insert(out, p.UserId)
			end
		end
		return out
	end

	local function teleport(method, placeId, players, data)
		local entry = { method = method, placeId = placeId, userIds = userIds(players), data = data, realm = sched:currentRealm(), at = sched:now() }
		table.insert(world.teleports, entry)
		local fail = nil
		if world.studio then
			fail = "Teleport is not supported in Studio"
		end
		local f = tp.failures[1]
		if fail == nil and f then
			f.left = f.left - 1
			if f.left <= 0 then
				table.remove(tp.failures, 1)
			end
			fail = f.message
		end
		if fail then
			entry.err = fail
			for _, p in ipairs(lib.is(players) and { players } or (players or {})) do
				lib.fire(svc(), "TeleportInitFailed", p, world.Enum.TeleportResult.Failure, fail, placeId, nil)
			end
			return false, fail
		end
		return true
	end

	lib.registerEvents("TeleportService", { "TeleportInitFailed", "LocalPlayerArrivedFromTeleport" })
	lib.registerMethods("TeleportService", {
		Teleport = function(_self, placeId, player, teleportData, _gui)
			teleport("Teleport", placeId, player, teleportData)
		end,
		TeleportAsync = function(_self, placeId, players, options)
			if sched:currentRealm() ~= "server" then
				error("TeleportAsync can only be called from the server", 0)
			end
			if sched:isManaged() then
				sched:wait(0.1)
			end
			local ok, err = teleport("TeleportAsync", placeId, players, options)
			if not ok then
				error(err, 0)
			end
			local r = lib.create("TeleportAsyncResult")
			lib.rawSet(r, "PrivateServerId", "")
			lib.rawSet(r, "ReservedServerAccessCode", "")
			return r
		end,
		TeleportToPlaceInstance = function(_self, placeId, instanceId, player, _spawn, teleportData)
			teleport("TeleportToPlaceInstance", placeId, player, { instanceId = instanceId, data = teleportData })
		end,
		TeleportToPrivateServer = function(_self, placeId, code, players, _spawn, teleportData)
			teleport("TeleportToPrivateServer", placeId, players, { code = code, data = teleportData })
		end,
		TeleportPartyAsync = function(_self, placeId, players, teleportData)
			local ok, err = teleport("TeleportPartyAsync", placeId, players, teleportData)
			if not ok then
				error(err, 0)
			end
			return "party-" .. tostring(#world.teleports)
		end,
		ReserveServer = function(_self, placeId)
			tp.reserved = tp.reserved + 1
			table.insert(world.teleports, { method = "ReserveServer", placeId = placeId, userIds = {}, realm = sched:currentRealm(), at = sched:now() })
			return "reserved-code-" .. tostring(tp.reserved), "reserved-server-" .. tostring(tp.reserved)
		end,
		GetPlayerPlaceInstanceAsync = function(_self, _userId)
			error("User is not in a game", 0)
		end,
		GetLocalPlayerTeleportData = function(_self)
			local p = world:playerForRealm(sched:currentRealm())
			local o = p and world.playerOpts[p.UserId]
			return o and o.teleportData or nil
		end,
		GetArrivingTeleportGui = function()
			return nil
		end,
		SetTeleportGui = function() end,
		GetTeleportSetting = function(_self, name)
			return tp.settings[name]
		end,
		SetTeleportSetting = function(_self, name, value)
			tp.settings[name] = value
		end,
	})
end
