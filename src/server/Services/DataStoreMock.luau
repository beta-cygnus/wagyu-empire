--!strict
-- DataStoreMock (G7) — an in-memory GlobalDataStore with faithful semantics plus test controls.
--
-- Used by DataService automatically in Roblox Studio when the DataStore API is unavailable (place not
-- published / "Enable Studio Access to API Services" off), with `forceMock`, and by the headless specs.
-- No Roblox API is touched: time and sleeping are injected (defaults: a virtual clock that only moves when
-- `sleep` is called, which keeps the mock usable with no scheduler at all).
--
-- Semantics reproduced from Roblox:
--   * values are deep-copied in and out (a caller can never alias stored data), must be JSON-storable, every
--     string (value or key) valid UTF-8 (the engine fails the whole write with 104 CantStoreValue otherwise)
--     and shorter than MAX_VALUE_CHARS (the engine refuses a value of exactly 4,194,304 characters, STUDIO
--     probe 20261213-221945); keys are non-empty strings of at most 50 characters. Stricter than the engine
--     on purpose: mixed / sparse tables, non-string map keys, NaN and inf are refused here (the engine
--     silently mangles or accepts them), so a value the mock stores is stored faithfully by the engine;
--   * GetAsync(key) -> (value?, keyInfo?)            SetAsync(key, value, userIds?, options?) -> version
--   * UpdateAsync(key, transform) -> (value?, keyInfo?): transform(current, keyInfo) returns the new value,
--     or nil to cancel (no write, returns nil). If the key changes between the read and the commit
--     (another server wrote it), the transform is called again with the fresh value.
--   * RemoveAsync(key) -> (oldValue?, keyInfo?)      every failure is a thrown error (callers pcall).
--
-- Test controls: failNext / failWhen / setOutage (scripted failures, optionally *after* the commit to model a
-- lost response), setLatency, interleave (another server's write between transform and commit), peek / poke /
-- dump, per-kind request budgets, write log and per-key throttle-violation counter.

local SessionLock = require("./SessionLock")

local DataStoreMock = {}
DataStoreMock.__index = DataStoreMock

DataStoreMock.MAX_KEY_LENGTH = 50
DataStoreMock.MAX_VALUE_CHARS = 4194304
DataStoreMock.WRITE_COOLDOWN = 6 -- Roblox's real per-key limit; DataService keeps a margin above it
DataStoreMock.MAX_UPDATE_TRIES = 8
DataStoreMock.BUDGET_CAPACITY = 300
DataStoreMock.BUDGET_REFILL_PER_SECOND = (60 + 10 * 8) / 60 -- an 8-player server

export type BudgetKind = "get" | "set" | "update" | "remove"

export type KeyInfo = {
	Version: string,
	CreatedTime: number,
	UpdatedTime: number,
	GetUserIds: (self: KeyInfo) -> { number },
	GetMetadata: (self: KeyInfo) -> { [string]: any },
}

type Entry = { value: any, version: number, created: number, updated: number, userIds: { number }, metadata: { [string]: any } }

type Failure = { remaining: number, message: string, method: string?, afterCommit: boolean }

export type FailOptions = { message: string?, method: string?, afterCommit: boolean? }

export type MockOptions = {
	clock: (() -> number)?, -- unix seconds; default: internal virtual clock starting at 1,700,000,000
	sleep: ((seconds: number) -> ())?, -- default: advances the internal virtual clock
	latency: number?, -- seconds slept before every request (default 0)
	strictThrottle: boolean?, -- throw on a write to a key inside WRITE_COOLDOWN (default false: count only)
	name: string?,
}

export type WriteRecord = { key: string, at: number, method: string }

type Budget = { tokens: number, at: number }

export type Mock = typeof(setmetatable(
	{} :: {
		name: string,
		_entries: { [string]: Entry },
		_clock: () -> number,
		_sleep: (number) -> (),
		_virtual: { now: number },
		_latency: number,
		_failures: { Failure },
		_predicates: { (method: string, key: string) -> string? },
		_outage: string?,
		_interleave: { [string]: { (Mock) -> () } },
		_budgets: { [string]: Budget },
		_lastWrite: { [string]: number },
		_versionCounter: number,
		strictThrottle: boolean,
		writes: { WriteRecord },
		throttleViolations: number,
		overBudget: number,
		calls: { [string]: number },
		conflicts: number,
	},
	DataStoreMock
))

local function makeKeyInfo(entry: Entry): KeyInfo
	local userIds = table.clone(entry.userIds)
	local metadata = table.clone(entry.metadata)
	local info = {
		Version = tostring(entry.version),
		CreatedTime = math.floor(entry.created * 1000),
		UpdatedTime = math.floor(entry.updated * 1000),
		GetUserIds = function(_self: any): { number }
			return table.clone(userIds)
		end,
		GetMetadata = function(_self: any): { [string]: any }
			return table.clone(metadata)
		end,
	}
	return (info :: any) :: KeyInfo
end

function DataStoreMock.new(opts: MockOptions?): Mock
	local o: MockOptions = opts or {}
	local virtual = { now = 1700000000 }
	local clock: () -> number = o.clock or function(): number
		return virtual.now
	end
	local sleep: (number) -> () = o.sleep or function(seconds: number)
		if seconds > 0 then
			virtual.now += seconds
		end
	end
	local self = setmetatable({
		name = o.name or "DataStoreMock",
		_entries = {},
		_clock = clock,
		_sleep = sleep,
		_virtual = virtual,
		_latency = math.max(0, o.latency or 0),
		_failures = {},
		_predicates = {},
		_outage = nil,
		_interleave = {},
		_budgets = {},
		_lastWrite = {},
		_versionCounter = 0,
		strictThrottle = o.strictThrottle == true,
		writes = {},
		throttleViolations = 0,
		overBudget = 0,
		calls = {},
		conflicts = 0,
	}, DataStoreMock)
	return self :: any
end

-- ---------------------------------------------------------------------------------------------------------
-- internals
-- ---------------------------------------------------------------------------------------------------------

local KIND_OF: { [string]: BudgetKind } = {
	GetAsync = "get",
	SetAsync = "set",
	UpdateAsync = "update",
	RemoveAsync = "remove",
}

local function checkKey(key: any)
	if type(key) ~= "string" or key == "" then
		error("DataStore key must be a non-empty string", 3)
	end
	if #key > DataStoreMock.MAX_KEY_LENGTH then
		error(`DataStore key exceeds {DataStoreMock.MAX_KEY_LENGTH} characters`, 3)
	end
end

local function storable(value: any): any
	local copy, size, err = SessionLock.copy(value)
	if err then
		error(`Cannot store value in data store: {err}`, 3)
	end
	if size and size >= DataStoreMock.MAX_VALUE_CHARS then
		error(`Value reaches the {DataStoreMock.MAX_VALUE_CHARS} character limit`, 3)
	end
	return copy
end

local function outCopy(value: any): any
	local copy = SessionLock.copy(value)
	return copy
end

function DataStoreMock._refill(self: Mock, kind: string): Budget
	local now = self._clock()
	local b = self._budgets[kind]
	if b == nil then
		b = { tokens = DataStoreMock.BUDGET_CAPACITY, at = now }
		self._budgets[kind] = b
	end
	local budget = b :: Budget
	local elapsed = now - budget.at
	if elapsed > 0 then
		budget.tokens = math.min(DataStoreMock.BUDGET_CAPACITY, budget.tokens + elapsed * DataStoreMock.BUDGET_REFILL_PER_SECOND)
	end
	budget.at = now
	return budget
end

-- Common prologue of every request: count, latency, budget, scripted failures (before commit).
-- Returns the failure that must be raised after the commit, if one was scripted that way.
function DataStoreMock._begin(self: Mock, method: string, key: string): Failure?
	self.calls[method] = (self.calls[method] or 0) + 1
	if self._latency > 0 then
		self._sleep(self._latency)
	end
	local budget = self:_refill(KIND_OF[method] or "get")
	if budget.tokens < 1 then
		self.overBudget += 1
	end
	budget.tokens = math.max(0, budget.tokens - 1)
	if self._outage then
		error(self._outage, 0)
	end
	for _, predicate in self._predicates do
		local message = predicate(method, key)
		if message then
			error(message, 0)
		end
	end
	for i, f in self._failures do
		if f.method == nil or f.method == method then
			f.remaining -= 1
			if f.remaining <= 0 then
				table.remove(self._failures, i)
			end
			if f.afterCommit then
				return f
			end
			error(f.message, 0)
		end
	end
	return nil
end

function DataStoreMock._recordWrite(self: Mock, key: string, method: string)
	local now = self._clock()
	local last = self._lastWrite[key]
	if last ~= nil and now - last < DataStoreMock.WRITE_COOLDOWN then
		self.throttleViolations += 1
		if self.strictThrottle then
			error(`Request was throttled: writes to key {key} less than {DataStoreMock.WRITE_COOLDOWN}s apart`, 0)
		end
	end
	self._lastWrite[key] = now
	table.insert(self.writes, { key = key, at = now, method = method })
end

function DataStoreMock._commit(self: Mock, key: string, value: any, userIds: { number }?, metadata: { [string]: any }?): Entry
	local now = self._clock()
	self._versionCounter += 1
	local existing = self._entries[key]
	local entry: Entry = {
		value = value,
		version = self._versionCounter,
		created = if existing then existing.created else now,
		updated = now,
		userIds = if userIds then table.clone(userIds) else (if existing then existing.userIds else {}),
		metadata = if metadata then table.clone(metadata) else (if existing then existing.metadata else {}),
	}
	self._entries[key] = entry
	return entry
end

-- ---------------------------------------------------------------------------------------------------------
-- GlobalDataStore API
-- ---------------------------------------------------------------------------------------------------------

function DataStoreMock.GetAsync(self: Mock, key: string, _options: any?): (any, KeyInfo?)
	checkKey(key)
	local late = self:_begin("GetAsync", key)
	local entry = self._entries[key]
	if late then
		error(late.message, 0)
	end
	if entry == nil then
		return nil, nil
	end
	return outCopy(entry.value), makeKeyInfo(entry)
end

function DataStoreMock.SetAsync(self: Mock, key: string, value: any, userIds: { number }?, _options: any?): string
	checkKey(key)
	local copy = storable(value)
	local late = self:_begin("SetAsync", key)
	self:_recordWrite(key, "SetAsync")
	local entry = self:_commit(key, copy, userIds, nil)
	if late then
		error(late.message, 0)
	end
	return tostring(entry.version)
end

function DataStoreMock.UpdateAsync(self: Mock, key: string, transform: (any, KeyInfo?) -> (any, { number }?, { [string]: any }?)): (any, KeyInfo?)
	checkKey(key)
	if type(transform) ~= "function" then
		error("UpdateAsync transform must be a function", 2)
	end
	local late = self:_begin("UpdateAsync", key)
	local tries = 0
	while true do
		tries += 1
		if tries > DataStoreMock.MAX_UPDATE_TRIES then
			error("UpdateAsync gave up after repeated conflicts", 0)
		end
		local entry = self._entries[key]
		local readVersion = if entry then entry.version else 0
		local current = if entry then outCopy(entry.value) else nil
		local info = if entry then makeKeyInfo(entry) else nil
		local newValue, userIds, metadata = transform(current, info)
		if newValue == nil then
			-- Cancelled: no write.
			if late then
				error(late.message, 0)
			end
			return nil, nil
		end
		local copy = storable(newValue)
		-- Another server's write landing between our read and our commit.
		local hooks = self._interleave[key]
		if hooks and #hooks > 0 then
			local hook = table.remove(hooks, 1) :: (Mock) -> ()
			hook(self)
		end
		local now = self._entries[key]
		local nowVersion = if now then now.version else 0
		if nowVersion ~= readVersion then
			self.conflicts += 1
			continue
		end
		self:_recordWrite(key, "UpdateAsync")
		local committed = self:_commit(key, copy, userIds, metadata)
		if late then
			error(late.message, 0)
		end
		return outCopy(committed.value), makeKeyInfo(committed)
	end
end

function DataStoreMock.RemoveAsync(self: Mock, key: string): (any, KeyInfo?)
	checkKey(key)
	local late = self:_begin("RemoveAsync", key)
	local entry = self._entries[key]
	if entry ~= nil then
		self:_recordWrite(key, "RemoveAsync")
		self._entries[key] = nil
	end
	if late then
		error(late.message, 0)
	end
	if entry == nil then
		return nil, nil
	end
	return outCopy(entry.value), makeKeyInfo(entry)
end

-- ---------------------------------------------------------------------------------------------------------
-- test controls
-- ---------------------------------------------------------------------------------------------------------

-- The next `n` requests (of `method`, or of any method) fail. afterCommit = the write happens but the caller
-- still gets an error (a lost response).
function DataStoreMock.failNext(self: Mock, n: number, opts: FailOptions?)
	local o: FailOptions = opts or {}
	if n <= 0 then
		return
	end
	table.insert(self._failures, {
		remaining = math.floor(n),
		message = o.message or "502: API Services rejected request (mock failure)",
		method = o.method,
		afterCommit = o.afterCommit == true,
	})
end

-- Arbitrary failure rule: predicate(method, key) returns an error message to fail that request.
function DataStoreMock.failWhen(self: Mock, predicate: (method: string, key: string) -> string?)
	table.insert(self._predicates, predicate)
end

-- Every request fails while an outage is on.
function DataStoreMock.setOutage(self: Mock, on: boolean, message: string?)
	self._outage = if on then (message or "503: DataStore service unavailable (mock outage)") else nil
end

function DataStoreMock.clearFailures(self: Mock)
	table.clear(self._failures)
	table.clear(self._predicates)
	self._outage = nil
end

function DataStoreMock.setLatency(self: Mock, seconds: number)
	self._latency = math.max(0, seconds)
end

-- Runs fn(store) once inside the next UpdateAsync on `key`, after the transform and before the commit, as
-- if another server wrote the key in that window. Use poke() inside fn to write without side effects.
function DataStoreMock.interleave(self: Mock, key: string, fn: (Mock) -> ())
	local list = self._interleave[key]
	if list == nil then
		list = {}
		self._interleave[key] = list
	end
	table.insert(list :: { (Mock) -> () }, fn)
end

-- Raw read: no budget, latency, failures or call counting.
function DataStoreMock.peek(self: Mock, key: string): any
	local entry = self._entries[key]
	return if entry then outCopy(entry.value) else nil
end

-- Raw write (another server, an admin tool): bumps the version, never fails, never counts as our write.
function DataStoreMock.poke(self: Mock, key: string, value: any)
	if value == nil then
		self._versionCounter += 1
		self._entries[key] = nil
		return
	end
	self:_commit(key, storable(value), nil, nil)
end

function DataStoreMock.dump(self: Mock): { [string]: any }
	local out = {}
	for key, entry in self._entries do
		out[key] = outCopy(entry.value)
	end
	return out
end

-- Remaining request budget of a kind ("get" | "set" | "update" | "remove"), refilled over time.
function DataStoreMock.getBudget(self: Mock, kind: string): number
	return math.floor(self:_refill(kind).tokens)
end

function DataStoreMock.setBudget(self: Mock, kind: string, tokens: number)
	local b = self:_refill(kind)
	b.tokens = math.max(0, tokens)
end

-- Virtual time helpers for the default clock (no effect when a clock was injected).
function DataStoreMock.now(self: Mock): number
	return self._clock()
end

function DataStoreMock.advance(self: Mock, seconds: number)
	self._virtual.now += seconds
end

return DataStoreMock
