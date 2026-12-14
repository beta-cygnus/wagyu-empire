--!nonstrict
-- M3b CollectionService over the core's instance tags (Instance:AddTag / RemoveTag fire lib.TagAdded /
-- lib.TagRemoved). GetTagged returns tagged instances inside the DataModel in tree order.
-- GetInstanceAddedSignal(tag) fires when a tagged instance enters the DataModel or an instance in the
-- DataModel gets the tag; GetInstanceRemovedSignal(tag) on tag removal or leaving the DataModel (Destroy).
-- Service TagAdded / TagRemoved fire when a tag gains its first / loses its last instance in the DataModel.
local Signal = require("../Signal")

return function(world, Instance, D, Enum)
	local m3b = world.m3b or {}
	world.m3b = m3b
	if m3b.CollectionService then
		return m3b.CollectionService
	end
	local Parts = require("./Parts")(world, Instance, D, Enum)
	local U = Parts.util
	local lib = Instance
	local M = {}
	m3b.CollectionService = M
	local sched = world.scheduler
	local added, removed = {}, {}
	local anySignals = false

	local function checkTag(tag, fn, level)
		if type(tag) ~= "string" then
			error("invalid argument #1 to '" .. fn .. "' (string expected, got " .. D.typeof(tag) .. ")", level or 3)
		end
	end
	local function sig(t, tag, kind)
		local s = t[tag]
		if s == nil then
			s = Signal.new(sched, kind .. ":" .. tag)
			t[tag] = s
			anySignals = true
		end
		return s
	end
	local function inDM(inst)
		return inst == world.game or inst:IsDescendantOf(world.game)
	end

	function M.tagged(tag)
		local out = {}
		for _, d in ipairs(lib.descendants(world.game)) do
			if table.find(lib.rec(d).tags, tag) then
				table.insert(out, d)
			end
		end
		return out
	end

	local function svcWants(name)
		local svc = world.services.CollectionService
		local rec = svc and lib.rec(svc)
		return rec ~= nil and rec.signals ~= nil and rec.signals[name] ~= nil
	end
	local function svcFire(name, tag)
		lib.fire(world.services.CollectionService, name, tag)
	end

	lib.TagAdded:Connect(function(inst, tag)
		if lib.rec(inst).destroyed or not inDM(inst) then
			return
		end
		if added[tag] then
			Signal.fire(added[tag], inst)
		end
		if svcWants("TagAdded") and #M.tagged(tag) == 1 then
			svcFire("TagAdded", tag)
		end
	end)
	lib.TagRemoved:Connect(function(inst, tag)
		if not inDM(inst) then
			return
		end
		if removed[tag] then
			Signal.fire(removed[tag], inst)
		end
		if svcWants("TagRemoved") and #M.tagged(tag) == 0 then
			svcFire("TagRemoved", tag)
		end
	end)

	table.insert(lib.parentHooks, function(inst, old, new)
		if not anySignals then
			return
		end
		local wasIn = old ~= nil and inDM(old)
		local nowIn = new ~= nil and inDM(new)
		if wasIn == nowIn then
			return
		end
		local list = lib.descendants(inst)
		table.insert(list, 1, inst)
		for _, d in ipairs(list) do
			for _, tag in ipairs(table.clone(lib.rec(d).tags)) do
				local s = nowIn and added[tag] or removed[tag]
				if s then
					Signal.fire(s, d)
				end
			end
		end
	end)

	lib.registerMethods("CollectionService", {
		AddTag = function(_self, inst, tag)
			checkTag(tag, "AddTag")
			inst:AddTag(tag)
		end,
		RemoveTag = function(_self, inst, tag)
			checkTag(tag, "RemoveTag")
			inst:RemoveTag(tag)
		end,
		HasTag = function(_self, inst, tag)
			return inst:HasTag(tag)
		end,
		GetTags = function(_self, inst)
			return inst:GetTags()
		end,
		GetTagged = function(_self, tag)
			checkTag(tag, "GetTagged")
			return M.tagged(tag)
		end,
		GetAllTags = function()
			local set, out = {}, {}
			for _, d in ipairs(lib.descendants(world.game)) do
				for _, t in ipairs(lib.rec(d).tags) do
					if not set[t] then
						set[t] = true
						table.insert(out, t)
					end
				end
			end
			table.sort(out)
			return out
		end,
		GetInstanceAddedSignal = function(_self, tag)
			checkTag(tag, "GetInstanceAddedSignal")
			return sig(added, tag, "InstanceAdded")
		end,
		GetInstanceRemovedSignal = function(_self, tag)
			checkTag(tag, "GetInstanceRemovedSignal")
			return sig(removed, tag, "InstanceRemoved")
		end,
		GetCollection = function(_self, tag)
			return M.tagged(tag)
		end,
	})

	return M
end
