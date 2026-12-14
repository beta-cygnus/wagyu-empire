--!nonstrict
-- E3 persistence: leave / rejoin, autosave cadence, BindToClose with a full server, two servers on one
-- storage, DataStore failures and a save from a newer schema.
--   node tools/luau-node/run.mjs --co tests/e2e/run.luau E3_Persistence
local L = require("./E3_Lib")

return function(t)
	t.test("progress survives leave and rejoin exactly (calf bought through the UI)", function(g)
		local p = g:join({ userId = 4101 })
		t.ok(g:openScreen(p, "CalfShop"), "CalfShop opens from the HUD")
		g:tap(p, "CalfShop.Buy")
		g:expectWait(function()
			return next(g:clientState(p).herd.cows) ~= nil
		end, 5, "the calf reaches the client")
		g:advance(3)
		local before = g:serverState(p)
		local cowId = L.cowIds(before)[1]
		local cowName = before.herd.cows[cowId].name

		g:leave(p)
		g:expectWait(function()
			local s = g:saved(4101)
			return s and s.session == nil and s.data ~= nil
		end, 20, "the final save is written and the lock released")
		local saved = g:saved(4101)
		t.eq(L.cowIdentity(saved.data), L.cowIdentity(before), "the saved herd is the herd the player had")
		t.near(saved.data.wallet.yen, before.wallet.yen, 50)
		t.eq(saved.data.stats["cows.bought"], before.stats["cows.bought"], "stats saved")

		local p2 = g:rejoin(p)
		local after = g:serverState(p2)
		t.eq(L.cowIdentity(after), L.cowIdentity(saved.data), "the rejoined herd equals the saved herd")
		t.near(after.wallet.yen, saved.data.wallet.yen, 50)
		t.eq(after.stats["cows.bought"], saved.data.stats["cows.bought"])
		t.eq(after.meta.createdAt, saved.data.meta.createdAt, "same ranch, not a new one")
		-- what the player sees: the cow by name on the Herd screen
		t.ok(g:openScreen(p2, "Herd"), "Herd opens after rejoin")
		g:expectWait(function()
			return g:findByText(p2, cowName) ~= nil
		end, 3, "the rejoined player sees " .. tostring(cowName) .. " on the Herd screen")
		t.ok(g.world.kicked[4101] == nil, "nobody was kicked")
		g:expectNoErrors()
	end)

	t.test("autosave: first save about 90 s after loading (+ userId % 20 stagger), then every 90 s", function(g)
		local uid = 4105 -- stagger 5 s
		local p = g:join({ userId = uid })
		g:command(p, "Herd.BuyCalf", { offerId = L.firstOffer(g, p) })
		local claimOk = L.storeCalls(g, uid, "UpdateAsync")
		t.eq(claimOk, 1, "only the session claim so far")
		t.ok(g:saved(uid).data == nil, "a new player has no data before the first autosave")
		g:advance(80)
		t.eq((L.storeCalls(g, uid, "UpdateAsync")), 1, "no autosave before ~95 s")
		g:expectWait(function()
			return L.storeCalls(g, uid, "UpdateAsync") >= 2
		end, 25, "first autosave")
		local first = g:saved(uid)
		t.ok(first.data ~= nil and next(first.data.herd.cows) ~= nil, "the autosave holds the herd")
		t.ok(first.session ~= nil, "an autosave keeps the session lock")
		local t1 = g.world:now()
		g:expectWait(function()
			return L.storeCalls(g, uid, "UpdateAsync") >= 3
		end, 100, "second autosave")
		local gap = g.world:now() - t1
		t.ok(gap > 85 and gap < 95, "second autosave ~90 s after the first (got " .. tostring(gap) .. ")")
		t.ok(g:saved(uid).savedAt > first.savedAt, "savedAt advances")
		g:expectNoErrors()
	end)

	t.test("BindToClose saves all eight players inside the 30 s limit", function(g)
		local players = {}
		for i = 1, 8 do
			local p = g:join({ userId = 4500 + i })
			local ok, res = g:command(p, "Herd.BuyCalf", { offerId = L.firstOffer(g, p) })
			t.ok(ok, "player " .. i .. " buys a calf: " .. tostring(res))
			table.insert(players, p)
		end
		g:advance(2)
		local herds = {}
		for i, p in ipairs(players) do
			herds[i] = L.cowIdentity(g:serverState(p))
		end
		local t0 = g.world:now()
		local finished = g:shutdown()
		local took = g.world:now() - t0
		t.ok(finished, "BindToClose finished (took " .. string.format("%.1f", took) .. " s)")
		t.ok(took < 30, "inside the 30 s limit")
		for i = 1, 8 do
			local s = g:saved(4500 + i)
			t.ok(s ~= nil and s.data ~= nil, "player " .. i .. " saved")
			t.ok(s.session == nil, "player " .. i .. " lock released")
			t.eq(L.cowIdentity(s.data), herds[i], "player " .. i .. " herd saved")
		end
		g:expectNoErrors()
	end)

	t.test("two servers: joining B while A holds the session is refused with a message, nothing duplicated", function(g, tt)
		local storage = {}
		local A = t.world({ storage = storage, jobId = "server-A" })
		local B = t.world({ storage = storage, jobId = "server-B" })
		local pA = A:join({ userId = 4301 })
		A:command(pA, "Herd.BuyCalf", { offerId = L.firstOffer(A, pA) })
		local herdA = L.cowIdentity(A:serverState(pA))
		local lockBefore = A:saved(4301).session

		B:join({ userId = 4301, wait = false })
		local kicked = L.stepAll({ A, B }, function()
			return B.world.kicked[4301] ~= nil
		end, 60)
		t.ok(kicked, "server B refuses the second session")
		local msg = tostring(B.world.kicked[4301])
		t.ok(string.find(msg, "another server", 1, true) ~= nil, "the player is told why: " .. msg)
		t.eq(A:saved(4301).session and A:saved(4301).session.id, lockBefore and lockBefore.id, "A still owns the lock")
		t.ok(A:serverState(pA) ~= nil and A.world.kicked[4301] == nil, "A's session keeps running")
		t.eq(L.cowIdentity(A:serverState(pA)), herdA, "A's herd is untouched")

		-- the player leaves A; B can now load A's progress
		A:leave(pA)
		L.stepAll({ A, B }, function()
			local s = A:saved(4301)
			return s and s.session == nil
		end, 20)
		local pB = B:join({ userId = 4301 })
		t.eq(L.cowIdentity(B:serverState(pB)), herdA, "B loads exactly A's herd")
		A:expectNoErrors()
		B:expectNoErrors()
	end)

	t.test("two servers: leave A and join B at once (teleport) waits for A's final save, no lost progress", function(g)
		local storage = {}
		local A = t.world({ storage = storage, jobId = "server-A" })
		local B = t.world({ storage = storage, jobId = "server-B" })
		local pA = A:join({ userId = 4302 })
		A:command(pA, "Herd.BuyCalf", { offerId = L.firstOffer(A, pA) })
		A:advance(2)
		local herdA = L.cowIdentity(A:serverState(pA))
		A:leave(pA)
		local pB = B:join({ userId = 4302, wait = false })
		local ready = L.stepAll({ A, B }, function()
			return B:isReady(pB)
		end, 45)
		t.ok(ready, "B gets the player in once A released (kicked: " .. tostring(B.world.kicked[4302]) .. ")")
		t.eq(L.cowIdentity(B:serverState(pB)), herdA, "B has the calf bought on A")
		t.eq(#L.cowIds(B:serverState(pB)), 1, "exactly one cow, no duplication")
		A:expectNoErrors()
		B:expectNoErrors()
	end)

	t.test("two servers: B takes over a stale lock; A's next save is refused, A stops without overwriting B", function(g)
		local storage = {}
		local A = t.world({ storage = storage, jobId = "server-A" })
		local B = t.world({ storage = storage, jobId = "server-B" })
		local uid = 4303
		local pA = A:join({ userId = uid })
		A:command(pA, "Herd.BuyCalf", { offerId = L.firstOffer(A, pA) })
		A:inServer(function()
			return L.GS(A).saveNow(pA)
		end)
		local herdA = L.cowIdentity(A:serverState(pA))
		-- A's server froze long enough for its lock to go stale (no write for > 300 s)
		local rec = A:saved(uid)
		rec.session.at = rec.session.at - 400
		A.world.datastore:set(L.STORE, L.key(uid), rec)
		local pB = B:join({ userId = uid, wait = false })
		local ok = L.stepAll({ A, B }, function()
			return B:isReady(pB)
		end, 40)
		t.ok(ok, "B takes the stale session over")
		t.eq(L.cowIdentity(B:serverState(pB)), herdA, "B continues from A's last save")
		local bSession = B:saved(uid).session
		t.ok(bSession ~= nil and bSession.id ~= rec.session.id, "the lock now belongs to B")
		-- A keeps playing, then saves (its autosave): refused, A must stop without writing
		A:command(pA, "Herd.BuyCalf", { offerId = L.firstOffer(A, pA) })
		local saved = A:inServer(function()
			return L.GS(A).saveNow(pA)
		end)
		t.eq(saved, false, "A's save is refused")
		local kicked = L.stepAll({ A, B }, function()
			return A.world.kicked[uid] ~= nil
		end, 10)
		t.ok(kicked, "A tells the player and stops the session")
		t.ok(string.find(tostring(A.world.kicked[uid]), "another server", 1, true) ~= nil, "message: " .. tostring(A.world.kicked[uid]))
		L.stepAll({ A, B }, function()
			return false
		end, 3)
		local now = B:saved(uid)
		t.eq(now.session and now.session.id, bSession.id, "B still owns the lock")
		t.eq(L.cowIdentity(now.data), herdA, "the store holds B's ranch: A's later calf was not written over it")
		t.ok(B:serverState(pB) ~= nil and B.world.kicked[uid] == nil, "B's session is unaffected")
		A:expectNoErrors()
		B:expectNoErrors()
	end)

	t.test("BindToClose while a player is still loading unlocks without writing", function(g)
		local uid = 4510
		local seeded = L.seedSave(g, uid, function(s)
			s.wallet.yen = 4321
		end)
		g:failDataStore(3, "502: API Services rejected request with error. HTTP 500 (Internal Server Error)")
		g:join({ userId = uid, wait = false })
		g:advance(0.3)
		t.ok(g:shutdown(), "BindToClose finished")
		local s = g:saved(uid)
		t.ok(s.session == nil, "the lock is released")
		t.eq(s.data, seeded.data, "the save is untouched")
		g:expectNoErrors()
	end)

	t.test("BindToClose right after purchases (write cooldown) and with flaky writes still saves all eight", function(g)
		local players = {}
		for i = 1, 8 do
			local p = g:join({ userId = 4520 + i })
			g:command(p, "Herd.BuyCalf", { offerId = L.firstOffer(g, p) })
			table.insert(players, p)
		end
		-- every ranch was just written (as after a purchase): each release must wait out the 6 s key cooldown
		for _, p in ipairs(players) do
			g:inServer(function()
				return L.GS(g).saveNow(p)
			end)
		end
		local herds = {}
		for i, p in ipairs(players) do
			herds[i] = L.cowIdentity(g:serverState(p))
		end
		g:failDataStore(4)
		local t0 = g.world:now()
		t.ok(g:shutdown(), "BindToClose finished in " .. string.format("%.1f", g.world:now() - t0) .. " s")
		for i = 1, 8 do
			local s = g:saved(4520 + i)
			t.ok(s.session == nil, "player " .. i .. " released")
			t.eq(L.cowIdentity(s.data), herds[i], "player " .. i .. " saved")
		end
		g:expectNoErrors()
	end)

	t.test("DataStore: transient read failures at join are retried, the player gets in", function(g)
		L.seedSave(g, 4401, function(s)
			s.wallet.yen = 12345
		end)
		g:failDataStore(2)
		local p = g:join({ userId = 4401 })
		local _, errs = L.storeCalls(g, 4401)
		t.ok(errs >= 2, "the failures happened (" .. errs .. ")")
		t.near(g:serverState(p).wallet.yen, 12345, 200)
		t.ok(g.world.kicked[4401] == nil, "not kicked")
		g:expectNoErrors()
	end)

	t.test("DataStore: a long outage at join kicks politely, overwrites nothing, the server stays up", function(g)
		local other = g:join({ userId = 4400 })
		local seeded = L.seedSave(g, 4402, function(s)
			s.wallet.yen = 777777
		end)
		g:failDataStoreWhen(function(_method, _store, key)
			if key == L.key(4402) then
				return "502: API Services rejected request with error. HTTP 500 (Internal Server Error)"
			end
			return nil
		end)
		g:join({ userId = 4402, wait = false })
		g:expectWait(function()
			return g.world.kicked[4402] ~= nil
		end, 90, "the player is told saving is down")
		local msg = tostring(g.world.kicked[4402])
		t.ok(string.find(msg, "StoreUnavailable", 1, true) ~= nil or string.find(msg, "saving", 1, true) ~= nil, "message: " .. msg)
		g:failDataStoreWhen(nil)
		t.eq(g:saved(4402), seeded, "the good save is untouched")
		-- the server is fine: the other player still plays
		local ok = g:command(other, "Herd.BuyCalf", { offerId = L.firstOffer(g, other) })
		t.ok(ok, "another player's command still works")
		g:expectNoErrors()
	end)

	t.test("DataStore: autosave failures warn the player, never overwrite the good save, and recover", function(g)
		local uid = 4403
		local seeded = L.seedSave(g, uid, function(s)
			s.wallet.yen = 50000
		end)
		local p = g:join({ userId = uid })
		g:command(p, "Herd.BuyCalf", { offerId = L.firstOffer(g, p) })
		local failing = true
		g:failDataStoreWhen(function(method, _store, key)
			if failing and key == L.key(uid) and method == "UpdateAsync" then
				return "502: API Services rejected request with error. HTTP 500 (Internal Server Error)"
			end
			return nil
		end)
		g:expectWait(function()
			return g:findByText(p, "Trouble saving") ~= nil
		end, 200, "the player sees the 'Trouble saving' notice after two failed autosaves")
		local mid = g:saved(uid)
		t.eq(mid.data, seeded.data, "the good save was not overwritten while failing")
		failing = false
		g:expectWait(function()
			local s = g:saved(uid)
			return s.data and next(s.data.herd.cows) ~= nil
		end, 60, "the next autosave succeeds")
		g:expectWait(function()
			return g:findByText(p, "Trouble saving") == nil
		end, 5, "the notice clears after a successful save")
		t.ok(g.world.kicked[uid] == nil, "not kicked")
		g:expectNoErrors()
	end)

	t.test("DataStore: a short outage while leaving is retried, the final save lands", function(g)
		local uid = 4404
		L.seedSave(g, uid)
		local p = g:join({ userId = uid })
		g:command(p, "Herd.BuyCalf", { offerId = L.firstOffer(g, p) })
		g:advance(1)
		local herd = L.cowIdentity(g:serverState(p))
		g:failDataStore(2)
		g:leave(p)
		g:expectWait(function()
			local s = g:saved(uid)
			return s and s.session == nil
		end, 40, "release retried until written")
		t.eq(L.cowIdentity(g:saved(uid).data), herd, "the calf is in the final save")
		g:expectNoErrors()
	end)

	t.test("a save written by a newer schema is refused with a message and never overwritten", function(g)
		local uid = 4405
		local seeded = L.seedSave(g, uid, function(s)
			s.wallet.yen = 999
		end, { schema = 99 })
		g:join({ userId = uid, wait = false })
		g:expectWait(function()
			return g.world.kicked[uid] ~= nil
		end, 30, "the player is told")
		local msg = tostring(g.world.kicked[uid])
		t.ok(string.find(msg, "newer version", 1, true) ~= nil, "message: " .. msg)
		g:advance(5)
		t.eq(g:saved(uid), seeded, "the newer save is byte-for-byte untouched")
		g:expectNoErrors()
	end)

	t.test("a ranch whose state version is newer than this build is refused and never overwritten", function(g)
		local uid = 4407
		local seeded = L.seedSave(g, uid, function(s)
			s.wallet.yen = 31337
			s.v = 2 -- written by the next release (Migrations.CURRENT + 1)
		end)
		t.eq(seeded.data.v, 2, "seeded a v2 ranch")
		local p = g:join({ userId = uid, wait = false })
		g:waitFor(function()
			return g.world.kicked[uid] ~= nil or g:isReady(p)
		end, 30)
		local msg = tostring(g.world.kicked[uid])
		t.ok(string.find(msg, "newer version", 1, true) ~= nil, "the player is told (kick: " .. msg .. ")")
		g:advance(5)
		if g.world.kicked[uid] == nil then
			g:leave(p)
			g:advance(10)
		end
		local now = g:saved(uid)
		t.eq(now.data, seeded.data, "the newer ranch is untouched")
		t.ok(now.session == nil, "and unlocked")
		g:expectNoErrors()
	end)

	t.test("an unreadable save is refused with a message and preserved", function(g)
		local uid = 4406
		g.world.datastore:set(L.STORE, L.key(uid), "this is not a ranch")
		g:join({ userId = uid, wait = false })
		g:expectWait(function()
			return g.world.kicked[uid] ~= nil
		end, 30, "the player is told")
		local msg = tostring(g.world.kicked[uid])
		t.ok(string.find(msg, "Corrupt", 1, true) ~= nil, "message: " .. msg)
		local main = g:saved(uid)
		local kept = g.world.datastore:get(L.STORE, L.key(uid) .. "_corrupt")
		t.ok(main == "this is not a ranch" or (kept and kept.raw == "this is not a ranch"), "the raw value is preserved")
		g:expectNoErrors()
	end)
end
