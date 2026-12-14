--!nonstrict
-- M3b Debris: AddItem(instance, lifetime = 10) destroys the instance after `lifetime` virtual seconds.
return function(world, Instance, D, Enum)
	local m3b = world.m3b or {}
	world.m3b = m3b
	if m3b.Debris then
		return m3b.Debris
	end
	local Parts = require("./Parts")(world, Instance, D, Enum)
	local U = Parts.util
	local lib = Instance
	local M = { pending = 0 }
	m3b.Debris = M
	local sched = world.scheduler

	local function addItem(_self, item, lifetime)
		if not lib.is(item) then
			error("invalid argument #1 to 'AddItem' (Instance expected, got " .. D.typeof(item) .. ")", 2)
		end
		local t = tonumber(lifetime)
		if t == nil then
			t = 10
		end
		M.pending = M.pending + 1
		sched:delayRealm("mock", math.max(0, t), function()
			M.pending = M.pending - 1
			if U.isLive(item) then
				item:Destroy()
			end
		end)
	end
	lib.registerMethods("Debris", { AddItem = addItem, addItem = addItem })
	U.defineProps("Debris", { MaxItems = { "number", 1000 } })
	U.retrofit()
	return M
end
