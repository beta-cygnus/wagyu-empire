--!strict
-- DataService behaviour against the in-memory DataStoreMock on a virtual clock. Two DataService instances on
-- one mock store are two game servers. Each server's injected `sleep` advances the shared clock and may run
-- a scripted hook, which is how "meanwhile, on the other server…" is staged without a scheduler.
local TestKit = require("../TestKit")
local DataService = require("../../src/server/Services/DataService")
local DataStoreMock = require("../../src/server/Services/DataStoreMock")
local SessionLock = require("../../src/server/Services/SessionLock")

local UID = 101
local KEY = "u_101"

type World = { now: number, store: any }

local function newWorld(): World
	local w: any = { now = 1700000000 }
	w.store = DataStoreMock.new({
		clock = function(): number
			return w.now
		end,
		sleep = function(s: number)
			w.now += s
		end,
	})
	return w
end

-- A "server": { ds = DataService instance, logs = {string}, onSleep = hook? }
local function newServer(w: World, sessionId: string, tuning: { [string]: number }?, budget: ((string) -> number)?): any
	local srv: any = { logs = {}, onSleep = nil }
	srv.ds = DataService.new({
		store = w.store,
		clock = function(): number
			return w.now
		end,
		sleep = function(s: number)
			w.now += s
			local hook = srv.onSleep
			if hook then
				hook(s)
			end
		end,
		random = function(): number
			return 0.5
		end,
		budget = budget,
		sessionId = sessionId,
		log = function(level: string, message: string)
			table.insert(srv.logs, level .. ": " .. message)
		end,
		tuning = tuning,
	})
	return srv
end

local function makeState(yen: number): any
	return {
		v = 1,
		meta = { createdAt = 1, lastSeen = yen, playTime = 0, seed = 7, nextId = 2, rng = { s = 99 } },
		wallet = { yen = yen, incomeEma = 0 },
		stats = { ["yen.earned"] = yen },
		runStats = {},
		unlocks = { ["sys.facilities"] = true },
		derived = { dirty = true, mods = { ["herd.capacity"] = 2 } },
		herd = { cows = { c1 = { id = "c1", weight = 120.5 } } },
	}
end

local function stored(w: World): any
	return w.store:peek(KEY)
end

local function storedYen(w: World): number?
	local env = stored(w)
	if env and env.data and env.data.wallet then
		return env.data.wallet.yen
	end
	return nil
end

local function holderOf(w: World): string?
	local env = stored(w)
	if env and env.session then
		return env.session.id
	end
	return nil
end

local function logged(srv: any, needle: string): boolean
	for _, line in srv.logs do
		if string.find(line, needle, 1, true) then
			return true
		end
	end
	return false
end

-- Fast lock-wait so "held" tests finish quickly in virtual time.
local QUICK = { lockWait = 8 }

