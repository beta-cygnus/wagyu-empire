--!strict
-- RT4 red team, lens "Saves": hostile, broken, old and newer saves.
--
-- A save can be anything: an old version, half-written, edited by an exploiter or corrupted. Whatever is
-- loaded, sim:prepare must not crash, must repair to a state in which a full step and every command work,
-- and must not turn garbage into wealth. This file holds the baseline, schema version rules, Validate.sanitize
-- on values a remote could deliver, a systematic table of hostile command arguments against loaded saves,
-- corrupted reward ledgers, out-of-range values and hand-made impossible combinations.
-- The mutation fuzzer (stage saves mutated deterministically, then load, online play, command battery, reload)
-- lives in RT_SavesFuzzFresh / Early / Mid / Late / Legacy (RTM round D split: run `RT_SavesFuzz` for all of
-- them); the shared bot, stage saves, exercise and mutation engine are in RT_SavesKit.luau.
-- The game is driven only through the client command entry point and persisted state.
local K = require("./RT_SavesKit")
local TestKit = K.TestKit
local Helpers = K.Helpers
local Util = K.Util
local Rng = K.Rng
local Validate = K.Validate
local Migrations = K.Migrations
local Balance = K.Balance
local YEN_MAX = K.YEN_MAX
local DEBUG = K.DEBUG
local SIM = K.SIM
local HUGE = K.HUGE
local finite = K.finite
local keysOf = K.keysOf
local firstKey = K.firstKey
local rawCopy = K.rawCopy
local firstNonFinite = K.firstNonFinite
local stat = K.stat
local buildStages = K.buildStages
local stageNamed = K.stageNamed
local stripForCompare = K.stripForCompare
local exercise = K.exercise
local baseline = K.baseline
local deepNest = K.deepNest
local mutate = K.mutate
local load = K.load
local hostileCmd = K.hostileCmd
local claimAll = K.claimAll
local _ = finite

-- ===========================================================================================================

