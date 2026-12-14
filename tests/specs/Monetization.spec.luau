--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Monetization = require("../../src/shared/Core/Systems/Monetization")
local Products = require("../../src/shared/Config/Products")
local Wallet = require("../../src/shared/Core/Wallet")
local Stats = require("../../src/shared/Core/Stats")
local Herd = require("../../src/shared/Core/Systems/Herd")
local Cattle = require("../../src/shared/Core/Lib/Cattle")
local Grading = require("../../src/shared/Core/Lib/Grading")
local Mods = require("../../src/shared/Core/Mods")
local Staff = require("../../src/shared/Core/Systems/Staff")

local function copy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for k, v in value do
		out[k] = copy(v)
	end
	return out
end

local function hasEvent(events: { any }, name: string): any?
	for _, e in events do
		if e.name == name then
			return e
		end
	end
	return nil
end

-- Minimal standalone state + ctx for direct, kernel-independent calls into the system.
local function bareState(): any
	return {
		v = 1,
		meta = { createdAt = 0, lastSeen = 0, playTime = 0, seed = 1, nextId = 1, rng = { s = 1 } },
		wallet = { yen = 0, incomeEma = 0 },
		stats = {},
		runStats = {},
		unlocks = {},
		derived = { dirty = false, mods = {} },
	}
end

local function bareCtx(now: number, dt: number, offline: boolean?): any
	local emitted = {}
	return {
		now = now,
		dt = dt,
		offline = offline == true,
		server = true,
		rng = nil,
		config = nil,
		emit = function(name: string, payload: any)
			table.insert(emitted, { name = name, payload = payload })
		end,
		emitted = emitted,
	}
end

local function slice(g: any): any
	return g.state.monetization
end

