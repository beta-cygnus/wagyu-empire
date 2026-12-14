--!nonstrict
-- DataStoreService: standard + ordered stores backed by world.storage.DataStore (pass the same `storage` table to
-- two worlds = two servers of one experience). Values are stored as JSON (Json.luau, strict): deep copies in and
-- out, Roblox's serialisability rules, size limits measured on the JSON. Every request yields a small virtual
-- latency, consumes request budget (GetRequestBudgetForRequestType), is throttled into a queue when the budget
-- is exhausted or the same key is written again within 6 s, and is logged in world.datastore.calls.
--
-- Test controls (world.datastore):
--   :failNext(n, message?)        the next n requests fail with `message` (default: a 502 API error)
--   :failWhen(fn)                 fn(method, storeId, key) -> message? decides per request (nil clears)
--   :dump()                       { [storeId] = { [key] = value } } (deep copies; empty stores omitted)
--   :get(storeId, key) / :set(storeId, key, value) / :remove(storeId, key)   direct access, no budget/latency
--   :setBudget(requestTypeName, n)   :clearCache()
--   .calls = { {method, store, key, realm, at, ok, err?, cached?, cancelled?, conflicts?} }
--   .latency (s, default 0.05)  .writeCooldown (6)  .cacheSeconds (4)  .queueLimit (30)  .conflicts  .throttled
-- storeId: "<name>" (scope "global") or "<name>/<scope>"; ordered stores are prefixed "ordered:".
local Json = require("./Json")

local MAX_KEY = 50
local MAX_NAME = 50
local MAX_VALUE = 4194304
local MAX_USERIDS = 4
local MAX_METADATA = 300
local MAX_UPDATE_TRIES = 16

local DEFAULT_FAILURE = "502: API Services rejected request with error. HTTP 500 (Internal Server Error)"
local QUEUED_WARNING =
	"DataStore request was added to queue. If request queue fills, further requests will be dropped. Try sending fewer requests.Key = "

-- requests per minute: base + perPlayer * players
local RATES = {
	GetAsync = { 60, 10 },
	SetIncrementAsync = { 60, 10 },
	GetSortedAsync = { 5, 2 },
	SetIncrementSortedAsync = { 30, 5 },
	OnUpdate = { 30, 5 },
	ListAsync = { 5, 2 },
	GetVersionAsync = { 5, 2 },
	RemoveVersionAsync = { 5, 2 },
}
local DROP_CODE = {
	GetAsync = 301,
	SetAsync = 302,
	IncrementAsync = 303,
	UpdateAsync = 304,
	GetSortedAsync = 305,
	AdvanceToNextPageAsync = 305,
	RemoveAsync = 306,
}

