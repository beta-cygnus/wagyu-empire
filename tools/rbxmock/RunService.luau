--!nonstrict
-- RunService: realm queries, frame events per realm, BindToRenderStep.
local Signal = require("./Signal")

local RunService = {}

local function isClientRealm(realm): boolean
	return type(realm) == "string" and string.sub(realm, 1, 7) == "client:"
end
RunService.isClientRealm = isClientRealm

function RunService.install(world)
	local lib = world.lib
	local sched = world.scheduler
	world.renderBinds = {} -- realm -> { {name, priority, fn, seq} }
	local bindSeq = 0

	lib.registerMethods("RunService", {
		IsServer = function()
			return sched:currentRealm() == "server"
		end,
		IsClient = function()
			return isClientRealm(sched:currentRealm())
		end,
		IsStudio = function()
			return world.studio == true
		end,
		IsRunning = function()
			return true
		end,
		IsRunMode = function()
			return false
		end,
		IsEdit = function()
			return false
		end,
		BindToRenderStep = function(_self, name, priority, fn)
			local realm = sched:currentRealm()
			if not isClientRealm(realm) then
				error("BindToRenderStep can only be called from the client", 2)
			end
			if type(fn) ~= "function" then
				error("invalid argument #3 to 'BindToRenderStep' (function expected)", 2)
			end
			local list = world.renderBinds[realm] or {}
			world.renderBinds[realm] = list
			for i = #list, 1, -1 do
				if list[i].name == name then
					table.remove(list, i)
				end
			end
			bindSeq = bindSeq + 1
			table.insert(list, { name = name, priority = tonumber(priority) or 0, fn = fn, seq = bindSeq })
			table.sort(list, function(a, b)
				if a.priority == b.priority then
					return a.seq < b.seq
				end
				return a.priority < b.priority
			end)
		end,
		UnbindFromRenderStep = function(_self, name)
			local list = world.renderBinds[sched:currentRealm()]
			if list then
				for i = #list, 1, -1 do
					if list[i].name == name then
						table.remove(list, i)
					end
				end
			end
		end,
		Set3dRenderingEnabled = function() end,
	})
end

-- One frame of RunService events, after timers were resumed. Server first, then each client in join order.
function RunService.frame(world, dt: number)
	local rs = world.services.RunService
	if rs == nil then
		return
	end
	local rec = world.lib.rec(rs)
	local sigs = rec.signals or {}
	local now = world.scheduler:elapsed()
	local function fireIn(name, realm, ...)
		local s = sigs[name]
		if s then
			Signal.fireRealm(s, realm, ...)
		end
	end
	fireIn("PreSimulation", "server", dt)
	fireIn("Stepped", "server", now, dt)
	fireIn("PostSimulation", "server", dt)
	fireIn("Heartbeat", "server", dt)
	for _, player in ipairs(table.clone(world.clientOrder)) do
		local realm = world.clients[player.UserId]
		if realm and not world.scheduler:isDead(realm) then
			local binds = world.renderBinds[realm]
			if binds then
				for _, b in ipairs(table.clone(binds)) do
					world.scheduler:spawnRealm(realm, b.fn, dt)
				end
			end
			fireIn("PreRender", realm, dt)
			fireIn("RenderStepped", realm, dt)
			fireIn("PreAnimation", realm, dt)
			fireIn("PreSimulation", realm, dt)
			fireIn("Stepped", realm, now, dt)
			fireIn("PostSimulation", realm, dt)
			fireIn("Heartbeat", realm, dt)
		end
	end
end

return RunService
