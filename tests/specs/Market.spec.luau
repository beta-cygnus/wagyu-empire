--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Market = require("../../src/shared/Core/Systems/Market")
local Grading = require("../../src/shared/Core/Lib/Grading")
local Herd = require("../../src/shared/Core/Systems/Herd")
local Reputation = require("../../src/shared/Core/Systems/Reputation")
local Cattle = require("../../src/shared/Core/Lib/Cattle")
local Sim = require("../../src/shared/Core/Sim")
local Registry = require("../../src/shared/Core/Registry")
local MarketTuning = require("../../src/shared/Config/MarketTuning")

-- 2026-01-01 00:00:00 UTC, a Thursday (unix day 20454; day 0 was a Thursday too).
local T0 = 1767225600
local DAY = 86400

local function plainCtx(game: any, now: number?): any
	return {
		now = now or game.now,
		dt = 0,
		offline = false,
		server = true,
		rng = nil,
		config = game.sim.config,
		emit = function(_name: string, _payload: any?) end,
	}
end

type CowOpts = { id: string, stage: string?, keep: boolean?, marbling: number?, fat: number?, stars: number? }

-- Builds a cow with the real Cattle.newCow and adds it through Herd.addCow.
local function addCow(state: any, config: any, now: number, o: CowOpts): any
	local breedId = config.Breeds.list[1].id
	local genes = { marbling = 60, growth = 60, frame = 70, temperament = 70, vitality = 60 }
	local cow: any = Cattle.newCow({ id = o.id, name = "Cow " .. o.id, breedId = breedId, sex = "F", genes = genes }, config)
	cow.stars = o.stars or 1
	cow.stage = o.stage or "finished"
	cow.marbling = o.marbling or 40
	cow.health = 90
	cow.calm = 85
	cow.stress = 5
	cow.fat = o.fat or 80
	cow.age = Grading.idealAge(cow.stars, state) * 1.3
	cow.weight = Cattle.targetWeight(cow, config)
	cow.keep = o.keep
	local ctx = {
		now = now,
		dt = 0,
		offline = false,
		server = true,
		config = config,
		emit = function(_n: string, _p: any?) end,
	}
	local ok = Herd.addCow(state, cow, ctx :: any)
	assert(ok, "test setup: Herd.addCow refused the cow (pens full?)")
	return Herd.getCow(state, o.id)
end

local function sumLines(lines: { any }): number
	local s = 0
	for _, l in lines do
		s += l.value
	end
	return s
end

local function findEvent(events: { any }, name: string): any?
	for _, e in events do
		if e.name == name then
			return e
		end
	end
	return nil
end

local function registryList(): { any }
	local r: any = Registry
	if type(r.list) == "table" then
		return table.clone(r.list)
	elseif type(r.systems) == "table" then
		return table.clone(r.systems)
	elseif type(r.all) == "function" then
		return table.clone(r.all())
	end
	return table.clone(r)
end

-- A sim whose only difference from the real one is a test system contributing auto.sell = 1
-- (plus any extra flat modifiers given).
local function autoSellSim(extra: { [string]: number }?): any
	local systems = registryList()
	table.insert(systems, {
		name = "TestAutoSell",
		contribute = function(_state: any, add: any, _ctx: any)
			add("auto.sell", "flat", 1)
			if extra then
				for key, value in extra do
					add(key, "flat", value)
				end
			end
		end,
	})
	return Sim.new({ systems = systems })
end

