--!nonstrict
-- MemoryStoreService (honest minimal): sorted maps, hash maps and queues shared across worlds through
-- world.storage.MemoryStore. Values are JSON copies; expirations use the calling world's virtual clock.
-- Every call yields `world.memorystore.latency` and is logged in world.memorystore.calls.
local Json = require("./Json")

local MAX_EXPIRATION = 3888000 -- 45 days
local MAX_KEY = 128
local MAX_VALUE = 32 * 1024

return function(world, _Instance, _D, _Enum)
	world._m3a = world._m3a or {}
	if world._m3a.MemoryStoreService then
		return
	end
	world._m3a.MemoryStoreService = true

	local lib = world.lib
	local sched = world.scheduler
	world.storage = world.storage or {}
	local backing = world.storage.MemoryStore
	if backing == nil then
		backing = { sorted = {}, hash = {}, queues = {} }
		world.storage.MemoryStore = backing
	end
	local ms = { latency = 0.02, calls = {} }
	world.memorystore = ms

	local function pause()
		if ms.latency > 0 and sched:isManaged() then
			sched:wait(ms.latency)
		end
	end
	local function now()
		return world:now()
	end
	local function record(kind, name, method, key)
		table.insert(ms.calls, { kind = kind, name = name, method = method, key = key, realm = sched:currentRealm(), at = sched:now() })
	end
	local function checkServer()
		if sched:currentRealm() ~= "server" then
			error("MemoryStoreService can only be used by the server", 0)
		end
	end
	local function checkKey(key)
		if type(key) == "number" then
			key = tostring(key)
		end
		if type(key) ~= "string" or #key == 0 then
			error("Argument 1 missing or nil", 0)
		end
		if #key > MAX_KEY then
			error("Key name exceeds the 128 character limit.", 0)
		end
		return key
	end
	local function encode(v)
		if v == nil then
			error("Argument 2 missing or nil", 0)
		end
		local json = Json.encode(v, { strict = true })
		if #json > MAX_VALUE then
			error("Value exceeds the 32KB limit.", 0)
		end
		return json
	end
	local function checkExpiration(exp)
		exp = tonumber(exp)
		if exp == nil or exp <= 0 or exp > MAX_EXPIRATION then
			error("Expiration must be between 1 and 3888000 seconds.", 0)
		end
		return exp
	end
	local function live(map, key)
		local e = map[key]
		if e and e.expires <= now() then
			map[key] = nil
			return nil
		end
		return e
	end
	local function objectFor(className, kind, name)
		local o = lib.create(className)
		lib.rec(o).name = name
		lib.rec(o).internal.ms = { kind = kind, name = name }
		return o
	end
	local function mapOf(self, kind)
		local info = lib.rec(self).internal.ms
		local root = backing[kind]
		root[info.name] = root[info.name] or {}
		return root[info.name], info.name
	end

	---------------------------------------------------------------- sorted map + hash map
	local function mapMethods(kind)
		local M = {}
		function M.GetAsync(self, key)
			checkServer()
			key = checkKey(key)
			local map, name = mapOf(self, kind)
			record(kind, name, "GetAsync", key)
			pause()
			local e = live(map, key)
			if e == nil then
				return nil
			end
			return Json.decode(e.json), e.sortKey
		end
		function M.SetAsync(self, key, value, expiration, sortKey)
			checkServer()
			key = checkKey(key)
			local json = encode(value)
			expiration = checkExpiration(expiration)
			local map, name = mapOf(self, kind)
			record(kind, name, "SetAsync", key)
			pause()
			map[key] = { json = json, expires = now() + expiration, sortKey = sortKey }
			return true
		end
		function M.UpdateAsync(self, key, transform, expiration)
			checkServer()
			key = checkKey(key)
			if type(transform) ~= "function" then
				error("Argument 2 missing or nil", 0)
			end
			expiration = checkExpiration(expiration)
			local map, name = mapOf(self, kind)
			record(kind, name, "UpdateAsync", key)
			pause()
			local e = live(map, key)
			local cur = e and Json.decode(e.json)
			local nv, sortKey = transform(cur, e and e.sortKey)
			if nv == nil then
				return nil
			end
			map[key] = { json = encode(nv), expires = now() + expiration, sortKey = sortKey }
			return Json.decode(map[key].json), sortKey
		end
		function M.RemoveAsync(self, key)
			checkServer()
			key = checkKey(key)
			local map, name = mapOf(self, kind)
			record(kind, name, "RemoveAsync", key)
			pause()
			map[key] = nil
		end
		return M
	end

	local SortedMap = mapMethods("sorted")
	function SortedMap.GetRangeAsync(self, direction, count, exclusiveLower, exclusiveUpper)
		checkServer()
		local map, name = mapOf(self, "sorted")
		record("sorted", name, "GetRangeAsync", nil)
		count = math.floor(tonumber(count) or 0)
		if count < 1 or count > 200 then
			error("Count must be between 1 and 200.", 0)
		end
		pause()
		local keys = {}
		for k in pairs(map) do
			if live(map, k) then
				table.insert(keys, k)
			end
		end
		table.sort(keys)
		local desc = direction ~= nil and tostring(direction) == "Enum.SortDirection.Descending"
		if desc then
			local r = {}
			for i = #keys, 1, -1 do
				table.insert(r, keys[i])
			end
			keys = r
		end
		local function lowerKey(b)
			return type(b) == "table" and b.key or b
		end
		local lo, hi = lowerKey(exclusiveLower), lowerKey(exclusiveUpper)
		local out = {}
		for _, k in ipairs(keys) do
			if (lo == nil or k > lo) and (hi == nil or k < hi) then
				table.insert(out, { key = k, value = Json.decode(map[k].json), sortKey = map[k].sortKey })
				if #out >= count then
					break
				end
			end
		end
		return out
	end
	lib.registerMethods("MemoryStoreSortedMap", SortedMap)
	lib.registerMethods("MemoryStoreHashMap", mapMethods("hash"))

	---------------------------------------------------------------- queues
	local Queue = {}
	function Queue.AddAsync(self, value, expiration, priority)
		checkServer()
		local q, name = mapOf(self, "queues")
		record("queue", name, "AddAsync", nil)
		local json = encode(value)
		expiration = checkExpiration(expiration)
		pause()
		q.seq = (q.seq or 0) + 1
		q.items = q.items or {}
		table.insert(q.items, { json = json, expires = now() + expiration, priority = priority or 0, seq = q.seq })
		table.sort(q.items, function(a, b)
			if a.priority ~= b.priority then
				return a.priority > b.priority
			end
			return a.seq < b.seq
		end)
	end
	function Queue.ReadAsync(self, count, allOrNothing, waitTimeout)
		checkServer()
		local q, name = mapOf(self, "queues")
		record("queue", name, "ReadAsync", nil)
		count = math.floor(tonumber(count) or 1)
		pause()
		q.items = q.items or {}
		local values, taken = {}, {}
		for _, it in ipairs(q.items) do
			if it.expires > now() and (it.invisibleUntil == nil or it.invisibleUntil <= now()) then
				table.insert(values, Json.decode(it.json))
				table.insert(taken, it)
				if #values >= count then
					break
				end
			end
		end
		if allOrNothing and #values < count then
			return {}, nil
		end
		if #taken == 0 then
			local _ = waitTimeout
			return {}, nil
		end
		q.readSeq = (q.readSeq or 0) + 1
		local id = name .. ":" .. tostring(q.readSeq)
		for _, it in ipairs(taken) do
			it.invisibleUntil = now() + 30
			it.readId = id
		end
		return values, id
	end
	function Queue.RemoveAsync(self, id)
		checkServer()
		local q, name = mapOf(self, "queues")
		record("queue", name, "RemoveAsync", id)
		pause()
		local keep = {}
		for _, it in ipairs(q.items or {}) do
			if it.readId ~= id then
				table.insert(keep, it)
			end
		end
		q.items = keep
	end
	function Queue.GetSizeAsync(self)
		local q = mapOf(self, "queues")
		pause()
		return #(q.items or {})
	end
	lib.registerMethods("MemoryStoreQueue", Queue)

	lib.registerMethods("MemoryStoreService", {
		GetSortedMap = function(_self, name)
			checkServer()
			return objectFor("MemoryStoreSortedMap", "sorted", tostring(name))
		end,
		GetHashMap = function(_self, name)
			checkServer()
			return objectFor("MemoryStoreHashMap", "hash", tostring(name))
		end,
		GetQueue = function(_self, name, _invisibilityTimeout)
			checkServer()
			return objectFor("MemoryStoreQueue", "queues", tostring(name))
		end,
	})
end