return function(T: TestKit.T)
	T.describe("RT4 saves: baseline", function()
		T.it("every stage save loads, plays and survives the command battery unmutated", function()
			for _, stage in buildStages() do
				local b = baseline(stage)
				if b.fail then
					error(stage.name .. ": " .. b.fail, 0)
				end
				if DEBUG then
					local s = stage.save
					print(string.format("DBG %s cows=%d yen=%.0f load=%.0f earned=%.0f battery=%.0f fac=%d lots=%d research=%d contracts=%d straws=%d size=%d", stage.name, #keysOf(s.herd.cows), s.wallet.yen, b.yenLoad, b.earned, b.battery, #keysOf(s.facilities.levels), #keysOf(s.inventory and s.inventory.lots), #keysOf(s.research and s.research.done), #keysOf(s.contracts and s.contracts.active), #keysOf(s.breeding and s.breeding.straws), Validate.jsonSize(s)))
				end
			end
			-- the late save really is populated, so the fuzzer reaches every slice
			local late = stageNamed("late").save
			T.expect(next(late.herd.cows) ~= nil).toBe(true)
			T.expect(next(late.facilities.levels) ~= nil).toBe(true)
		end)
	end)

	-- RT4 saves: fuzzer -> RT_SavesFuzzFresh / Early / Mid / Late / Legacy (RTM round D split)

	-- ---------------------------------------------------------------------------------------- schema rules
	T.describe("RT4 saves: schema version", function()
		T.it("an unversioned save that has a meta table migrates to CURRENT and keeps its ranch", function()
			local save = rawCopy(stageNamed("mid").save)
			save.v = nil
			local cows = #keysOf(save.herd.cows)
			local st = load(save)
			T.expect(st.v).toBe(Migrations.CURRENT)
			T.expect(#keysOf(st.herd.cows)).toBe(cows)
			T.expect(#SIM:takeErrors(st)).toBe(0)
		end)

		T.it("a v = 0 save migrates and keeps its wallet", function()
			local save = rawCopy(stageNamed("late").save)
			save.v = 0
			local yen = save.wallet.yen
			local st = load(save)
			T.expect(st.v).toBe(Migrations.CURRENT)
			T.expect(st.wallet.yen).toBe(yen)
		end)

		T.it("a save written by a newer build is refused by prepare without being changed", function()
			-- the server saves whatever prepare leaves in the table, so a newer save must come back untouched
			-- (or prepare must throw); DataService only checks its envelope schema, not state.v
			local save = rawCopy(stageNamed("late").save)
			save.v = Migrations.CURRENT + 1
			save.herd.futureField = { kept = true }
			for _, id in keysOf(save.herd.cows) do
				save.herd.cows[id].feedId = "future_feed" -- a feed this build does not know yet
				break
			end
			local original = Util.deepCopy(save)
			local threw = not pcall(SIM.prepare, SIM, save, original.meta.lastSeen + 60)
			if not threw then
				T.expect(save.v).toBe(Migrations.CURRENT + 1)
				local same = Util.deepEqual(save, original)
				if not same then
					local cowId = keysOf(original.herd.cows)[1]
					error(string.format("prepare rewrote a newer save in place (cow %s feedId %s -> %s, logins %s -> %s)", tostring(cowId), tostring(original.herd.cows[cowId].feedId), tostring(save.herd.cows[cowId] and save.herd.cows[cowId].feedId), tostring(original.stats.logins), tostring(save.stats.logins)), 0)
				end
			end
		end)

		T.it("a corrupted version field does not silently wipe an existing ranch", function()
			for _, bad in { "1", 1.5, -1, 0 / 0, true } do
				local save = rawCopy(stageNamed("late").save)
				save.v = bad
				local cows = #keysOf(save.herd.cows)
				local yen = save.wallet.yen
				local okP = pcall(SIM.prepare, SIM, save, save.meta.lastSeen + 60)
				if okP then
					-- either refused (threw) or repaired; replacing a 22-cow, 2-billion-yen ranch with a fresh one is neither
					if #keysOf(save.herd.cows) ~= cows or save.wallet.yen ~= yen then
						error(string.format("v = %s: the ranch was replaced by a fresh state (cows %d -> %d, yen %.0f -> %.0f)", tostring(bad), cows, #keysOf(save.herd.cows), yen, save.wallet.yen), 0)
					end
				end
			end
		end)

		T.it("garbage that is not a ranch (no meta, not a table) yields a playable fresh state", function()
			for _, junk in { "hello", 42, true, {}, { herd = "x" }, { v = 1 } } do
				local st = if type(junk) == "table" then rawCopy(junk) else junk
				local okP, res = pcall(SIM.prepare, SIM, st, Helpers.DEFAULT_NOW)
				T.expect(okP).toBe(true)
				T.expect(type(res)).toBe("table")
				-- a fresh ranch, or (for a bare {v = 1}) an empty wallet with the free starter calf: never a dead end
				T.expect(res.wallet.yen == Balance.START_YEN or (res.wallet.yen == 0 and res.derived.herd.starterFree == true)).toBe(true)
				T.expect(#SIM:takeErrors(res)).toBe(0)
				SIM:step(res, 60, Helpers.DEFAULT_NOW + 60)
				T.expect(#SIM:takeErrors(res)).toBe(0)
			end
		end)

		T.it("a save with lastSeen in the future or garbage clocks loads and steps", function()
			for _, ls in { 1e15, -5, 0 / 0, "yesterday" } do
				local save = rawCopy(stageNamed("mid").save)
				save.meta.lastSeen = ls
				save.meta.createdAt = ls
				local st = rawCopy(save)
				SIM:prepare(st, Helpers.DEFAULT_NOW + 5000)
				SIM:catchUp(st, Helpers.DEFAULT_NOW + 5100)
				SIM:step(st, 60, Helpers.DEFAULT_NOW + 5160)
				T.expect(#SIM:takeErrors(st)).toBe(0)
				T.expect(firstNonFinite(st, "", 0, {})).toBeNil()
			end
		end)
	end)

	-- ---------------------------------------------------------------------------------------- Validate.sanitize
	T.describe("RT4 saves: Validate.sanitize on remote-deliverable values", function()
		T.it("non-finite numbers become 0 and the result passes Validate.check", function()
			local v = { a = 0 / 0, b = HUGE, c = -HUGE, d = { e = { 0 / 0, 1, 2 } }, f = 1e308, g = -1e308 }
			local n = Validate.sanitize(v)
			T.expect(n).toBe(4)
			T.expect(v.a).toBe(0)
			T.expect(v.d.e[1]).toBe(0)
			T.expect(v.f).toBe(1e308)
			T.expect((Validate.check(v))).toBe(true)
		end)

		T.it("cycles and self references are cut without throwing", function()
			local v: any = { a = {} }
			v.a.back = v
			v.self = v
			v.a.loop = v.a
			local ok = pcall(Validate.sanitize, v)
			T.expect(ok).toBe(true)
			T.expect((Validate.check(v))).toBe(true)
			T.expect(pcall(Util.deepCopy, v)).toBe(true)
		end)

		T.it("nesting beyond the depth limit is cut, also 5000 levels deep", function()
			local v = { deep = deepNest(5000) }
			local ok = pcall(Validate.sanitize, v)
			T.expect(ok).toBe(true)
			T.expect((Validate.check(v))).toBe(true)
		end)

		T.it("bad keys (with '/', fractional, non-finite, boolean, table) are dropped", function()
			local v: any = { ["a/b"] = 1, [1.5] = 2, [true] = 3, [{}] = 4, ok = 5 }
			v[0 / 0 == 0 / 0 and 1 or HUGE] = 6
			Validate.sanitize(v)
			T.expect(v.ok).toBe(5)
			T.expect(v["a/b"]).toBeNil()
			T.expect(v[1.5]).toBeNil()
			T.expect(v[true]).toBeNil()
			T.expect(v[HUGE]).toBeNil()
		end)

		T.it("functions, threads and metatables do not survive or run", function()
			local called = false
			local mt = setmetatable({}, {
				__index = function()
					called = true
					error("metamethod ran")
				end,
			})
			local v: any = { f = function() end, co = coroutine.create(function() end), m = mt, keep = "x" }
			local ok = pcall(Validate.sanitize, v)
			T.expect(ok).toBe(true)
			T.expect(v.f).toBeNil()
			T.expect(v.co).toBeNil()
			T.expect(v.keep).toBe("x")
			T.expect(called).toBe(false)
		end)

		T.it("huge strings and wide arrays are tolerated", function()
			local wide = table.create(100000, 1)
			local v = { s = string.rep("x", 1000000), arr = wide }
			T.expect(Validate.sanitize(v)).toBe(0)
			T.expect(Validate.jsonSize(v)).toBeGreaterThan(1000000)
		end)

		T.it("a sanitized hostile save still loads through prepare", function()
			local save: any = rawCopy(stageNamed("early").save)
			save.herd.cows.c_cycle = { id = "c_cycle" }
			save.herd.cows.c_cycle.self = save.herd.cows.c_cycle
			save.wallet.fn = function() end
			save.market.sat = { auction = { load = 0 / 0, t = HUGE } }
			local ok = pcall(SIM.prepare, SIM, save, save.meta.lastSeen + 60)
			T.expect(ok).toBe(true)
			T.expect(#SIM:takeErrors(save)).toBe(0)
			T.expect(pcall(Util.deepCopy, save)).toBe(true)
			SIM:step(save, 600, save.meta.lastSeen + 660)
			T.expect(#SIM:takeErrors(save)).toBe(0)
		end)
	end)

	-- ---------------------------------------------------------------------------------------- hostile args
	T.describe("RT4 saves: every client command on loaded saves with hostile arguments", function()
		local FIELDS = {
			"offerId", "cowId", "feedId", "actionId", "keep", "all", "facilityId", "roleId", "techId", "damId",
			"lotId", "jobId", "nurseryId", "milestoneId", "cutId", "quality", "kg", "rackId", "contractId", "line",
			"questId", "slot", "id", "giftId", "key", "value", "perkId", "confirm", "enabled", "minQuality",
			"holdForEvent", "minBms", "on", "keepReserved", "boostId", "seconds",
		}
		local function filled(v: any): any
			local t = {}
			for _, f in FIELDS do
				t[f] = v
			end
			return t
		end
		local BIG = string.rep("A", 200000)
		local HOSTILE: { any } = {
			nil, true, 42, "str", 0 / 0, HUGE, -HUGE, -1, 0, 0.5, 1e308, BIG, {}, { 1, 2, 3 },
			filled(0 / 0), filled(HUGE), filled(-HUGE), filled(-1), filled(0), filled(0.5), filled(1e308),
			filled(2 ^ 53), filled("ghost"), filled(BIG), filled({}), filled(true), filled("c1"), filled("../x/y"),
		}
		local systems = {}
		for _, sys in SIM.systems do
			if type(sys.commands) == "table" and next(sys.commands) ~= nil then
				table.insert(systems, sys)
			end
		end
		for _, sys in systems do
			T.it(sys.name .. ": no internal error, wallet in range, state finite, failures change nothing", function()
				for _, stageName in { "early", "late" } do
					local st = load(stageNamed(stageName).save)
					local now = st.meta.lastSeen + 1
					for _, cmd in keysOf(sys.commands) do
						local name = sys.name .. "." .. cmd
						for i = 1, #HOSTILE + 1 do
							local args = HOSTILE[i] -- index #HOSTILE + 1 = nil args
							local before = Util.deepCopy(st)
							local okCall, ok, code = pcall(SIM.command, SIM, st, name, args, now)
							if not okCall then
								error(string.format("%s %s arg #%d escaped the kernel: %s", stageName, name, i, tostring(ok)), 0)
							end
							if not ok then
								if code == "Internal" then
									local errs = SIM:takeErrors(st)
									error(string.format("%s %s arg #%d -> Internal: %s", stageName, name, i, tostring(errs[#errs])), 0)
								end
								if not Util.deepEqual(before, st) then
									error(string.format("%s %s arg #%d failed (%s) but changed the state", stageName, name, i, tostring(code)), 0)
								end
							end
							if not finite(st.wallet.yen) or st.wallet.yen < 0 or st.wallet.yen > YEN_MAX then
								error(string.format("%s %s arg #%d wallet %s", stageName, name, i, tostring(st.wallet.yen)), 0)
							end
						end
					end
					local bad = firstNonFinite(st, "", 0, {})
					if bad then
						error(stageName .. ": non-finite value after hostile commands: " .. bad, 0)
					end
					SIM:step(st, 30, now + 30)
					local errs = SIM:takeErrors(st)
					if #errs > 0 then
						error(stageName .. ": step after hostile commands: " .. errs[1], 0)
					end
				end
			end)
		end

		T.it("args with throwing metatables or cycles never escape the kernel and leave the state unchanged", function()
			local st = load(stageNamed("late").save)
			local now = st.meta.lastSeen + 1
			local trap = setmetatable({}, {
				__index = function()
					error("trap")
				end,
			})
			local cyc: any = { cowId = "c1" }
			cyc.self = cyc
			for _, sys in systems do
				for _, cmd in keysOf(sys.commands) do
					for _, args in { trap, cyc } do
						local before = Util.deepCopy(st)
						local okCall, ok = pcall(SIM.command, SIM, st, sys.name .. "." .. cmd, args, now)
						T.expect(okCall).toBe(true)
						if not ok then
							T.expect(Util.deepEqual(before, st)).toBe(true)
						end
					end
				end
			end
			SIM:takeErrors(st)
		end)

		T.it("server-only commands are refused to a client whatever the args", function()
			local st = load(stageNamed("late").save)
			for _, sys in SIM.systems do
				if type(sys.serverCommands) == "table" then
					for _, cmd in keysOf(sys.serverCommands) do
						local ok, code = SIM:command(st, sys.name .. "." .. cmd, { boostId = "growth", seconds = 1e9, productId = "x" }, st.meta.lastSeen + 1)
						T.expect(ok).toBe(false)
						T.expect(code).toBe("Forbidden")
					end
				end
			end
		end)
	end)

	-- ---------------------------------------------------------------------------------------- reward ledgers
	T.describe("RT4 saves: corrupted claim ledgers never pay a reward twice", function()
		local LEDGER: any = nil
		local function ledgerSave(): any
			if LEDGER == nil then
				local st = load(stageNamed("mid").save)
				claimAll(st, st.meta.lastSeen + 1)
				SIM:touch(st, st.meta.lastSeen + 1)
				LEDGER = Util.deepCopy(st)
			end
			return LEDGER
		end
		local function regain(mutator: (any) -> ()): (number, number)
			local base = load(ledgerSave())
			local g0 = claimAll(base, base.meta.lastSeen + 1)
			local m = rawCopy(ledgerSave())
			mutator(m)
			local st = load(m)
			local g1 = claimAll(st, st.meta.lastSeen + 1)
			return g1, g0
		end
		local function expectNoRegain(mutator: (any) -> (), what: string)
			local g1, g0 = regain(mutator)
			if g1 > g0 + 1 then
				error(string.format("%s: rewards worth %.0f yen became claimable again (unmutated save: %.0f)", what, g1, g0), 0)
			end
		end

		T.it("the ledger fixture has claimed tutorial steps, achievements and a login reward", function()
			local s = ledgerSave()
			T.expect(s.quests.lines.tutorial.idx).toBeGreaterThan(3)
			T.expect(next(s.achievements.claimed) ~= nil).toBe(true)
			T.expect(s.daily.login.lastClaimDay).toBeGreaterThanOrEqual(0)
			-- RTM round H: every ledger a test below corrupts must hold at least one claim, or that test attacks
			-- nothing (the playtime ledger was empty until claimAll iterated DailyRewards.playtime.list)
			local gifts = 0
			for _, v in s.daily.playtime.claimed do
				if v == true then
					gifts += 1
				end
			end
			T.expect(gifts).toBeGreaterThan(0)
			local dailies = 0
			for _, slot in s.quests.daily.slots do
				if slot.claimed == true then
					dailies += 1
				end
			end
			T.expect(dailies).toBeGreaterThan(0)
			T.expect(next(s.collection.claimed) ~= nil).toBe(true)
		end)

		T.it("tutorial progress deleted (half-written save)", function()
			expectNoRegain(function(m)
				m.quests.lines.tutorial = nil
			end, "quests.lines.tutorial deleted")
		end)

		T.it("tutorial index corrupted (NaN / string / fraction)", function()
			for _, bad in { 0 / 0, "7", 2.5 } do
				expectNoRegain(function(m)
					m.quests.lines.tutorial.idx = bad
				end, "quests.lines.tutorial.idx = " .. tostring(bad))
			end
		end)

		T.it("achievement claim counts corrupted", function()
			for _, bad in { 0 / 0, "1", -1, 0.5 } do
				expectNoRegain(function(m)
					for _, id in keysOf(m.achievements.claimed) do
						m.achievements.claimed[id] = bad
					end
				end, "achievements.claimed[*] = " .. tostring(bad))
			end
			expectNoRegain(function(m)
				m.achievements.claimed = "garbage"
			end, "achievements.claimed = string")
		end)

		T.it("login calendar corrupted", function()
			for _, bad in { 0 / 0, "x", -1 } do
				expectNoRegain(function(m)
					m.daily.login.lastClaimDay = bad
				end, "daily.login.lastClaimDay = " .. tostring(bad))
			end
		end)

		T.it("playtime gift ledger corrupted", function()
			expectNoRegain(function(m)
				m.daily.playtime.claimed = "garbage"
			end, "daily.playtime.claimed = string")
		end)

		T.it("daily quest slots corrupted", function()
			expectNoRegain(function(m)
				for _, k in keysOf(m.quests.daily.slots) do
					m.quests.daily.slots[k].claimed = "yes"
					m.quests.daily.slots[k].target = 0
				end
				m.quests.daily.bonusClaimed = 1
			end, "quests.daily.slots claimed/target garbage")
		end)

		T.it("collection milestone ledger corrupted", function()
			expectNoRegain(function(m)
				for _, id in keysOf(m.collection.claimed) do
					m.collection.claimed[id] = 1
				end
			end, "collection.claimed[*] = 1")
		end)
	end)

	-- ---------------------------------------------------------------------------------------- garbage -> wealth
	T.describe("RT4 saves: out-of-range values are not turned into wealth", function()
		T.it("an absurd income average (incomeEma 1e12 on a small ranch) is bounded by lifetime earnings at load", function()
			local save = rawCopy(stageNamed("early").save)
			save.wallet.incomeEma = 1e12
			-- the player comes back the next day, so the login reward (minutes of income) is claimable
			local nextDay = save.meta.lastSeen + 86400
			local st = load(save, nextDay)
			local life = stat(st, "yen.earned")
			if st.wallet.incomeEma > life + 1 then
				local before = st.wallet.yen
				local ok = SIM:command(st, "Daily.Claim", {}, nextDay)
				error(string.format("incomeEma %.0f kept although lifetime earnings are %.0f; Daily.Claim ok=%s paid %.0f yen", st.wallet.incomeEma, life, tostring(ok), st.wallet.yen - before), 0)
			end
		end)

		T.it("cold storage never holds more than its capacity after load (lot of 1e9 kg)", function()
			local save = rawCopy(stageNamed("late").save)
			save.inventory.lots["chuck:3"] = 1e9
			local st = load(save)
			local Inventory = SIM:getSystem("Inventory") :: any
			local total, cap = Inventory.totalKg(st), Inventory.capacityKg(st)
			if total > cap + 1 then
				local before = st.wallet.yen
				SIM:command(st, "Processing.SellCuts", { cutId = "chuck", quality = 3 }, st.meta.lastSeen + 1)
				error(string.format("inventory %.0f kg > capacity %.0f kg after load; selling the lot paid %.0f yen", total, cap, st.wallet.yen - before), 0)
			end
		end)

		T.it("butchery output waiting for storage is bounded after load (output of 1e9 kg)", function()
			local save = rawCopy(stageNamed("late").save)
			save.processing.output["ribeye:4"] = 1e9
			local st = load(save)
			local Processing = SIM:getSystem("Processing") :: any
			local kg = Processing.outputKg(st)
			if kg > 3000 then
				local before = st.wallet.yen
				SIM:command(st, "Processing.SellOutput", {}, st.meta.lastSeen + 1)
				error(string.format("output %.0f kg kept after load (queue refuses at 2,000 kg); SellOutput paid %.0f yen", kg, st.wallet.yen - before), 0)
			end
		end)

		T.it("a butchery job with absurd yields does not mint meat (yields of 1e9 kg)", function()
			local save = rawCopy(stageNamed("late").save)
			local Inventory = require("../../src/shared/Core/Systems/Inventory")
			local jobId = firstKey(save.processing.jobs)
			if jobId == nil then
				-- forge one from a finished cow of the save so the test is independent of timing
				jobId = "pj_rt4"
				save.processing.jobs[jobId] = { id = jobId, seq = 999, cow = { id = "cx", name = "X", breedId = "mizuho_black", stars = 1, sex = "F", gen = 0 }, label = "B3", quality = 3, bms = 4, carcassKg = 250, work = 60, progress = 0, started = true, yields = {}, kg = 250, auto = false }
			end
			save.processing.jobs[jobId].yields = { chuck = 1e9 }
			local st = load(save)
			local yen0 = st.wallet.yen
			SIM:step(st, 600, st.meta.lastSeen + 600)
			local stockKg = Inventory.totalKg(st) + (SIM:getSystem("Processing") :: any).outputKg(st)
			SIM:command(st, "Processing.SellOutput", {}, st.meta.lastSeen + 1)
			SIM:command(st, "Processing.SellAll", { keepReserved = false }, st.meta.lastSeen + 1)
			if stockKg > 20000 then
				error(string.format("a job with yields 1e9 kg produced %.0f kg of stock; selling paid %.0f yen", stockKg, st.wallet.yen - yen0), 0)
			end
		end)

		T.it("a contract with a corrupted base payout (1e12) does not pay it", function()
			local save = rawCopy(stageNamed("late").save)
			local cid = firstKey(save.contracts.active) or firstKey(save.contracts.offers)
			T.expect(cid ~= nil).toBe(true)
			local c = save.contracts.active[cid] or save.contracts.offers[cid]
			save.contracts.offers[cid] = nil
			c.yen = 1e12
			c.lines = { { cutId = "chuck", minQuality = 1, kg = 1, delivered = 0 } }
			c.remaining = 600
			save.contracts.active[cid] = c
			save.inventory.lots["chuck:3"] = 5
			local st = load(save)
			local before = st.wallet.yen
			SIM:command(st, "Contracts.Deliver", { contractId = cid }, st.meta.lastSeen + 1)
			local paid = st.wallet.yen - before
			-- one kilogram of chuck is worth a few hundred yen wholesale; contracts pay ~x1.6-2.5 plus streak
			if paid > 1e6 then
				error(string.format("delivering 1 kg of chuck paid %.0f yen (stored contract.yen = 1e12 trusted)", paid), 0)
			end
		end)

		T.it("a queued research item with a corrupted 'paid' (1e12) does not refund more than its cost", function()
			local save = rawCopy(stageNamed("late").save)
			local ResearchTree = SIM.config.ResearchTree
			local item = save.research.queue[1]
			if item == nil then
				for _, tech in ResearchTree.list do
					if not save.research.done[tech.id] then
						item = { id = tech.id, progress = 0, paid = 0 }
						save.research.queue = { item }
						break
					end
				end
			end
			item.progress = 0
			local cost = ResearchTree.byId[item.id].cost
			-- RTM round D: Research.Cancel also cancels (and refunds) every queued tech that depends on this one,
			-- so the bound is a control: the same save with this item honestly paid in full (paid = cost, the
			-- only amount Start ever charges). A forged 'paid' may never refund more than that.
			local function cancelRefund(paid: number): (number, any, any)
				item.paid = paid
				local st = load(save)
				local before = st.wallet.yen
				local ok, res = SIM:command(st, "Research.Cancel", { techId = item.id }, st.meta.lastSeen + 1)
				return st.wallet.yen - before, ok, res
			end
			local honest, okH = cancelRefund(cost)
			T.expect(okH).toBe(true)
			local refund, ok, res = cancelRefund(1e12)
			if refund > honest then
				local n = if ok and type(res) == "table" and type(res.cancelled) == "table" then #res.cancelled else 0
				error(string.format("Research.Cancel ok=%s refunded %.0f yen for %s (cost %.0f, %d item(s) cancelled); the same queue honestly paid refunds %.0f", tostring(ok), refund, item.id, cost, n, honest), 0)
			end
		end)

		T.it("a calf offer with garbage genes does not sell a better animal than it showed", function()
			local save = rawCopy(stageNamed("early").save)
			local offerId, offer = nil, nil
			for _, id in keysOf(save.herd.offers) do
				local o = save.herd.offers[id]
				if not o.starter then
					offerId, offer = id, o
					break
				end
			end
			T.expect(offerId ~= nil).toBe(true)
			local shownStars = offer.stars
			for _, trait in { "marbling", "growth", "frame", "temperament", "vitality" } do
				offer.genes[trait] = 1e308
			end
			-- room and money to buy it
			save.herd.cows = {}
			save.wallet.yen = 1e7
			local st = load(save)
			if st.herd.offers[offerId] then
				local ok, res = SIM:command(st, "Herd.BuyCalf", { offerId = offerId }, st.meta.lastSeen + 1)
				if ok then
					local cow = st.herd.cows[res.cowId]
					if cow.stars > shownStars then
						error(string.format("offer showed %d stars at %.0f yen; garbage genes bought a %d-star calf (marbling %d)", shownStars, res.price, cow.stars, cow.genes.marbling), 0)
					end
				end
			end
		end)

		T.it("a calf offer with a corrupted (negative) price is not free", function()
			local save = rawCopy(stageNamed("early").save)
			local offerId = nil
			for _, id in keysOf(save.herd.offers) do
				if not save.herd.offers[id].starter then
					offerId = id
					break
				end
			end
			save.herd.offers[offerId].price = -1e6
			save.herd.cows = {}
			save.wallet.yen = 5000
			local st = load(save)
			if st.herd.offers[offerId] then
				local before = st.wallet.yen
				local ok, res = SIM:command(st, "Herd.BuyCalf", { offerId = offerId }, st.meta.lastSeen + 1)
				T.expect(st.wallet.yen <= before).toBe(true)
				if ok and res.price < 1 then
					error(string.format("a regular calf was bought for %s yen (saved price -1e6 kept by Herd.init)", tostring(res.price)), 0)
				end
			end
		end)

		T.it("a duplicated cow record (same inner id under a second key) does not become a second animal", function()
			local save = rawCopy(stageNamed("mid").save)
			local id = keysOf(save.herd.cows)[1]
			local n = #keysOf(save.herd.cows)
			save.herd.cows[id .. "_dup"] = rawCopy(save.herd.cows[id])
			local st = load(save)
			if #keysOf(st.herd.cows) > n then
				error(string.format("cow %s duplicated under %s_dup is now a separate animal (%d cows, was %d)", id, id, #keysOf(st.herd.cows), n), 0)
			end
		end)

		T.it("boosts, reputation, staff, facilities, straws and pending skips are clamped to their caps", function()
			local save = rawCopy(stageNamed("late").save)
			save.boosts.active.growth = { remaining = 1e12, total = 1e12 }
			save.reputation.points = 1e300
			for _, id in keysOf(save.staff.roles) do
				save.staff.roles[id].count = 1e6
				save.staff.roles[id].level = 99
			end
			for _, id in keysOf(save.facilities.levels) do
				save.facilities.levels[id] = 1e9
			end
			save.breeding.straws.straw_rt4 = { id = "straw_rt4", breedId = "mizuho_black", name = "S", genes = { marbling = 50, growth = 50, frame = 50, temperament = 50, vitality = 50 }, stars = 2, uses = 1e9, gen = 0, source = "catalogue", acquiredAt = 0 }
			save.monetization.pendingSkip = 1e12
			local st = load(save)
			local BoostDefs = SIM.config.BoostDefs
			-- the record may be dropped entirely (an impossible timer loads spent or absent)
			local growth = if type(st.boosts) == "table" and type(st.boosts.active) == "table" then st.boosts.active.growth else nil
			T.expect((growth or { remaining = 0 }).remaining).toBeLessThanOrEqual(BoostDefs.byId.growth.maxSeconds or 28800)
			T.expect(st.reputation.points).toBeLessThanOrEqual(1e9)
			for _, id in keysOf(st.staff.roles) do
				T.expect(st.staff.roles[id].count).toBeLessThanOrEqual(SIM.config.StaffRoles.byId[id].maxCount)
				T.expect(st.staff.roles[id].level).toBeLessThanOrEqual(5)
			end
			for _, id in keysOf(st.facilities.levels) do
				T.expect(st.facilities.levels[id]).toBeLessThanOrEqual(SIM.config.Facilities.byId[id].maxLevel)
			end
			local lot = st.breeding.straws.straw_rt4
			if lot then
				T.expect(lot.uses).toBeLessThanOrEqual(SIM.config.BreedingTuning.STRAW_MAX_USES)
			end
			T.expect(st.monetization.pendingSkip).toBeLessThanOrEqual(SIM.config.Products.PENDING_SKIP_CAP)
			SIM:step(st, 600, st.meta.lastSeen + 600)
			T.expect(#SIM:takeErrors(st)).toBe(0)
		end)
	end)

	-- ---------------------------------------------------------------------------------------- round D: laundering
	-- RTM round D attack pass: round C made the loaders clamp out-of-range values into the legal range. Clamping
	-- garbage to the TOP of the range launders it into the best legal value. A value the save cannot explain
	-- must not leave the ranch better off than the unmutated save.
	T.describe("RT4 saves: clamps on load do not launder garbage into the best legal value", function()
		T.it("a cow with corrupted genes (1e308) is not loaded as a perfect animal", function()
			local save = rawCopy(stageNamed("early").save)
			local id = keysOf(save.herd.cows)[1]
			T.expect(id ~= nil).toBe(true)
			local genes0 = rawCopy(save.herd.cows[id].genes)
			for trait in genes0 do
				save.herd.cows[id].genes[trait] = 1e308
			end
			local st = load(save)
			local cow = st.herd.cows[id]
			if cow ~= nil then
				local raised = {}
				for _, trait in keysOf(genes0) do
					local v = cow.genes[trait]
					-- a repair may fall back to the neutral 50; it may not read garbage as the best gene
					if type(v) == "number" and v > math.max(genes0[trait], 50) then
						table.insert(raised, string.format("%s %s -> %s", trait, tostring(genes0[trait]), tostring(v)))
					end
				end
				if #raised > 0 then
					error(string.format("cow %s (%d stars) with genes 1e308 in the save loaded with %s", id, cow.stars, table.concat(raised, ", ")), 0)
				end
			end
		end)

		T.it("a corrupted facility level (1e308) is not loaded as a fully built facility", function()
			local save = rawCopy(stageNamed("early").save)
			local raised = {}
			for _, fid in { "pens", "barn", "feed_mill" } do
				local lv0 = save.facilities.levels[fid] or 0
				local m = rawCopy(save)
				m.facilities.levels[fid] = 1e308
				local st = load(m)
				local lv = st.facilities.levels[fid] or 0
				if lv > lv0 then
					table.insert(raised, string.format("%s %d -> %d", fid, lv0, lv))
				end
			end
			if #raised > 0 then
				error("a level of 1e308 in the save became the maximum level: " .. table.concat(raised, ", "), 0)
			end
		end)

		T.it("corrupted reputation (1e300) and boost timers (1e12 s) do not become the top tier and a full boost", function()
			local save = rawCopy(stageNamed("early").save)
			local tier0 = save.reputation.tier
			save.reputation.points = 1e300
			save.boosts.active.growth = { remaining = 1e12, total = 1e12 }
			local st = load(save)
			local problems = {}
			if st.reputation.tier > tier0 then
				table.insert(problems, string.format("reputation 1e300 loaded as %.0f points, tier %d (the save was tier %d)", st.reputation.points, st.reputation.tier, tier0))
			end
			local b = st.boosts.active.growth
			if b ~= nil and b.remaining > 0 then
				table.insert(problems, string.format("a growth boost timer of 1e12 s loaded as a %.0f s boost", b.remaining))
			end
			if #problems > 0 then
				error(table.concat(problems, "; "), 0)
			end
		end)
	end)

	-- ---------------------------------------------------------------------------------------- impossible combos
	T.describe("RT4 saves: impossible combinations", function()
		T.it("more cows than pen capacity: loads, steps, refuses new calves, lets the player release", function()
			local save = rawCopy(stageNamed("early").save)
			local id = keysOf(save.herd.cows)[1]
			for i = 1, 30 do
				local c = rawCopy(save.herd.cows[id])
				c.id = "c9" .. i
				save.herd.cows["c9" .. i] = c
			end
			local r = exercise(save, { skipBattery = true })
			T.expect(r.fail).toBeNil()
			local st = load(save)
			local ok, code = SIM:command(st, "Herd.BuyCalf", { offerId = firstKey(st.herd.offers) }, st.meta.lastSeen + 1)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Full")
			T.expect((SIM:command(st, "Herd.Release", { cowId = "c91" }, st.meta.lastSeen + 1))).toBe(true)
		end)

		T.it("a finished research still in the queue is dropped and refunds nothing", function()
			local save = rawCopy(stageNamed("late").save)
			local doneId = firstKey(save.research.done)
			T.expect(doneId ~= nil).toBe(true)
			save.research.queue = { { id = doneId, progress = 0, paid = 120000 }, { id = doneId, progress = 5, paid = 1 } }
			local st = load(save)
			for _, item in st.research.queue do
				T.expect(item.id).never.toBe(doneId)
			end
			local before = st.wallet.yen
			local ok = SIM:command(st, "Research.Cancel", { techId = doneId }, st.meta.lastSeen + 1)
			T.expect(ok).toBe(false)
			T.expect(st.wallet.yen).toBe(before)
		end)

		T.it("a 'pregnant' cow without a breeding job is unlocked; a job whose dam is gone does not crash", function()
			local save = rawCopy(stageNamed("late").save)
			local id = keysOf(save.herd.cows)[1]
			save.herd.cows[id].lock = "pregnant"
			save.breeding.jobs.breed_rt4 = { id = "breed_rt4", damId = "c_missing", damName = "Ghost", damBreedId = "mizuho_black", damGenes = { marbling = 50, growth = 50, frame = 50, temperament = 50, vitality = 50 }, damGen = 0, sire = { lotId = "x", breedId = "mizuho_black", name = "S", genes = { marbling = 50, growth = 50, frame = 50, temperament = 50, vitality = 50 }, stars = 2, gen = 0, source = "catalogue" }, breedId = "mizuho_black", progress = 0.99, seconds = 150, mutationChance = 0.03, bonus = 0, startedAt = 0 }
			local r = exercise(save, { skipBattery = true })
			T.expect(r.fail).toBeNil()
			local st = load(save)
			T.expect(st.herd.cows[id].lock).toBeNil()
		end)

		T.it("a cow with an unknown lock is not stuck forever (can be sold or released)", function()
			local save = rawCopy(stageNamed("early").save)
			local id = keysOf(save.herd.cows)[1]
			save.herd.cows[id].lock = "zz_unknown_lock"
			local st = load(save)
			SIM:step(st, 60, st.meta.lastSeen + 60)
			local okRel, code = SIM:command(st, "Herd.Release", { cowId = id }, st.meta.lastSeen + 1)
			if not okRel then
				error(string.format("cow %s with lock 'zz_unknown_lock' kept the lock through load; Release -> %s, it occupies a pen forever", id, tostring(code)), 0)
			end
		end)

		T.it("a nursery over its cap and a straw bank over its hard cap load and work", function()
			local save = rawCopy(stageNamed("late").save)
			local genes = { marbling = 40, growth = 40, frame = 40, temperament = 40, vitality = 40 }
			for i = 1, 12 do
				save.breeding.nursery["nursery_rt" .. i] = { id = "nursery_rt" .. i, breedId = "mizuho_black", genes = rawCopy(genes), sex = "F", gen = 1, stars = 2, sireName = "S", damName = "D", bornAt = 0 }
			end
			for i = 1, 40 do
				save.breeding.straws["straw_rt" .. i] = { id = "straw_rt" .. i, breedId = "mizuho_black", name = "S", genes = rawCopy(genes), stars = 2, uses = 2, gen = 0, source = "reward", acquiredAt = 0 }
			end
			local r = exercise(save)
			T.expect(r.fail).toBeNil()
		end)

		T.it("the same contract id both on the board and accepted does not crash or duplicate it", function()
			local save = rawCopy(stageNamed("late").save)
			local cid = firstKey(save.contracts.active) or firstKey(save.contracts.offers)
			local c = save.contracts.active[cid] or save.contracts.offers[cid]
			save.contracts.active[cid] = rawCopy(c)
			save.contracts.offers[cid] = rawCopy(c)
			local st = load(save)
			SIM:command(st, "Contracts.Accept", { offerId = cid }, st.meta.lastSeen + 1)
			SIM:step(st, 600, st.meta.lastSeen + 600)
			T.expect(#SIM:takeErrors(st)).toBe(0)
			local inBoth = st.contracts.offers[cid] ~= nil and st.contracts.active[cid] ~= nil
			T.expect(inBoth).toBe(false)
		end)

		T.it("every slice missing at once (half-written save) loads to a playable ranch", function()
			local save = rawCopy(stageNamed("late").save)
			local keep = { v = true, meta = true, wallet = true }
			for _, k in keysOf(save) do
				if not keep[k] then
					save[k] = nil
				end
			end
			local r = exercise(save)
			T.expect(r.fail).toBeNil()
		end)

		T.it("every slice replaced by a string loads to a playable ranch", function()
			local save = rawCopy(stageNamed("late").save)
			for _, k in keysOf(save) do
				if k ~= "v" then
					save[k] = "corrupt"
				end
			end
			local r = exercise(save)
			T.expect(r.fail).toBeNil()
		end)

		T.it("the same mutated save loads to the same state (determinism of repair)", function()
			local m = mutate(stageNamed("late").save, "mixed", Rng.new(77))
			local a, b = load(m, 1_700_100_000), load(m, 1_700_100_000)
			SIM:step(a, 300, 1_700_100_300)
			SIM:step(b, 300, 1_700_100_300)
			T.expect(Util.deepEqual(stripForCompare(a), stripForCompare(b))).toBe(true)
		end)
	end)
end