return function(T: TestKit.T)
	T.describe("DataService basics", function()
		T.it("loads a new player as nil and takes the lock", function()
			local w = newWorld()
			local a = newServer(w, "A")
			local ok, data = a.ds:load(UID)
			T.expect(ok).toBe(true)
			T.expect(data).toBeNil()
			T.expect(holderOf(w)).toBe("A")
			T.expect(stored(w).schema).toBe(1)
			T.expect(a.ds:isLoaded(UID)).toBe(true)
		end)

		T.it("saves a copy without derived and never mutates the caller's table", function()
			local w = newWorld()
			local a = newServer(w, "A")
			a.ds:load(UID)
			w.now += 10
			local state = makeState(500)
			T.expect(a.ds:save(UID, state)).toBe(true)
			local env = stored(w)
			T.expect(env.data.derived).toBeNil()
			T.expect(env.data.wallet.yen).toBe(500)
			T.expect(env.session.id).toBe("A")
			T.expect(env.savedAt).toBe(w.now)
			T.expect(state.derived).never.toBeNil()
			T.expect(state.derived.mods["herd.capacity"]).toBe(2)
		end)

		T.it("release writes the final state and clears the lock; the next load returns it", function()
			local w = newWorld()
			local a = newServer(w, "A")
			a.ds:load(UID)
			w.now += 10
			T.expect(a.ds:release(UID, makeState(800))).toBe(true)
			T.expect(holderOf(w)).toBeNil()
			T.expect(storedYen(w)).toBe(800)
			T.expect(a.ds:isLoaded(UID)).toBe(false)
			local b = newServer(w, "B")
			local ok, data = b.ds:load(UID)
			T.expect(ok).toBe(true)
			T.expect(data.wallet.yen).toBe(800)
			T.expect(data.derived).toBeNil()
			T.expect(holderOf(w)).toBe("B")
		end)

		T.it("release(nil) unlocks without touching the data", function()
			local w = newWorld()
			local a = newServer(w, "A")
			a.ds:load(UID)
			w.now += 10
			a.ds:save(UID, makeState(300))
			w.now += 10
			T.expect(a.ds:release(UID, nil)).toBe(true)
			T.expect(holderOf(w)).toBeNil()
			T.expect(storedYen(w)).toBe(300)
		end)

		T.it("rejects bad ids, double loads and saves without a session", function()
			local w = newWorld()
			local a = newServer(w, "A")
			for _, bad in { 0, 1.5, 0 / 0, math.huge, "101" } :: { any } do
				local ok, code = a.ds:load(bad)
				T.expect(ok).toBe(false)
				T.expect(code).toBe("BadUserId")
			end
			T.expect(a.ds:save(UID, makeState(1))).toBe(false)
			T.expect(a.ds:lastError(UID)).toBe("NotLoaded")
			T.expect(a.ds:release(UID, makeState(1))).toBe(true)
			T.expect(stored(w)).toBeNil()
			a.ds:load(UID)
			local ok, code = a.ds:load(UID)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("AlreadyLoaded")
		end)

		T.it("accepts negative Studio test-player ids", function()
			local w = newWorld()
			local a = newServer(w, "A")
			local ok = a.ds:load(-1)
			T.expect(ok).toBe(true)
			T.expect(w.store:peek("u_-1")).never.toBeNil()
		end)

		T.it("adopts a legacy bare state table", function()
			local w = newWorld()
			w.store:poke(KEY, { v = 1, wallet = { yen = 5 } })
			local a = newServer(w, "A")
			local ok, data = a.ds:load(UID)
			T.expect(ok).toBe(true)
			T.expect(data.wallet.yen).toBe(5)
			T.expect(stored(w).schema).toBe(1)
			T.expect(holderOf(w)).toBe("A")
		end)
	end)

	T.describe("DataService session locking", function()
		T.it("two servers fighting: the second fails cleanly while the first is live", function()
			local w = newWorld()
			local a = newServer(w, "A")
			local b = newServer(w, "B", QUICK)
			a.ds:load(UID)
			w.now += 10
			a.ds:save(UID, makeState(400))
			local ok, code = b.ds:load(UID)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("SessionLocked")
			T.expect(b.ds:isLoaded(UID)).toBe(false)
			T.expect(holderOf(w)).toBe("A")
			T.expect(storedYen(w)).toBe(400)
			-- A is unaffected and keeps saving.
			w.now += 10
			T.expect(a.ds:save(UID, makeState(450))).toBe(true)
			T.expect(storedYen(w)).toBe(450)
		end)

		T.it("the second server waits while the first releases, then gets the final data", function()
			local w = newWorld()
			local a = newServer(w, "A")
			local b = newServer(w, "B")
			a.ds:load(UID)
			w.now += 20
			local fired = false
			b.onSleep = function(_s: number)
				if not fired then
					fired = true
					a.ds:release(UID, makeState(777))
				end
			end
			local ok, data = b.ds:load(UID)
			T.expect(fired).toBe(true)
			T.expect(ok).toBe(true)
			T.expect(data.wallet.yen).toBe(777)
			T.expect(holderOf(w)).toBe("B")
		end)

		T.it("crash without release: locked until the timeout, then taken over with the last save", function()
			local w = newWorld()
			local a = newServer(w, "A")
			local b = newServer(w, "B", QUICK)
			a.ds:load(UID)
			w.now += 10
			a.ds:save(UID, makeState(500))
			-- A crashes here (no release). The player rejoins elsewhere 10 s later.
			w.now += 10
			local ok, code = b.ds:load(UID)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("SessionLocked")
			w.now += SessionLock.STALE_AFTER + 1
			local ok2, data = b.ds:load(UID)
			T.expect(ok2).toBe(true)
			T.expect(data.wallet.yen).toBe(500)
			T.expect(holderOf(w)).toBe("B")
			T.expect(logged(b, "stale lock")).toBe(true)
		end)

		T.it("a zombie server can never overwrite the session that took over", function()
			local w = newWorld()
			local a = newServer(w, "A")
			local b = newServer(w, "B")
			a.ds:load(UID)
			w.now += 10
			a.ds:save(UID, makeState(500))
			w.now += SessionLock.STALE_AFTER + 5
			b.ds:load(UID)
			w.now += 10
			b.ds:save(UID, makeState(900))
			w.now += 10
			-- A was only frozen, not dead: its autosave and release must both refuse.
			T.expect(a.ds:save(UID, makeState(1))).toBe(false)
			T.expect(a.ds:isLockLost(UID)).toBe(true)
			T.expect(a.ds:lastError(UID)).toBe("LockLost")
			T.expect(storedYen(w)).toBe(900)
			T.expect(a.ds:save(UID, makeState(2))).toBe(false)
			T.expect(a.ds:release(UID, makeState(3))).toBe(false)
			T.expect(storedYen(w)).toBe(900)
			T.expect(holderOf(w)).toBe("B")
			T.expect(a.ds:isLoaded(UID)).toBe(false)
		end)

		T.it("a release never clears another session's lock", function()
			local w = newWorld()
			local a = newServer(w, "A")
			a.ds:load(UID)
			w.now += 10
			w.store:poke(KEY, { schema = 1, session = { id = "B", at = w.now }, savedAt = w.now, seq = 50, data = makeState(1234) })
			T.expect(a.ds:release(UID, nil)).toBe(false)
			T.expect(holderOf(w)).toBe("B")
			T.expect(storedYen(w)).toBe(1234)
		end)

		T.it("refuses data written by a newer schema without overwriting it", function()
			local w = newWorld()
			w.store:poke(KEY, { schema = 2, data = { future = true } })
			local a = newServer(w, "A")
			local ok, code = a.ds:load(UID)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("SchemaTooNew")
			T.expect(stored(w).schema).toBe(2)
			T.expect(stored(w).data.future).toBe(true)
		end)

		T.it("maxDataVersion refuses a save from a newer game build without locking or writing it", function()
			local w = newWorld()
			local future = makeState(777)
			future.v = 2
			future.newField = { kept = true }
			w.store:poke(KEY, { schema = 1, session = nil, savedAt = w.now - 100, seq = 9, data = future })
			local srv: any = { logs = {} }
			srv.ds = DataService.new({
				store = w.store,
				clock = function(): number
					return w.now
				end,
				sleep = function(s: number)
					w.now += s
				end,
				random = function(): number
					return 0.5
				end,
				sessionId = "OLD",
				log = function(level: string, message: string)
					table.insert(srv.logs, level .. ": " .. message)
				end,
				maxDataVersion = 1,
			})
			local writesBefore = #w.store.writes
			local ok, code = srv.ds:load(UID)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("SchemaTooNew")
			T.expect(#w.store.writes).toBe(writesBefore) -- nothing written, not even the lock
			T.expect(stored(w).session).toBe(nil)
			T.expect(stored(w).seq).toBe(9)
			T.expect(stored(w).data.v).toBe(2)
			T.expect(stored(w).data.newField.kept).toBe(true)
			T.expect(srv.ds:isLoaded(UID)).toBe(false)
		end)

		T.it("maxDataVersion admits current and older saves and ignores an unreadable version", function()
			for _, v in { 1, 0, "garbage", -3 } do
				local w = newWorld()
				local st = makeState(500)
				st.v = v
				w.store:poke(KEY, { schema = 1, savedAt = w.now - 100, seq = 3, data = st })
				local srv = DataService.new({
					store = w.store,
					clock = function(): number
						return w.now
					end,
					sleep = function(s: number)
						w.now += s
					end,
					sessionId = "CUR",
					log = function() end,
					maxDataVersion = 1,
				})
				local ok, data = srv:load(UID)
				T.expect(ok).toBe(true)
				T.expect(data.wallet.yen).toBe(500)
				T.expect(holderOf(w)).toBe("CUR")
			end
		end)

		T.it("without maxDataVersion (or with a non-finite one) a higher data.v loads as before", function()
			for _, limit in { nil :: any, 0 / 0, math.huge } do
				local w = newWorld()
				local st = makeState(600)
				st.v = 5
				w.store:poke(KEY, { schema = 1, savedAt = w.now - 100, seq = 3, data = st })
				local srv = DataService.new({
					store = w.store,
					clock = function(): number
						return w.now
					end,
					sleep = function(s: number)
						w.now += s
					end,
					sessionId = "ANY",
					log = function() end,
					maxDataVersion = limit,
				})
				local ok, data = srv:load(UID)
				T.expect(ok).toBe(true)
				T.expect(data.v).toBe(5)
			end
		end)
	end)

	T.describe("DataService outages", function()
		T.it("load survives a transient outage", function()
			local w = newWorld()
			local a = newServer(w, "A")
			w.store:failNext(2)
			local ok = a.ds:load(UID)
			T.expect(ok).toBe(true)
			T.expect(holderOf(w)).toBe("A")
		end)

		T.it("load fails cleanly during a long outage, then works", function()
			local w = newWorld()
			w.store:poke(KEY, { schema = 1, session = nil, savedAt = 1, seq = 3, data = makeState(60) })
			local a = newServer(w, "A")
			w.store:setOutage(true)
			local t0 = w.now
			local ok, code = a.ds:load(UID)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("StoreUnavailable")
			T.expect(a.ds:isLoaded(UID)).toBe(false)
			T.expect(w.now - t0).toBeGreaterThan(0) -- backed off between attempts
			T.expect(w.store.calls.UpdateAsync).toBe(5)
			w.store:setOutage(false)
			local ok2, data = a.ds:load(UID)
			T.expect(ok2).toBe(true)
			T.expect(data.wallet.yen).toBe(60)
		end)

		T.it("outage during autosave: false, stored data and lock intact, next save works", function()
			local w = newWorld()
			local a = newServer(w, "A")
			a.ds:load(UID)
			w.now += 10
			T.expect(a.ds:save(UID, makeState(100))).toBe(true)
			w.now += 90
			w.store:setOutage(true)
			T.expect(a.ds:save(UID, makeState(200))).toBe(false)
			T.expect(a.ds:lastError(UID)).toBe("StoreUnavailable")
			T.expect(a.ds:isLockLost(UID)).toBe(false)
			T.expect(storedYen(w)).toBe(100)
			T.expect(holderOf(w)).toBe("A")
			w.store:setOutage(false)
			w.now += 30
			T.expect(a.ds:save(UID, makeState(300))).toBe(true)
			T.expect(storedYen(w)).toBe(300)
			T.expect(a.ds:lastError(UID)).toBeNil()
		end)

		T.it("outage during release: lock stays until stale, same server may reload at once", function()
			local w = newWorld()
			local a = newServer(w, "A")
			local b = newServer(w, "B", QUICK)
			a.ds:load(UID)
			w.now += 10
			a.ds:save(UID, makeState(100))
			w.now += 10
			w.store:setOutage(true)
			T.expect(a.ds:release(UID, makeState(150))).toBe(false)
			T.expect(a.ds:isLoaded(UID)).toBe(false)
			w.store:setOutage(false)
			T.expect(holderOf(w)).toBe("A")
			T.expect(storedYen(w)).toBe(100)
			-- Another server must wait for the timeout…
			local ok, code = b.ds:load(UID)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("SessionLocked")
			-- …but the same server recognises its own lock.
			local okA, dataA = a.ds:load(UID)
			T.expect(okA).toBe(true)
			T.expect(dataA.wallet.yen).toBe(100)
			w.now += 10
			T.expect(a.ds:release(UID, dataA)).toBe(true)
			local okB, dataB = b.ds:load(UID)
			T.expect(okB).toBe(true)
			T.expect(dataB.wallet.yen).toBe(100)
		end)

		T.it("a transient failure during release is retried", function()
			local w = newWorld()
			local a = newServer(w, "A")
			a.ds:load(UID)
			w.now += 10
			w.store:failNext(2, { method = "UpdateAsync" })
			T.expect(a.ds:release(UID, makeState(42))).toBe(true)
			T.expect(storedYen(w)).toBe(42)
			T.expect(holderOf(w)).toBeNil()
		end)

		T.it("a lost response (committed, then errored) is not mistaken for a lost lock", function()
			local w = newWorld()
			local a = newServer(w, "A")
			a.ds:load(UID)
			w.now += 10
			w.store:failNext(1, { method = "UpdateAsync", afterCommit = true })
			T.expect(a.ds:save(UID, makeState(10))).toBe(true)
			T.expect(a.ds:isLockLost(UID)).toBe(false)
			w.now += 90
			T.expect(a.ds:save(UID, makeState(20))).toBe(true)
			T.expect(storedYen(w)).toBe(20)
		end)
	end)

	T.describe("DataService conflicts and ordering", function()
		T.it("conflicting UpdateAsync: a takeover landing mid-save wins and is kept", function()
			local w = newWorld()
			local a = newServer(w, "A")
			a.ds:load(UID)
			w.now += 10
			w.store:interleave(KEY, function(store: any)
				store:poke(KEY, { schema = 1, session = { id = "B", at = w.now }, savedAt = w.now, seq = 99, data = makeState(999) })
			end)
			T.expect(a.ds:save(UID, makeState(5))).toBe(false)
			T.expect(w.store.conflicts).toBeGreaterThanOrEqual(1)
			T.expect(storedYen(w)).toBe(999)
			T.expect(holderOf(w)).toBe("B")
			T.expect(a.ds:isLockLost(UID)).toBe(true)
		end)

		T.it("conflicting UpdateAsync: a harmless concurrent write is retried and the save lands", function()
			local w = newWorld()
			local a = newServer(w, "A")
			a.ds:load(UID)
			-- Save once first: since round E an envelope with savedAt > 0 but no data is corrupt (lost data), so
			-- the "harmless" foreign write below must touch a key that already holds data.
			w.now += 10
			T.expect(a.ds:save(UID, makeState(54))).toBe(true)
			w.now += 10
			w.store:interleave(KEY, function(store: any)
				local env = store:peek(KEY)
				env.savedAt = env.savedAt + 0.001
				store:poke(KEY, env)
			end)
			T.expect(a.ds:save(UID, makeState(55))).toBe(true)
			T.expect(w.store.conflicts).toBe(1)
			T.expect(storedYen(w)).toBe(55)
		end)

		T.it("data never regresses across saves, failures and releases", function()
			local w = newWorld()
			local a = newServer(w, "A")
			a.ds:load(UID)
			local lastYen = -1
			local lastSeq = stored(w).seq
			for i = 1, 30 do
				w.now += 7
				if i % 4 == 0 then
					w.store:failNext(3, { method = "UpdateAsync" }) -- exhausts the save's attempts
				elseif i % 5 == 0 then
					w.store:failNext(1, { method = "UpdateAsync", afterCommit = true })
				end
				a.ds:save(UID, makeState(i * 10))
				local env = stored(w)
				local yen = env.data and env.data.wallet and env.data.wallet.yen or -1
				T.expect(yen).toBeGreaterThanOrEqual(lastYen)
				T.expect(env.seq).toBeGreaterThanOrEqual(lastSeq)
				T.expect(env.session.id).toBe("A")
				lastYen = yen
				lastSeq = env.seq
			end
			w.store:clearFailures()
			w.now += 7
			T.expect(a.ds:release(UID, makeState(1000))).toBe(true)
			T.expect(storedYen(w)).toBe(1000)
			T.expect(stored(w).seq).toBeGreaterThan(lastSeq)
		end)

		T.it("never writes one key twice inside the platform cooldown", function()
			local w = newWorld()
			local a = newServer(w, "A")
			a.ds:load(UID)
			a.ds:save(UID, makeState(1))
			a.ds:save(UID, makeState(2))
			a.ds:save(UID, makeState(3))
			a.ds:release(UID, makeState(4))
			a.ds:load(UID)
			a.ds:release(UID, nil)
			T.expect(w.store.throttleViolations).toBe(0)
			local last: number? = nil
			local count = 0
			for _, rec in w.store.writes do
				if rec.key == KEY then
					count += 1
					if last ~= nil then
						T.expect(rec.at - (last :: number)).toBeGreaterThanOrEqual(6)
					end
					last = rec.at
				end
			end
			T.expect(count).toBe(7) -- load, 3 saves, release, load, release
			T.expect(storedYen(w)).toBe(4)
		end)
	end)

	T.describe("DataService guards", function()
		T.it("refuses oversized and unserializable states without writing", function()
			local w = newWorld()
			local a = newServer(w, "A", { maxBytes = 3000, warnBytes = 2000 })
			a.ds:load(UID)
			w.now += 10
			a.ds:save(UID, makeState(7))
			w.now += 10
			local big = makeState(8)
			big.blob = string.rep("x", 4000)
			T.expect(a.ds:save(UID, big)).toBe(false)
			T.expect(a.ds:lastError(UID)).toBe("TooLarge")
			local nan = makeState(9)
			nan.wallet.yen = 0 / 0
			T.expect(a.ds:save(UID, nan)).toBe(false)
			T.expect(a.ds:lastError(UID)).toBe("Unserializable")
			T.expect(storedYen(w)).toBe(7)
			T.expect(a.ds:isLockLost(UID)).toBe(false)
			-- A release with an unstorable state still unlocks, keeping the last good save.
			w.now += 10
			T.expect(a.ds:release(UID, nan)).toBe(false)
			T.expect(holderOf(w)).toBeNil()
			T.expect(storedYen(w)).toBe(7)
		end)

		T.it("autosave yields to a low request budget; load proceeds anyway", function()
			local w = newWorld()
			local a = newServer(w, "A", nil, function(_kind: string): number
				return 0
			end)
			local ok = a.ds:load(UID)
			T.expect(ok).toBe(true)
			w.now += 10
			T.expect(a.ds:save(UID, makeState(1))).toBe(false)
			T.expect(a.ds:lastError(UID)).toBe("Budget")
			T.expect(logged(a, "budget")).toBe(true)
		end)

		T.it("autosave waits for the mock budget to refill", function()
			local w = newWorld()
			local a = newServer(w, "A")
			a.ds:load(UID)
			w.now += 10
			w.store:setBudget("update", 0)
			local t0 = w.now
			T.expect(a.ds:save(UID, makeState(11))).toBe(true)
			T.expect(w.now).toBeGreaterThan(t0)
			T.expect(storedYen(w)).toBe(11)
		end)
	end)

	T.describe("DataService backups and recovery", function()
		T.it("writes rolling backups every N saves", function()
			local w = newWorld()
			local a = newServer(w, "A", { backupEvery = 2, backupSlots = 2 })
			a.ds:load(UID)
			for i = 1, 4 do
				w.now += 10
				T.expect(a.ds:save(UID, makeState(i))).toBe(true)
			end
			local b1 = w.store:peek("u_101_b1")
			local b2 = w.store:peek("u_101_b2")
			T.expect(b1).never.toBeNil()
			T.expect(b2).never.toBeNil()
			T.expect(b1.session).toBeNil()
			T.expect(b2.data.wallet.yen).toBe(2)
			T.expect(b1.data.wallet.yen).toBe(4)
		end)

		T.it("restores a corrupt main value from the newest backup and preserves the bad value", function()
			local w = newWorld()
			local a = newServer(w, "A", { backupEvery = 1 })
			a.ds:load(UID)
			w.now += 10
			a.ds:save(UID, makeState(321))
			w.now += 10
			a.ds:release(UID, nil)
			w.store:poke(KEY, "garbage")
			w.now += 10
			local ok, data = a.ds:load(UID)
			T.expect(ok).toBe(true)
			T.expect(data.wallet.yen).toBe(321)
			T.expect(holderOf(w)).toBe("A")
			T.expect(w.store:peek("u_101_corrupt").raw).toBe("garbage")
		end)

		T.it("fails with Corrupt when nothing can be recovered", function()
			local w = newWorld()
			w.store:poke(KEY, 12345)
			local a = newServer(w, "A")
			local ok, code = a.ds:load(UID)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Corrupt")
			T.expect(stored(w)).toBe(12345)
		end)
	end)

	T.describe("DataService helpers and module API", function()
		T.it("releaseAll releases every held session with its final state", function()
			local w = newWorld()
			local a = newServer(w, "A")
			a.ds:load(1)
			a.ds:load(2)
			a.ds:load(3)
			w.now += 10
			local count = a.ds:releaseAll(function(userId: number): any
				if userId == 3 then
					return nil
				end
				return makeState(userId * 100)
			end)
			T.expect(count).toBe(3)
			T.expect(w.store:peek("u_1").data.wallet.yen).toBe(100)
			T.expect(w.store:peek("u_2").data.wallet.yen).toBe(200)
			T.expect(w.store:peek("u_3").data).toBeNil()
			T.expect(w.store:peek("u_1").session).toBeNil()
			T.expect(w.store:peek("u_3").session).toBeNil()
			T.expect(a.ds:status().sessions).toBe(0)
		end)

		T.it("module-level functions delegate to the default instance", function()
			local w = newWorld()
			DataService.init({
				store = w.store,
				clock = function(): number
					return w.now
				end,
				sleep = function(s: number)
					w.now += s
				end,
				random = function(): number
					return 0.5
				end,
				sessionId = "M",
				log = function(_level: string, _message: string) end,
			})
			local ok, data = DataService.load(UID)
			T.expect(ok).toBe(true)
			T.expect(data).toBeNil()
			T.expect(DataService.isLoaded(UID)).toBe(true)
			w.now += 10
			T.expect(DataService.save(UID, makeState(64))).toBe(true)
			w.now += 10
			T.expect(DataService.release(UID, makeState(65))).toBe(true)
			T.expect(storedYen(w)).toBe(65)
			local status = DataService.status() :: any
			T.expect(status.sessionId).toBe("M")
			T.expect(status.sessions).toBe(0)
		end)

		T.it("the mock rejects unstorable values and long keys like Roblox", function()
			local store = DataStoreMock.new()
			T.expect(function()
				store:SetAsync("k", { f = function() end })
			end).toThrow()
			T.expect(function()
				store:SetAsync(string.rep("k", 51), 1)
			end).toThrow()
			T.expect(function()
				store:GetAsync("")
			end).toThrow()
		end)

		T.it("the mock's UpdateAsync cancels on nil and deep-copies values", function()
			local store = DataStoreMock.new()
			store:SetAsync("k", { n = 1 })
			local result = store:UpdateAsync("k", function(_current: any): any
				return nil
			end)
			T.expect(result).toBeNil()
			T.expect(store:peek("k").n).toBe(1)
			local value = store:GetAsync("k")
			value.n = 2
			T.expect(store:peek("k").n).toBe(1)
			local seen = 0
			store:UpdateAsync("k", function(current: any): any
				seen += 1
				current.n += 10
				return current
			end)
			T.expect(seen).toBe(1)
			T.expect(store:peek("k").n).toBe(11)
			store:RemoveAsync("k")
			T.expect(store:peek("k")).toBeNil()
		end)
	end)

	-- Round E (G8 request, STUDIO probes run 20261213-221945).
	T.describe("DataService round E seams", function()
		local function quietServer(w: World, sessionId: string, extra: { [string]: any }?): any
			local srv: any = { logs = {} }
			local opts: { [string]: any } = {
				store = w.store,
				clock = function(): number
					return w.now
				end,
				sleep = function(s: number)
					w.now += s
				end,
				random = function(): number
					return 0.5
				end,
				sessionId = sessionId,
				log = function(level: string, message: string)
					table.insert(srv.logs, level .. ": " .. message)
				end,
			}
			if extra then
				for k, v in extra do
					opts[k] = v
				end
			end
			srv.ds = DataService.new(opts :: any)
			return srv
		end

		T.it("maxDataVersion refuses exactly what Migrations.isTooNew refuses (a corrupted 1e301 still loads)", function()
			local Migrations = require("../../src/shared/Core/Migrations")
			local cur = Migrations.CURRENT
			local versions = { cur, cur + 1, cur + 2, cur + 1.5, cur + Migrations.MAX_FUTURE_GAP, cur + Migrations.MAX_FUTURE_GAP + 1, 1e301, -2 }
			for _, v in versions do
				local w = newWorld()
				local st = makeState(900)
				st.v = v
				w.store:poke(KEY, { schema = 1, savedAt = w.now - 100, seq = 3, data = st })
				local srv = quietServer(w, "CUR", { maxDataVersion = cur })
				local ok, res = srv.ds:load(UID)
				local expectRefused = Migrations.isTooNew(st)
				T.expect(ok).toBe(not expectRefused)
				if expectRefused then
					T.expect(res).toBe("SchemaTooNew")
					T.expect(holderOf(w)).toBeNil()
					T.expect(stored(w).seq).toBe(3)
				else
					T.expect(res.wallet.yen).toBe(900)
					T.expect(holderOf(w)).toBe("CUR")
				end
			end
		end)

		T.it("isDataTooNew predicate replaces the rule; a failing predicate never locks the player out", function()
			local Migrations = require("../../src/shared/Core/Migrations")
			local w = newWorld()
			local st = makeState(10)
			st.v = Migrations.CURRENT + 1
			w.store:poke(KEY, { schema = 1, savedAt = w.now - 100, seq = 3, data = st })
			local srv = quietServer(w, "P", { isDataTooNew = Migrations.isTooNew })
			local ok, code = srv.ds:load(UID)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("SchemaTooNew")
			T.expect(holderOf(w)).toBeNil()

			local w2 = newWorld()
			w2.store:poke(KEY, { schema = 1, savedAt = w2.now - 100, seq = 3, data = makeState(11) })
			local srv2 = quietServer(w2, "Q", {
				isDataTooNew = function(_data: any): boolean
					error("boom")
				end,
			})
			local ok2, data2 = srv2.ds:load(UID)
			T.expect(ok2).toBe(true)
			T.expect(data2.wallet.yen).toBe(11)
			T.expect(logged(srv2, "isDataTooNew failed")).toBe(true)
		end)

		T.it("an envelope that lost its data is preserved and refused as Corrupt, never started fresh", function()
			local w = newWorld()
			local raw = { schema = 1, seq = 40, savedAt = w.now - 3600 }
			w.store:poke(KEY, raw)
			local srv = quietServer(w, "S1")
			local ok, code = srv.ds:load(UID)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Corrupt")
			T.expect(srv.ds:isLoaded(UID)).toBe(false)
			T.expect(stored(w).seq).toBe(40) -- main key untouched
			T.expect(stored(w).data).toBeNil()
			local kept = w.store:peek(KEY .. "_corrupt")
			T.expect(kept.raw.seq).toBe(40)
			T.expect(kept.raw.savedAt).toBe(raw.savedAt)
			-- a release / shutdown that follows writes nothing either
			T.expect(srv.ds:release(UID, makeState(1))).toBe(true)
			T.expect(stored(w).seq).toBe(40)
		end)

		T.it("an envelope that lost its data is restored from the newest backup when one exists", function()
			local w = newWorld()
			w.store:poke(KEY, { schema = 1, seq = 40, savedAt = w.now - 3600 })
			w.store:poke(KEY .. "_b1", { schema = 1, savedAt = w.now - 4000, seq = 30, data = makeState(321) })
			local srv = quietServer(w, "S2")
			local ok, data = srv.ds:load(UID)
			T.expect(ok).toBe(true)
			T.expect(data.wallet.yen).toBe(321)
			T.expect(holderOf(w)).toBe("S2")
			T.expect(storedYen(w)).toBe(321)
			T.expect(w.store:peek(KEY .. "_corrupt").raw.seq).toBe(40)
		end)

		T.it("a state holding a byte-truncated multi-byte string still saves (repaired copy) and the mock stores it", function()
			local w = newWorld()
			local srv = quietServer(w, "U")
			T.expect((srv.ds:load(UID))).toBe(true)
			local st = makeState(77)
			st.profile = { ranchName = "Ranch \xE7\x89" }
			T.expect(srv.ds:save(UID, st)).toBe(true)
			T.expect(stored(w).data.profile.ranchName).toBe("Ranch ")
			T.expect(st.profile.ranchName).toBe("Ranch \xE7\x89") -- caller's table untouched
			T.expect(logged(srv, "invalid UTF-8")).toBe(true)
			w.now += 10
			T.expect(srv.ds:release(UID, st)).toBe(true)
			T.expect(stored(w).data.profile.ranchName).toBe("Ranch ")
			T.expect(holderOf(w)).toBeNil()
		end)

		T.it("the mock refuses invalid UTF-8 and a value of 4,194,304 characters like the engine", function()
			local w = newWorld()
			local store = w.store
			T.expect(function()
				store:SetAsync("k1", { name = "x\xFF" })
			end).toThrow()
			T.expect(function()
				store:SetAsync("k2", { ["k\xFF"] = 1 })
			end).toThrow()
			T.expect(store:peek("k1")).toBeNil()
			-- a top-level string costs its length + 2 quotes
			T.expect(function()
				store:SetAsync("k3", string.rep("a", DataStoreMock.MAX_VALUE_CHARS - 2))
			end).toThrow()
			store:SetAsync("k4", string.rep("a", DataStoreMock.MAX_VALUE_CHARS - 3))
			T.expect(#store:peek("k4")).toBe(DataStoreMock.MAX_VALUE_CHARS - 3)
		end)
	end)
end