return function(T: TestKit.T)
	T.describe("Monetization init", function()
		T.it("creates the slice with safe defaults", function()
			local g = Helpers.newGame({ seed = 1 })
			local m = slice(g)
			T.expect(type(m)).toBe("table")
			T.expect(m.pendingSkip).toBe(0)
			T.expect(m.skipTotal).toBe(0)
			T.expect(m.receiptSeq).toBe(0)
			T.expect(m.policy.paidRandomRestricted).toBe(true)
			T.expect(m.income.ref).toBe(0)
			T.expect(g.state.derived.monetization.yenPerMin).toBe(600)
			T.expect(g.state.derived.monetization.vipDailyReady).toBe(false)
		end)

		T.it("repairs a partial / corrupt slice without losing owned passes", function()
			local state = bareState()
			state.monetization = {
				passes = { vip = { at = 5 }, big_ranch = "yes" },
				receipts = { a = 3, b = "x", c = -1 },
				pendingSkip = -5,
				income = { ref = -1 },
				praise = { givenCount = 999 },
			}
			local ctx = bareCtx(1000, 0)
			Monetization.init(state, ctx)
			local m = state.monetization
			T.expect(m.passes.vip.at).toBe(5)
			T.expect(m.passes.vip.src).toBe("grant")
			T.expect(m.passes.big_ranch.src).toBe("grant")
			T.expect(m.receipts.a).toBe(3)
			T.expect(m.receipts.b).toBeNil()
			T.expect(m.receipts.c).toBeNil()
			T.expect(m.receiptSeq).toBe(3)
			T.expect(m.pendingSkip).toBe(0)
			T.expect(m.income.ref).toBe(0)
			T.expect(m.praise.givenCount).toBe(Products.SOCIAL.maxPraisesGivenPerDay)
			T.expect(m.policy.paidRandomRestricted).toBe(true)
		end)

		T.it("is idempotent", function()
			local state = bareState()
			local ctx = bareCtx(1000, 0)
			Monetization.init(state, ctx)
			state.monetization.passes.vip = { at = 7, src = "purchase" }
			state.monetization.yenGranted = 123
			local before = copy(state.monetization)
			Monetization.init(state, ctx)
			T.expect(state.monetization).toEqual(before)
		end)

		T.it("trims an oversized receipt set to the cap, oldest first", function()
			local state = bareState()
			local receipts = {}
			for i = 1, 250 do
				receipts["r" .. i] = i
			end
			state.monetization = { receipts = receipts }
			Monetization.init(state, bareCtx(0, 0))
			local count = 0
			for _ in state.monetization.receipts do
				count += 1
			end
			T.expect(count).toBe(Products.RECEIPT_CAP)
			T.expect(state.monetization.receipts.r50).toBeNil()
			T.expect(state.monetization.receipts.r51).toBe(51)
			T.expect(state.monetization.receiptSeq).toBe(250)
		end)

		T.it("grants the store flag once a cow has been sold", function()
			local state = bareState()
			state.stats["cows.sold"] = 1
			local ctx = bareCtx(0, 0)
			Monetization.init(state, ctx)
			T.expect(state.unlocks[Products.STORE_UNLOCK]).toBe(true)
		end)
	end)

	T.describe("Monetization.GrantPass", function()
		T.it("is server only", function()
			local g = Helpers.newGame({ seed = 2 })
			local ok, code = g:cmd("Monetization.GrantPass", { passId = "vip" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Forbidden")
			T.expect(slice(g).passes.vip).toBeNil()
		end)

		T.it("grants a pass, contributes its modifiers and emits an event", function()
			local g = Helpers.newGame({ seed = 3 })
			g:events()
			local baseSell = g:mod("market.sellPrice", 1)
			local baseCap = g:mod("herd.capacity", 2)
			local ok, result = g:cmd("Monetization.GrantPass", { passId = "vip", source = "purchase" }, true)
			T.expect(ok).toBe(true)
			T.expect(result.duplicate).toBe(false)
			T.expect(slice(g).passes.vip.src).toBe("purchase")
			T.expect(g:mod("market.sellPrice", 1)).toBeCloseTo(baseSell * 1.15, 1e-9)
			local okB = g:cmd("Monetization.GrantPass", { passId = "big_ranch" }, true)
			T.expect(okB).toBe(true)
			T.expect(g:mod("herd.capacity", 2)).toBeCloseTo(baseCap + 4, 1e-9)
			local e = hasEvent(g:events(), "Monetization.PassGranted")
			T.expect(e).never.toBeNil()
			T.expect(g.state.stats["passes.owned"]).toBe(2)
		end)

		T.it("offline_plus raises the offline cap and efficiency", function()
			local g = Helpers.newGame({ seed = 4 })
			local cap = g:mod("offline.capSeconds", 7200)
			local eff = g:mod("offline.efficiency", 0.5)
			g:cmd("Monetization.GrantPass", { passId = "offline_plus" }, true)
			T.expect(g:mod("offline.capSeconds", 7200)).toBeCloseTo(cap + 36000, 1e-6)
			T.expect(g:mod("offline.efficiency", 0.5)).toBeCloseTo(eff + 0.25, 1e-9)
		end)

		T.it("lucky_genes adds +0.05 flat mutation chance (G2 contract)", function()
			local g = Helpers.newGame({ seed = 4 })
			local before = g:mod("breeding.mutationChance", 0)
			local ok = g:cmd("Monetization.GrantPass", { passId = "lucky_genes" }, true)
			T.expect(ok).toBe(true)
			T.expect(g:mod("breeding.mutationChance", 0)).toBeCloseTo(before + 0.05, 1e-9)
		end)

		T.it("is idempotent by pass id", function()
			local g = Helpers.newGame({ seed = 5 })
			g:cmd("Monetization.GrantPass", { passId = "auto_care" }, true)
			local before = copy(slice(g))
			local stats = copy(g.state.stats)
			local ok, result = g:cmd("Monetization.GrantPass", { passId = "auto_care", source = "join" }, true)
			T.expect(ok).toBe(true)
			T.expect(result.duplicate).toBe(true)
			T.expect(slice(g)).toEqual(before)
			T.expect(g.state.stats).toEqual(stats)
		end)

		T.it("rejects hostile args", function()
			local g = Helpers.newGame({ seed = 6 })
			local cases: { { any } } = {
				{ nil, "BadArgs" },
				{ "vip", "BadArgs" },
				{ { passId = 5 }, "BadArgs" },
				{ { passId = "nope" }, "NotFound" },
				{ { passId = "vip", source = "hacked" }, "BadArgs" },
				{ { passId = "vip", source = 1 }, "BadArgs" },
			}
			for _, case in cases do
				local ok, code = g:cmd("Monetization.GrantPass", case[1], true)
				T.expect(ok).toBe(false)
				T.expect(code).toBe(case[2])
			end
			T.expect(next(slice(g).passes)).toBeNil()
		end)

		T.it("survives a Legacy reset", function()
			local g = Helpers.newGame({ seed = 7 })
			g:cmd("Monetization.GrantPass", { passId = "vip" }, true)
			g:cmd("Monetization.GrantPass", { passId = "big_ranch" }, true)
			slice(g).income.ref = 9000
			slice(g).income.best = 12000
			g.sim:prestigeReset(g.state, g.now)
			T.expect(slice(g).passes.vip).never.toBeNil()
			T.expect(slice(g).income.ref).toBe(0)
			T.expect(slice(g).income.best).toBe(0)
			T.expect(g:mod("market.sellPrice", 1)).toBeGreaterThanOrEqual(1.15 - 1e-9)
		end)
	end)

	T.describe("Monetization.GrantProduct", function()
		T.it("is server only", function()
			local g = Helpers.newGame({ seed = 10 })
			local ok, code = g:cmd("Monetization.GrantProduct", { productId = "yen_m", purchaseId = "p1" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Forbidden")
		end)

		T.it("grants minutes of income in yen and records the receipt", function()
			local g = Helpers.newGame({ seed = 11 })
			g:events()
			local yenBefore = g.state.wallet.yen
			local perMin = Monetization.yenPerMin(g.state, g.sim.config)
			local ok, result = g:cmd("Monetization.GrantProduct", { productId = "yen_m", purchaseId = "p1", robux = 129 }, true)
			T.expect(ok).toBe(true)
			T.expect(result.duplicate).toBe(false)
			T.expect(result.yen).toBe(60 * perMin)
			T.expect(g.state.wallet.yen - yenBefore).toBe(60 * perMin)
			T.expect(slice(g).yenGranted).toBe(60 * perMin)
			T.expect(slice(g).robuxSpent).toBe(129)
			T.expect(Monetization.hasReceipt(g.state, "p1")).toBe(true)
			T.expect(Monetization.productCount(g.state, "yen_m")).toBe(1)
			T.expect(g.state.stats["products.purchased"]).toBe(1)
			T.expect(g.state.stats["robux.spent"]).toBe(129)
			local e = hasEvent(g:events(), "Monetization.ProductGranted")
			T.expect(e).never.toBeNil()
			T.expect(e.payload.yen).toBe(60 * perMin)
		end)

		T.it("is idempotent by purchase id", function()
			local g = Helpers.newGame({ seed = 12 })
			g:cmd("Monetization.GrantProduct", { productId = "yen_s", purchaseId = "same" }, true)
			local before = copy(slice(g))
			local wallet = copy(g.state.wallet)
			local stats = copy(g.state.stats)
			local ok, result = g:cmd("Monetization.GrantProduct", { productId = "yen_s", purchaseId = "same" }, true)
			T.expect(ok).toBe(true)
			T.expect(result.duplicate).toBe(true)
			T.expect(result.yen).toBe(0)
			T.expect(slice(g)).toEqual(before)
			T.expect(g.state.wallet).toEqual(wallet)
			T.expect(g.state.stats).toEqual(stats)
		end)

		T.it("honours a server quote up to twice the current value", function()
			local g = Helpers.newGame({ seed = 13 })
			local base = 60 * Monetization.yenPerMin(g.state, g.sim.config)
			local _, r1 = g:cmd("Monetization.GrantProduct", { productId = "yen_m", purchaseId = "q1", minYen = base + 1000 }, true)
			T.expect(r1.yen).toBe(base + 1000)
			local _, r2 = g:cmd("Monetization.GrantProduct", { productId = "yen_m", purchaseId = "q2", minYen = 1e12 }, true)
			T.expect(r2.yen).toBe(2 * base)
			local _, r3 = g:cmd("Monetization.GrantProduct", { productId = "yen_m", purchaseId = "q3", minYen = 1 }, true)
			T.expect(r3.yen).toBe(base)
		end)

		T.it("does not feed its own next quote", function()
			local g = Helpers.newGame({ seed = 14 })
			slice(g).income.ref = 5000
			slice(g).income.best = 5000
			local quote = Monetization.quoteYen(g.state, "yen_xl", g.sim.config)
			T.expect(quote).toBe(480 * 5000)
			g:cmd("Monetization.GrantProduct", { productId = "yen_xl", purchaseId = "big" }, true)
			T.expect(Monetization.quoteYen(g.state, "yen_xl", g.sim.config)).toBe(quote)
			g:advance(5, 1)
			T.expect(slice(g).income.ref).toBeLessThanOrEqual(5000)
			T.expect(Monetization.quoteYen(g.state, "yen_xl", g.sim.config)).toBeLessThanOrEqual(quote)
			T.expect(Monetization.organicEarned(g.state)).toBeLessThan(480 * 5000)
		end)

		T.it("evicts the oldest receipt above the cap", function()
			local g = Helpers.newGame({ seed = 15 })
			for i = 1, Products.RECEIPT_CAP + 1 do
				local ok = g:cmd("Monetization.GrantProduct", { productId = "skip_30m", purchaseId = "p" .. i }, true)
				T.expect(ok).toBe(true)
			end
			local count = 0
			for _ in slice(g).receipts do
				count += 1
			end
			T.expect(count).toBe(Products.RECEIPT_CAP)
			T.expect(Monetization.hasReceipt(g.state, "p1")).toBe(false)
			T.expect(Monetization.hasReceipt(g.state, "p2")).toBe(true)
			T.expect(Monetization.hasReceipt(g.state, "p" .. (Products.RECEIPT_CAP + 1))).toBe(true)
			T.expect(slice(g).pendingSkip).toBe(1800 * (Products.RECEIPT_CAP + 1))
		end)

		T.it("delivers the starter pack contents and reports sold out", function()
			local g = Helpers.newGame({ seed = 16 })
			T.expect(Monetization.isSoldOut(g.state, "starter_pack", g.sim.config)).toBe(false)
			local ok, result = g:cmd("Monetization.GrantProduct", { productId = "starter_pack", purchaseId = "s1" }, true)
			if not ok then
				-- BoostDefs is missing one of the pack's boost ids: the grant must refuse, untouched.
				T.expect(result).toBe("Invalid")
				T.expect(Monetization.productCount(g.state, "starter_pack")).toBe(0)
				return
			end
			T.expect(g.state.unlocks[Products.FOUNDER_UNLOCK]).toBe(true)
			T.expect(#result.boosts).toBe(2)
			T.expect(result.boosts[1].id).toBe(Products.BOOST_IDS.growth)
			T.expect(result.boosts[1].seconds).toBe(3600)
			T.expect(Monetization.isSoldOut(g.state, "starter_pack", g.sim.config)).toBe(true)
			-- a paid receipt that arrives anyway is still honoured
			local ok2, r2 = g:cmd("Monetization.GrantProduct", { productId = "starter_pack", purchaseId = "s2" }, true)
			T.expect(ok2).toBe(true)
			T.expect(r2.count).toBe(2)
		end)

		T.it("rejects hostile args without mutating", function()
			local g = Helpers.newGame({ seed = 17 })
			local before = copy(slice(g))
			local cases: { { any } } = {
				{ nil, "BadArgs" },
				{ { productId = 1, purchaseId = "a" }, "BadArgs" },
				{ { productId = "nope", purchaseId = "a" }, "NotFound" },
				{ { productId = "yen_s" }, "BadArgs" },
				{ { productId = "yen_s", purchaseId = "" }, "BadArgs" },
				{ { productId = "yen_s", purchaseId = string.rep("x", 101) }, "BadArgs" },
				{ { productId = "yen_s", purchaseId = 7 }, "BadArgs" },
				{ { productId = "yen_s", purchaseId = "a", robux = -1 }, "BadArgs" },
				{ { productId = "yen_s", purchaseId = "a", robux = 1.5 }, "BadArgs" },
				{ { productId = "yen_s", purchaseId = "a", robux = 0 / 0 }, "BadArgs" },
				{ { productId = "yen_s", purchaseId = "a", robux = 1e9 }, "BadArgs" },
				{ { productId = "yen_s", purchaseId = "a", minYen = 0 / 0 }, "BadArgs" },
				{ { productId = "yen_s", purchaseId = "a", minYen = -1 }, "BadArgs" },
				{ { productId = "yen_s", purchaseId = "a", minYen = math.huge }, "BadArgs" },
			}
			for _, case in cases do
				local ok, code = g:cmd("Monetization.GrantProduct", case[1], true)
				T.expect(ok).toBe(false)
				T.expect(code).toBe(case[2])
			end
			T.expect(slice(g)).toEqual(before)
		end)
	end)

	T.describe("Monetization time skips: daily cap and selling (BH round D)", function()
		local T0 = 1767225600 + 1800

		T.it("caps time-skip purchases per server day and reopens the next day", function()
			local g = Helpers.newGame({ seed = 40, now = T0 })
			local c = g.sim.config
			local cap = Products.SKIP_DAILY_CAP
			T.expect(cap).toBe(14400)
			T.expect(Monetization.skipLeftToday(g.state, c, g.now)).toBe(cap)
			T.expect(Monetization.isSkipCapped(g.state, "skip_2h", c, g.now)).toBe(false)
			T.expect(Monetization.isSkipCapped(g.state, "yen_s", c, g.now)).toBe(false)
			T.expect((g:cmd("Monetization.GrantProduct", { productId = "skip_2h", purchaseId = "d1" }, true))).toBe(true)
			T.expect(Monetization.skipLeftToday(g.state, c, g.now)).toBe(cap - 7200)
			T.expect(g.state.derived.monetization.skipLeftToday).toBe(cap - 7200)
			T.expect((g:cmd("Monetization.GrantProduct", { productId = "skip_2h", purchaseId = "d2" }, true))).toBe(true)
			-- a replayed receipt is a duplicate and never counts twice
			g:cmd("Monetization.GrantProduct", { productId = "skip_2h", purchaseId = "d2" }, true)
			T.expect(Monetization.skipLeftToday(g.state, c, g.now)).toBe(0)
			T.expect(Monetization.isSkipCapped(g.state, "skip_30m", c, g.now)).toBe(true)
			T.expect(Monetization.isSkipCapped(g.state, "skip_2h", c, g.now)).toBe(true)
			T.expect(g.state.derived.monetization.skipLeftToday).toBe(0)
			-- a receipt that arrives anyway (paid) is always granted
			T.expect((g:cmd("Monetization.GrantProduct", { productId = "skip_30m", purchaseId = "d3" }, true))).toBe(true)
			T.expect(Monetization.pendingSkip(g.state)).toBe(7200 * 2 + 1800)
			-- the next server day the allowance is back
			T.expect(Monetization.skipLeftToday(g.state, c, g.now + 86400)).toBe(cap)
			T.expect(Monetization.isSkipCapped(g.state, "skip_2h", c, g.now + 86400)).toBe(false)
		end)

		T.it("an unreadable skip ledger fails closed for today only", function()
			local g = Helpers.newGame({ seed = 41, now = T0 })
			local c = g.sim.config
			g.state.monetization.skipToday = "lots" :: any
			g.sim:prepare(g.state, g.now)
			T.expect(Monetization.skipLeftToday(g.state, c, g.now)).toBe(0)
			T.expect(Monetization.skipLeftToday(g.state, c, g.now + 86400)).toBe(Products.SKIP_DAILY_CAP)
			-- NaN straight into init (the kernel's sanitize normally scrubs it first) also fails closed
			g.state.monetization.skipToday = 0 / 0
			local ctx: any = { now = g.now, dt = 0, offline = false, server = true, config = c, emit = function() end }
			Monetization.init(g.state, ctx)
			T.expect(Monetization.skipLeftToday(g.state, c, g.now)).toBe(0)
			-- an old save without the ledger starts with the full allowance
			g.state.monetization.skipDay = nil
			g.state.monetization.skipToday = nil
			g.sim:prepare(g.state, g.now)
			T.expect(Monetization.skipLeftToday(g.state, c, g.now)).toBe(Products.SKIP_DAILY_CAP)
		end)

		T.it("a purchased time skip auctions finished animals instead of feeding them", function()
			local g = Helpers.newGame({ seed = 42, now = T0 })
			local config = g.sim.config
			local cow: any = Cattle.newCow({
				id = "sk1",
				name = "Cow sk1",
				breedId = config.Breeds.list[1].id,
				sex = "F",
				genes = { marbling = 60, growth = 60, frame = 70, temperament = 70, vitality = 60 },
			}, config)
			cow.stars = 1
			cow.stage = "finished"
			cow.marbling = 40
			cow.health = 90
			cow.calm = 85
			cow.stress = 5
			cow.fat = 80
			cow.age = Grading.idealAge(cow.stars, g.state) * 1.3
			cow.weight = Cattle.targetWeight(cow, config)
			local addCtx: any = { now = g.now, dt = 0, offline = false, server = true, config = config, emit = function() end }
			T.expect(Herd.addCow(g.state, cow, addCtx)).toBe(true)
			T.expect(g:mod("auto.sell", 0)).toBe(0) -- no Sales Agent
			local soldBefore = Stats.get(g.state, "cows.sold")
			T.expect((g:cmd("Monetization.GrantProduct", { productId = "skip_30m", purchaseId = "s1" }, true))).toBe(true)
			local guard = 0
			while Monetization.pendingSkip(g.state) > 0 and guard < 100 do
				guard += 1
				local ok, r = g:cmd("Monetization.ConsumeSkip", { seconds = Products.SKIP_SLICE }, true)
				T.expect(ok).toBe(true)
				g:fastForward(r.consumed)
			end
			T.expect(Monetization.pendingSkip(g.state)).toBe(0)
			T.expect(Herd.getCow(g.state, "sk1")).toBeNil()
			T.expect(Stats.get(g.state, "cows.sold")).toBeGreaterThan(soldBefore)
		end)
	end)

	T.describe("Monetization time skips", function()
		T.it("queues a skip and consumes it slice by slice", function()
			local g = Helpers.newGame({ seed = 20 })
			local okNone, codeNone = g:cmd("Monetization.ConsumeSkip", { seconds = 30 }, true)
			T.expect(okNone).toBe(false)
			T.expect(codeNone).toBe("Invalid")
			g:cmd("Monetization.GrantProduct", { productId = "skip_30m", purchaseId = "k1" }, true)
			T.expect(Monetization.pendingSkip(g.state)).toBe(1800)
			T.expect(slice(g).skipTotal).toBe(1800)
			local ok, r = g:cmd("Monetization.ConsumeSkip", { seconds = 30 }, true)
			T.expect(ok).toBe(true)
			T.expect(r.consumed).toBe(30)
			T.expect(r.remaining).toBe(1770)
			g:events()
			for _ = 1, 59 do
				g:cmd("Monetization.ConsumeSkip", { seconds = 30 }, true)
			end
			T.expect(Monetization.pendingSkip(g.state)).toBe(0)
			T.expect(slice(g).skipTotal).toBe(0)
			local e = hasEvent(g:events(), "Monetization.SkipFinished")
			T.expect(e).never.toBeNil()
			T.expect(e.payload.seconds).toBe(1800)
			T.expect(g.state.stats["skip.seconds"]).toBe(1800)
		end)

		T.it("adds to a running batch", function()
			local g = Helpers.newGame({ seed = 21 })
			g:cmd("Monetization.GrantProduct", { productId = "skip_30m", purchaseId = "a" }, true)
			g:cmd("Monetization.ConsumeSkip", { seconds = 600 }, true)
			g:cmd("Monetization.GrantProduct", { productId = "skip_2h", purchaseId = "b" }, true)
			T.expect(Monetization.pendingSkip(g.state)).toBe(1200 + 7200)
			T.expect(slice(g).skipTotal).toBe(1800 + 7200)
		end)

		T.it("rejects bad slices and client calls", function()
			local g = Helpers.newGame({ seed = 22 })
			g:cmd("Monetization.GrantProduct", { productId = "skip_30m", purchaseId = "a" }, true)
			for _, seconds in { 0, -1, 601, 0 / 0, math.huge, "30" :: any } do
				local ok, code = g:cmd("Monetization.ConsumeSkip", { seconds = seconds }, true)
				T.expect(ok).toBe(false)
				T.expect(code).toBe("BadArgs")
			end
			local ok, code = g:cmd("Monetization.ConsumeSkip", { seconds = 30 })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Forbidden")
			T.expect(Monetization.pendingSkip(g.state)).toBe(1800)
		end)

		T.it("keeps a pending skip through a Legacy reset", function()
			local g = Helpers.newGame({ seed = 23 })
			g:cmd("Monetization.GrantProduct", { productId = "skip_2h", purchaseId = "a" }, true)
			g.sim:prestigeReset(g.state, g.now)
			T.expect(Monetization.pendingSkip(g.state)).toBe(7200)
		end)
	end)

	T.describe("Monetization VIP gift", function()
		T.it("needs the pass and pays once per day", function()
			local g = Helpers.newGame({ seed = 30 })
			local ok0, code0 = g:cmd("Monetization.ClaimVipDaily", {})
			T.expect(ok0).toBe(false)
			T.expect(code0).toBe("Locked")
			g:cmd("Monetization.GrantPass", { passId = "vip" }, true)
			g:advance(1, 1)
			T.expect(g.state.derived.monetization.vipDailyReady).toBe(true)
			local perMin = Monetization.rewardRate(g.state, g.sim.config)
			local ok, result = g:cmd("Monetization.ClaimVipDaily", {})
			T.expect(ok).toBe(true)
			T.expect(result.yen).toBe(Products.VIP_DAILY_YEN_MINUTES * perMin)
			T.expect(slice(g).yenGranted).toBe(result.yen)
			local ok2, code2 = g:cmd("Monetization.ClaimVipDaily", nil)
			T.expect(ok2).toBe(false)
			T.expect(code2).toBe("Cooldown")
			slice(g).vipDay -= 1
			local ok3 = g:cmd("Monetization.ClaimVipDaily", {})
			T.expect(ok3).toBe(true)
		end)
	end)

	T.describe("Monetization income reference", function()
		local function run(stepDt: number, total: number, perSecond: number): number
			local state = bareState()
			Monetization.init(state, bareCtx(0, 0))
			local t = 0
			while t < total - 1e-9 do
				t += stepDt
				state.stats["sales.auction.yen"] = (state.stats["sales.auction.yen"] or 0) + perSecond * stepDt
				Monetization.step(state, stepDt, bareCtx(t, stepDt))
			end
			return state.monetization.income.ref
		end

		T.it("is robust to the step size", function()
			local a = run(1, 600, 100)
			local b = run(10, 600, 100)
			T.expect(a).toBeGreaterThan(0)
			T.expect(math.abs(a - b) / a).toBeLessThan(0.01)
			local c = run(1, 3600, 100)
			local d = run(10, 3600, 100)
			T.expect(math.abs(c - d) / c).toBeLessThan(0.01)
		end)

		T.it("converges to the true income per minute", function()
			T.expect(run(1, 6000, 50)).toBeCloseTo(3000, 1)
			T.expect(run(1, 2000, 100)).toBeCloseTo(6000, 1)
		end)

		T.it("counts only sales income: rewards, gifts, purchases and offline catch-up never move it", function()
			local state = bareState()
			Monetization.init(state, bareCtx(0, 0))
			state.stats["sales.cuts.yen"] = 100000
			Monetization.step(state, 5, bareCtx(5, 5, true))
			T.expect(state.monetization.income.ref).toBe(0)
			-- reward payouts / gifts / yen packs only bump yen.earned
			state.stats["yen.earned"] = 5000000
			Monetization.step(state, 1, bareCtx(6, 1))
			T.expect(state.monetization.income.ref).toBe(0)
			T.expect(Monetization.organicEarned(state)).toBe(100000)
			state.stats["sales.retail.yen"] = 6000
			state.stats["sales.contracts.yen"] = 6000
			Monetization.step(state, 1, bareCtx(7, 1))
			T.expect(state.monetization.income.ref).toBe(12000 / Products.INCOME_MIN_MINUTES)
		end)

		T.it("a reward claim does not raise the pack size", function()
			local g = Helpers.newGame({ seed = 31, unlockAll = true })
			g:advance(2, 1)
			local before = Monetization.yenPerMin(g.state, g.sim.config)
			g.sim:mutate(g.state, g.now, function(state, ctx)
				Wallet.earn(state, 3000000, "daily:streak", ctx)
				Wallet.earn(state, 3000000, "quest:q1", ctx)
			end)
			g:advance(2, 1)
			T.expect(Monetization.yenPerMin(g.state, g.sim.config)).toBe(before)
		end)

		T.it("bounds one lump sale to a twentieth of itself per minute and forgets it after 30 minutes", function()
			local state = bareState()
			Monetization.init(state, bareCtx(0, 0))
			state.stats["sales.auction.yen"] = 1000000
			Monetization.step(state, 1, bareCtx(1, 1))
			T.expect(Monetization.yenPerMin(state, nil)).toBe(50000)
			local t = 1
			for _ = 1, 1800 do
				t += 1
				Monetization.step(state, 1, bareCtx(t, 1))
			end
			T.expect(Monetization.yenPerMin(state, nil)).toBe(600)
			T.expect(state.monetization.income.best).toBe(50000)
		end)

		T.it("sizes packs from the floor and the window, never from the latched best", function()
			local state = bareState()
			Monetization.init(state, bareCtx(0, 0))
			T.expect(Monetization.yenPerMin(state, nil)).toBe(600)
			state.monetization.income.best = 10000
			state.monetization.income.ref = 1000
			T.expect(Monetization.yenPerMin(state, nil)).toBe(1000)
			state.monetization.income.ref = 7000.4
			T.expect(Monetization.yenPerMin(state, nil)).toBe(7000)
		end)

		T.it("migrates a v1 reference to an empty v2 window", function()
			local state = bareState()
			state.stats["yen.earned"] = 999999
			state.stats["sales.auction.yen"] = 400
			state.monetization = { income = { ref = 1e6, best = 2e6, last = 999999 } }
			Monetization.init(state, bareCtx(0, 0))
			local inc = state.monetization.income
			T.expect(inc.v).toBe(2)
			T.expect(inc.ref).toBe(0)
			T.expect(inc.best).toBe(0)
			T.expect(inc.last).toBe(400)
			T.expect(#inc.win).toBe(Products.INCOME_WINDOW_BUCKETS)
			T.expect(state.monetization.vipBase).toBe(400)
			local again = copy(state.monetization)
			Monetization.init(state, bareCtx(0, 0))
			T.expect(state.monetization).toEqual(again)
		end)
	end)

	T.describe("Monetization VIP gift cap", function()
		T.it("a claim stamped by a fast server clock does not lock the gift for days", function()
			local state = bareState()
			Monetization.init(state, bareCtx(0, 0))
			state.monetization.passes.vip = { at = 0, src = "grant" }
			local now = 100 * 86400 + 5
			state.monetization.vipDay = 100
			T.expect(Monetization.canClaimVipDaily(state, now)).toBe(false)
			state.monetization.vipDay = 101
			T.expect(Monetization.canClaimVipDaily(state, now)).toBe(false)
			state.monetization.vipDay = 130
			T.expect(Monetization.canClaimVipDaily(state, now)).toBe(true)
			state.monetization.vipDay = 99
			T.expect(Monetization.canClaimVipDaily(state, now)).toBe(true)
		end)

		T.it("never pays more than the sales since the previous gift (floor excepted)", function()
			local state = bareState()
			Monetization.init(state, bareCtx(0, 0))
			state.monetization.passes.vip = { at = 0, src = "grant" }
			state.wallet.incomeEma = 1e12
			state.stats["sales.auction.yen"] = 400000
			Monetization.step(state, 1, bareCtx(1, 1))
			-- round G: 15 min x (400,000 / 30, the full window) = 200,000 <= 400,000 sold since the last gift
			T.expect(Monetization.vipGiftYen(state, nil)).toBe(200000)
			state.monetization.vipBase = 350000
			T.expect(Monetization.vipGiftYen(state, nil)).toBe(50000)
			state.monetization.vipBase = 400000
			T.expect(Monetization.vipGiftYen(state, nil)).toBe(Products.VIP_DAILY_YEN_MINUTES * 600)
		end)

		T.it("a day away after one lump sale pays only the floor on the second claim", function()
			local g = Helpers.newGame({ seed = 32, unlockAll = true })
			T.expect((g:cmd("Monetization.GrantPass", { passId = "vip" }, true))).toBe(true)
			g.sim:mutate(g.state, g.now, function(state, _ctx)
				Stats.inc(state, "sales.auction.yen", 300000)
			end)
			g:advance(1, 1)
			local ok1, r1 = g:cmd("Monetization.ClaimVipDaily", {})
			T.expect(ok1).toBe(true)
			T.expect(r1.yen).toBeLessThanOrEqual(300000)
			T.expect(slice(g).vipBase).toBe(Monetization.organicEarned(g.state))
			slice(g).vipDay -= 1
			g:advance(1, 1)
			T.expect(g.state.derived.monetization.vipGiftYen).toBe(Products.VIP_DAILY_YEN_MINUTES * 600)
			local ok2, r2 = g:cmd("Monetization.ClaimVipDaily", {})
			T.expect(ok2).toBe(true)
			T.expect(r2.yen).toBe(Products.VIP_DAILY_YEN_MINUTES * 600)
		end)
	end)

	T.describe("Monetization policy and praise", function()
		T.it("hides yen products while paid random items are restricted", function()
			local g = Helpers.newGame({ seed = 40 })
			T.expect(Monetization.isHidden(g.state, "yen_s", g.sim.config)).toBe(true)
			T.expect(Monetization.isHidden(g.state, "skip_30m", g.sim.config)).toBe(false)
			local ok, r = g:cmd("Monetization.SetPolicy", { paidRandomRestricted = false }, true)
			T.expect(ok).toBe(true)
			T.expect(r.changed).toBe(true)
			T.expect(Monetization.isHidden(g.state, "yen_s", g.sim.config)).toBe(false)
			local okBad, codeBad = g:cmd("Monetization.SetPolicy", { paidRandomRestricted = "no" }, true)
			T.expect(okBad).toBe(false)
			T.expect(codeBad).toBe("BadArgs")
			local okClient, codeClient = g:cmd("Monetization.SetPolicy", { paidRandomRestricted = false })
			T.expect(okClient).toBe(false)
			T.expect(codeClient).toBe("Forbidden")
		end)

		T.it("allows one praise per target per day and caps the day", function()
			local g = Helpers.newGame({ seed = 41 })
			local ok, r = g:cmd("Monetization.PraiseGiven", { userId = 1001 }, true)
			T.expect(ok).toBe(true)
			T.expect(r.givenToday).toBe(1)
			T.expect(Monetization.canPraise(g.state, 1001, g.now, g.sim.config)).toBe(false)
			local okAgain, code = g:cmd("Monetization.PraiseGiven", { userId = 1001 }, true)
			T.expect(okAgain).toBe(false)
			T.expect(code).toBe("Cooldown")
			for i = 2, Products.SOCIAL.maxPraisesGivenPerDay do
				T.expect((g:cmd("Monetization.PraiseGiven", { userId = 1000 + i }, true))).toBe(true)
			end
			local okCap, codeCap = g:cmd("Monetization.PraiseGiven", { userId = 5000 }, true)
			T.expect(okCap).toBe(false)
			T.expect(codeCap).toBe("Limit")
			slice(g).praise.day -= 1
			T.expect(Monetization.praisesGivenToday(g.state, g.now)).toBe(0)
			T.expect((g:cmd("Monetization.PraiseGiven", { userId = 1001 }, true))).toBe(true)
		end)

		T.it("boosts at most ten received praises a day", function()
			local g = Helpers.newGame({ seed = 42 })
			for i = 1, Products.SOCIAL.maxPraisesBoostedPerDay do
				local ok, r = g:cmd("Monetization.PraiseReceived", { fromUserId = i, fromName = "Rancher" .. i }, true)
				T.expect(ok).toBe(true)
				T.expect(r.boosted).toBe(true)
			end
			local ok, r = g:cmd("Monetization.PraiseReceived", { fromUserId = 99, fromName = "Late" }, true)
			T.expect(ok).toBe(true)
			T.expect(r.boosted).toBe(false)
			T.expect(g.state.stats["praise.received"]).toBe(Products.SOCIAL.maxPraisesBoostedPerDay + 1)
		end)

		T.it("rejects hostile praise args", function()
			local g = Helpers.newGame({ seed = 43 })
			for _, args in { {}, { userId = 0 }, { userId = -5 }, { userId = 1.5 }, { userId = 0 / 0 }, { userId = "1" } } do
				local ok, code = g:cmd("Monetization.PraiseGiven", args, true)
				T.expect(ok).toBe(false)
				T.expect(code).toBe("BadArgs")
			end
			for _, args in {
				{ fromUserId = 1 },
				{ fromUserId = 1, fromName = "" },
				{ fromUserId = 1, fromName = string.rep("n", 41) },
				{ fromUserId = 0, fromName = "x" },
			} do
				local ok, code = g:cmd("Monetization.PraiseReceived", args, true)
				T.expect(ok).toBe(false)
				T.expect(code).toBe("BadArgs")
			end
			local ok, code = g:cmd("Monetization.PraiseGiven", { userId = 7 })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Forbidden")
		end)
	end)

	-- Round C (verifier): loads clamp what they cannot trust and claim ledgers fail closed.
	T.describe("Monetization load robustness", function()
		local NOW = 1700000000
		local TODAY = math.floor(NOW / 86400)

		T.it("treats an unreadable VIP claim day as claimed today, a missing one as never claimed", function()
			for _, bad in { 0 / 0, -5, math.huge, "yesterday", true } do
				local state = bareState()
				state.monetization = { passes = { vip = { at = 1, src = "purchase" } }, vipDay = bad }
				Monetization.init(state, bareCtx(NOW, 0))
				T.expect(state.monetization.vipDay).toBe(TODAY)
				T.expect(Monetization.canClaimVipDaily(state, NOW)).toBe(false)
				T.expect(Monetization.canClaimVipDaily(state, NOW + 86400)).toBe(true)
			end
			local fresh = bareState()
			fresh.monetization = { passes = { vip = { at = 1, src = "purchase" } } }
			Monetization.init(fresh, bareCtx(NOW, 0))
			T.expect(fresh.monetization.vipDay).toBe(0)
			T.expect(Monetization.canClaimVipDaily(fresh, NOW)).toBe(true)
		end)

		T.it("fails a corrupted praise ledger closed for the rest of the day", function()
			local corruptions: { any } = {
				{ day = 0 / 0, given = { ["7"] = true }, givenCount = 1, receivedCount = 0 },
				{ day = TODAY, given = "oops", givenCount = 1, receivedCount = 0 },
				{ day = TODAY, given = {}, givenCount = 0 / 0, receivedCount = 0 },
				{ day = TODAY, given = {}, givenCount = 0, receivedCount = -1 },
			}
			for _, praise in corruptions do
				local state = bareState()
				state.monetization = { praise = praise }
				Monetization.init(state, bareCtx(NOW, 0))
				local pr = state.monetization.praise
				T.expect(pr.day).toBe(TODAY)
				T.expect(pr.givenCount).toBe(Products.SOCIAL.maxPraisesGivenPerDay)
				T.expect(pr.receivedCount).toBe(Products.SOCIAL.maxPraisesBoostedPerDay)
				T.expect(Monetization.canPraise(state, 12345, NOW, nil)).toBe(false)
				T.expect(Monetization.canPraise(state, 12345, NOW + 2 * 86400, nil)).toBe(true)
			end
		end)

		T.it("counts listed praise targets even when the counter was lost", function()
			local state = bareState()
			state.monetization = { praise = { day = TODAY, given = { ["7"] = true, ["8"] = true } } }
			Monetization.init(state, bareCtx(NOW, 0))
			T.expect(state.monetization.praise.givenCount).toBe(2)
			T.expect(Monetization.canPraise(state, 7, NOW, nil)).toBe(false)
		end)

		T.it("does not reopen praises after a hop onto a clock up to one day slower", function()
			local g = Helpers.newGame({ seed = 91, now = NOW })
			T.expect((g:cmd("Monetization.PraiseGiven", { userId = 4242 }, true))).toBe(true)
			-- the praise was given on a server one day fast; the next server is on the true clock
			slice(g).praise.day = TODAY + 1
			T.expect(Monetization.canPraise(g.state, 4242, NOW, g.sim.config)).toBe(false)
			local again, code = g:cmd("Monetization.PraiseGiven", { userId = 4242 }, true)
			T.expect(again).toBe(false)
			T.expect(code).toBe("Cooldown")
			-- a far-future day is a skew and never locks praising for days
			slice(g).praise.day = TODAY + 30
			T.expect(Monetization.canPraise(g.state, 4242, NOW, g.sim.config)).toBe(true)
		end)

		T.it("drops an income window larger than everything ever earned and clamps the VIP base", function()
			local state = bareState()
			state.stats["sales.auction.yen"] = 1000
			state.monetization = {
				income = { v = 2, win = { 1e12, 0, 0, 0, 0, 0 }, pos = 1, fill = 10, tracked = 600, ref = 1e12, best = 1e12, last = 1e15 },
				vipBase = 1e12,
			}
			Monetization.init(state, bareCtx(NOW, 0))
			local inc = state.monetization.income
			T.expect(inc.ref).toBe(0)
			T.expect(inc.best).toBe(0)
			T.expect(inc.last).toBe(1000)
			for i = 1, #inc.win do
				T.expect(inc.win[i]).toBe(0)
			end
			T.expect(state.monetization.vipBase).toBe(1000)
			T.expect(Monetization.yenPerMin(state, nil)).toBe(600)
		end)

		T.it("recomputes a stored reference from its window instead of trusting it", function()
			local state = bareState()
			state.stats["sales.auction.yen"] = 50000
			state.monetization = {
				income = { v = 2, win = { 20000, 0, 0, 0, 0, 0 }, pos = 1, fill = 0, tracked = 300, ref = 9e9, best = 9e9, last = 50000 },
			}
			Monetization.init(state, bareCtx(NOW, 0))
			T.expect(state.monetization.income.ref).toBe(20000 / Products.INCOME_MIN_MINUTES)
			T.expect(state.monetization.income.best).toBe(50000)
		end)

		T.it("keeps a limited product sold out when its counter is unreadable", function()
			local state = bareState()
			state.monetization = { products = { starter_pack = { count = 0 / 0, last = 5 }, yen_s = { count = -3, last = 1 } } }
			Monetization.init(state, bareCtx(NOW, 0))
			T.expect(Monetization.productCount(state, "starter_pack")).toBe(Products.byId.starter_pack.limit)
			T.expect(Monetization.isSoldOut(state, "starter_pack", nil)).toBe(true)
			T.expect(Monetization.productCount(state, "yen_s")).toBe(0)
		end)
	end)

	-- Round F (RTM): hopping between servers whose clocks differ pays the VIP gift at most once per clock day.
	T.describe("Monetization VIP gift across server clocks (round F)", function()
		local DAY = 86400
		local NOW = 1700000000
		local TODAY = math.floor(NOW / DAY)

		-- 01:00 on the day after the game's start, so a few minutes of hops never cross a midnight
		local function base(g: any): number
			return (math.floor(g.now / DAY) + 1) * DAY + 3600
		end

		local function claimAt(g: any, t: number): boolean
			-- a fresh session on that server: the load path runs first, then the claim
			Monetization.init(g.state, bareCtx(t, 0))
			return (g.sim:command(g.state, "Monetization.ClaimVipDaily", {}, t, nil)) == true
		end

		T.it("alternating a 30-day-fast server and a correct one pays once on each clock", function()
			local g = Helpers.newGame({ seed = 81, yen = 1e6, unlockAll = true })
			T.expect((g:cmd("Monetization.GrantPass", { passId = "vip" }, true))).toBe(true)
			local claims = 0
			for i = 1, 8 do
				local t = if i % 2 == 1 then base(g) + 30 * DAY + i * 60 else base(g) + i * 60
				if claimAt(g, t) then
					claims += 1
				end
			end
			T.expect(claims).toBe(2)
			-- the correct clock's next real day pays again, once; so does the fast clock's next day
			T.expect(claimAt(g, base(g) + DAY)).toBe(true)
			T.expect(claimAt(g, base(g) + DAY + 60)).toBe(false)
			T.expect(claimAt(g, base(g) + 31 * DAY)).toBe(true)
			T.expect(claimAt(g, base(g) + 30 * DAY + 600)).toBe(false)
		end)

		T.it("a fast clock still never locks the correct server's gift", function()
			local g = Helpers.newGame({ seed = 82, yen = 1e6, unlockAll = true })
			T.expect((g:cmd("Monetization.GrantPass", { passId = "vip" }, true))).toBe(true)
			T.expect(claimAt(g, base(g) + 30 * DAY)).toBe(true)
			T.expect(claimAt(g, base(g) + DAY)).toBe(true)
			T.expect(claimAt(g, base(g) + DAY + 60)).toBe(false)
			T.expect(claimAt(g, base(g) + 2 * DAY)).toBe(true)
		end)

		T.it("a hop across midnight onto a slower clock cannot pay a second gift", function()
			local g = Helpers.newGame({ seed = 83, yen = 1e6, unlockAll = true })
			T.expect((g:cmd("Monetization.GrantPass", { passId = "vip" }, true))).toBe(true)
			local midnight = (math.floor(g.now / DAY) + 2) * DAY
			T.expect(claimAt(g, midnight + 60)).toBe(true) -- a server a few minutes fast, already tomorrow
			T.expect(claimAt(g, midnight - 60)).toBe(false) -- a correct server, still today
			-- and after a later claim moved that day into the ledger, it still locks the slower clock
			T.expect(claimAt(g, midnight + 30 * DAY)).toBe(true)
			T.expect(claimAt(g, midnight - 30)).toBe(false)
		end)

		T.it("loads a save written before round F (no vipDays) with its claim day intact", function()
			local state = bareState()
			state.monetization = { passes = { vip = { at = 1, src = "purchase" } }, vipDay = TODAY, vipBase = 0 }
			Monetization.init(state, bareCtx(NOW, 0))
			T.expect(state.monetization.vipDay).toBe(TODAY)
			T.expect(state.monetization.vipDays).toEqual({})
			T.expect(Monetization.canClaimVipDaily(state, NOW)).toBe(false)
			T.expect(Monetization.canClaimVipDaily(state, NOW + DAY)).toBe(true)
			local again = copy(state.monetization)
			Monetization.init(state, bareCtx(NOW, 0))
			T.expect(state.monetization).toEqual(again)
		end)

		T.it("fails a corrupted claim-day ledger closed for today and never opens the gift", function()
			for _, bad in { "x", true, 5 } do
				local state = bareState()
				state.monetization = { passes = { vip = { at = 1, src = "purchase" } }, vipDay = 0, vipDays = bad }
				Monetization.init(state, bareCtx(NOW, 0))
				T.expect(state.monetization.vipDays).toEqual({ TODAY })
				T.expect(Monetization.canClaimVipDaily(state, NOW)).toBe(false)
				T.expect(Monetization.canClaimVipDaily(state, NOW + DAY)).toBe(true)
			end
			local state = bareState()
			state.monetization = {
				passes = { vip = { at = 1, src = "purchase" } },
				vipDay = 0,
				vipDays = { 0 / 0, -1, math.huge, "y", 5.7, TODAY + 30, TODAY + 30 },
			}
			Monetization.init(state, bareCtx(NOW, 0))
			T.expect(state.monetization.vipDays).toEqual({ 5, TODAY, TODAY + 30 })
			T.expect(Monetization.canClaimVipDaily(state, NOW)).toBe(false)
			T.expect(Monetization.canClaimVipDaily(state, (TODAY + 30) * DAY)).toBe(false)
			-- bounded: only the 8 largest claim days are kept
			local many = {}
			for i = 1, 20 do
				table.insert(many, TODAY - 40 + i)
			end
			local big = bareState()
			big.monetization = { passes = { vip = { at = 1, src = "purchase" } }, vipDays = many }
			Monetization.init(big, bareCtx(NOW, 0))
			T.expect(#big.monetization.vipDays).toBe(8)
			T.expect(big.monetization.vipDays[8]).toBe(TODAY - 20)
		end)
	end)

	-- Round G (RT_Money): minute-priced rewards claimed in a window never pay more than the organic income
	-- earned in it. Shared ledger: state.monetization.income.paid (same ring as income.win), written only by
	-- Monetization.notePaid; Rewards (G6a) caps with Monetization.rewardCap and records with notePaid.
	T.describe("Monetization reward budget (round G)", function()
		local NOW = 1700000000

		-- a bare state with `lump` yen of organic sales in the window and a fast average far above it
		local function lumpState(lump: number): any
			local state = bareState()
			Monetization.init(state, bareCtx(NOW, 0))
			state.wallet.incomeEma = 1e12
			state.stats["sales.auction.yen"] = lump
			Monetization.step(state, 1, bareCtx(NOW + 1, 1))
			return state
		end

		T.it("prices rewards off the full 30-minute window", function()
			local state = lumpState(300000)
			T.expect(Monetization.windowRate(state, nil)).toBe(10000)
			T.expect(Monetization.rewardRate(state, nil)).toBe(10000)
			-- packs keep their own reference (a twentieth of a lump)
			T.expect(Monetization.yenPerMin(state, nil)).toBe(15000)
			-- the fast average still lowers it, the floor still holds it up
			state.wallet.incomeEma = 4000
			T.expect(Monetization.rewardRate(state, nil)).toBe(4000)
			state.wallet.incomeEma = 0
			T.expect(Monetization.rewardRate(state, nil)).toBe(600)
			-- a bare state without the slice: the floor
			T.expect(Monetization.rewardRate(bareState(), nil)).toBe(600)
			T.expect(Monetization.rewardBudget(bareState(), nil)).toBeNil()
		end)

		T.it("caps what rewards pay by the window's organic income, floor excepted", function()
			local state = lumpState(300000)
			T.expect(Monetization.rewardBudget(state, nil)).toBe(300000)
			T.expect(Monetization.rewardCap(state, 250000, 25, nil)).toBe(250000)
			T.expect(Monetization.notePaid(state, 250000, nil)).toBe(250000)
			T.expect(Monetization.rewardBudget(state, nil)).toBe(50000)
			T.expect(Monetization.rewardCap(state, 150000, 15, nil)).toBe(50000)
			Monetization.notePaid(state, 50000, nil)
			T.expect(Monetization.rewardBudget(state, nil)).toBe(0)
			-- the reward floor (minutes x REWARD_MIN_INCOME_PER_MIN) is always payable
			T.expect(Monetization.rewardCap(state, 150000, 15, nil)).toBe(15 * 600)
			T.expect(Monetization.rewardCap(state, 3000, 15, nil)).toBe(3000)
			-- hostile amounts record nothing and pay nothing
			for _, bad in { 0 / 0, -5, math.huge, 0 } do
				T.expect(Monetization.notePaid(state, bad, nil)).toBe(0)
				T.expect(Monetization.rewardCap(state, bad, 15, nil)).toBe(0)
			end
			T.expect(Monetization.rewardBudget(state, nil)).toBe(0)
		end)

		T.it("the VIP gift draws on the same budget and records what it paid", function()
			local state = lumpState(300000)
			state.monetization.passes.vip = { at = 0, src = "grant" }
			-- 15 minutes at a thirtieth of the lump
			T.expect(Monetization.vipGiftYen(state, nil)).toBe(150000)
			Monetization.notePaid(state, 200000, nil) -- login + achievements claimed first
			T.expect(Monetization.vipGiftYen(state, nil)).toBe(100000)
			local ctx = bareCtx(NOW + 2, 0)
			local ok, result = Monetization.commands.ClaimVipDaily(state, {}, ctx)
			T.expect(ok).toBe(true)
			T.expect(result.yen).toBe(100000)
			T.expect(Monetization.rewardBudget(state, nil)).toBe(0)
		end)

		T.it("all reward-minutes claimed a few minutes after one lump sale pay less than the sale", function()
			local g = Helpers.newGame({ seed = 91, unlockAll = true, yen = 0 })
			T.expect((g:cmd("Monetization.GrantPass", { passId = "vip" }, true))).toBe(true)
			local lump = 5220247
			g.sim:mutate(g.state, g.now, function(state, ctx)
				Wallet.earn(state, lump, "sale:auction", ctx)
				Stats.inc(state, "sales.auction.yen", lump)
			end)
			g:advance(480, 1)
			local w = Wallet.balance(g.state)
			local c = g.sim.config
			-- 9 reward-minutes paid through the shared ledger exactly as Rewards.grant does
			local rate = Monetization.rewardRate(g.state, c)
			T.expect(rate).toBeLessThanOrEqual(lump / 30 + 1)
			g.sim:mutate(g.state, g.now, function(state, ctx)
				local pay = Monetization.rewardCap(state, 9 * rate, 9, c)
				local added = Wallet.earn(state, pay, "achievement:test", ctx)
				Monetization.notePaid(state, added, c)
			end)
			local ok, r = g:cmd("Monetization.ClaimVipDaily", {})
			T.expect(ok).toBe(true)
			T.expect(r.yen).toBeLessThanOrEqual(math.ceil(lump / 2))
			local rewards = Wallet.balance(g.state) - w
			T.expect(rewards).toBeLessThanOrEqual(lump)
			-- a second batch of rewards finds no budget left beyond the floor
			T.expect(Monetization.rewardBudget(g.state, c)).toBeGreaterThanOrEqual(0)
			T.expect(Monetization.rewardCap(g.state, lump, 30, c)).toBeLessThanOrEqual(math.max(30 * 600, lump - rewards))
		end)

		T.it("paid rewards leave the budget together with the income of their bucket", function()
			local state = lumpState(300000)
			Monetization.notePaid(state, 300000, nil)
			T.expect(Monetization.rewardBudget(state, nil)).toBe(0)
			local t = NOW + 1
			for _ = 1, 1800 do
				t += 1
				Monetization.step(state, 1, bareCtx(t, 1))
			end
			local inc = state.monetization.income
			for i = 1, Products.INCOME_WINDOW_BUCKETS do
				T.expect(inc.win[i]).toBe(0)
				T.expect(inc.paid[i]).toBe(0)
			end
			state.stats["sales.auction.yen"] += 60000
			Monetization.step(state, 1, bareCtx(t + 1, 1))
			T.expect(Monetization.rewardBudget(state, nil)).toBe(60000)
		end)

		T.it("loads a save written before round G (no reward ledger) with the full budget", function()
			local state = bareState()
			state.stats["sales.auction.yen"] = 50000
			state.monetization = {
				income = { v = 2, win = { 20000, 0, 0, 0, 0, 0 }, pos = 1, fill = 0, tracked = 300, ref = 1000, best = 1000, last = 50000 },
			}
			Monetization.init(state, bareCtx(NOW, 0))
			T.expect(state.monetization.income.paid).toEqual({ 0, 0, 0, 0, 0, 0 })
			T.expect(state.monetization.income.win[1]).toBe(20000)
			T.expect(Monetization.rewardBudget(state, nil)).toBe(20000)
			local again = copy(state.monetization)
			Monetization.init(state, bareCtx(NOW, 0))
			T.expect(state.monetization).toEqual(again)
		end)

		T.it("fails an unreadable reward ledger closed for the current window", function()
			for _, bad in { "x", { 1, 2 }, { 0, 0 / 0, 0, 0, 0, 0 }, { -1, 0, 0, 0, 0, 0 } } do
				local state = bareState()
				state.stats["sales.auction.yen"] = 50000
				state.monetization = {
					income = { v = 2, win = { 20000, 5000, 0, 0, 0, 0 }, paid = bad, pos = 2, fill = 0, tracked = 600, ref = 0, best = 0, last = 50000 },
				}
				Monetization.init(state, bareCtx(NOW, 0))
				T.expect(Monetization.rewardBudget(state, nil)).toBe(0)
			end
		end)

		T.it("a Legacy reset clears the reward ledger with the window", function()
			local g = Helpers.newGame({ seed = 92 })
			g.sim:mutate(g.state, g.now, function(state, _ctx)
				Stats.inc(state, "sales.auction.yen", 90000)
			end)
			g:advance(2, 1)
			Monetization.notePaid(g.state, 40000, g.sim.config)
			T.expect(Monetization.rewardBudget(g.state, g.sim.config)).toBe(50000)
			g.sim:prestigeReset(g.state, g.now)
			T.expect(g.state.monetization.income.paid).toEqual({ 0, 0, 0, 0, 0, 0 })
			T.expect(Monetization.rewardBudget(g.state, g.sim.config)).toBe(0)
		end)
	end)

	-- Round G (ORCH decision C): a purchased skip equals the same time away, offline selling and restocking
	-- included. On an early, a mid and a late ranch the buyer is never poorer afterwards, and a 2-hour leap
	-- yields at least three times a 30-minute one.
	T.describe("Monetization time skips pay like time away (round G)", function()
		local T0 = 1767225600 + 1800
		local TRAITS = { "marbling", "growth", "frame", "temperament", "vitality" }

		local function midGenes(breed: any): any
			local genes = {}
			for _, trait in TRAITS do
				local r = if type(breed.ranges) == "table" then breed.ranges[trait] else nil
				genes[trait] = if r then math.floor((r.min + r.max) / 2) else 50
			end
			return genes
		end

		-- A ranch of `count` animals of breed tier `tier`, bought in four waves a little apart (as a player
		-- restocks), holding `yen`. `late` (round H, ORCH): the ranch a player who owns tier 5 breeds really
		-- has: Barn, Feed Mill and Bunkhouse at level 10, and a full crew of Groomers (auto.care) and Ranch
		-- Hands (auto.feed) hired and trained to the top level through the real Staff commands, all in
		-- place before the first calf arrives.
		local function ranch(seed: number, tier: number, count: number, yen: number, late: boolean?): any
			local g = Helpers.newGame({ seed = seed, now = T0, unlockAll = true, yen = yen })
			local breeds = {}
			for _, b in g.sim.config.Breeds.list do
				if b.tier == tier then
					table.insert(breeds, b)
				end
			end
			T.expect(#breeds).toBeGreaterThan(0)
			local level = 0
			while Herd.capacity(g.state) < count and level < 14 do
				level += 1
				g.sim:mutate(g.state, g.now, function(state, _ctx)
					state.facilities.levels.pens = level
					Mods.invalidate(state)
				end)
			end
			T.expect(Herd.capacity(g.state)).toBeGreaterThanOrEqual(count)
			if late then
				g.sim:mutate(g.state, g.now, function(state, _ctx)
					state.facilities.levels.barn = 10
					state.facilities.levels.feed_mill = 10
					state.facilities.levels.bunkhouse = 10
					Mods.invalidate(state)
				end)
				local roles = g.sim.config.StaffRoles
				for _, roleId in { "groomer", "ranch_hand" } do
					local cap = Staff.cap(g.state, roleId, g.sim.config)
					T.expect(cap).toBe(roles.byId[roleId].maxCount)
					for _ = 1, cap do
						local ok, res = g:cmd("Staff.Hire", { roleId = roleId })
						if not ok then
							T.fail(`Staff.Hire {roleId}: {tostring(res)}`)
						end
					end
					while Staff.level(g.state, roleId) < roles.MAX_LEVEL do
						local ok, res = g:cmd("Staff.Train", { roleId = roleId })
						if not ok then
							T.fail(`Staff.Train {roleId}: {tostring(res)}`)
						end
					end
				end
				g:advance(2, 1)
				-- a full trained Groomer crew: about 70% of ideal manual care (StaffRoles groomer desc)
				T.expect(Mods.get(g.state, "auto.care", 0)).toBeGreaterThan(0.6)
				T.expect(Mods.get(g.state, "auto.feed", 0)).toBeGreaterThan(0)
				g.state.wallet.yen = yen
			end
			local added = 0
			for wave = 1, 4 do
				local n = (count * wave) // 4 - added
				g.sim:mutate(g.state, g.now, function(state, ctx)
					for i = 1, n do
						local breed = breeds[(added + i - 1) % #breeds + 1]
						Herd.createCalf(state, { breedId = breed.id, genes = midGenes(breed) }, ctx)
					end
				end)
				added += n
				g:advance(30 * tier, 5)
			end
			T.expect(Herd.count(g.state)).toBe(count)
			g:events()
			return g
		end

		-- Buys `productId` on a copy of the ranch and runs it through the server pump (ConsumeSkip slices +
		-- sim:fastForward). Returns the wallet change and the game after the skip.
		local function skip(base: any, productId: string): (number, any, string)
			local g = setmetatable({ sim = base.sim, state = base:copy(), now = base.now }, getmetatable(base))
			local before = Wallet.balance(g.state)
			local sold0 = Stats.get(g.state, "cows.sold")
			local sales, restocks, offlineSales = 0, 0, 0
			T.expect((g:cmd("Monetization.GrantProduct", { productId = productId, purchaseId = "leap-" .. productId }, true))).toBe(true)
			local guard = 0
			while Monetization.pendingSkip(g.state) > 0 and guard < 1000 do
				guard += 1
				local ok, r = g:cmd("Monetization.ConsumeSkip", { seconds = Products.SKIP_SLICE }, true)
				T.expect(ok).toBe(true)
				g:fastForward(r.consumed)
				for _, e in g:events() do
					if e.name == "Market.CowSold" then
						sales += 1
						if e.payload.offline then
							offlineSales += 1
						end
					elseif e.name == "Herd.CalfBought" and e.payload.restock then
						restocks += 1
					end
				end
			end
			T.expect(Monetization.pendingSkip(g.state)).toBe(0)
			local info = string.format("sold %d (%d offline sale events of %d), %d restocks, herd %d", Stats.get(g.state, "cows.sold") - sold0, offlineSales, sales, restocks, Herd.count(g.state))
			return Wallet.balance(g.state) - before, g, info
		end

		local STAGES = {
			{ name = "early", seed = 101, tier = 1, count = 2, yen = 1800 },
			{ name = "mid", seed = 102, tier = 3, count = 8, yen = 400000 },
			{ name = "late", seed = 103, tier = 5, count = 16, yen = 60000000, late = true },
		}
		for _, stage in STAGES do
			T.it(`leaves the buyer richer and scales with its length on a {stage.name} ranch`, function()
				local g = ranch(stage.seed, stage.tier, stage.count, stage.yen, stage.late)
				local sold0 = Stats.get(g.state, "cows.sold")
				local net30, _, info30 = skip(g, "skip_30m")
				local net2h, after, info2h = skip(g, "skip_2h")
				local report = string.format("%s ranch (%d animals): skip_30m %+d yen [%s], skip_2h %+d yen [%s] (%.2fx)", stage.name, stage.count, net30, info30, net2h, info2h, if net30 > 0 then net2h / net30 else 0)
				print("[skip measure] " .. report) -- reported for the pacing review (round H)
				if net30 < 0 or net2h < 0 or net2h < 3 * net30 then
					T.fail(report)
				end
				T.expect(Stats.get(after.state, "cows.sold")).toBeGreaterThan(sold0)
				-- the pens were restocked as animals sold: not empty after two hours
				T.expect(Herd.count(after.state)).toBeGreaterThan(0)
			end)
		end
	end)

	T.describe("Monetization helpers", function()
		T.it("makes injective, path-safe receipt keys", function()
			T.expect(Monetization.receiptKey("abc-123_X")).toBe("abc-123_X")
			T.expect(Monetization.receiptKey("a/b")).toBe("a:2Fb")
			T.expect(Monetization.receiptKey("a:2Fb")).toBe("a:3A2Fb")
			T.expect(Monetization.receiptKey("a b.c")).toBe("a:20b:2Ec")
			local key = Monetization.receiptKey("{weird}/id:with spaces")
			T.expect(string.match(key, "^[%w_%-:%.]+$")).never.toBeNil()
		end)

		T.it("quotes only products with yen", function()
			local g = Helpers.newGame({ seed = 50 })
			T.expect(Monetization.quoteYen(g.state, "skip_2h", g.sim.config)).toBe(0)
			T.expect(Monetization.quoteYen(g.state, "nope", g.sim.config)).toBe(0)
			T.expect(Monetization.quoteYen(g.state, "yen_s", g.sim.config)).toBe(20 * 600)
		end)

		T.it("is deterministic", function()
			local function play(): any
				local g = Helpers.newGame({ seed = 77, now = 1700000000 })
				g:cmd("Monetization.GrantPass", { passId = "vip" }, true)
				g:cmd("Monetization.GrantProduct", { productId = "yen_m", purchaseId = "x1" }, true)
				g:cmd("Monetization.GrantProduct", { productId = "skip_30m", purchaseId = "x2" }, true)
				g:advance(30, 1)
				g:cmd("Monetization.ConsumeSkip", { seconds = 30 }, true)
				return g.state.monetization
			end
			T.expect(play()).toEqual(play())
		end)

		T.it("ships consistent product config", function()
			for _, product in Products.list do
				T.expect(Products.byId[product.id]).toBe(product)
				T.expect(Products.categoryById[product.category]).never.toBeNil()
				T.expect(#product.lines).toBeGreaterThan(0)
				if product.effects.boosts then
					for _, boost in product.effects.boosts do
						T.expect(boost.seconds).toBeGreaterThan(0)
					end
				end
			end
			for _, pass in Products.passes do
				T.expect(Products.passById[pass.id]).toBe(pass)
				T.expect(#pass.mods).toBeGreaterThan(0)
			end
		end)
	end)
end
