--!strict
-- DataService (G7) — player persistence. Storage only: no game logic.
--
-- TECH_FRAME §6.2 interface (module-level, backed by one default instance created by init):
--   DataService.init(opts?)                      -- opts: see Options below (storeName / forceMock + injections)
--   DataService.load(userId)    -> (true, savedStateOrNil) | (false, errCode)
--   DataService.save(userId, state) -> boolean   -- autosave, keeps the session lock
--   DataService.release(userId, state?) -> boolean   -- final save (if state given) + unlock; nil state = unlock only
-- Extras: DataService.new(opts) (independent instance: tests run two "servers" on one store), releaseAll,
-- isLoaded, isLockLost, lastError, status.
--
-- Guarantees:
--   * Session lock in the stored envelope (see SessionLock), always changed through UpdateAsync. A load takes
--     the lock unless another live session holds it (stale after tuning.staleAfter seconds); while held it
--     retries with backoff for up to tuning.lockWait seconds, then fails with "SessionLocked".
--   * save / release write only while this session still owns the lock; otherwise they refuse (the key holds a
--     newer session's data) and the session is marked lost: every later save returns false.
--   * save / release never mutate the caller's table: they write a validated deep copy without `derived`.
--   * Never two writes to one key inside tuning.writeCooldown; one operation per userId at a time (queued).
--   * Transient errors: exponential backoff with jitter. Request budget: autosaves wait for (and keep a
--     reserve of) budget and give up with "Budget"; loads and releases proceed after a bounded wait.
--   * Rolling backups every tuning.backupEvery data writes; a corrupt main key is restored from the newest
--     backup (the corrupt value is preserved at `<key>_corrupt`).
--   * Testability: every platform access is injectable (store, clock, sleep, random, budget, spawn, log,
--     sessionId). Nothing touches `game` or `task` at require time, nor when injections are given.
--   * In Roblox Studio without API access the in-memory DataStoreMock is used (progress is not persisted).
--     On a live server the mock is NEVER used: an unreachable DataStore makes every load fail cleanly.
--
-- Requires use relative string paths so the module resolves identically in Roblox and the headless runner.

local SessionLock = require("./SessionLock")
local DataStoreMock = require("./DataStoreMock")

type Envelope = SessionLock.Envelope
type Session = SessionLock.Session

local DataService = {}

DataService.SessionLock = SessionLock
DataService.DataStoreMock = DataStoreMock
DataService.DEFAULT_STORE_NAME = "WagyuEmpire_Players_v1"

-- Error codes (short strings; G8 shows them in the kick message).
DataService.Errors = {
	NotInitialized = "NotInitialized",
	BadUserId = "BadUserId",
	AlreadyLoaded = "AlreadyLoaded",
	Busy = "Busy",
	SessionLocked = "SessionLocked",
	StoreUnavailable = "StoreUnavailable",
	Corrupt = "Corrupt",
	SchemaTooNew = "SchemaTooNew",
	NotLoaded = "NotLoaded",
	LockLost = "LockLost",
	Budget = "Budget",
	TooLarge = "TooLarge",
	Unserializable = "Unserializable",
	BadState = "BadState",
	Internal = "Internal",
}

export type Tuning = {
	staleAfter: number, -- seconds without a write after which another server may take a lock over
	writeCooldown: number, -- minimum seconds between two writes to one key
	maxBytes: number, -- refuse to write a state larger than this (JSON characters)
	warnBytes: number, -- log a warning above this
	backupEvery: number, -- refresh a rolling backup every N successful data writes of a session
	backupSlots: number, -- number of rolling backup keys
	loadAttempts: number, -- transient-error attempts for a load
	lockWait: number, -- seconds a load keeps retrying while another live session holds the lock
	lockBackoffBase: number,
	lockBackoffCap: number,
	saveAttempts: number,
	releaseAttempts: number,
	backoffBase: number,
	backoffCap: number,
	budgetReserve: number, -- autosaves leave this many requests of budget for loads / releases
	budgetWait: number, -- seconds an autosave waits for budget before giving up
	budgetWaitCritical: number, -- seconds a load / release waits for budget before trying anyway
	mutexWait: number, -- seconds an operation waits for the previous one on the same userId
	closeWait: number, -- seconds the BindToClose hook keeps the server alive for in-flight writes
	-- With maxDataVersion: an integral data.v more than this far above it is a corrupted field, not a newer
	-- build, and is never refused (mirrors Migrations.MAX_FUTURE_GAP; the kernel repairs it).
	maxFutureGap: number,
}

local DEFAULT_TUNING: Tuning = {
	staleAfter = SessionLock.STALE_AFTER,
	writeCooldown = SessionLock.WRITE_COOLDOWN,
	maxBytes = SessionLock.MAX_BYTES,
	warnBytes = SessionLock.WARN_BYTES,
	backupEvery = SessionLock.BACKUP_EVERY,
	backupSlots = SessionLock.BACKUP_SLOTS,
	loadAttempts = 5,
	lockWait = 24,
	lockBackoffBase = 1.5,
	lockBackoffCap = 6,
	saveAttempts = 3,
	releaseAttempts = 4,
	backoffBase = 1,
	backoffCap = 6,
	budgetReserve = 3,
	budgetWait = 10,
	budgetWaitCritical = 5,
	mutexWait = 35,
	closeWait = 27,
	maxFutureGap = 1000,
}
DataService.DEFAULT_TUNING = table.freeze(table.clone(DEFAULT_TUNING))

export type Options = {
	storeName: string?,
	forceMock: boolean?,
	store: any?, -- object with GetAsync / SetAsync / UpdateAsync / RemoveAsync (a DataStoreMock in tests)
	clock: (() -> number)?, -- unix seconds (fractional allowed)
	sleep: ((seconds: number) -> ())?,
	random: (() -> number)?, -- uniform [0, 1)
	budget: ((kind: string) -> number)?, -- kind: "get" | "set" | "update" | "remove"
	spawn: ((fn: () -> ()) -> ())?, -- used by releaseAll to release in parallel
	sessionId: string?,
	log: ((level: string, message: string) -> ())?, -- level: "info" | "warn" | "error"
	keyPrefix: string?,
	bindToClose: boolean?, -- default true on a live DataStore (never with injected / mock stores)
	tuning: { [string]: number }?,
	-- Highest game-state version (`data.v`) this build understands (G8 passes Migrations.CURRENT). When set,
	-- a load whose stored data carries an integral `v` with maxDataVersion < v <= maxDataVersion +
	-- tuning.maxFutureGap (the same rule as Migrations.isTooNew) is refused with SchemaTooNew before the lock
	-- is taken, so an older build can never load, "repair" and overwrite a save written by a newer build. A
	-- fractional or absurd v (corruption, e.g. 1e301) is never refused: the kernel repairs it.
	-- nil = no check (storage stays game-agnostic). Defence in depth next to Sim.prepare's own refusal.
	maxDataVersion: number?,
	-- Optional predicate replacing the maxDataVersion rule (e.g. Migrations.isTooNew): called with the stored
	-- data table; true refuses the load with SchemaTooNew. A predicate that errors counts as false (logged).
	isDataTooNew: ((data: any) -> boolean)?,
}

export type SessionInfo = {
	userId: number,
	key: string,
	seq: number, -- envelope seq of our last write
	writes: number, -- successful data writes this session (drives backups)
	loadedAt: number,
	lastSaveAt: number,
	lost: boolean,
}

export type Status = {
	sessionId: string,
	storeName: string,
	usingMock: boolean,
	available: boolean,
	unavailableReason: string?,
	sessions: number,
	inflight: number,
}

type ServiceFields = {
	store: any,
	storeName: string,
	usingMock: boolean,
	available: boolean,
	unavailableReason: string?,
	clock: () -> number,
	sleep: (number) -> (),
	random: () -> number,
	budget: (string) -> number,
	spawn: ((() -> ()) -> ())?,
	sessionId: string,
	log: (string, string) -> (),
	keyPrefix: string,
	tuning: Tuning,
	maxDataVersion: number?,
	isDataTooNew: ((any) -> boolean)?,
	sessions: { [number]: SessionInfo },
	lastWrite: { [string]: number },
	busy: { [number]: boolean },
	errors: { [number]: string },
	inflight: number,
}

local Service = {}
Service.__index = Service

export type Service = typeof(setmetatable({} :: ServiceFields, Service))

-- ---------------------------------------------------------------------------------------------------------
-- platform defaults (resolved lazily, only when nothing was injected)
-- ---------------------------------------------------------------------------------------------------------

local function defaultClock(): number
	if DateTime ~= nil then
		return DateTime.now().UnixTimestampMillis / 1000
	end
	return os.time()
end

local function defaultSleep(seconds: number)
	task.wait(seconds)
end

local function defaultRandom(): number
	return math.random()
end

local function defaultLog(level: string, message: string)
	if level == "error" or level == "warn" then
		warn("[DataService] " .. message)
	end
end

local function isStudio(): boolean
	local ok, result = pcall(function(): boolean
		return game:GetService("RunService"):IsStudio()
	end)
	return ok and result == true
end

local function makeSessionId(random: () -> number, clock: () -> number, platform: boolean): string
	local suffix = string.format("%06x%06x", math.floor(random() * 0xFFFFFF), math.floor(random() * 0xFFFFFF))
	if platform then
		local ok, guid = pcall(function(): string
			return game:GetService("HttpService"):GenerateGUID(false)
		end)
		local okJob, jobId = pcall(function(): string
			return game.JobId
		end)
		local job = if okJob and type(jobId) == "string" and jobId ~= "" then jobId else "studio"
		if ok and type(guid) == "string" then
			return job .. ":" .. guid
		end
		return job .. ":" .. suffix .. string.format("%x", math.floor(clock()))
	end
	return "s-" .. suffix .. string.format("%x", math.floor(clock()))
end

local BUDGET_ENUM: { [string]: string } = {
	get = "GetAsync",
	set = "SetIncrementAsync",
	update = "UpdateAsync",
	remove = "SetIncrementAsync",
}

local function realBudget(kind: string): number
	local ok, value = pcall(function(): number
		local dss = game:GetService("DataStoreService")
		local enumItem = (Enum.DataStoreRequestType :: any)[BUDGET_ENUM[kind] or "GetAsync"]
		return dss:GetRequestBudgetForRequestType(enumItem)
	end)
	if ok and type(value) == "number" then
		return value
	end
	return math.huge
end

local function isValidUserId(userId: any): boolean
	return type(userId) == "number"
		and userId == userId
		and userId ~= 0
		and math.abs(userId) < 2 ^ 53
		and userId == math.floor(userId)
end

local function mergeTuning(overrides: { [string]: number }?): Tuning
	local t = table.clone(DEFAULT_TUNING)
	if overrides then
		for k, v in overrides do
			if (DEFAULT_TUNING :: any)[k] ~= nil and type(v) == "number" and v == v and v >= 0 then
				(t :: any)[k] = v
			end
		end
	end
	return t
end

-- ---------------------------------------------------------------------------------------------------------
-- construction
-- ---------------------------------------------------------------------------------------------------------

function DataService.new(opts: Options?): Service
	local o: Options = opts or {}
	local injected = o.store ~= nil
	local platform = not injected -- may touch Roblox services
	local clock: () -> number = o.clock or defaultClock
	local sleep: (number) -> () = o.sleep or defaultSleep
	local random: () -> number = o.random or defaultRandom
	local log: (string, string) -> () = o.log or defaultLog
	local storeName = o.storeName or DataService.DEFAULT_STORE_NAME

	local store: any = nil
	local usingMock = false
	local available = true
	local unavailableReason: string? = nil
	local realStore = false

	if injected then
		store = o.store
	elseif o.forceMock then
		store = DataStoreMock.new({ clock = clock, sleep = sleep, name = storeName })
		usingMock = true
	else
		local studio = isStudio()
		local okGet, result = pcall(function(): any
			return game:GetService("DataStoreService"):GetDataStore(storeName)
		end)
		if okGet and result ~= nil then
			store = result
			realStore = true
			if studio then
				-- Probe API access: unpublished places / disabled Studio API access fail every request.
				local okProbe, probeErr = pcall(function(): any
					return result:GetAsync("__we_probe")
				end)
				if not okProbe then
					log("warn", `DataStore API unavailable in Studio ({probeErr}); using the in-memory mock. Progress will NOT persist.`)
					store = DataStoreMock.new({ clock = clock, sleep = sleep, name = storeName })
					usingMock = true
					realStore = false
				end
			end
		elseif studio then
			log("warn", `DataStoreService unavailable in Studio ({result}); using the in-memory mock. Progress will NOT persist.`)
			store = DataStoreMock.new({ clock = clock, sleep = sleep, name = storeName })
			usingMock = true
		else
			available = false
			unavailableReason = tostring(result)
			log("error", `DataStore "{storeName}" unavailable: {result}. Every join will fail until the server restarts.`)
		end
	end

	local budget: (string) -> number
	if o.budget then
		budget = o.budget
	else
		local okB, getBudget = pcall(function(): any
			if type(store) == "table" then
				return store.getBudget
			end
			return nil
		end)
		if okB and type(getBudget) == "function" then
			budget = function(kind: string): number
				return getBudget(store, kind)
			end
		elseif realStore then
			budget = realBudget
		else
			budget = function(_kind: string): number
				return math.huge
			end
		end
	end

	local spawnFn: ((() -> ()) -> ())? = o.spawn
	if spawnFn == nil and platform then
		spawnFn = function(fn: () -> ())
			task.spawn(fn)
		end
	end

	local self = setmetatable({
		store = store,
		storeName = storeName,
		usingMock = usingMock,
		available = available,
		unavailableReason = unavailableReason,
		clock = clock,
		sleep = sleep,
		random = random,
		budget = budget,
		spawn = spawnFn,
		sessionId = o.sessionId or makeSessionId(random, clock, platform),
		log = log,
		keyPrefix = o.keyPrefix or SessionLock.KEY_PREFIX,
		tuning = mergeTuning(o.tuning),
		-- ignore anything but a finite number (a bad option must not refuse every player)
		maxDataVersion = if type(o.maxDataVersion) == "number"
				and o.maxDataVersion == o.maxDataVersion
				and math.abs(o.maxDataVersion) ~= math.huge
			then o.maxDataVersion
			else nil,
		isDataTooNew = if type(o.isDataTooNew) == "function" then o.isDataTooNew else nil,
		sessions = {},
		lastWrite = {},
		busy = {},
		errors = {},
		inflight = 0,
	}, Service)

	if realStore and o.bindToClose ~= false then
		-- Keep the server alive while writes started by GameService's own BindToClose finish. This hook never
		-- releases anything itself (that could race a final save); see releaseAll for an explicit helper.
		pcall(function()
			game:BindToClose(function()
				local waited = 0
				while (self.inflight > 0 or next(self.sessions) ~= nil) and waited < self.tuning.closeWait do
					self.sleep(0.25)
					waited += 0.25
				end
			end)
		end)
	end

	log("info", `DataService ready: store "{storeName}", session {self.sessionId}{if usingMock then " (mock)" else ""}`)
	return self
end

-- ---------------------------------------------------------------------------------------------------------
-- internals
-- ---------------------------------------------------------------------------------------------------------

function Service._backoff(self: Service, attempt: number, base: number?, cap: number?): number
	local r = self.random()
	return SessionLock.backoff(attempt, base or self.tuning.backoffBase, cap or self.tuning.backoffCap, r)
end

-- Waits for request budget. Non-critical callers keep a reserve and give up (false) after budgetWait;
-- critical callers (load, release) wait at most budgetWaitCritical and then proceed anyway (true).
function Service._awaitBudget(self: Service, kind: string, critical: boolean): boolean
	local need = if critical then 1 else 1 + self.tuning.budgetReserve
	local limit = if critical then self.tuning.budgetWaitCritical else self.tuning.budgetWait
	local waited = 0
	while true do
		local ok, value = pcall(self.budget, kind)
		local available = if ok and type(value) == "number" then value else math.huge
		if available >= need then
			return true
		end
		if waited >= limit then
			if critical then
				self.log("warn", `request budget for {kind} exhausted; proceeding with a critical request`)
				return true
			end
			return false
		end
		self.sleep(0.5)
		waited += 0.5
	end
end

function Service._waitThrottle(self: Service, key: string)
	local delay = SessionLock.throttleDelay(self.lastWrite[key], self.clock(), self.tuning.writeCooldown)
	if delay > 0 then
		self.sleep(delay)
	end
end

function Service._markWrite(self: Service, key: string)
	self.lastWrite[key] = self.clock()
end

-- Serialises operations per userId. Returns false when the previous operation did not finish in time.
function Service._acquire(self: Service, userId: number): boolean
	local waited = 0
	while self.busy[userId] do
		if waited >= self.tuning.mutexWait then
			return false
		end
		self.sleep(0.1)
		waited += 0.1
	end
	self.busy[userId] = true
	self.inflight += 1
	return true
end

function Service._releaseMutex(self: Service, userId: number)
	self.busy[userId] = nil
	self.inflight = math.max(0, self.inflight - 1)
end

function Service._fail(self: Service, userId: number, code: string): string
	self.errors[userId] = code
	return code
end

-- Reads every backup slot and returns the newest usable envelope.
function Service._readNewestBackup(self: Service, key: string): Envelope?
	local found: { Envelope } = {}
	for slot = 1, math.max(1, math.floor(self.tuning.backupSlots)) do
		self:_awaitBudget("get", true)
		local bkey = SessionLock.backupKey(key, slot)
		local ok, value = pcall(function(): any
			return self.store:GetAsync(bkey)
		end)
		if ok then
			local env = SessionLock.normalize(value)
			if env ~= nil then
				table.insert(found, env)
			end
		else
			self.log("warn", `reading backup {bkey} failed: {value}`)
		end
	end
	return SessionLock.newest(found)
end

-- Writes a rolling backup (best effort: never blocks or fails the save that triggered it).
function Service._writeBackup(self: Service, key: string, seq: number, savedAt: number, data: any)
	local slot = SessionLock.backupSlot(seq, self.tuning.backupEvery, self.tuning.backupSlots)
	local bkey = SessionLock.backupKey(key, slot)
	if not self:_awaitBudget("set", false) then
		self.log("warn", `skipping backup {bkey}: request budget low`)
		return
	end
	self:_waitThrottle(bkey)
	local envelope: Envelope = { schema = SessionLock.SCHEMA, session = nil, savedAt = savedAt, seq = seq, data = data }
	local ok, err = pcall(function()
		self.store:SetAsync(bkey, envelope)
	end)
	self:_markWrite(bkey)
	if not ok then
		self.log("warn", `backup {bkey} failed: {err}`)
	end
end

type WriteMode = "save" | "release"
type WriteResult = "ok" | "lost" | "failed"

-- One locked write (save keeps the lock, release clears it). Retries transient errors with backoff.
-- Returns the outcome plus the new seq and the write time on success.
function Service._writeLocked(
	self: Service,
	sess: SessionInfo,
	mode: WriteMode,
	hasData: boolean,
	data: any,
	attempts: number
): (WriteResult, number, number)
	local key = sess.key
	local sid = self.sessionId
	for attempt = 1, math.max(1, math.floor(attempts)) do
		self:_waitThrottle(key)
		local now = self.clock()
		local verdict: string? = nil
		local newSeq = 0
		local storedSeq = 0
		local holder: Session? = nil
		local wrote = false
		local ok, err = pcall(function()
			self.store:UpdateAsync(key, function(current: any): any
				verdict = nil
				wrote = false
				holder = nil
				local env, nerr = SessionLock.normalize(current)
				if nerr ~= nil or env == nil or not SessionLock.ownedBy(env, sid) then
					verdict = "lost"
					holder = if env then env.session else nil
					return nil
				end
				local e = env :: Envelope
				storedSeq = e.seq
				local nextEnv = if mode == "save"
					then SessionLock.stamp(e, sid, now, data)
					else SessionLock.unlock(e, now, hasData, data)
				newSeq = nextEnv.seq
				verdict = "ok"
				wrote = true
				return nextEnv
			end)
		end)
		if wrote then
			self:_markWrite(key)
		end
		if ok and verdict == "ok" then
			if storedSeq < sess.seq then
				self.log("warn", `{key}: stored seq {storedSeq} is behind this session's {sess.seq} (store restored externally?)`)
			end
			sess.seq = newSeq
			return "ok", newSeq, now
		end
		if ok and verdict == "lost" then
			local who = if holder then `session {holder.id}` else "no session (unlocked or missing)"
			self.log("error", `{key}: {mode} refused — the lock now belongs to {who}; newer data is kept`)
			return "lost", 0, now
		end
		local reason = if ok then "transform did not run" else tostring(err)
		self.log("warn", `{key}: {mode} attempt {attempt} failed: {reason}`)
		if attempt < attempts then
			self.sleep(self:_backoff(attempt))
		end
	end
	return "failed", 0, 0
end

-- ---------------------------------------------------------------------------------------------------------
-- load
-- ---------------------------------------------------------------------------------------------------------

-- True when the envelope's game state was written by a newer game build than this one understands.
-- With the `isDataTooNew` predicate that predicate decides. Otherwise, like Migrations.isTooNew, only an
-- integral `data.v` with maxVersion < v <= maxVersion + gap counts: a missing, fractional or absurd version
-- (e.g. a bit-flipped 1e301) is corruption the game kernel repairs, never a reason for storage to refuse a
-- save forever.
local function dataTooNew(self: Service, env: Envelope?): boolean
	if env == nil then
		return false
	end
	local data = (env :: Envelope).data
	if type(data) ~= "table" then
		return false
	end
	local pred = self.isDataTooNew
	if pred then
		local okPred, res = pcall(pred, data)
		if not okPred then
			self.log("error", `isDataTooNew failed ({res}); treating the save as current`)
			return false
		end
		return res == true
	end
	local maxVersion = self.maxDataVersion
	if maxVersion == nil then
		return false
	end
	local v = rawget(data, "v")
	return type(v) == "number"
		and v == v
		and v ~= math.huge
		and v % 1 == 0
		and v > (maxVersion :: number)
		and v <= (maxVersion :: number) + self.tuning.maxFutureGap
end

function Service._load(self: Service, userId: number): (boolean, any)
	local key = SessionLock.keyFor(userId, self.keyPrefix)
	local sid = self.sessionId
	local tuning = self.tuning
	local errorAttempts = 0
	local lockAttempts = 0
	local lockWaitStart: number? = nil
	local recovered: Envelope? = nil
	local recoveryTried = false

	while true do
		self:_awaitBudget("update", true)
		self:_waitThrottle(key)
		local now = self.clock()
		local verdict: string? = nil
		local holder: Session? = nil
		local loaded: any = nil
		local newSeq = 0
		local corruptRaw: any = nil
		local wrote = false

		local ok, err = pcall(function()
			self.store:UpdateAsync(key, function(current: any): any
				verdict = nil
				holder = nil
				loaded = nil
				corruptRaw = nil
				wrote = false
				local env, nerr = SessionLock.normalize(current)
				if nerr == "SchemaTooNew" then
					verdict = "future"
					return nil
				end
				if nerr ~= nil then
					corruptRaw = current
					if recovered == nil then
						verdict = "corrupt"
						return nil
					end
					env = recovered
				end
				if dataTooNew(self, env) then
					verdict = "future"
					return nil -- cancel: neither the lock nor the data is touched
				end
				local v, h = SessionLock.decideAcquire(env, sid, now, tuning.staleAfter)
				holder = h
				if v == "held" then
					verdict = "held"
					return nil
				end
				local claimed = SessionLock.claim(env, sid, now)
				verdict = v
				loaded = claimed.data
				newSeq = claimed.seq
				wrote = true
				return claimed
			end)
		end)
		if wrote then
			self:_markWrite(key)
		end

		if not ok or verdict == nil then
			errorAttempts += 1
			local reason = if ok then "transform did not run" else tostring(err)
			self.log("warn", `{key}: load attempt {errorAttempts} failed: {reason}`)
			if errorAttempts >= tuning.loadAttempts then
				return false, self:_fail(userId, DataService.Errors.StoreUnavailable)
			end
			self.sleep(self:_backoff(errorAttempts))
			continue
		end

		if verdict == "free" or verdict == "own" or verdict == "stale" then
			if verdict == "stale" and holder then
				local h = holder :: Session
				self.log("warn", `{key}: took over a stale lock of session {h.id} (idle {math.floor(now - h.at)} s)`)
			end
			if corruptRaw ~= nil then
				self.log("error", `{key}: main value was unreadable; restored from backup seq {if recovered then recovered.seq else -1}`)
			end
			self.sessions[userId] = {
				userId = userId,
				key = key,
				seq = newSeq,
				writes = 0,
				loadedAt = now,
				lastSaveAt = now,
				lost = false,
			}
			self.errors[userId] = nil
			return true, loaded
		elseif verdict == "held" then
			lockAttempts += 1
			local t = self.clock()
			if lockWaitStart == nil then
				lockWaitStart = t
			end
			if t - (lockWaitStart :: number) >= tuning.lockWait then
				local who = if holder then (holder :: Session).id else "?"
				self.log("warn", `{key}: still locked by live session {who} after {tuning.lockWait} s`)
				return false, self:_fail(userId, DataService.Errors.SessionLocked)
			end
			self.sleep(self:_backoff(lockAttempts, tuning.lockBackoffBase, tuning.lockBackoffCap))
			continue
		elseif verdict == "future" then
			self.log("error", `{key}: saved by a newer data schema; refusing to load (and to overwrite)`)
			return false, self:_fail(userId, DataService.Errors.SchemaTooNew)
		else -- "corrupt"
			if recoveryTried then
				return false, self:_fail(userId, DataService.Errors.Corrupt)
			end
			recoveryTried = true
			self.log("error", `{key}: stored value is unreadable; preserving it and looking for a backup`)
			local ckey = SessionLock.corruptKey(key)
			self:_awaitBudget("set", true)
			self:_waitThrottle(ckey)
			local okKeep, keepErr = pcall(function()
				self.store:SetAsync(ckey, { at = now, raw = corruptRaw })
			end)
			self:_markWrite(ckey)
			if not okKeep then
				self.log("error", `{ckey}: could not preserve the unreadable value: {keepErr}`)
				return false, self:_fail(userId, DataService.Errors.Corrupt)
			end
			recovered = self:_readNewestBackup(key)
			if recovered == nil then
				self.log("error", `{key}: no usable backup; refusing to start this player fresh`)
				return false, self:_fail(userId, DataService.Errors.Corrupt)
			end
			continue
		end
	end
end

-- ---------------------------------------------------------------------------------------------------------
-- public instance API
-- ---------------------------------------------------------------------------------------------------------

-- (true, savedStateOrNil) when this server now owns the player's data; (false, errCode) otherwise.
function Service.load(self: Service, userId: number): (boolean, any)
	if not isValidUserId(userId) then
		return false, DataService.Errors.BadUserId
	end
	if not self.available then
		return false, self:_fail(userId, DataService.Errors.StoreUnavailable)
	end
	if not self:_acquire(userId) then
		return false, self:_fail(userId, DataService.Errors.Busy)
	end
	if self.sessions[userId] ~= nil then
		self:_releaseMutex(userId)
		return false, self:_fail(userId, DataService.Errors.AlreadyLoaded)
	end
	local ok, a, b = pcall(self._load, self, userId)
	self:_releaseMutex(userId)
	if not ok then
		self.log("error", `load {userId} crashed: {a}`)
		self.sessions[userId] = nil
		return false, self:_fail(userId, DataService.Errors.Internal)
	end
	return a, b
end

-- Autosave. Keeps the lock and refreshes its timestamp. False when nothing was written.
function Service.save(self: Service, userId: number, state: any): boolean
	if not isValidUserId(userId) then
		return false
	end
	if not self:_acquire(userId) then
		self:_fail(userId, DataService.Errors.Busy)
		return false
	end
	local ok, result = pcall(function(): boolean
		local sess = self.sessions[userId]
		if sess == nil then
			self:_fail(userId, DataService.Errors.NotLoaded)
			return false
		end
		if sess.lost then
			self:_fail(userId, DataService.Errors.LockLost)
			return false
		end
		local snap, bytes, serr, detail = SessionLock.snapshot(state, self.tuning.maxBytes)
		if serr ~= nil then
			self.log("error", `{sess.key}: save refused ({serr}: {detail})`)
			self:_fail(userId, serr)
			return false
		end
		if detail ~= nil then
			self.log("warn", `{sess.key}: {detail}`)
		end
		if bytes > self.tuning.warnBytes then
			self.log("warn", `{sess.key}: state is {bytes} bytes (limit {self.tuning.maxBytes})`)
		end
		if not self:_awaitBudget("update", false) then
			self.log("warn", `{sess.key}: autosave skipped, request budget low`)
			self:_fail(userId, DataService.Errors.Budget)
			return false
		end
		local res, seq, at = self:_writeLocked(sess, "save", true, snap, self.tuning.saveAttempts)
		if res == "ok" then
			sess.writes += 1
			sess.lastSaveAt = at
			self.errors[userId] = nil
			if SessionLock.backupDue(sess.writes, self.tuning.backupEvery) then
				self:_writeBackup(sess.key, seq, at, snap)
			end
			return true
		elseif res == "lost" then
			sess.lost = true
			self:_fail(userId, DataService.Errors.LockLost)
			return false
		end
		self:_fail(userId, DataService.Errors.StoreUnavailable)
		return false
	end)
	self:_releaseMutex(userId)
	if not ok then
		self.log("error", `save {userId} crashed: {result}`)
		self:_fail(userId, DataService.Errors.Internal)
		return false
	end
	return result
end

-- Final save (when state is given) and unlock. With state == nil the lock is cleared and the stored data is
-- left untouched. Returns true when nothing is held any more and the data (if any) was written.
function Service.release(self: Service, userId: number, state: any?): boolean
	if not isValidUserId(userId) then
		return false
	end
	if not self:_acquire(userId) then
		self:_fail(userId, DataService.Errors.Busy)
		return false
	end
	local ok, result = pcall(function(): boolean
		local sess = self.sessions[userId]
		if sess == nil then
			return true -- nothing held (never loaded, load failed, or already released)
		end
		if sess.lost then
			self.sessions[userId] = nil
			self:_fail(userId, DataService.Errors.LockLost)
			return false
		end
		local hasData = state ~= nil
		local snap: any = nil
		local dataRefused = false
		if hasData then
			local s, _bytes, serr, detail = SessionLock.snapshot(state, self.tuning.maxBytes)
			if serr ~= nil then
				-- Unlock anyway (keeping the last good save) so the player is not locked out for staleAfter.
				self.log("error", `{sess.key}: final save refused ({serr}: {detail}); unlocking with the last good save`)
				self:_fail(userId, serr)
				hasData = false
				dataRefused = true
			else
				if detail ~= nil then
					self.log("warn", `{sess.key}: {detail}`)
				end
				snap = s
			end
		end
		self:_awaitBudget("update", true)
		local res, seq, at = self:_writeLocked(sess, "release", hasData, snap, self.tuning.releaseAttempts)
		self.sessions[userId] = nil
		if res == "ok" then
			if hasData then
				sess.writes += 1
				if SessionLock.backupDue(sess.writes, self.tuning.backupEvery) then
					self:_writeBackup(sess.key, seq, at, snap)
				end
			end
			if not dataRefused then
				self.errors[userId] = nil
			end
			return not dataRefused
		elseif res == "lost" then
			self:_fail(userId, DataService.Errors.LockLost)
			return false
		end
		self.log("error", `{sess.key}: release failed; the lock stays until it goes stale ({self.tuning.staleAfter} s)`)
		self:_fail(userId, DataService.Errors.StoreUnavailable)
		return false
	end)
	self:_releaseMutex(userId)
	if not ok then
		self.log("error", `release {userId} crashed: {result}`)
		self.sessions[userId] = nil
		self:_fail(userId, DataService.Errors.Internal)
		return false
	end
	return result
end

-- Releases every session this server still holds (BindToClose-friendly): getState(userId) supplies the final
-- state to write (nil = unlock without writing). Runs in parallel when a spawn function is available and
-- returns after all finished or `timeout` seconds (default tuning.closeWait). Returns the number released OK.
function Service.releaseAll(self: Service, getState: ((userId: number) -> any)?, timeout: number?): number
	local ids: { number } = {}
	for userId in self.sessions do
		table.insert(ids, userId)
	end
	table.sort(ids)
	local released = 0
	local pending = #ids
	local function one(userId: number)
		local state: any = nil
		if getState then
			local okState, value = pcall(getState, userId)
			if okState then
				state = value
			else
				self.log("error", `releaseAll: getState({userId}) failed: {value}; unlocking without writing`)
			end
		end
		if self:release(userId, state) then
			released += 1
		end
		pending -= 1
	end
	local spawnFn = self.spawn
	if spawnFn then
		for _, userId in ids do
			spawnFn(function()
				one(userId)
			end)
		end
		local limit = timeout or self.tuning.closeWait
		local waited = 0
		while pending > 0 and waited < limit do
			self.sleep(0.1)
			waited += 0.1
		end
	else
		for _, userId in ids do
			one(userId)
		end
	end
	return released
end

function Service.isLoaded(self: Service, userId: number): boolean
	return self.sessions[userId] ~= nil
end

function Service.isLockLost(self: Service, userId: number): boolean
	local sess = self.sessions[userId]
	return sess ~= nil and sess.lost
end

-- Last error code of an operation for this user (nil after a success).
function Service.lastError(self: Service, userId: number): string?
	return self.errors[userId]
end

function Service.getSession(self: Service, userId: number): SessionInfo?
	local sess = self.sessions[userId]
	return if sess then table.clone(sess) else nil
end

function Service.status(self: Service): Status
	local n = 0
	for _ in self.sessions do
		n += 1
	end
	return {
		sessionId = self.sessionId,
		storeName = self.storeName,
		usingMock = self.usingMock,
		available = self.available,
		unavailableReason = self.unavailableReason,
		sessions = n,
		inflight = self.inflight,
	}
end

-- ---------------------------------------------------------------------------------------------------------
-- module-level API (TECH_FRAME §6.2): one default instance
-- ---------------------------------------------------------------------------------------------------------

local default: Service? = nil

function DataService.init(opts: Options?): Service
	default = DataService.new(opts)
	return default :: Service
end

function DataService.instance(): Service?
	return default
end

function DataService.load(userId: number): (boolean, any)
	if default == nil then
		return false, DataService.Errors.NotInitialized
	end
	return (default :: Service):load(userId)
end

function DataService.save(userId: number, state: any): boolean
	if default == nil then
		return false
	end
	return (default :: Service):save(userId, state)
end

function DataService.release(userId: number, state: any?): boolean
	if default == nil then
		return false
	end
	return (default :: Service):release(userId, state)
end

function DataService.releaseAll(getState: ((userId: number) -> any)?, timeout: number?): number
	if default == nil then
		return 0
	end
	return (default :: Service):releaseAll(getState, timeout)
end

function DataService.isLoaded(userId: number): boolean
	return default ~= nil and (default :: Service):isLoaded(userId)
end

function DataService.isLockLost(userId: number): boolean
	return default ~= nil and (default :: Service):isLockLost(userId)
end

function DataService.lastError(userId: number): string?
	if default == nil then
		return DataService.Errors.NotInitialized
	end
	return (default :: Service):lastError(userId)
end

function DataService.status(): Status?
	if default == nil then
		return nil
	end
	return (default :: Service):status()
end

return DataService
