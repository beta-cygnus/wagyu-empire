--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Reputation = require("../../src/shared/Core/Systems/Reputation")
local Unlocks = require("../../src/shared/Core/Unlocks")
local Stats = require("../../src/shared/Core/Stats")

local function makeCtx(game: any): (any, { any })
	local emitted: { any } = {}
	local ctx = {
		now = game.now,
		dt = 0,
		offline = false,
		server = true,
		rng = nil,
		config = game.sim.config,
		emit = function(name: string, payload: any?)
			table.insert(emitted, { name = name, payload = payload })
		end,
	}
	return ctx, emitted
end

local function named(events: { any }, name: string): { any }
	local out = {}
	for _, e in events do
		if e.name == name then
			table.insert(out, e)
		end
	end
	return out
end

local function collect(fn: (add: (string, string, number) -> ()) -> ()): { [string]: number }
	local got: { [string]: number } = {}
	fn(function(key: string, kind: string, value: number)
		local k = key .. "|" .. kind
		got[k] = (got[k] or 0) + value
	end)
	return got
end

return function(T: TestKit.T)
	T.describe("Reputation", function()
		T.it("starts Unknown with zero points", function()
			local game = Helpers.newGame({ seed = 1 })
			T.expect(Reputation.points(game.state)).toBe(0)
			T.expect(Reputation.tier(game.state)).toBe(1)
			T.expect(Stats.getRun(game.state, "rep.tier")).toBe(1)
		end)

		T.it("has six tiers with the GAME_FRAME thresholds", function()
			local list = Helpers.newGame().sim.config.ReputationTiers.list
			T.expect(#list).toBe(6)
			local expected = { 0, 100, 1000, 10000, 100000, 1000000 }
			for i, def in list do
				T.expect(def.points).toBe(expected[i])
			end
			T.expect(list[4].unlocks).toContain("sys.prestige")
		end)

		T.it("tierFor maps points to tiers", function()
			local config = Helpers.newGame().sim.config
			T.expect(Reputation.tierFor(0, config)).toBe(1)
			T.expect(Reputation.tierFor(99.99, config)).toBe(1)
			T.expect(Reputation.tierFor(100, config)).toBe(2)
			T.expect(Reputation.tierFor(9999, config)).toBe(3)
			T.expect(Reputation.tierFor(1e6, config)).toBe(6)
			T.expect(Reputation.tierFor(1e12, config)).toBe(6)
			T.expect(Reputation.tierFor(0 / 0, config)).toBe(1)
		end)

		T.it("adds points, bumps stats and announces a tier-up", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx, emitted = makeCtx(game)
			local added = Reputation.add(game.state, 150, "quest:intro", ctx)
			T.expect(added).toBeCloseTo(150, 0.01)
			T.expect(Reputation.tier(game.state)).toBe(2)
			T.expect(Stats.getRun(game.state, "rep.tier")).toBe(2)
			T.expect(Stats.getRun(game.state, "rep.points")).toBeCloseTo(150, 0.01)
			T.expect(game.state.reputation.sources.quest).toBeCloseTo(150, 0.01)
			local ups = named(emitted, "Reputation.TierUp")
			T.expect(#ups).toBe(1)
			T.expect(ups[1].payload.tier).toBe(2)
			T.expect(ups[1].payload.name).toBe("Local")
			T.expect(#named(emitted, "Reputation.Gained")).toBe(1)
		end)

		T.it("announces every tier crossed by one big gain and grants sys.prestige at tier 4", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx, emitted = makeCtx(game)
			T.expect(Unlocks.has(game.state, "sys.prestige")).toBe(false)
			Reputation.add(game.state, 20000, "test", ctx)
			T.expect(Reputation.tier(game.state)).toBe(4)
			local ups = named(emitted, "Reputation.TierUp")
			T.expect(#ups).toBe(3)
			T.expect(ups[3].payload.tier).toBe(4)
			T.expect(Unlocks.has(game.state, "sys.prestige")).toBe(true)
		end)

		T.it("ignores hostile amounts", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx, emitted = makeCtx(game)
			T.expect(Reputation.add(game.state, 0 / 0, "x", ctx)).toBe(0)
			T.expect(Reputation.add(game.state, -10, "x", ctx)).toBe(0)
			T.expect(Reputation.add(game.state, 0, "x", ctx)).toBe(0)
			T.expect(Reputation.add(game.state, math.huge, "x", ctx)).toBe(0)
			T.expect(Reputation.add(game.state, "5" :: any, "x", ctx)).toBe(0)
			T.expect(Reputation.points(game.state)).toBe(0)
			T.expect(#emitted).toBe(0)
		end)

		T.it("caps a single gain and the point total", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			local cfg = game.sim.config.ReputationTiers
			local added = Reputation.add(game.state, 1e15, "x", ctx)
			T.expect(added).toBeLessThanOrEqual(cfg.MAX_ADD)
			game.state.reputation.points = cfg.POINTS_CAP - 1
			T.expect(Reputation.add(game.state, 50, "x", ctx)).toBeCloseTo(1, 0.01)
			T.expect(Reputation.points(game.state)).toBe(cfg.POINTS_CAP)
			T.expect(Reputation.add(game.state, 50, "x", ctx)).toBe(0)
		end)

		T.it("keeps at most SOURCE_KEYS_MAX source categories", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			local max = game.sim.config.ReputationTiers.SOURCE_KEYS_MAX
			for i = 1, max + 5 do
				Reputation.add(game.state, 1, "src" .. i, ctx)
			end
			local n = 0
			for _ in game.state.reputation.sources do
				n += 1
			end
			T.expect(n).toBeLessThanOrEqual(max)
			T.expect(game.state.reputation.sources.other).toBeGreaterThan(0)
		end)

		T.it("applies reputation.gain (Word Spreads boost doubles gains)", function()
			local game = Helpers.newGame({ seed = 1 })
			local base = game:mod("reputation.gain", 1)
			local ok = game:cmd("Boosts.Grant", { boostId = "reputation", seconds = 600 }, true)
			T.expect(ok).toBe(true)
			local boosted = game:mod("reputation.gain", 1)
			T.expect(boosted).toBeGreaterThan(base)
			local ctx = makeCtx(game)
			local added = Reputation.add(game.state, 10, "x", ctx)
			T.expect(added).toBeCloseTo(10 * boosted, 0.01)
		end)

		T.it("contributes the current tier's modifiers only", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			local none = collect(function(add)
				Reputation.contribute(game.state, add :: any, ctx)
			end)
			T.expect(next(none) == nil).toBe(true)
			Reputation.add(game.state, 10000, "x", ctx)
			local got = collect(function(add)
				Reputation.contribute(game.state, add :: any, ctx)
			end)
			T.expect(got["market.sellPrice|pct"]).toBeCloseTo(0.10, 1e-9)
			T.expect(got["contracts.rewardMult|pct"]).toBeCloseTo(0.18, 1e-9)
			T.expect(got["contracts.quality|flat"]).toBe(3)
		end)

		T.it("earns reputation from grading events", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			local config = game.sim.config
			local a5 = { quality = 5, bms = 12, label = "A5" }
			T.expect(Reputation.saleValue(a5, 1000000, "auction", config)).toBeCloseTo(16 + 0.08 * 1000 + 25, 1e-6)
			T.expect(Reputation.saleValue({ quality = 4, bms = 7, label = "A4" }, 0, "butchery", config)).toBeCloseTo(23, 1e-6)
			T.expect(Reputation.saleValue(nil, 100, "auction", config)).toBe(0)
			T.expect(Reputation.saleValue({ quality = 0 / 0 }, 100, "auction", config)).toBe(0)
			Reputation.onEvent(game.state, "Market.CowSold", { grade = a5, total = 1000000, cow = {}, auto = false }, ctx)
			T.expect(Reputation.points(game.state)).toBeCloseTo(121 * game:mod("reputation.gain", 1), 0.01)
			T.expect(game.state.reputation.sources.sale).toBeGreaterThan(0)
			Reputation.onEvent(game.state, "Processing.CowProcessed", { grade = { quality = 1, bms = 1, label = "B1" }, total = 0 }, ctx)
			T.expect(game.state.reputation.sources.butchery).toBeGreaterThan(0)
			local before = Reputation.points(game.state)
			Reputation.onEvent(game.state, "Market.CowSold", "garbage", ctx)
			Reputation.onEvent(game.state, "Herd.CowFinished", { grade = a5 }, ctx)
			T.expect(Reputation.points(game.state)).toBe(before)
		end)

		T.it("applies penalties (negative add) without ever dropping a tier", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx, emitted = makeCtx(game)
			Reputation.add(game.state, 150, "quest", ctx)
			local statBefore = Stats.getRun(game.state, "rep.points")
			-- 150 points at tier 2 (threshold 100): only 50 can be lost
			local delta = Reputation.add(game.state, -80, "contract_failed", ctx)
			T.expect(delta).toBeCloseTo(-50, 1e-9)
			T.expect(Reputation.points(game.state)).toBe(100)
			T.expect(Reputation.tier(game.state)).toBe(2)
			T.expect(Reputation.add(game.state, -10, "contract_failed", ctx)).toBe(0)
			T.expect(Stats.getRun(game.state, "rep.points")).toBe(statBefore)
			local lost = named(emitted, "Reputation.Lost")
			T.expect(#lost).toBe(1)
			T.expect(lost[1].payload.amount).toBeCloseTo(50, 1e-9)
			T.expect(lost[1].payload.reason).toBe("contract_failed")
			T.expect(lost[1].payload.points).toBe(100)
			-- penalties ignore reputation.gain
			game:cmd("Boosts.Grant", { boostId = "reputation", seconds = 600 }, true)
			Reputation.add(game.state, 20, "quest", ctx)
			local pts = Reputation.points(game.state)
			T.expect(Reputation.add(game.state, -3, "x", ctx)).toBeCloseTo(-3, 1e-9)
			T.expect(Reputation.points(game.state)).toBeCloseTo(pts - 3, 1e-9)
		end)

		T.it("penalize returns the positive amount removed and rejects hostile amounts", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx, emitted = makeCtx(game)
			Reputation.add(game.state, 60, "quest", ctx)
			T.expect(Reputation.penalize(game.state, 25, "contract_failed", ctx)).toBeCloseTo(25, 1e-9)
			T.expect(Reputation.points(game.state)).toBeCloseTo(35, 1e-9)
			T.expect(Reputation.penalize(game.state, 1000, "contract_failed", ctx)).toBeCloseTo(35, 1e-9)
			T.expect(Reputation.points(game.state)).toBe(0)
			for _, bad in { -5, 0, 0 / 0, math.huge, -math.huge, "9" :: any } do
				T.expect(Reputation.penalize(game.state, bad, "x", ctx)).toBe(0)
			end
			T.expect(Reputation.add(game.state, -math.huge, "x", ctx)).toBe(0)
			T.expect(#named(emitted, "Reputation.Lost")).toBe(2)
		end)

		T.it("does not double-count a sale whose emitter already credited reputation", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			local a5 = { quality = 5, bms = 12, label = "A5" }
			Reputation.onEvent(game.state, "Market.CowSold", { grade = a5, total = 1000000, rep = 37 }, ctx)
			Reputation.onEvent(game.state, "Processing.CowProcessed", { grade = a5, total = 0, rep = 0 }, ctx)
			T.expect(Reputation.points(game.state)).toBe(0)
		end)

		T.it("reports progress toward the next tier", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			Reputation.add(game.state, 550, "x", ctx)
			local p = Reputation.progress(game.state, game.sim.config)
			T.expect(p.tier).toBe(2)
			T.expect(p.nextAt).toBe(1000)
			T.expect(p.frac).toBeCloseTo(0.5, 0.01)
			Reputation.add(game.state, 2e6, "x", ctx)
			local top = Reputation.progress(game.state, game.sim.config)
			T.expect(top.tier).toBe(6)
			T.expect(top.nextAt).toBeNil()
			T.expect(top.frac).toBe(1)
		end)

		T.it("init repairs an old or partial slice and is idempotent", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx, emitted = makeCtx(game)
			game.state.reputation = { points = 1500 }
			Reputation.init(game.state, ctx)
			T.expect(Reputation.tier(game.state)).toBe(3)
			T.expect(game.state.reputation.sources).toEqual({})
			local copy = table.clone(game.state.reputation)
			Reputation.init(game.state, ctx)
			T.expect(game.state.reputation.points).toBe(copy.points)
			T.expect(game.state.reputation.tier).toBe(copy.tier)
			T.expect(#named(emitted, "Reputation.TierUp")).toBe(0)
			game.state.reputation = { points = 0 / 0, tier = "x", sources = { ["a/b"] = 3, ok = -1, good = 2 } }
			Reputation.init(game.state, ctx)
			T.expect(game.state.reputation.points).toBe(0)
			T.expect(game.state.reputation.tier).toBe(1)
			T.expect(game.state.reputation.sources).toEqual({ good = 2 })
			game.state.reputation = nil
			Reputation.init(game.state, ctx)
			T.expect(Reputation.points(game.state)).toBe(0)
		end)

		T.it("onPrestige drops points to zero without the keep perk", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			Reputation.add(game.state, 5000, "x", ctx)
			Reputation.onPrestige(game.state, ctx)
			T.expect(Reputation.points(game.state)).toBe(0)
			T.expect(Reputation.tier(game.state)).toBe(1)
			T.expect(game.state.reputation.sources).toEqual({})
		end)

		T.it("init clamps a hostile save: points, tier and sources", function()
			-- Verifier round C (a): loading must clamp, drop or repair what it loads.
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			local cfg = game.sim.config.ReputationTiers
			local r = game.state.reputation
			r.points = 1e300
			r.tier = -4
			r.sources = { sale = 1e300, ["bad key!"] = 5, [""] = 1, other = 0 / 0, contract = 12.5 }
			Reputation.init(game.state, ctx)
			-- round F: impossible values are dropped or rebuilt, never clamped to the best legal value
			T.expect(r.points <= 12.5).toBe(true)
			T.expect(r.tier).toBe(1)
			T.expect(r.sources).toEqual({ contract = 12.5 })
			r.points = 0 / 0
			r.tier = 6
			Reputation.init(game.state, ctx)
			T.expect(r.points).toBe(0)
			-- a corrupted tier never outranks the points behind it
			T.expect(r.tier).toBe(1)
		end)

		T.it("corrupted points (1e300) are rebuilt from the save, never promoted to Legendary (RT_Saves, round F)", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx, emitted = makeCtx(game)
			local list = game.sim.config.ReputationTiers.list
			-- an honest ranch at tier 3 with a small penalty behind it
			Reputation.add(game.state, list[3].points + 200, "sale", ctx)
			Reputation.add(game.state, -50, "contract_failed", ctx)
			local honest = Reputation.points(game.state)
			local tier0 = Reputation.tier(game.state)
			T.expect(tier0).toBe(3)
			local r = game.state.reputation
			r.points = 1e300
			Reputation.init(game.state, ctx)
			T.expect(r.tier).toBe(tier0)
			T.expect(r.points >= honest).toBe(true) -- sources do not subtract penalties: never undercounts
			T.expect(r.points < list[4].points).toBe(true)
			T.expect(#named(emitted, "Reputation.TierUp")).toBe(tier0 - 1) -- only the honest climb
			-- sources inflated to just below the cap cannot promote past the tier the save recorded
			r.points = 2e9
			r.sources = { sale = 9e8 }
			Stats.max(game.state, "rep.points", 9e8)
			Reputation.init(game.state, ctx)
			T.expect(r.tier).toBe(tier0)
			-- no lifetime witness: the starting value
			game.state.stats["rep.points"] = nil
			r.points = 5e9
			Reputation.init(game.state, ctx)
			T.expect(r.points).toBe(0)
			T.expect(r.tier).toBe(1)
		end)

		T.it("a save written before round F (in-range points) loads unchanged", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			-- schema-1 slice as the owner's save stores it; the lifetime stat is not consulted for legal totals
			game.state.reputation = { points = 2750.25, tier = 3, sources = { sale = 2000, contract = 800.25 } }
			game.state.stats["rep.points"] = nil
			Reputation.init(game.state, ctx)
			T.expect(game.state.reputation.points).toBe(2750.25)
			T.expect(game.state.reputation.tier).toBe(Reputation.tierFor(2750.25, game.sim.config))
			T.expect(game.state.reputation.sources).toEqual({ sale = 2000, contract = 800.25 })
		end)

		T.it("is deterministic", function()
			local a = Helpers.newGame({ seed = 3, now = 500 })
			local b = Helpers.newGame({ seed = 3, now = 500 })
			for _, g in { a, b } do
				local ctx = makeCtx(g)
				Reputation.add(g.state, 123.456, "sale", ctx)
				Reputation.add(g.state, 9000, "contract:abc", ctx)
			end
			T.expect(a.state.reputation).toEqual(b.state.reputation)
		end)
	end)
end
