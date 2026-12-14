--!strict
local TestKit = require("../TestKit")
local SessionLock = require("../../src/server/Services/SessionLock")

return function(T: TestKit.T)
	T.describe("SessionLock.normalize", function()
		T.it("returns nil for a key that was never written", function()
			local env, err = SessionLock.normalize(nil)
			T.expect(env).toBeNil()
			T.expect(err).toBeNil()
		end)

		T.it("accepts a valid envelope", function()
			local env, err = SessionLock.normalize({
				schema = 1,
				session = { id = "A", at = 100 },
				savedAt = 90,
				seq = 7,
				data = { v = 1 },
			})
			T.expect(err).toBeNil()
			local e = env :: SessionLock.Envelope
			T.expect(e.schema).toBe(1)
			T.expect((e.session :: SessionLock.Session).id).toBe("A")
			T.expect(e.savedAt).toBe(90)
			T.expect(e.seq).toBe(7)
			T.expect(e.data.v).toBe(1)
		end)

		T.it("adopts a bare legacy state table as unlocked data", function()
			local env, err = SessionLock.normalize({ v = 1, wallet = { yen = 5 } })
			T.expect(err).toBeNil()
			local e = env :: SessionLock.Envelope
			T.expect(e.session).toBeNil()
			T.expect(e.seq).toBe(0)
			T.expect(e.data.wallet.yen).toBe(5)
		end)

		T.it("refuses envelopes from a newer schema", function()
			local env, err = SessionLock.normalize({ schema = 2, data = {} })
			T.expect(env).toBeNil()
			T.expect(err).toBe("SchemaTooNew")
		end)

		T.it("flags unreadable values as corrupt", function()
			for _, raw in { "garbage", 42, true, { schema = "1" }, { schema = 0 }, { schema = 1.5 }, { schema = 1, data = "x" }, { schema = 0 / 0 } } :: { any } do
				local env, err = SessionLock.normalize(raw)
				T.expect(env).toBeNil()
				T.expect(err).toBe("Corrupt")
			end
		end)

		T.it("drops a malformed session but keeps the data", function()
			for _, s in { "A", { id = 5, at = 1 }, { id = "", at = 1 }, { id = "A", at = 0 / 0 }, { id = "A" } } :: { any } do
				local env, err = SessionLock.normalize({ schema = 1, session = s, data = { k = 1 } })
				T.expect(err).toBeNil()
				local e = env :: SessionLock.Envelope
				T.expect(e.session).toBeNil()
				T.expect(e.data.k).toBe(1)
			end
		end)

		T.it("defaults missing or bad savedAt and seq to 0", function()
			local env = SessionLock.normalize({ schema = 1, savedAt = "x", seq = -3 }) :: SessionLock.Envelope
			T.expect(env.savedAt).toBe(0)
			T.expect(env.seq).toBe(0)
			T.expect(env.data).toBeNil()
		end)

		-- STUDIO saves/noData (run 20261213-221945): an envelope that records a data write but lost its data
		-- was read as a new player and overwritten with a fresh ranch.
		T.it("flags an envelope that recorded a data write but has no data as corrupt, not new", function()
			for _, raw in {
				{ schema = 1, seq = 40, savedAt = 1700000000 - 3600 },
				{ schema = 1, session = { id = "A", at = 5 }, seq = 2, savedAt = 0.5 },
			} :: { any } do
				local env, err = SessionLock.normalize(raw)
				T.expect(env).toBeNil()
				T.expect(err).toBe("Corrupt")
			end
		end)

		T.it("still reads a never-saved player's envelope (savedAt 0, any seq) as new", function()
			local claimed = SessionLock.claim(nil, "A", 100)
			local released = SessionLock.unlock(claimed, 200, false, nil)
			for _, raw in { claimed, released, { schema = 1, seq = 40, savedAt = 0 } } :: { any } do
				local env, err = SessionLock.normalize(raw)
				T.expect(err).toBeNil()
				T.expect((env :: SessionLock.Envelope).data).toBeNil()
				T.expect((env :: SessionLock.Envelope).savedAt).toBe(0)
			end
		end)
	end)

	-- STUDIO engine probe (run 20261213-221945): the engine refuses a whole write (104 CantStoreValue) when a
	-- string is not valid UTF-8.
	T.describe("SessionLock UTF-8 storability", function()
		T.it("isValidUtf8 accepts valid text and rejects broken byte sequences", function()
			T.expect(SessionLock.isValidUtf8("Wagyu Empire")).toBe(true)
			T.expect(SessionLock.isValidUtf8("\xE7\x89\x9B")).toBe(true)
			T.expect(SessionLock.isValidUtf8("")).toBe(true)
			T.expect(SessionLock.isValidUtf8("Ranch \xE7\x89")).toBe(false)
			T.expect(SessionLock.isValidUtf8("a\xFFb")).toBe(false)
		end)

		T.it("repairUtf8 drops only the invalid bytes", function()
			T.expect(SessionLock.repairUtf8("Ranch \xE7\x89")).toBe("Ranch ")
			T.expect(SessionLock.repairUtf8("a\xFFb")).toBe("ab")
			T.expect(SessionLock.repairUtf8("\x89\xE7\x89\x9B!")).toBe("\xE7\x89\x9B!")
			T.expect(SessionLock.repairUtf8("plain")).toBe("plain")
			T.expect(SessionLock.repairUtf8("\xFF\xFE")).toBe("")
		end)

		T.it("copy and measure refuse invalid UTF-8 values and keys (mock agrees with the engine)", function()
			local c, size, err = SessionLock.copy({ name = "Ranch \xE7\x89" })
			T.expect(c).toBeNil()
			T.expect(size).toBeNil()
			T.expect(err).toMatch("invalid UTF%-8")
			local c2, _, err2 = SessionLock.copy({ ["k\xFF"] = 1, other = 2 })
			T.expect(c2).toBeNil()
			T.expect(err2).toMatch("invalid UTF%-8 key")
			local m, merr = SessionLock.measure({ list = { "ok", "\xC3" } })
			T.expect(m).toBeNil()
			T.expect(merr).toMatch("invalid UTF%-8")
		end)

		T.it("snapshot repairs invalid UTF-8 values in the copy, reports it and leaves the caller's table alone", function()
			local state = { v = 1, profile = { ranchName = "Ranch \xE7\x89" }, names = { "ok", "x\xFF" } }
			local snap, bytes, err, note = SessionLock.snapshot(state)
			T.expect(err).toBeNil()
			T.expect(snap.profile.ranchName).toBe("Ranch ")
			T.expect(snap.names[2]).toBe("x")
			T.expect(state.profile.ranchName).toBe("Ranch \xE7\x89")
			T.expect(note).toMatch("repaired 2 string")
			T.expect(bytes).toBeGreaterThan(0)
			local clean, _, cleanErr, cleanNote = SessionLock.snapshot({ v = 1, name = "fine" })
			T.expect(cleanErr).toBeNil()
			T.expect(clean.name).toBe("fine")
			T.expect(cleanNote).toBeNil()
		end)

		T.it("snapshot refuses invalid UTF-8 keys", function()
			local _, _, err1 = SessionLock.snapshot({ ["bad\xFF"] = 1 })
			T.expect(err1).toBe("Unserializable")
			local _, _, err2, detail2 = SessionLock.snapshot({ map = { ["bad\xFF"] = 1 } })
			T.expect(err2).toBe("Unserializable")
			T.expect(detail2).toMatch("invalid UTF%-8 key")
		end)
	end)

	T.describe("SessionLock.decideAcquire", function()
		local function env(session: SessionLock.Session?): SessionLock.Envelope
			return { schema = 1, session = session, savedAt = 0, seq = 1, data = {} }
		end

		T.it("is free for a new key or an unlocked envelope", function()
			T.expect((SessionLock.decideAcquire(nil, "A", 1000, 300))).toBe("free")
			T.expect((SessionLock.decideAcquire(env(nil), "A", 1000, 300))).toBe("free")
		end)

		T.it("recognises its own lock", function()
			local verdict, holder = SessionLock.decideAcquire(env({ id = "A", at = 10 }), "A", 1000, 300)
			T.expect(verdict).toBe("own")
			T.expect((holder :: SessionLock.Session).id).toBe("A")
		end)

		T.it("respects another live session", function()
			local verdict, holder = SessionLock.decideAcquire(env({ id = "B", at = 900 }), "A", 1000, 300)
			T.expect(verdict).toBe("held")
			T.expect((holder :: SessionLock.Session).id).toBe("B")
			T.expect((SessionLock.decideAcquire(env({ id = "B", at = 701 }), "A", 1000, 300))).toBe("held")
		end)

		T.it("takes over a stale lock at exactly the timeout", function()
			T.expect((SessionLock.decideAcquire(env({ id = "B", at = 700 }), "A", 1000, 300))).toBe("stale")
			T.expect((SessionLock.decideAcquire(env({ id = "B", at = 0 }), "A", 1000, 300))).toBe("stale")
		end)

		T.it("treats an absurd future timestamp as stale", function()
			T.expect((SessionLock.decideAcquire(env({ id = "B", at = 1000 + 301 }), "A", 1000, 300))).toBe("stale")
			T.expect((SessionLock.decideAcquire(env({ id = "B", at = 1000 + 30 }), "A", 1000, 300))).toBe("held")
		end)

		T.it("uses STALE_AFTER by default", function()
			local at = 1000 - SessionLock.STALE_AFTER + 1
			T.expect((SessionLock.decideAcquire(env({ id = "B", at = at }), "A", 1000))).toBe("held")
		end)
	end)

	T.describe("SessionLock ownership and envelope builders", function()
		T.it("owns only an envelope locked by the same session", function()
			T.expect(SessionLock.ownedBy(nil, "A")).toBe(false)
			T.expect(SessionLock.ownedBy({ schema = 1, session = nil, savedAt = 0, seq = 0, data = nil }, "A")).toBe(false)
			T.expect(SessionLock.ownedBy({ schema = 1, session = { id = "B", at = 1 }, savedAt = 0, seq = 0, data = nil }, "A")).toBe(false)
			T.expect(SessionLock.ownedBy({ schema = 1, session = { id = "A", at = 1 }, savedAt = 0, seq = 0, data = nil }, "A")).toBe(true)
		end)

		T.it("claim keeps the stored data and bumps seq", function()
			local stored: SessionLock.Envelope = { schema = 1, session = nil, savedAt = 50, seq = 4, data = { yen = 9 } }
			local c = SessionLock.claim(stored, "A", 100)
			T.expect(c.schema).toBe(SessionLock.SCHEMA)
			T.expect((c.session :: SessionLock.Session).id).toBe("A")
			T.expect((c.session :: SessionLock.Session).at).toBe(100)
			T.expect(c.savedAt).toBe(50)
			T.expect(c.seq).toBe(5)
			T.expect(c.data.yen).toBe(9)
		end)

		T.it("claim of a new key has no data", function()
			local c = SessionLock.claim(nil, "A", 100)
			T.expect(c.data).toBeNil()
			T.expect(c.seq).toBe(1)
			T.expect(c.savedAt).toBe(0)
		end)

		T.it("stamp replaces data and refreshes the lock", function()
			local stored: SessionLock.Envelope = { schema = 1, session = { id = "A", at = 10 }, savedAt = 10, seq = 2, data = { yen = 1 } }
			local s = SessionLock.stamp(stored, "A", 200, { yen = 2 })
			T.expect((s.session :: SessionLock.Session).at).toBe(200)
			T.expect(s.savedAt).toBe(200)
			T.expect(s.seq).toBe(3)
			T.expect(s.data.yen).toBe(2)
		end)

		T.it("unlock clears the session and writes or keeps data", function()
			local stored: SessionLock.Envelope = { schema = 1, session = { id = "A", at = 10 }, savedAt = 10, seq = 2, data = { yen = 1 } }
			local withData = SessionLock.unlock(stored, 300, true, { yen = 3 })
			T.expect(withData.session).toBeNil()
			T.expect(withData.savedAt).toBe(300)
			T.expect(withData.seq).toBe(3)
			T.expect(withData.data.yen).toBe(3)
			local without = SessionLock.unlock(stored, 300, false, nil)
			T.expect(without.session).toBeNil()
			T.expect(without.savedAt).toBe(10)
			T.expect(without.data.yen).toBe(1)
		end)
	end)

	T.describe("SessionLock.backoff and throttleDelay", function()
		T.it("doubles per attempt and caps", function()
			T.expect(SessionLock.backoff(1, 1, 8, 1)).toBeCloseTo(1)
			T.expect(SessionLock.backoff(2, 1, 8, 1)).toBeCloseTo(2)
			T.expect(SessionLock.backoff(3, 1, 8, 1)).toBeCloseTo(4)
			T.expect(SessionLock.backoff(10, 1, 8, 1)).toBeCloseTo(8)
		end)

		T.it("jitters between half and the full delay", function()
			T.expect(SessionLock.backoff(3, 1, 8, 0)).toBeCloseTo(2)
			T.expect(SessionLock.backoff(3, 1, 8, 0.5)).toBeCloseTo(3)
			T.expect(SessionLock.backoff(3, 1, 8, 5)).toBeCloseTo(4)
			T.expect(SessionLock.backoff(3, 1, 8, 0 / 0)).toBeCloseTo(3)
			T.expect(SessionLock.backoff(0, 1, 8, 1)).toBeCloseTo(1)
		end)

		T.it("waits out the per-key cooldown", function()
			T.expect(SessionLock.throttleDelay(nil, 100, 6)).toBe(0)
			T.expect(SessionLock.throttleDelay(100, 102, 6)).toBeCloseTo(4)
			T.expect(SessionLock.throttleDelay(100, 110, 6)).toBe(0)
			T.expect(SessionLock.throttleDelay(100, 106, 6)).toBe(0)
			T.expect(SessionLock.throttleDelay(100, 95, 6)).toBe(6)
			T.expect(SessionLock.throttleDelay(100, 100)).toBeCloseTo(SessionLock.WRITE_COOLDOWN)
		end)
	end)

	T.describe("SessionLock.snapshot", function()
		local function sample(): any
			return {
				v = 1,
				meta = { createdAt = 1, lastSeen = 2, rng = { s = 12345 } },
				wallet = { yen = 3000, incomeEma = 0.5 },
				derived = { dirty = true, mods = { ["herd.capacity"] = 2 } },
				herd = { cows = { c1 = { name = 'Hana "the great"', weight = 412.5, keep = true } }, order = { "c1" } },
				empty = {},
			}
		end

		T.it("strips derived and deep-copies without mutating the input", function()
			local state = sample()
			local snap, bytes, err = SessionLock.snapshot(state)
			T.expect(err).toBeNil()
			T.expect(bytes).toBeGreaterThan(SessionLock.ENVELOPE_OVERHEAD)
			T.expect(snap.derived).toBeNil()
			T.expect(state.derived).never.toBeNil()
			T.expect(snap.herd.cows.c1.weight).toBe(412.5)
			T.expect(snap.herd.order[1]).toBe("c1")
			snap.herd.cows.c1.weight = 1
			T.expect(state.herd.cows.c1.weight).toBe(412.5)
			T.expect(snap.herd).never.toBe(state.herd)
		end)

		T.it("rejects NaN, infinity, functions, mixed and sparse tables, cycles", function()
			local bad: { any } = {
				{ wallet = { yen = 0 / 0 } },
				{ wallet = { yen = math.huge } },
				{ wallet = { yen = -math.huge } },
				{ f = function() end },
				{ mixed = { 1, 2, x = 3 } },
				{ sparse = { [1] = 1, [3] = 3 } },
				{ numkey = { [2.5] = 1 } },
			}
			local cyc: any = {}
			cyc.self = cyc
			table.insert(bad, { loop = cyc })
			for _, state in bad do
				local snap, _bytes, err = SessionLock.snapshot(state)
				T.expect(snap).toBeNil()
				T.expect(err).toBe("Unserializable")
			end
		end)

		T.it("rejects a non-table state", function()
			local snap, _bytes, err = SessionLock.snapshot("nope")
			T.expect(snap).toBeNil()
			T.expect(err).toBe("BadState")
		end)

		T.it("enforces the size guard", function()
			local state = { blob = string.rep("x", 5000) }
			local snap, bytes, err = SessionLock.snapshot(state, 4000)
			T.expect(snap).toBeNil()
			T.expect(err).toBe("TooLarge")
			T.expect(bytes).toBeGreaterThan(5000)
			local ok, _b, err2 = SessionLock.snapshot(state, 10000)
			T.expect(ok).never.toBeNil()
			T.expect(err2).toBeNil()
		end)

		T.it("measures escapes and grows with content", function()
			local plain = SessionLock.measure({ a = "xx" }) :: number
			local escaped = SessionLock.measure({ a = '"\\' }) :: number
			T.expect(escaped).toBeGreaterThan(plain)
			local small = SessionLock.measure({ 1, 2, 3 }) :: number
			local big = SessionLock.measure({ 1, 2, 3, 4, 5, 6 }) :: number
			T.expect(big).toBeGreaterThan(small)
			local n, err = SessionLock.measure({ x = 0 / 0 })
			T.expect(n).toBeNil()
			T.expect(err).never.toBeNil()
		end)

		T.it("copy round-trips plain data", function()
			local value = { a = { 1, 2, { b = "c" } }, d = false }
			local c = SessionLock.copy(value)
			T.expect(c).toEqual(value)
			T.expect(c).never.toBe(value)
		end)
	end)

	T.describe("SessionLock keys and backups", function()
		T.it("builds keys", function()
			T.expect(SessionLock.keyFor(123)).toBe("u_123")
			T.expect(SessionLock.keyFor(-1)).toBe("u_-1")
			T.expect(SessionLock.keyFor(5, "test_")).toBe("test_5")
			T.expect(SessionLock.backupKey("u_1", 2)).toBe("u_1_b2")
			T.expect(SessionLock.corruptKey("u_1")).toBe("u_1_corrupt")
		end)

		T.it("is due every N writes", function()
			T.expect(SessionLock.backupDue(0, 10)).toBe(false)
			T.expect(SessionLock.backupDue(9, 10)).toBe(false)
			T.expect(SessionLock.backupDue(10, 10)).toBe(true)
			T.expect(SessionLock.backupDue(20, 10)).toBe(true)
			T.expect(SessionLock.backupDue(3, 1)).toBe(true)
		end)

		T.it("rotates slots by seq", function()
			T.expect(SessionLock.backupSlot(0, 10, 2)).toBe(1)
			T.expect(SessionLock.backupSlot(9, 10, 2)).toBe(1)
			T.expect(SessionLock.backupSlot(10, 10, 2)).toBe(2)
			T.expect(SessionLock.backupSlot(20, 10, 2)).toBe(1)
			T.expect(SessionLock.backupSlot(35, 10, 3)).toBe(1)
			T.expect(SessionLock.backupSlot(0 / 0, 10, 2)).toBe(1)
		end)

		T.it("picks the newest backup with data", function()
			local a: SessionLock.Envelope = { schema = 1, session = nil, savedAt = 10, seq = 5, data = { n = "a" } }
			local b: SessionLock.Envelope = { schema = 1, session = nil, savedAt = 20, seq = 9, data = { n = "b" } }
			local c: SessionLock.Envelope = { schema = 1, session = nil, savedAt = 30, seq = 12, data = nil }
			local d: SessionLock.Envelope = { schema = 1, session = nil, savedAt = 25, seq = 9, data = { n = "d" } }
			T.expect((SessionLock.newest({ a, b, c }) :: SessionLock.Envelope).data.n).toBe("b")
			T.expect((SessionLock.newest({ a, b, d }) :: SessionLock.Envelope).data.n).toBe("d")
			T.expect(SessionLock.newest({ c })).toBeNil()
			T.expect(SessionLock.newest({})).toBeNil()
		end)
	end)
end