return function(world, _Instance, _D, _Enum)
	world._m3a = world._m3a or {}
	if world._m3a.DataStoreService then
		return
	end
	world._m3a.DataStoreService = true

	local lib = world.lib
	local sched = world.scheduler
	local opts = world.opts or {}
	world.storage = world.storage or {}
	local backing = world.storage.DataStore
	if backing == nil then
		backing = { stores = {}, version = 0 }
		world.storage.DataStore = backing
	end

	local ds = {
		latency = opts.datastoreLatency or 0.05,
		writeCooldown = 6,
		cacheSeconds = 4,
		queueLimit = 30,
		budgetMinutes = 1,
		studioAccess = opts.studioApiAccess ~= false,
		calls = {},
		failures = {},
		failWhenFn = nil,
		conflicts = 0,
		throttled = 0,
		buckets = {},
		queues = {},
		lastWrite = {},
		cache = {},
		objects = {},
		backing = backing,
	}
	world.datastore = ds

	---------------------------------------------------------------- helpers
	local function pause(t)
		if t and t > 0 and sched:isManaged() then
			sched:wait(t)
		end
	end

	local function nowMs(): number
		return math.floor(world:now() * 1000)
	end

	local function storeIdOf(kind, name, scope)
		local id = (kind == "ordered" and "ordered:" or "") .. name
		if scope ~= "global" then
			id = id .. "/" .. scope
		end
		return id
	end

	local function parseStoreId(id: string)
		local kind = "standard"
		if string.sub(id, 1, 8) == "ordered:" then
			kind = "ordered"
			id = string.sub(id, 9)
		end
		local name, scope = string.match(id, "^(.-)/(.+)$")
		if name == nil then
			name, scope = id, "global"
		end
		return kind, name, scope
	end

	local function backingStore(kind, name, scope)
		local id = storeIdOf(kind, name, scope)
		local st = backing.stores[id]
		if st == nil then
			st = { id = id, kind = kind, name = name, scope = scope, entries = {} }
			backing.stores[id] = st
		end
		return st
	end

	local function checkServer()
		if sched:currentRealm() ~= "server" then
			error("DataStore can't be accessed from client", 0)
		end
	end

	local function checkKey(key): string
		if type(key) == "number" then
			key = tostring(key)
		end
		if key == nil then
			error("Argument 1 missing or nil", 0)
		end
		if type(key) ~= "string" then
			error("Unable to cast " .. Json.typeName(key) .. " to string", 0)
		end
		if #key == 0 then
			error("101: Key name can't be empty.", 0)
		end
		if #key > MAX_KEY then
			error("102: Key name exceeds the 50 character limit.", 0)
		end
		return key
	end

	local function isArrayish(v)
		return type(v) == "table" and (next(v) == nil or rawget(v, 1) ~= nil)
	end

	-- value -> JSON string, enforcing Roblox's rules. `where` labels lossy conversions in report.marshal.
	local function serialize(st, key, value): string
		if value == nil then
			error("Argument 2 missing or nil", 0)
		end
		local where = "DataStore " .. st.id .. "/" .. key
		if st.kind == "ordered" then
			if type(value) ~= "number" then
				error("103: Value of type " .. Json.typeName(value) .. " isn't allowed.", 0)
			end
			if value ~= value or value == math.huge or value == -math.huge or value ~= math.floor(value) then
				error("103: Value of type number isn't allowed. OrderedDataStore values must be integers (got " .. tostring(value) .. ")", 0)
			end
		end
		local top = Json.typeName(value)
		if top == "table" then
			top = isArrayish(value) and "Array" or "Dictionary"
		end
		local function bad()
			return "104: Cannot store " .. top .. " in data store. Data stores can only accept valid UTF-8 characters."
		end
		local json = Json.encode(value, {
			strict = true,
			unsupportedError = function(tn, path)
				if top == "Array" or top == "Dictionary" then
					return bad() .. " (" .. tn .. " at " .. path .. ")"
				end
				return "104: Cannot store " .. tn .. " in data store. Data stores can only accept valid UTF-8 characters."
			end,
			cycleError = function(path)
				return bad() .. " (cyclic table at " .. path .. ")"
			end,
			checkString = function(s, path)
				if utf8.len(s) == nil then
					error(bad() .. " (invalid UTF-8 string at " .. path .. ")", 0)
				end
			end,
			onLossy = function(path, problem)
				table.insert(world.report.marshal, { where = where .. " " .. path, problem = problem })
			end,
		})
		if #json > MAX_VALUE then
			error("105: Serialized value exceeds 4MB limit.", 0)
		end
		return json
	end

	local function checkUserIds(userIds)
		if userIds == nil then
			return {}
		end
		if type(userIds) ~= "table" then
			error("Unable to cast value to Array", 0)
		end
		if #userIds > MAX_USERIDS then
			error("512: UserID size exceeds limit of 4.", 0)
		end
		local out = {}
		for i, u in ipairs(userIds) do
			if type(u) ~= "number" or u ~= math.floor(u) then
				error("513: Attribute userId format is invalid.", 0)
			end
			out[i] = u
		end
		return out
	end

	local function checkMetadata(md)
		if md == nil then
			return {}
		end
		if type(md) ~= "table" then
			error("Unable to cast value to Dictionary", 0)
		end
		local json = Json.encode(md, { strict = true })
		if #json > MAX_METADATA then
			error("511: Attribute size exceeds limit of 300.", 0)
		end
		return Json.decode(json)
	end

	local function keyInfo(e)
		if e == nil then
			return nil
		end
		local ki = lib.create("DataStoreKeyInfo")
		lib.rawSet(ki, "CreatedTime", e.created)
		lib.rawSet(ki, "UpdatedTime", e.updated)
		lib.rawSet(ki, "Version", string.format("%016X", e.version))
		local internal = lib.rec(ki).internal
		internal.userIds = table.clone(e.userIds)
		internal.metadata = Json.decode(Json.encode(e.metadata))
		return ki
	end

	local function commit(st, key, json, userIds, metadata, prev)
		backing.version = backing.version + 1
		local t = nowMs()
		local e = {
			json = json,
			version = backing.version,
			created = prev and prev.created or t,
			updated = t,
			userIds = userIds or {},
			metadata = metadata or {},
		}
		st.entries[key] = e -- entries are immutable: a commit always installs a new table
		local ck = st.id .. "\0" .. key
		ds.cache[ck] = { at = sched:elapsed(), entry = e }
		ds.lastWrite[ck] = sched:elapsed()
		return e
	end

	---------------------------------------------------------------- budgets, throttling, failures
	local function rate(rt): number
		local r = RATES[rt]
		return r[1] + r[2] * #world.players
	end

	local function bucket(rt)
		local now = sched:elapsed()
		local b = ds.buckets[rt]
		local cap = rate(rt) * ds.budgetMinutes
		if b == nil then
			b = { tokens = cap, at = now }
			ds.buckets[rt] = b
		end
		local dt = now - b.at
		if dt > 0 then
			if b.tokens < cap then
				b.tokens = math.min(cap, b.tokens + rate(rt) / 60 * dt)
			end
			b.at = now
		end
		return b
	end

	local function budgetOf(rtName: string): number
		if rtName == "UpdateAsync" then
			return math.min(math.floor(bucket("GetAsync").tokens), math.floor(bucket("SetIncrementAsync").tokens))
		end
		if RATES[rtName] == nil then
			error("Unable to cast value to Enum.DataStoreRequestType (" .. tostring(rtName) .. ")", 0)
		end
		return math.floor(bucket(rtName).tokens)
	end

	local function acquire(types, method, key)
		local queued = false
		while true do
			local short = nil
			for _, rt in ipairs(types) do
				if bucket(rt).tokens < 1 then
					short = rt
					break
				end
			end
			if short == nil then
				break
			end
			if not sched:isManaged() then
				break -- cannot wait on the main thread: proceed (budget clamps at 0)
			end
			if not queued then
				local q = ds.queues[short] or 0
				if q >= ds.queueLimit then
					error(tostring(DROP_CODE[method] or 301) .. ": " .. method .. " request dropped. Request was throttled, but throttled request queue was full.", 0)
				end
				ds.queues[short] = q + 1
				queued = short
				ds.throttled = ds.throttled + 1
				world:_warn(QUEUED_WARNING .. tostring(key))
			end
			local b = bucket(short)
			local need = (1 - b.tokens) / (rate(short) / 60)
			sched:wait(math.max(need, 0.05))
		end
		if queued then
			ds.queues[queued] = (ds.queues[queued] or 1) - 1
		end
		for _, rt in ipairs(types) do
			local b = bucket(rt)
			b.tokens = math.max(0, b.tokens - 1)
		end
	end

	local function writeCooldown(st, key)
		local ck = st.id .. "\0" .. key
		local last = ds.lastWrite[ck]
		if last == nil then
			return
		end
		local wait = last + ds.writeCooldown - sched:elapsed()
		if wait > 1e-9 and sched:isManaged() then
			ds.throttled = ds.throttled + 1
			world:_warn(QUEUED_WARNING .. key)
			sched:wait(wait)
		end
	end

	local function begin(method, st, key)
		local call = { method = method, store = st.id, key = key, realm = sched:currentRealm(), at = sched:now(), ok = false }
		table.insert(ds.calls, call)
		local msg = nil
		if world.studio and not ds.studioAccess then
			msg = "502: API Services rejected request with error. Error code: 0 Reason: Studio access to APIs is not allowed."
		end
		if msg == nil and ds.failWhenFn then
			msg = ds.failWhenFn(method, st.id, key)
		end
		if msg == nil then
			local f = ds.failures[1]
			if f then
				f.left = f.left - 1
				msg = f.message
				if f.left <= 0 then
					table.remove(ds.failures, 1)
				end
			end
		end
		if msg ~= nil then
			call.err = tostring(msg)
			pause(ds.latency)
			error(tostring(msg), 0)
		end
		return call
	end

	local function typesFor(st, op)
		if op == "get" then
			return { "GetAsync" }
		elseif op == "write" then
			return { st.kind == "ordered" and "SetIncrementSortedAsync" or "SetIncrementAsync" }
		elseif op == "update" then
			return { "GetAsync", st.kind == "ordered" and "SetIncrementSortedAsync" or "SetIncrementAsync" }
		end
		return { "GetSortedAsync" }
	end

	local function runTransform(fn, current, info)
		local co = coroutine.create(fn)
		sched.realmOf[co] = sched:currentRealm()
		local res = table.pack(coroutine.resume(co, current, info))
		if not res[1] then
			error(res[2], 0)
		end
		if coroutine.status(co) ~= "dead" then
			sched.cancelled[co] = true
			pcall(coroutine.close, co)
			error("Callbacks cannot yield (UpdateAsync transform function yielded)", 0)
		end
		return res[2], res[3], res[4]
	end

	---------------------------------------------------------------- store objects
	local function storeOf(self)
		local st = lib.rec(self).internal.store
		if st == nil then
			error("Expected ':' not '.' calling member function", 0)
		end
		return st
	end

	local function getOptionsMetadata(options)
		if options ~= nil and lib.is(options) then
			return lib.rec(options).internal.metadata
		end
		return nil
	end

	local Store = {}

	function Store.GetAsync(self, key, options)
		local st = storeOf(self)
		checkServer()
		key = checkKey(key)
		local call = begin("GetAsync", st, key)
		local useCache = true
		if options ~= nil and lib.is(options) and lib.rawGet(options, "UseCache") == false then
			useCache = false
		end
		local ck = st.id .. "\0" .. key
		local c = ds.cache[ck]
		if useCache and c and sched:elapsed() - c.at < ds.cacheSeconds then
			call.ok = true
			call.cached = true
			if c.entry == nil then
				return nil
			end
			return Json.decode(c.entry.json), keyInfo(c.entry)
		end
		acquire(typesFor(st, "get"), "GetAsync", key)
		pause(ds.latency)
		local e = st.entries[key]
		ds.cache[ck] = { at = sched:elapsed(), entry = e }
		call.ok = true
		if e == nil then
			return nil
		end
		return Json.decode(e.json), keyInfo(e)
	end

	function Store.SetAsync(self, key, value, userIds, options)
		local st = storeOf(self)
		checkServer()
		key = checkKey(key)
		local json = serialize(st, key, value)
		local uids = checkUserIds(userIds)
		local md = checkMetadata(getOptionsMetadata(options))
		local call = begin("SetAsync", st, key)
		writeCooldown(st, key)
		acquire(typesFor(st, "write"), "SetAsync", key)
		pause(ds.latency)
		local e = commit(st, key, json, uids, md, st.entries[key])
		call.ok = true
		return string.format("%016X", e.version)
	end

	function Store.UpdateAsync(self, key, transform)
		local st = storeOf(self)
		checkServer()
		key = checkKey(key)
		if type(transform) ~= "function" then
			error("Argument 2 missing or nil", 0)
		end
		local call = begin("UpdateAsync", st, key)
		writeCooldown(st, key)
		acquire(typesFor(st, "update"), "UpdateAsync", key)
		local tries = 0
		while true do
			tries = tries + 1
			pause(ds.latency / 2)
			local cur = st.entries[key]
			local curVal = nil
			if cur then
				curVal = Json.decode(cur.json)
			end
			local newVal, userIds, metadata = runTransform(transform, curVal, keyInfo(cur))
			if newVal == nil then
				call.ok = true
				call.cancelled = true
				return nil
			end
			local json = serialize(st, key, newVal)
			local uids = checkUserIds(userIds)
			local md = checkMetadata(metadata)
			pause(ds.latency / 2)
			if st.entries[key] == cur then
				local e = commit(st, key, json, uids, md, cur)
				call.ok = true
				call.tries = tries
				return Json.decode(e.json), keyInfo(e)
			end
			-- another server (or thread) wrote the key between our read and our commit: run the transform again
			ds.conflicts = ds.conflicts + 1
			call.conflicts = (call.conflicts or 0) + 1
			if tries >= MAX_UPDATE_TRIES then
				call.err = "too many conflicts"
				error("304: UpdateAsync request dropped. Too many conflicting writes to key " .. key, 0)
			end
		end
	end

	function Store.IncrementAsync(self, key, delta, userIds, options)
		local st = storeOf(self)
		checkServer()
		key = checkKey(key)
		if delta == nil then
			delta = 1
		end
		if type(delta) ~= "number" or delta ~= math.floor(delta) then
			error("IncrementAsync: delta must be an integer (got " .. tostring(delta) .. ")", 0)
		end
		local uids = checkUserIds(userIds)
		local md = checkMetadata(getOptionsMetadata(options))
		local call = begin("IncrementAsync", st, key)
		writeCooldown(st, key)
		acquire(typesFor(st, "write"), "IncrementAsync", key)
		pause(ds.latency)
		local cur = st.entries[key]
		local base = 0
		if cur then
			local v = Json.decode(cur.json)
			if type(v) ~= "number" or v ~= math.floor(v) then
				call.err = "not an integer"
				error("IncrementAsync: cannot increment key '" .. key .. "': stored value is not an integer", 0)
			end
			base = v
		end
		local nv = base + delta
		local e = commit(st, key, serialize(st, key, nv), uids, md, cur)
		call.ok = true
		return nv, keyInfo(e)
	end

	function Store.RemoveAsync(self, key)
		local st = storeOf(self)
		checkServer()
		key = checkKey(key)
		local call = begin("RemoveAsync", st, key)
		writeCooldown(st, key)
		acquire(typesFor(st, "write"), "RemoveAsync", key)
		pause(ds.latency)
		local cur = st.entries[key]
		st.entries[key] = nil
		local ck = st.id .. "\0" .. key
		ds.cache[ck] = { at = sched:elapsed(), entry = nil }
		ds.lastWrite[ck] = sched:elapsed()
		call.ok = true
		if cur == nil then
			return nil
		end
		return Json.decode(cur.json), keyInfo(cur)
	end

	---------------------------------------------------------------- ordered: GetSortedAsync + pages
	local function newPages(items, pageSize, st)
		local p = lib.create("DataStorePages")
		local internal = lib.rec(p).internal
		internal.items = items
		internal.pageSize = pageSize
		internal.page = 1
		internal.store = st
		return p
	end

	local function pageCount(internal)
		return math.max(1, math.ceil(#internal.items / internal.pageSize))
	end

	function Store.GetSortedAsync(self, ascending, pageSize, minValue, maxValue)
		local st = storeOf(self)
		checkServer()
		if type(ascending) ~= "boolean" then
			error("Argument 1 missing or nil", 0)
		end
		pageSize = tonumber(pageSize)
		if pageSize == nil then
			error("Argument 2 missing or nil", 0)
		end
		pageSize = math.floor(pageSize)
		if pageSize < 1 or pageSize > 100 then
			error("PageSize must be within a range of 1 to 100.", 0)
		end
		for _, b in ipairs({ minValue, maxValue }) do
			if b ~= nil and (type(b) ~= "number" or b ~= math.floor(b)) then
				error("106: MaxValue and MinValue must be integers.", 0)
			end
		end
		local call = begin("GetSortedAsync", st, "")
		acquire(typesFor(st, "sorted"), "GetSortedAsync", "")
		pause(ds.latency)
		local items = {}
		for k, e in pairs(st.entries) do
			local v = Json.decode(e.json)
			if type(v) == "number" and (minValue == nil or v >= minValue) and (maxValue == nil or v <= maxValue) then
				table.insert(items, { key = k, value = v })
			end
		end
		table.sort(items, function(a, b)
			if a.value ~= b.value then
				if ascending then
					return a.value < b.value
				end
				return a.value > b.value
			end
			return a.key < b.key
		end)
		call.ok = true
		return newPages(items, pageSize, st)
	end

	lib.registerMethods("DataStorePages", {
		GetCurrentPage = function(self)
			local internal = lib.rec(self).internal
			local out = {}
			local first = (internal.page - 1) * internal.pageSize + 1
			for i = first, math.min(#internal.items, first + internal.pageSize - 1) do
				local it = internal.items[i]
				table.insert(out, { key = it.key, value = it.value })
			end
			return out
		end,
		AdvanceToNextPageAsync = function(self)
			local internal = lib.rec(self).internal
			if internal.page >= pageCount(internal) then
				error("No pages to advance to", 0)
			end
			local st = internal.store
			local call = begin("AdvanceToNextPageAsync", st, "")
			acquire(typesFor(st, "sorted"), "AdvanceToNextPageAsync", "")
			pause(ds.latency)
			internal.page = internal.page + 1
			call.ok = true
		end,
	})
	lib.registerGetters("DataStorePages", {
		IsFinished = function(self)
			local internal = lib.rec(self).internal
			return internal.page >= pageCount(internal)
		end,
	})

	local Ordered = table.clone(Store)
	Store.GetSortedAsync = nil

	lib.registerMethods("GlobalDataStore", Store)
	lib.registerMethods("DataStore", Store)
	lib.registerMethods("OrderedDataStore", Ordered)

	lib.registerMethods("DataStoreKeyInfo", {
		GetUserIds = function(self)
			return table.clone(lib.rec(self).internal.userIds or {})
		end,
		GetMetadata = function(self)
			return Json.decode(Json.encode(lib.rec(self).internal.metadata or {}))
		end,
	})
	local optionMethods = {
		SetMetadata = function(self, md)
			lib.rec(self).internal.metadata = checkMetadata(md)
		end,
		GetMetadata = function(self)
			return Json.decode(Json.encode(lib.rec(self).internal.metadata or {}))
		end,
	}
	lib.registerMethods("DataStoreSetOptions", optionMethods)
	lib.registerMethods("DataStoreIncrementOptions", optionMethods)
	lib.registerMethods("DataStoreOptions", {
		SetExperimentalFeatures = function() end,
	})

	---------------------------------------------------------------- DataStoreService
	local function getStore(kind, className, name, scope)
		checkServer()
		if name == nil then
			error("Argument 1 missing or nil", 0)
		end
		if type(name) == "number" then
			name = tostring(name)
		end
		if type(name) ~= "string" then
			error("Unable to cast " .. Json.typeName(name) .. " to string", 0)
		end
		if #name == 0 then
			error("DataStore name can't be empty.", 0)
		end
		if #name > MAX_NAME then
			error("DataStore name can't be longer than 50 characters.", 0)
		end
		if scope == nil or scope == "" then
			scope = "global"
		end
		if type(scope) ~= "string" then
			error("Unable to cast " .. Json.typeName(scope) .. " to string", 0)
		end
		if #scope > MAX_NAME then
			error("DataStore scope can't be longer than 50 characters.", 0)
		end
		local st = backingStore(kind, name, scope)
		local obj = ds.objects[st.id]
		if obj == nil then
			obj = lib.create(className)
			lib.rec(obj).name = name
			lib.rec(obj).internal.store = st
			ds.objects[st.id] = obj
		end
		return obj
	end

	lib.registerMethods("DataStoreService", {
		GetDataStore = function(_self, name, scope, _options)
			return getStore("standard", "DataStore", name, scope)
		end,
		GetGlobalDataStore = function(_self)
			return getStore("standard", "GlobalDataStore", "(global)", "global")
		end,
		GetOrderedDataStore = function(_self, name, scope)
			return getStore("ordered", "OrderedDataStore", name, scope)
		end,
		GetRequestBudgetForRequestType = function(_self, requestType)
			local nm = requestType
			if Json.typeName(requestType) == "EnumItem" then
				nm = requestType.Name
			end
			if type(nm) ~= "string" then
				error("Argument 1 missing or nil", 0)
			end
			return budgetOf(nm)
		end,
	})

	---------------------------------------------------------------- test controls
	function ds.failNext(self, n, message)
		table.insert(self.failures, { left = math.max(1, math.floor(tonumber(n) or 1)), message = message or DEFAULT_FAILURE })
	end
	function ds.failWhen(self, fn)
		self.failWhenFn = fn
	end
	function ds.dump(_self)
		local out = {}
		for id, st in pairs(backing.stores) do
			if next(st.entries) ~= nil then
				local t = {}
				for k, e in pairs(st.entries) do
					t[k] = Json.decode(e.json)
				end
				out[id] = t
			end
		end
		return out
	end
	function ds.get(_self, storeId, key)
		local kind, name, scope = parseStoreId(storeId)
		local e = backingStore(kind, name, scope).entries[key]
		return e and Json.decode(e.json) or nil
	end
	function ds.set(_self, storeId, key, value)
		local kind, name, scope = parseStoreId(storeId)
		local st = backingStore(kind, name, scope)
		key = checkKey(key)
		local e = commit(st, key, serialize(st, key, value), {}, {}, st.entries[key])
		ds.lastWrite[st.id .. "\0" .. key] = nil
		return e
	end
	function ds.remove(_self, storeId, key)
		local kind, name, scope = parseStoreId(storeId)
		local st = backingStore(kind, name, scope)
		st.entries[key] = nil
		ds.cache[st.id .. "\0" .. key] = nil
	end
	function ds.setBudget(_self, requestType, n)
		local b = bucket(requestType)
		b.tokens = n
	end
	function ds.budget(_self, requestType)
		return budgetOf(requestType)
	end
	function ds.clearCache(_self)
		ds.cache = {}
	end
end