return function(T: TestKit.T)
	T.describe("Market.indexAt (pure market)", function()
		T.it("is a pure function of time", function()
			local config = Helpers.newGame().sim.config
			for i = 0, 50 do
				local t = T0 + i * 977
				T.expect(Market.indexAt("auction", t, config)).toBe(Market.indexAt("auction", t, config))
				T.expect(Market.indexAt("cuts", t, config)).toBe(Market.indexAt("cuts", t, config))
			end
		end)

		T.it("accepts the aggregator or MarketTuning itself", function()
			local config = Helpers.newGame().sim.config
			T.expect(Market.indexAt("auction", T0 + 1234, config)).toBe(Market.indexAt("auction", T0 + 1234, MarketTuning))
		end)

		T.it("keeps the smooth index inside its bounds, mean-reverting around 1", function()
			local config = Helpers.newGame().sim.config
			local sum, n = 0, 0
			local lo, hi = math.huge, -math.huge
			for i = 0, 30 * 144 do
				local v = Market.baseIndexAt("auction", T0 + i * 600, config)
				sum += v
				n += 1
				lo = math.min(lo, v)
				hi = math.max(hi, v)
			end
			T.expect(lo).toBeGreaterThanOrEqual(0.7)
			T.expect(hi).toBeLessThanOrEqual(1.4)
			T.expect(sum / n).toBeGreaterThan(0.9)
			T.expect(sum / n).toBeLessThan(1.1)
			T.expect(hi - lo).toBeGreaterThan(0.15) -- it actually moves
		end)

		T.it("moves smoothly second to second", function()
			local config = Helpers.newGame().sim.config
			for i = 0, 300 do
				local t = T0 + 5000 + i
				local d = math.abs(Market.baseIndexAt("cuts", t + 1, config) - Market.baseIndexAt("cuts", t, config))
				T.expect(d).toBeLessThan(0.01)
			end
		end)

		T.it("returns 1 for an unknown channel and survives hostile times", function()
			local config = Helpers.newGame().sim.config
			T.expect(Market.indexAt("nope", T0, config)).toBe(1)
			local v = Market.indexAt("auction", 0 / 0, config)
			T.expect(v == v).toBe(true)
			T.expect(Market.indexAt("auction", -1e9, config)).toBeGreaterThan(0)
		end)

		T.it("includes active event multipliers", function()
			local config = Helpers.newGame().sim.config
			local t = T0 + 5 * 3600 + 60 -- inside an Auction Festival (first 10 minutes of the hour)
			local expected = Market.baseIndexAt("auction", t, config) * Market.eventMult("auction", t, config)
			T.expect(Market.indexAt("auction", t, config)).toBeCloseTo(expected, 1e-3)
			T.expect(Market.eventMult("auction", t, config)).toBeGreaterThan(1)
		end)
	end)

	T.describe("Market.eventsAt / upcomingEvents", function()
		T.it("runs the Auction Festival in the first 10 minutes of every hour", function()
			local config = Helpers.newGame().sim.config
			local ev = findEvent(Market.eventsAt(T0 + 3 * 3600 + 30, config), "Auction Festival")
			T.expect(ev).never.toBeNil()
			local e: any = ev
			T.expect(e.id).toBe("auction_festival")
			T.expect(e.startsAt).toBe(T0 + 3 * 3600)
			T.expect(e.endsAt).toBe(T0 + 3 * 3600 + 600)
			T.expect(e.effect.auction).toBeGreaterThan(1)
			T.expect(type(e.icon)).toBe("string")
			T.expect(type(e.desc)).toBe("string")
			T.expect(findEvent(Market.eventsAt(T0 + 3 * 3600 + 700, config), "Auction Festival")).toBeNil()
		end)

		T.it("runs the Weekend Export Boom on Saturday and Sunday UTC only", function()
			local config = Helpers.newGame().sim.config
			T.expect(findEvent(Market.eventsAt(T0 + 1 * DAY + 4000, config), "Weekend Export Boom")).toBeNil() -- Friday
			local sat: any = findEvent(Market.eventsAt(T0 + 2 * DAY + 4000, config), "Weekend Export Boom")
			T.expect(sat).never.toBeNil()
			T.expect(sat.startsAt).toBe(T0 + 2 * DAY)
			T.expect(sat.endsAt).toBe(T0 + 4 * DAY)
			T.expect(findEvent(Market.eventsAt(T0 + 3 * DAY + 80000, config), "Weekend Export Boom")).never.toBeNil()
			T.expect(findEvent(Market.eventsAt(T0 + 4 * DAY + 4000, config), "Weekend Export Boom")).toBeNil() -- Monday
		end)

		T.it("schedules seeded gluts deterministically inside their slots", function()
			local config = Helpers.newGame().sim.config
			local def = MarketTuning.eventsById.market_glut
			local found = 0
			local t = T0
			while t < T0 + 10 * DAY do
				local g: any = findEvent(Market.eventsAt(t, config), "Market Glut")
				if g then
					found += 1
					T.expect(g.endsAt - g.startsAt).toBe(def.duration)
					local slot = def.slot :: number
					T.expect(math.floor(g.startsAt / slot)).toBe(math.floor((g.endsAt - 1) / slot))
					t = g.endsAt
				else
					t += 300
				end
			end
			T.expect(found).toBeGreaterThan(0)
		end)

		T.it("lists upcoming events in start order, all in the future", function()
			local config = Helpers.newGame().sim.config
			local now = T0 + 1800
			local list = Market.upcomingEvents(now, 6 * 3600, config)
			T.expect(#list).toBeGreaterThan(0)
			local prev = -math.huge
			for _, e in list do
				T.expect(e.startsAt).toBeGreaterThan(now)
				T.expect(e.startsAt).toBeLessThanOrEqual(now + 6 * 3600)
				T.expect(e.startsAt).toBeGreaterThanOrEqual(prev)
				prev = e.startsAt
			end
			local festival = false
			for _, e in list do
				if e.id == "auction_festival" and e.startsAt == T0 + 3600 then
					festival = true
				end
			end
			T.expect(festival).toBe(true)
		end)
	end)

	T.describe("Market saturation", function()
		T.it("lowers your own price after a sale and recovers with time", function()
			local game = Helpers.newGame({ now = T0 })
			local ctx = plainCtx(game)
			T.expect(Market.saturation(game.state, "auction", ctx)).toBe(1)
			Market.recordSale(game.state, "auction", 2000, ctx)
			local hit = Market.saturation(game.state, "auction", ctx)
			T.expect(hit).toBeLessThan(1)
			T.expect(hit).toBeGreaterThanOrEqual(MarketTuning.SATURATION.MIN_FACTOR)
			local later = Market.saturation(game.state, "auction", plainCtx(game, game.now + 900))
			T.expect(later).toBeGreaterThan(hit)
			-- the cuts channel is independent
			T.expect(Market.saturation(game.state, "cuts", ctx)).toBe(1)
		end)

		T.it("dumping hurts more than pacing", function()
			local game = Helpers.newGame({ now = T0 })
			Market.recordSale(game.state, "auction", 300, plainCtx(game))
			Market.recordSale(game.state, "auction", 300, plainCtx(game))
			local dumped = Market.saturation(game.state, "auction", plainCtx(game))
			local paced = Helpers.newGame({ now = T0 })
			Market.recordSale(paced.state, "auction", 300, plainCtx(paced, T0 - 1200))
			Market.recordSale(paced.state, "auction", 300, plainCtx(paced, T0))
			T.expect(Market.saturation(paced.state, "auction", plainCtx(paced, T0))).toBeGreaterThan(dumped)
		end)

		T.it("ignores unknown channels and hostile kg", function()
			local game = Helpers.newGame({ now = T0 })
			local ctx = plainCtx(game)
			local before = table.clone(game.state.market.sat)
			Market.recordSale(game.state, "nope", 100, ctx)
			Market.recordSale(game.state, "auction", -5, ctx)
			Market.recordSale(game.state, "auction", 0 / 0, ctx)
			Market.recordSale(game.state, "auction", math.huge, ctx)
			Market.recordSale(game.state, 42 :: any, 100, ctx)
			T.expect(game.state.market.sat).toEqual(before)
		end)

		T.it("decays during a time skip although ctx.now stands still", function()
			local game = Helpers.newGame({ now = T0 })
			local config = game.sim.config
			Market.recordSale(game.state, "auction", 2000, plainCtx(game))
			local hit = Market.saturation(game.state, "auction", plainCtx(game))
			game.sim:fastForward(game.state, 1800, game.now)
			-- 1800 s = 6 half-lives of 300 s: 2000 kg -> 31.25 kg
			T.expect(Market.load(game.state, "auction", game.now, config)).toBeCloseTo(31.25, 1)
			T.expect(Market.saturation(game.state, "auction", plainCtx(game))).toBeGreaterThan(hit)
		end)

		T.it("decays the same online for any step size", function()
			local a = Helpers.newGame({ now = T0 })
			local b = Helpers.newGame({ now = T0 })
			Market.recordSale(a.state, "auction", 2000, plainCtx(a))
			Market.recordSale(b.state, "auction", 2000, plainCtx(b))
			a:advance(600, 1)
			b:advance(600, 10)
			local la = Market.load(a.state, "auction", a.now, a.sim.config)
			local lb = Market.load(b.state, "auction", b.now, b.sim.config)
			T.expect(la).toBeCloseTo(500, 1)
			T.expect(lb).toBeCloseTo(la, 0.5)
		end)

		T.it("decays the same whatever the step size", function()
			local a = Helpers.newGame({ now = T0, seed = 3 })
			local b = Helpers.newGame({ now = T0, seed = 3 })
			Market.recordSale(a.state, "auction", 800, plainCtx(a))
			Market.recordSale(b.state, "auction", 800, plainCtx(b))
			a:advance(120, 1)
			b:advance(120, 10)
			local la = Market.load(a.state, "auction", a.now, a.sim.config)
			local lb = Market.load(b.state, "auction", b.now, b.sim.config)
			T.expect(la).toBeCloseTo(lb, 1e-6)
			T.expect(la).toBeGreaterThan(0)
		end)
	end)

	T.describe("Market.quoteCow / quoteCuts", function()
		T.it("quotes without touching the persisted rng and explains every yen", function()
			local game = Helpers.newGame({ now = T0 + 1800, seed = 5 })
			local cow = addCow(game.state, game.sim.config, game.now, { id = "q1" })
			local rngBefore = table.clone(game.state.meta.rng)
			local q = Market.quoteCow(game.state, cow, plainCtx(game))
			T.expect(game.state.meta.rng).toEqual(rngBefore)
			T.expect(q.total).toBeGreaterThan(0)
			T.expect(sumLines(q.lines)).toBe(q.total)
			T.expect(q.pricePerKg).toBeGreaterThan(0)
			T.expect(q.estimate.bmsMin).toBeLessThanOrEqual(q.estimate.bmsMax)
			local again = Market.quoteCow(game.state, cow, plainCtx(game))
			T.expect(again.total).toBe(q.total)
		end)

		T.it("pays more for better quality", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			local low = addCow(game.state, game.sim.config, game.now, { id = "lo", fat = 20 })
			local high = addCow(game.state, game.sim.config, game.now, { id = "hi", fat = 95, marbling = 80 })
			local ctx = plainCtx(game)
			T.expect(Market.quoteCow(game.state, high, ctx).total).toBeGreaterThan(Market.quoteCow(game.state, low, ctx).total)
		end)

		T.it("prices cuts by quality and kg and rejects nonsense", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			local ctx = plainCtx(game)
			local cuts = game.sim.config.Cuts
			local cutId = cuts.list[1].id
			local q1 = Market.quoteCuts(game.state, cutId, 1, 10, ctx)
			local q5 = Market.quoteCuts(game.state, cutId, 5, 10, ctx)
			T.expect(q1).toBeGreaterThan(0)
			T.expect(q5).toBeGreaterThan(q1)
			T.expect(Market.quoteCuts(game.state, cutId, 3, 20, ctx)).toBeGreaterThan(Market.quoteCuts(game.state, cutId, 3, 10, ctx))
			T.expect(Market.quoteCuts(game.state, "no_such_cut", 3, 10, ctx)).toBe(0)
			T.expect(Market.quoteCuts(game.state, cutId, 3, 0, ctx)).toBe(0)
			T.expect(Market.quoteCuts(game.state, cutId, 3, -4, ctx)).toBe(0)
			T.expect(Market.quoteCuts(game.state, cutId, 3, 0 / 0, ctx)).toBe(0)
			T.expect(Market.quoteCuts(game.state, cutId, 0 / 0, 10, ctx)).toBe(q1)
			T.expect(Market.quoteCuts(game.state, cutId, 99, 10, ctx)).toBe(q5)
		end)
	end)

	T.describe("Market.SellCow", function()
		T.it("grades, pays, removes, records and emits the reveal payload", function()
			local game = Helpers.newGame({ now = T0 + 1800, seed = 9 })
			addCow(game.state, game.sim.config, game.now, { id = "s1", stars = 2 })
			game:events()
			local yenBefore = game.state.wallet.yen
			local ok, res = game:cmd("Market.SellCow", { cowId = "s1" })
			T.expect(ok).toBe(true)
			T.expect(res.total).toBeGreaterThan(0)
			T.expect(game.state.wallet.yen).toBe(yenBefore + res.total)
			T.expect(Herd.getCow(game.state, "s1")).toBeNil()
			T.expect(sumLines(res.lines)).toBe(res.total)
			T.expect(res.channel).toBe("auction")
			T.expect(res.auto).toBe(false)
			T.expect(res.personalBest).toBe(true)
			T.expect(res.cow.id).toBe("s1")
			T.expect(res.cow.stars).toBe(2)
			T.expect(res.cowId).toBe("s1")
			T.expect(type(res.grade.label)).toBe("string")
			T.expect(#res.explain.reasons).toBeGreaterThan(0)

			T.expect(game.state.stats["cows.sold"]).toBe(1)
			T.expect(game.state.stats["cows.graded." .. res.grade.label]).toBe(1)
			T.expect(game.state.stats["sales.auction.yen"]).toBe(res.total)
			T.expect(game.state.stats["best.sale"]).toBe(res.total)
			T.expect(game.state.stats["best.bms"]).toBe(res.grade.bms)
			T.expect(#game.state.market.history).toBe(1)
			T.expect(game.state.market.history[1].label).toBe(res.grade.label)
			T.expect(Market.load(game.state, "auction", game.now, game.sim.config)).toBeGreaterThan(0)

			local sold = findEvent(game:events(), "Market.CowSold")
			T.expect(sold).never.toBeNil()
			local p: any = (sold :: any).payload
			T.expect(p.total).toBe(res.total)
			T.expect(p.grade.label).toBe(res.grade.label)
			T.expect(p.cow.name).toBe("Cow s1")
		end)

		T.it("lands inside the quoted estimate window", function()
			local game = Helpers.newGame({ now = T0 + 1800, seed = 21 })
			local cow = addCow(game.state, game.sim.config, game.now, { id = "w1", marbling = 63 })
			local q = Market.quoteCow(game.state, cow, plainCtx(game))
			local ok, res = game:cmd("Market.SellCow", { cowId = "w1" })
			T.expect(ok).toBe(true)
			T.expect(res.grade.bms).toBeGreaterThanOrEqual(q.estimate.bmsMin)
			T.expect(res.grade.bms).toBeLessThanOrEqual(q.estimate.bmsMax)
		end)

		T.it("rejects hostile or invalid args without changing anything", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			addCow(game.state, game.sim.config, game.now, { id = "r1" })
			local before = table.clone(game.state.herd.cows)
			local yen = game.state.wallet.yen
			local cases: { { any } } = {
				{ nil, "BadArgs" },
				{ "r1", "BadArgs" },
				{ {}, "BadArgs" },
				{ { cowId = 5 }, "BadArgs" },
				{ { cowId = 0 / 0 }, "BadArgs" },
				{ { cowId = "" }, "BadArgs" },
				{ { cowId = string.rep("x", 1000) }, "BadArgs" },
				{ { cowId = "nope" }, "NotFound" },
			}
			for _, case in cases do
				local ok, code = game:cmd("Market.SellCow", case[1])
				T.expect(ok).toBe(false)
				T.expect(code).toBe(case[2])
			end
			T.expect(game.state.wallet.yen).toBe(yen)
			T.expect(game.state.herd.cows).toEqual(before)
			T.expect(game.state.stats["cows.sold"] or 0).toBe(0)
		end)

		T.it("refuses locked cows and calves", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			addCow(game.state, game.sim.config, game.now, { id = "l1" })
			addCow(game.state, game.sim.config, game.now, { id = "c1", stage = "calf" })
			Herd.setLock(game.state, "l1", "breeding")
			local ok1, code1 = game:cmd("Market.SellCow", { cowId = "l1" })
			T.expect(ok1).toBe(false)
			T.expect(code1).toBe("Busy")
			local ok2, code2 = game:cmd("Market.SellCow", { cowId = "c1" })
			T.expect(ok2).toBe(false)
			T.expect(code2).toBe("NotReady")
			T.expect(Herd.getCow(game.state, "l1")).never.toBeNil()
			T.expect(Herd.getCow(game.state, "c1")).never.toBeNil()
		end)

		T.it("reports a personal best only when the record is beaten", function()
			local game = Helpers.newGame({ now = T0 + 1800, seed = 4 })
			addCow(game.state, game.sim.config, game.now, { id = "b1", fat = 95, marbling = 80, stars = 3 })
			addCow(game.state, game.sim.config, game.now, { id = "b2", fat = 20, marbling = 10, stars = 1 })
			local _, first = game:cmd("Market.SellCow", { cowId = "b1" })
			local _, second = game:cmd("Market.SellCow", { cowId = "b2" })
			T.expect(first.personalBest).toBe(true)
			T.expect(second.personalBest).toBe(false)
			T.expect(game.state.stats["cows.sold"]).toBe(2)
		end)

		T.it("credits sale reputation exactly once (Reputation.onEvent skips a payload with numeric rep)", function()
			local game = Helpers.newGame({ now = T0 + 1800, seed = 5 })
			addCow(game.state, game.sim.config, game.now, { id = "rp1", stars = 2 })
			local before = Reputation.points(game.state)
			local ok, res = game:cmd("Market.SellCow", { cowId = "rp1" })
			T.expect(ok).toBe(true)
			game:advance(1, 1) -- make sure queued events have been dispatched
			local expected = Reputation.saleValue(res.grade, res.total, "auction", game.sim.config)
				* game:mod("reputation.gain", 1)
			T.expect(res.repMult).toBe(1)
			T.expect(res.rep).toBeCloseTo(expected, 0.02)
			T.expect(Reputation.points(game.state) - before).toBeCloseTo(res.rep, 0.02)
		end)

		T.it("adds the Auction Festival reputation bonus on top", function()
			local now = T0 + 3600 + 60 -- minute 1 of the hour: festival running
			local game = Helpers.newGame({ now = now, seed = 5 })
			addCow(game.state, game.sim.config, game.now, { id = "rp2", stars = 2 })
			local before = Reputation.points(game.state)
			local ok, res = game:cmd("Market.SellCow", { cowId = "rp2" })
			T.expect(ok).toBe(true)
			game:advance(1, 1)
			local mult = Market.eventMult("rep", now, game.sim.config)
			T.expect(mult).toBeGreaterThan(1)
			T.expect(res.repMult).toBe(mult)
			local base = Reputation.saleValue(res.grade, res.total, "auction", game.sim.config)
				* game:mod("reputation.gain", 1)
			T.expect(res.rep).toBeCloseTo(base * mult, 0.05)
			T.expect(Reputation.points(game.state) - before).toBeCloseTo(res.rep, 0.05)
		end)

		T.it("is deterministic for the same seed and inputs", function()
			local function run(): any
				local game = Helpers.newGame({ now = T0 + 1800, seed = 77 })
				addCow(game.state, game.sim.config, game.now, { id = "d1", marbling = 58 })
				addCow(game.state, game.sim.config, game.now, { id = "d2", marbling = 33 })
				game:cmd("Market.SellCow", { cowId = "d2" })
				game:cmd("Market.SellCow", { cowId = "d1" })
				return game.state
			end
			local a, b = run(), run()
			T.expect(a.market).toEqual(b.market)
			T.expect(a.wallet).toEqual(b.wallet)
			T.expect(a.stats).toEqual(b.stats)
		end)
	end)

	T.describe("Market.SellAllFinished", function()
		T.it("sells finished, unlocked, non-keep cows and saturates as it goes", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			addCow(game.state, game.sim.config, game.now, { id = "a1" })
			addCow(game.state, game.sim.config, game.now, { id = "a2", keep = true })
			local ok, res = game:cmd("Market.SellAllFinished", {})
			T.expect(ok).toBe(true)
			T.expect(res.count).toBe(1)
			T.expect(res.sales[1].cowId).toBe("a1")
			T.expect(res.total).toBe(res.sales[1].total)
			T.expect(Herd.getCow(game.state, "a2")).never.toBeNil()
		end)

		T.it("returns NotReady when nothing is finished, and rejects non-table args", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			addCow(game.state, game.sim.config, game.now, { id = "g1", stage = "grower" })
			local ok, code = game:cmd("Market.SellAllFinished", {})
			T.expect(ok).toBe(false)
			T.expect(code).toBe("NotReady")
			local ok2, code2 = game:cmd("Market.SellAllFinished", "all" :: any)
			T.expect(ok2).toBe(false)
			T.expect(code2).toBe("BadArgs")
		end)
	end)

	T.describe("Market.SetPolicy", function()
		T.it("updates only the given fields", function()
			local game = Helpers.newGame()
			local ok, p = game:cmd("Market.SetPolicy", { minQuality = 4 })
			T.expect(ok).toBe(true)
			T.expect(p).toEqual({ enabled = true, minQuality = 4, holdForEvent = false, offlineSell = true, offlineRestock = true })
			local ok2, p2 = game:cmd("Market.SetPolicy", { enabled = false, holdForEvent = true })
			T.expect(ok2).toBe(true)
			T.expect(p2).toEqual({ enabled = false, minQuality = 4, holdForEvent = true, offlineSell = true, offlineRestock = true })
			T.expect(game.state.market.policy).toEqual(p2)
			local ok3, p3 = game:cmd("Market.SetPolicy", { offlineSell = false })
			T.expect(ok3).toBe(true)
			T.expect(p3.offlineSell).toBe(false)
			T.expect(game.state.market.policy.offlineSell).toBe(false)
			local ok4, p4 = game:cmd("Market.SetPolicy", { offlineRestock = false })
			T.expect(ok4).toBe(true)
			T.expect(p4.offlineRestock).toBe(false)
			T.expect(p4.offlineSell).toBe(false)
			T.expect(game.state.market.policy.offlineRestock).toBe(false)
			game:advance(1, 1)
			T.expect(game.state.derived.market.autoSell.offlineRestock).toBe(false)
		end)

		T.it("rejects hostile args without changing the policy", function()
			local game = Helpers.newGame()
			local before = table.clone(game.state.market.policy)
			local bad: { any } = {
				nil,
				5,
				{},
				{ unknown = true },
				{ minQuality = 0 },
				{ minQuality = 6 },
				{ minQuality = 2.5 },
				{ minQuality = 0 / 0 },
				{ minQuality = math.huge },
				{ minQuality = "5" },
				{ enabled = "yes" },
				{ holdForEvent = 1 },
				{ enabled = true, minQuality = 9 },
				{ offlineSell = "no" },
				{ offlineSell = 0, enabled = true },
				{ offlineRestock = "yes" },
				{ offlineRestock = 1, offlineSell = true },
			}
			for i = 1, 17 do
				local ok, code = game:cmd("Market.SetPolicy", bad[i])
				T.expect(ok).toBe(false)
				T.expect(code).toBe("BadArgs")
			end
			T.expect(game.state.market.policy).toEqual(before)
		end)
	end)

	T.describe("Market auto-sell", function()
		T.it("sells finished cows in step when auto.sell > 0, honouring keep", function()
			local sim = autoSellSim()
			local now = T0 + 1800
			local state = sim:createState(now, 12)
			addCow(state, sim.config, now, { id = "x1" })
			addCow(state, sim.config, now, { id = "x2", keep = true })
			sim:drainEvents(state)
			sim:step(state, 5, now + 5)
			T.expect(Herd.getCow(state, "x1")).toBeNil()
			T.expect(Herd.getCow(state, "x2")).never.toBeNil()
			local sold = findEvent(sim:drainEvents(state), "Market.CowSold")
			T.expect(sold).never.toBeNil()
			T.expect((sold :: any).payload.auto).toBe(true)
			T.expect(state.market.history[1].auto).toBe(true)
		end)

		T.it("does nothing when the policy is disabled or the quality bar is not met", function()
			local sim = autoSellSim()
			local now = T0 + 1800
			local state = sim:createState(now, 12)
			addCow(state, sim.config, now, { id = "y1", fat = 10 })
			local ok = sim:command(state, "Market.SetPolicy", { enabled = false }, now)
			T.expect(ok).toBe(true)
			sim:step(state, 6, now + 6)
			T.expect(Herd.getCow(state, "y1")).never.toBeNil()
			sim:command(state, "Market.SetPolicy", { enabled = true, minQuality = 4 }, now + 6)
			sim:step(state, 6, now + 12)
			T.expect(Herd.getCow(state, "y1")).never.toBeNil()
			sim:command(state, "Market.SetPolicy", { minQuality = 1 }, now + 12)
			sim:step(state, 6, now + 18)
			T.expect(Herd.getCow(state, "y1")).toBeNil()
		end)

		T.it("leaves cows to the butchery auto-queue when its policy would take them", function()
			local sim = autoSellSim({ ["auto.process"] = 1 })
			local now = T0 + 1800
			local state: any = sim:createState(now, 12)
			local cow = addCow(state, sim.config, now, { id = "bu1", marbling = 40 })
			local ctx: any = { now = now, dt = 0, offline = false, server = true, config = sim.config, emit = function() end }
			if type(state.processing) ~= "table" then
				state.processing = {}
			end
			state.processing.auto = { enabled = true, minBms = 0 }
			-- butchery not unlocked yet: auto-sell still takes the cow
			state.unlocks["sys.processing"] = nil
			local ok0, why0 = Market.autoSellEligible(state, cow, ctx)
			T.expect(ok0).toBe(true)
			T.expect(why0).toBe("ok")
			state.unlocks["sys.processing"] = true
			local ok1, why1 = Market.autoSellEligible(state, cow, ctx)
			T.expect(ok1).toBe(false)
			T.expect(why1).toBe("butchery")
			local est = Grading.estimate(cow, state, ctx)
			state.processing.auto.minBms = est.bmsMax
			T.expect(Market.butcheryClaims(state, cow, ctx)).toBe(true)
			if est.bmsMax < 12 then
				state.processing.auto.minBms = est.bmsMax + 1
				T.expect(Market.butcheryClaims(state, cow, ctx)).toBe(false)
				T.expect((Market.autoSellEligible(state, cow, ctx))).toBe(true)
			end
			state.processing.auto = { enabled = false, minBms = 0 }
			T.expect(Market.butcheryClaims(state, cow, ctx)).toBe(false)
		end)

		T.it("ignores the butchery policy while auto.process is off", function()
			local sim = autoSellSim()
			local now = T0 + 1800
			local state: any = sim:createState(now, 12)
			local cow = addCow(state, sim.config, now, { id = "bu2" })
			local ctx: any = { now = now, dt = 0, offline = false, server = true, config = sim.config, emit = function() end }
			if type(state.processing) ~= "table" then
				state.processing = {}
			end
			state.processing.auto = { enabled = true, minBms = 0 }
			state.unlocks["sys.processing"] = true
			T.expect(Market.butcheryClaims(state, cow, ctx)).toBe(false)
			T.expect((Market.autoSellEligible(state, cow, ctx))).toBe(true)
		end)

		T.it("is idle without the auto.sell modifier", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			addCow(game.state, game.sim.config, game.now, { id = "z1" })
			T.expect(game:mod("auto.sell", 0)).toBe(0)
			game:advance(30, 1)
			T.expect(Herd.getCow(game.state, "z1")).never.toBeNil()
		end)

		T.it("sells finished cows during offline catch-up without a Sales Agent (BH round D)", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			T.expect(game:mod("auto.sell", 0)).toBe(0)
			addCow(game.state, game.sim.config, game.now, { id = "of1" })
			addCow(game.state, game.sim.config, game.now, { id = "of2", keep = true })
			game:events()
			local yenBefore = game.state.wallet.yen
			local summary: any = game:offline(1200)
			T.expect(summary).never.toBeNil()
			T.expect(Herd.getCow(game.state, "of1")).toBeNil()
			T.expect(Herd.getCow(game.state, "of2")).never.toBeNil()
			T.expect(game.state.wallet.yen).toBeGreaterThan(yenBefore)
			-- Round H (ORCH): the offline restock may refill of1's pen and that calf may
			-- also finish and sell inside the same gap, so look of1's sale up by id
			-- instead of assuming it is the newest history entry or the first event.
			local entry: any = nil
			for _, h in game.state.market.history do
				if h.cowId == "of1" then
					entry = h
					break
				end
			end
			T.expect(entry).never.toBeNil()
			T.expect(entry.auto).toBe(true)
			for _, h in game.state.market.history do
				T.expect(h.cowId).never.toBe("of2") -- kept cows never sell
			end
			local sold: any = nil
			for _, ev in game:events() do
				if ev.name == "Market.CowSold" and ev.payload and ev.payload.cowId == "of1" then
					sold = ev
					break
				end
			end
			T.expect(sold).never.toBeNil()
			T.expect(sold.payload.auto).toBe(true)
			T.expect(sold.payload.offline).toBe(true)
		end)

		T.it("offline selling honours policy.offlineSell, policy.enabled and the quality bar", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			addCow(game.state, game.sim.config, game.now, { id = "oh1" })
			T.expect((game:cmd("Market.SetPolicy", { offlineSell = false }))).toBe(true)
			game:offline(1200)
			T.expect(Herd.getCow(game.state, "oh1")).never.toBeNil()
			T.expect((game:cmd("Market.SetPolicy", { offlineSell = true, enabled = false }))).toBe(true)
			game:offline(1200)
			T.expect(Herd.getCow(game.state, "oh1")).never.toBeNil()
			T.expect((game:cmd("Market.SetPolicy", { enabled = true, minQuality = 5 }))).toBe(true)
			game:offline(1200)
			T.expect(Herd.getCow(game.state, "oh1")).never.toBeNil()
			T.expect((game:cmd("Market.SetPolicy", { minQuality = 1 }))).toBe(true)
			-- online play still needs the auto.sell modifier
			game:advance(30, 1)
			T.expect(Herd.getCow(game.state, "oh1")).never.toBeNil()
			game:offline(1200)
			T.expect(Herd.getCow(game.state, "oh1")).toBeNil()
		end)

		T.it("a purchased time skip sells finished cows like real time away, without staff (ORCH round E)", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			T.expect(game:mod("auto.sell", 0)).toBe(0)
			addCow(game.state, game.sim.config, game.now, { id = "ff1" })
			addCow(game.state, game.sim.config, game.now, { id = "ff3", keep = true })
			game:advance(2, 1)
			game:events()
			local yenBefore = game.state.wallet.yen
			-- 30 s slices, as the G8 skip pump runs them (ctx.now frozen throughout)
			for _ = 1, 4 do
				game:fastForward(30)
			end
			T.expect(Herd.getCow(game.state, "ff1")).toBeNil()
			T.expect(Herd.getCow(game.state, "ff3")).never.toBeNil() -- keep flag honoured
			T.expect(game.state.wallet.yen).toBeGreaterThan(yenBefore)
			local sold: any = findEvent(game:events(), "Market.CowSold")
			T.expect(sold).never.toBeNil()
			T.expect(sold.payload.auto).toBe(true)
			T.expect(sold.payload.offline).toBe(true)
			-- offline price rule: a skip sells at the present market (ctx.now frozen), never a future one
			T.expect(sold.payload.index).toBe(Market.indexAt("auction", game.now, game.sim.config))
		end)

		T.it("a time skip paces offline sales by simulated time and honours the offline policy", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			local interval = MarketTuning.AUTO_INTERVAL
			for i = 1, 2 do
				addCow(game.state, game.sim.config, game.now, { id = "fp" .. i })
			end
			game:advance(1, 1)
			-- policy off: the skip leaves every animal in the pens
			T.expect((game:cmd("Market.SetPolicy", { offlineSell = false }))).toBe(true)
			game:fastForward(60)
			T.expect(Herd.getCow(game.state, "fp1")).never.toBeNil()
			T.expect((game:cmd("Market.SetPolicy", { offlineSell = true }))).toBe(true)
			local function remaining(): number
				local n = 0
				for i = 1, 2 do
					if Herd.getCow(game.state, "fp" .. i) ~= nil then
						n += 1
					end
				end
				return n
			end
			T.expect(remaining()).toBe(2)
			-- one cow per AUTO_INTERVAL of skipped time
			game:fastForward(interval)
			T.expect(remaining()).toBe(1)
			game:fastForward(interval)
			T.expect(remaining()).toBe(0)
		end)

		T.it("an offline auto-sale asks the herd to restock its pen unless policy.offlineRestock is off (ORCH round G)", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			T.expect(game.state.market.policy.offlineRestock).toBe(true)
			addCow(game.state, game.sim.config, game.now, { id = "rs1" })
			game:events()
			game:offline(600)
			T.expect(Herd.getCow(game.state, "rs1")).toBeNil()
			local sold: any = findEvent(game:events(), "Market.CowSold")
			T.expect(sold).never.toBeNil()
			T.expect(sold.payload.offline).toBe(true)
			T.expect(sold.payload.restock).toBe(true)
			-- the replacement is described by the payload: same breed and star row
			T.expect(sold.payload.cow.breedId).toBe(game.sim.config.Breeds.list[1].id)
			T.expect(sold.payload.cow.stars).toBe(1)

			-- the player's switch off: still sold while away, but no restock asked
			T.expect((game:cmd("Market.SetPolicy", { offlineRestock = false }))).toBe(true)
			addCow(game.state, game.sim.config, game.now, { id = "rs2" })
			game:events()
			game:fastForward(30)
			T.expect(Herd.getCow(game.state, "rs2")).toBeNil()
			local sold2: any = findEvent(game:events(), "Market.CowSold")
			T.expect(sold2).never.toBeNil()
			T.expect(sold2.payload.offline).toBe(true)
			T.expect(sold2.payload.restock).toBe(false)

			-- a sale the player makes while playing never restocks
			T.expect((game:cmd("Market.SetPolicy", { offlineRestock = true }))).toBe(true)
			addCow(game.state, game.sim.config, game.now, { id = "rs3" })
			local ok, payload = game:cmd("Market.SellCow", { cowId = "rs3" })
			T.expect(ok).toBe(true)
			T.expect(payload.offline).toBe(false)
			T.expect(payload.restock).toBe(false)
		end)

		T.it("loads a schema-1 save written before offlineRestock existed (restock on, other choices kept)", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			T.expect((game:cmd("Market.SetPolicy", { offlineSell = false, minQuality = 3 }))).toBe(true)
			local saved: any = game:copy()
			saved.market.policy.offlineRestock = nil -- the round-F save shape
			saved.derived = nil
			local loaded: any = game.sim:prepare(saved, game.now + 60)
			T.expect(loaded.market.policy).toEqual({
				enabled = true,
				minQuality = 3,
				holdForEvent = false,
				offlineSell = false,
				offlineRestock = true,
			})
			-- a hostile stored value falls back to the default as well
			local saved2: any = game:copy()
			saved2.market.policy.offlineRestock = "no"
			saved2.derived = nil
			local loaded2: any = game.sim:prepare(saved2, game.now + 60)
			T.expect(loaded2.market.policy.offlineRestock).toBe(true)
			T.expect(#game:errors()).toBe(0)
		end)

		T.it("publishes an expected sale value for each calf offer (G1 round D)", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			game:advance(1, 1)
			local dm: any = game.state.derived.market
			T.expect(dm.offerQuotes).never.toBeNil()
			local n = 0
			for id, offer in game.state.herd.offers do
				local p = Herd.projectOffer(game.state, offer, game.sim.config)
				if p ~= nil then
					n += 1
					local entry = dm.offerQuotes[id]
					T.expect(entry).never.toBeNil()
					local q = Market.quoteCow(game.state, p.cow, plainCtx(game))
					T.expect(entry.total).toBe(q.total)
					T.expect(entry.total).toBeGreaterThan(0)
					T.expect(entry.label).toBe(q.estimate.label)
					T.expect(entry.finishes).toBe(p.finished)
				end
			end
			T.expect(n).toBeGreaterThan(0)
			for id in dm.offerQuotes do
				T.expect(game.state.herd.offers[id]).never.toBeNil()
			end
		end)

		T.it("staff still sell during a time skip", function()
			local sim = autoSellSim()
			local now = T0 + 1800
			local state = sim:createState(now, 12)
			addCow(state, sim.config, now, { id = "fs2" })
			sim:step(state, 1, now + 1)
			sim:fastForward(state, 30, now + 1)
			T.expect(Herd.getCow(state, "fs2")).toBeNil()
		end)

		T.it("init drops the retired round-D step clock", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			local ctx = plainCtx(game)
			game.state.market.clock = 0 / 0
			Market.init(game.state, ctx)
			T.expect(game.state.market.clock).toBeNil()
			game.state.market.clock = game.now - 50
			Market.init(game.state, ctx)
			T.expect(game.state.market.clock).toBeNil()
		end)

		T.it("hold-for-event waits for a festival that starts soon", function()
			local config = Helpers.newGame().sim.config
			-- 5 minutes before the hour: festival starts within HOLD_WINDOW
			T.expect(Market.holdReason(T0 + 3600 - 300, config)).never.toBeNil()
			-- during the festival: sell now
			T.expect(Market.holdReason(T0 + 3600 + 60, config)).toBeNil()
		end)
	end)

	T.describe("Market slice life-cycle", function()
		T.it("init repairs a partial old slice and is idempotent", function()
			local game = Helpers.newGame()
			local ctx = plainCtx(game)
			game.state.market = {
				policy = { minQuality = 9, enabled = "x" },
				sat = { auction = { load = 50, t = game.now }, bogus = { load = 1, t = 1 }, cuts = "bad" },
				history = { { cowId = "old", name = "Old", breedId = "b", stars = 1, label = "B3", bms = 3, total = 100, at = 1, auto = false } },
			}
			Market.init(game.state, ctx)
			local m = game.state.market
			T.expect(m.policy).toEqual({ enabled = true, minQuality = 5, holdForEvent = false, offlineSell = true, offlineRestock = true })
			T.expect(m.sat.auction.load).toBe(50)
			T.expect(m.sat.bogus).toBeNil()
			T.expect(m.sat.cuts).toBeNil()
			T.expect(#m.history).toBe(1)
			T.expect(m.autoTimer).toBe(0)
			local snapshot = table.clone(m)
			Market.init(game.state, ctx)
			T.expect(game.state.market).toEqual(snapshot)
		end)

		T.it("init clamps hostile loaded values (future stamps, huge loads, timers, junk history)", function()
			local game = Helpers.newGame({ now = T0 })
			local ctx = plainCtx(game)
			local maxLoad = MarketTuning.SATURATION.MAX_LOAD
			game.state.market = {
				policy = { enabled = true, minQuality = 1, holdForEvent = false },
				sat = {
					auction = { load = 1e12, t = T0 + 1e9 }, -- far future stamp, absurd load
					cuts = { load = 0 / 0, t = T0 },
					[42] = { load = 5, t = T0 },
				},
				history = { "junk", { cowId = "ok", name = "Ok", breedId = "b", stars = 1, label = "B3", bms = 3, total = 1, at = 1, auto = false }, 7 },
				autoTimer = 1e12,
			}
			Market.init(game.state, ctx)
			local m = game.state.market
			T.expect(m.sat.auction.load).toBe(maxLoad)
			T.expect(m.sat.auction.t).toBe(T0)
			T.expect(m.sat.cuts).toBeNil()
			T.expect(m.sat[42]).toBeNil()
			T.expect(#m.history).toBe(1)
			T.expect(m.history[1].cowId).toBe("ok")
			T.expect(m.autoTimer <= MarketTuning.AUTO_INTERVAL).toBe(true)
			-- the clamped penalty decays from now instead of staying frozen until the bogus future stamp
			local later = Market.load(game.state, "auction", T0 + MarketTuning.SATURATION.HALF_LIFE, game.sim.config)
			T.expect(math.abs(later - maxLoad / 2) < 1).toBe(true)
		end)

		T.it("a corrupted auto-sell timer sells at most one interval's budget after load", function()
			local sim = autoSellSim()
			local now = T0 + 1800
			local state: any = sim:createState(now, 12)
			for i = 1, 2 do -- a fresh ranch has room for two
				addCow(state, sim.config, now, { id = `t{i}` })
			end
			state.market.autoTimer = 1e12
			sim:prepare(state, now)
			T.expect(state.market.autoTimer <= MarketTuning.AUTO_INTERVAL).toBe(true)
			sim:step(state, 0.5, now + 0.5)
			local left = 0
			for i = 1, 2 do
				if Herd.getCow(state, `t{i}`) ~= nil then
					left += 1
				end
			end
			T.expect(left).toBe(1) -- one check of budget 1; an unclamped timer sold both
		end)

		T.it("caps the sale history", function()
			local game = Helpers.newGame()
			local m = game.state.market
			for i = 1, 50 do
				table.insert(m.history, { cowId = `h{i}`, name = "H", breedId = "b", stars = 1, label = "C1", bms = 1, total = 1, at = i, auto = false })
			end
			Market.init(game.state, plainCtx(game))
			T.expect(#m.history).toBe(MarketTuning.HISTORY_CAP)
		end)

		T.it("onPrestige clears the run but keeps the player's policy", function()
			local game = Helpers.newGame({ now = T0 })
			game:cmd("Market.SetPolicy", { minQuality = 3, holdForEvent = true })
			Market.recordSale(game.state, "auction", 500, plainCtx(game))
			table.insert(game.state.market.history, { cowId = "p", name = "P", breedId = "b", stars = 1, label = "B2", bms = 2, total = 9, at = 1, auto = false })
			Market.onPrestige(game.state, plainCtx(game))
			T.expect(game.state.market.sat).toEqual({})
			T.expect(game.state.market.history).toEqual({})
			T.expect(game.state.market.policy.minQuality).toBe(3)
			T.expect(game.state.market.policy.holdForEvent).toBe(true)
		end)

		T.it("publishes state.derived.market for the screens", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			addCow(game.state, game.sim.config, game.now, { id = "v1" })
			game:advance(2, 1)
			local d = game.state.derived.market
			T.expect(d).never.toBeNil()
			T.expect(d.index.auction).toBe(Market.indexAt("auction", d.now, game.sim.config))
			T.expect(type(d.index.cuts)).toBe("number")
			T.expect(d.saturation.auction).toBe(1)
			T.expect(type(d.events)).toBe("table")
			T.expect(#d.upcoming).toBeGreaterThan(0)
			T.expect(d.autoSell.active).toBe(false)
			T.expect(d.quotes.v1).never.toBeNil()
			T.expect(d.quotes.v1.total).toBeGreaterThan(0)
		end)
	end)

	T.describe("config icons (real-engine glyph rule, round D)", function()
		-- One code point, no variation selector / joiner, not in the Unicode 12+ emoji blocks the engine font lacks.
		local RECENT = {
			{ 0x1FA70, 0x1FAFF }, { 0x1F7E0, 0x1F7FF }, { 0x1F6D5, 0x1F6DF }, { 0x1F6FA, 0x1F6FF },
			{ 0x1F90C, 0x1F90F }, { 0x1F971, 0x1F972 }, { 0x1F976, 0x1F978 }, { 0x1F97B, 0x1F97B },
			{ 0x1F9A3, 0x1F9AF }, { 0x1F9BA, 0x1F9BF }, { 0x1F9C3, 0x1F9CF },
		}
		local function problem(icon: any): string?
			if type(icon) ~= "string" or #icon == 0 then
				return "missing"
			end
			local n = utf8.len(icon)
			if n ~= 1 then
				return `{tostring(n)} code points`
			end
			local cp = utf8.codepoint(icon, 1)
			if cp < 0x2000 then
				return "not an emoji"
			end
			-- text-presentation symbols in the BMP draw as plain glyphs or boxes; allow only emoji-presentation ones
			if cp < 0x1F000 and cp ~= 0x2B1C and cp ~= 0x2B50 and cp ~= 0x26A1 and cp ~= 0x2705 then
				return string.format("text-presentation symbol U+%04X", cp)
			end
			for _, r in RECENT do
				if cp >= r[1] and cp <= r[2] then
					return string.format("emoji too new U+%X", cp)
				end
			end
			return nil
		end

		T.it("every Grades and MarketTuning icon is a single, long-standing emoji", function()
			local config = Helpers.newGame().sim.config
			local bad = {}
			local function check(where: string, icon: any)
				local why = problem(icon)
				if why then
					table.insert(bad, `{where}: {why}`)
				end
			end
			for _, q in config.Grades.list do
				check("Grades " .. q.id, q.icon)
			end
			for _, sub in config.Grades.SUBSCORES do
				check("Grades sub-score " .. sub.id, sub.icon)
			end
			for _, ch in config.MarketTuning.list do
				check("MarketTuning channel " .. ch.id, ch.icon)
			end
			for _, ev in config.MarketTuning.EVENTS do
				check("MarketTuning event " .. ev.id, ev.icon)
			end
			T.expect(table.concat(bad, "; ")).toBe("")
		end)

		T.it("price breakdown labels stay ASCII / Latin-1 (no unverified symbols such as the star)", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			local cow = addCow(game.state, game.sim.config, game.now, { id = "gl1", stars = 3 })
			local q = Market.quoteCow(game.state, cow, plainCtx(game))
			for _, line in q.lines do
				for _, cp in utf8.codes(line.label) do
					T.expect(cp < 0x100).toBe(true)
				end
			end
		end)
	end)

	T.describe("pedigree ladder", function()
		T.it("STAR_PREMIUM carries the rarity ladder (G2: about 1 / 3 / 10 / 30 / 65)", function()
			local ladder = MarketTuning.STAR_PREMIUM
			T.expect(#ladder).toBe(5)
			T.expect(ladder[1]).toBe(1)
			for s = 2, 5 do
				T.expect(ladder[s]).toBeGreaterThan(ladder[s - 1] * 2)
			end
		end)

		T.it("pedigreeMult = breed priceMult x star premium, and the auction price scales with it", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			local config = game.sim.config
			local breed = config.Breeds.list[#config.Breeds.list]
			T.expect(Market.pedigreeMult({ breedId = breed.id, stars = 5 }, config)).toBeCloseTo(breed.priceMult * MarketTuning.STAR_PREMIUM[5], 1e-9)
			T.expect(Market.pedigreeMult({ breedId = "no_such_breed", stars = 9 }, config)).toBe(MarketTuning.STAR_PREMIUM[5])
			T.expect(Market.pedigreeMult({}, config)).toBe(1)
			T.expect(Market.pedigreeMult(nil, config)).toBe(1)

			local one = addCow(game.state, config, game.now, { id = "p1", stars = 1 })
			local five = addCow(game.state, config, game.now, { id = "p5", stars = 5 })
			five.age = one.age -- same everything but the stars (same breed from addCow)
			local ctx = plainCtx(game)
			local g = Grading.estimate(one, game.state, ctx).grade
			local p1 = Market.priceCow(game.state, one, g, ctx)
			local p5 = Market.priceCow(game.state, five, g, ctx)
			local ratio = MarketTuning.STAR_PREMIUM[5] / MarketTuning.STAR_PREMIUM[1]
			T.expect(math.abs(p5.total / p1.total - ratio) / ratio).toBeLessThan(0.01)
		end)

		T.it("a first 1-star sale lands in the GAME_FRAME band (about 2,500 to 4,000 yen at B2-B3, index 1)", function()
			local game = Helpers.newGame({ now = T0 + 1800 })
			local config = game.sim.config
			-- a typical tier-1 calf: frame 26 finishes at 0.95 x target weight
			local cow: any = { breedId = config.Breeds.list[1].id, stars = 1 }
			local target = (config.CattleTuning.TARGET_WEIGHT_BASE + config.CattleTuning.TARGET_WEIGHT_PER_FRAME * 26)
				* (config.Breeds.list[1].sizeMult or 1)
			local live = 0.95 * target
			local carcass = live * 0.62
			local b2 = carcass * MarketTuning.BASE_PRICE_PER_KG * config.Grades.QUALITY_MULT[2]
			local b3 = carcass * MarketTuning.BASE_PRICE_PER_KG * config.Grades.QUALITY_MULT[3] * config.Grades.BMS[4].priceMult
			T.expect(b2).toBeGreaterThan(2000)
			T.expect(b2).toBeLessThan(3200)
			T.expect(b3).toBeGreaterThan(3000)
			T.expect(b3).toBeLessThan(4500)
			T.expect(Market.pedigreeMult(cow, config)).toBe(1)
		end)
	end)
end
