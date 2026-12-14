--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Boosts = require("../../src/shared/Core/Systems/Boosts")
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

local function grant(game: any, args: any): (boolean, any)
	return game:cmd("Boosts.Grant", args, true)
end

return function(T: TestKit.T)
	T.describe("Boosts", function()
		T.it("defines the eight pinned boost ids", function()
			local defs = Helpers.newGame().sim.config.BoostDefs
			for _, id in { "growth", "marbling", "sell", "reputation", "care", "research", "feed", "genes" } do
				local def = defs.byId[id]
				T.expect(def).never.toBeNil()
				T.expect(#def.mods).toBeGreaterThan(0)
				T.expect(def.maxSeconds).toBeGreaterThan(0)
			end
		end)

		T.it("Grant starts a boost, emits Started and bumps boosts.used", function()
			local game = Helpers.newGame({ seed = 1 })
			game:events()
			local ok, res = grant(game, { boostId = "growth", seconds = 600 })
			T.expect(ok).toBe(true)
			T.expect(res.boostId).toBe("growth")
			T.expect(res.remaining).toBe(600)
			T.expect(Boosts.remaining(game.state, "growth")).toBe(600)
			T.expect(Stats.get(game.state, "boosts.used")).toBe(1)
			local started = named(game:events(), "Boosts.Started")
			T.expect(#started).toBe(1)
			T.expect(started[1].payload.boostId).toBe("growth")
			T.expect(started[1].payload.seconds).toBe(600)
		end)

		T.it("accepts the `id` alias", function()
			local game = Helpers.newGame({ seed = 1 })
			local ok = grant(game, { id = "sell", seconds = 60 })
			T.expect(ok).toBe(true)
			T.expect(Boosts.remaining(game.state, "sell")).toBe(60)
		end)

		T.it("stacking extends the duration and caps at maxSeconds", function()
			local game = Helpers.newGame({ seed = 1 })
			grant(game, { boostId = "marbling", seconds = 600 })
			grant(game, { boostId = "marbling", seconds = 300 })
			T.expect(Boosts.remaining(game.state, "marbling")).toBe(900)
			T.expect(game.state.boosts.active.marbling.total).toBe(900)
			local max = game.sim.config.BoostDefs.byId.marbling.maxSeconds
			grant(game, { boostId = "marbling", seconds = 604800 })
			T.expect(Boosts.remaining(game.state, "marbling")).toBe(max)
		end)

		T.it("Grant is server-only", function()
			local game = Helpers.newGame({ seed = 1 })
			local ok, code = game:cmd("Boosts.Grant", { boostId = "growth", seconds = 600 })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Forbidden")
			T.expect(Boosts.remaining(game.state, "growth")).toBe(0)
		end)

		T.it("rejects hostile args without changing anything", function()
			local game = Helpers.newGame({ seed = 1 })
			local cases: { any } = {
				"nope",
				{},
				{ boostId = 5, seconds = 60 },
				{ boostId = "growth" },
				{ boostId = "growth", seconds = 0 / 0 },
				{ boostId = "growth", seconds = -60 },
				{ boostId = "growth", seconds = 0 },
				{ boostId = "growth", seconds = math.huge },
				{ boostId = "growth", seconds = 1e12 },
				{ boostId = "growth", seconds = "60" },
			}
			for _, args in cases do
				local ok, code = grant(game, args)
				T.expect(ok).toBe(false)
				T.expect(code).toBe("BadArgs")
			end
			local ok, code = grant(game, nil)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("BadArgs")
			local ok2, code2 = grant(game, { boostId = "unknown_boost", seconds = 60 })
			T.expect(ok2).toBe(false)
			T.expect(code2).toBe("NotFound")
			T.expect(game.state.boosts.active).toEqual({})
			T.expect(Stats.get(game.state, "boosts.used")).toBe(0)
		end)

		T.it("Boosts.add refuses bad input", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			T.expect(Boosts.add(game.state, "nope", 60, ctx)).toBe(false)
			T.expect(Boosts.add(game.state, "growth", 0 / 0, ctx)).toBe(false)
			T.expect(Boosts.add(game.state, "growth", -1, ctx)).toBe(false)
			T.expect(Boosts.add(game.state, "growth", 0.2, ctx)).toBe(false)
			T.expect(Boosts.add(game.state, "growth", 30, ctx)).toBe(true)
		end)

		T.it("expires inside step, emits Ended and removes its modifier", function()
			local game = Helpers.newGame({ seed = 1 })
			local before = game:mod("cattle.growthRate", 1)
			grant(game, { boostId = "growth", seconds = 30 })
			local during = game:mod("cattle.growthRate", 1)
			T.expect(during).toBeGreaterThan(before)
			game:events()
			game:advance(31, 1)
			T.expect(Boosts.remaining(game.state, "growth")).toBe(0)
			T.expect(game.state.boosts.active.growth).toBeNil()
			T.expect(#named(game:events(), "Boosts.Ended")).toBe(1)
			T.expect(game:mod("cattle.growthRate", 1)).toBeCloseTo(before, 1e-9)
		end)

		T.it("is stable for any dt", function()
			local a = Helpers.newGame({ seed = 2 })
			local b = Helpers.newGame({ seed = 2 })
			grant(a, { boostId = "sell", seconds = 900 })
			grant(b, { boostId = "sell", seconds = 900 })
			a:advance(600, 1)
			b:advance(600, 10)
			T.expect(Boosts.remaining(a.state, "sell")).toBeCloseTo(300, 0.01)
			T.expect(Boosts.remaining(b.state, "sell")).toBeCloseTo(300, 0.01)
		end)

		T.it("contributes every mod of every active boost", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			Boosts.add(game.state, "care", 60, ctx)
			Boosts.add(game.state, "feed", 60, ctx)
			local got: { [string]: number } = {}
			Boosts.contribute(game.state, function(key: string, kind: string, value: number)
				got[key .. "|" .. kind] = (got[key .. "|" .. kind] or 0) + value
			end :: any, ctx)
			T.expect(got["care.power|pct"]).toBeCloseTo(0.5, 1e-9)
			T.expect(got["care.cooldownMult|mult"]).toBeCloseTo(0.5, 1e-9)
			T.expect(got["feed.costMult|mult"]).toBeCloseTo(0.5, 1e-9)
		end)

		T.it("lists active boosts soonest-first", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			Boosts.add(game.state, "growth", 600, ctx)
			Boosts.add(game.state, "sell", 60, ctx)
			local list = Boosts.list(game.state, game.sim.config)
			T.expect(#list).toBe(2)
			T.expect(list[1].id).toBe("sell")
			T.expect(list[2].id).toBe("growth")
			T.expect(list[1].frac).toBeCloseTo(1, 1e-9)
		end)

		T.it("init drops unknown, expired and malformed entries and clamps", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			game.state.boosts = {
				active = {
					growth = { remaining = 120, total = 60 },
					sell = { remaining = 0, total = 10 },
					bogus = { remaining = 50, total = 50 },
					feed = { remaining = 0 / 0 },
					care = "x",
					marbling = { remaining = 1e9 },
				},
			}
			Boosts.init(game.state, ctx)
			local active = game.state.boosts.active
			T.expect(active.growth.remaining).toBe(120)
			T.expect(active.growth.total).toBe(120)
			T.expect(active.sell).toBeNil()
			T.expect(active.bogus).toBeNil()
			T.expect(active.feed).toBeNil()
			T.expect(active.care).toBeNil()
			-- round F: a timer longer than maxSeconds is corrupt and is NOT clamped to a full boost
			T.expect(active.marbling.remaining).toBe(0)
			T.expect(Boosts.isActive(game.state, "marbling")).toBe(false)
			local copy = table.clone(active.growth)
			Boosts.init(game.state, ctx)
			T.expect(game.state.boosts.active.growth).toEqual(copy)
			game.state.boosts = nil
			Boosts.init(game.state, ctx)
			T.expect(game.state.boosts.active).toEqual({})
		end)

		T.it("a corrupted over-long timer (1e12 s) loads as no boost at all, never a full one (RT_Saves, round F)", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx, emitted = makeCtx(game)
			local max = game.sim.config.BoostDefs.byId.growth.maxSeconds
			game.state.boosts = {
				active = {
					growth = { remaining = 1e12, total = 1e12 },
					sell = { remaining = max, total = max }, -- exactly the maximum is a legal timer and stays
				},
			}
			Boosts.init(game.state, ctx)
			T.expect(Boosts.remaining(game.state, "growth")).toBe(0)
			T.expect(Boosts.isActive(game.state, "growth")).toBe(false)
			T.expect(Boosts.remaining(game.state, "sell")).toBe(max)
			-- the spent record adds no modifier and no HUD chip: only the sell boost's own mods are contributed
			local added = 0
			Boosts.contribute(game.state, function()
				added += 1
			end, ctx)
			T.expect(added).toBe(#game.sim.config.BoostDefs.byId.sell.mods)
			local views = Boosts.list(game.state, game.sim.config)
			T.expect(#views).toBe(1)
			T.expect(views[1].id).toBe("sell")
			-- the next step drops it silently (it never ran, so no "Boosts.Ended")
			Boosts.step(game.state, 1, ctx)
			T.expect(game.state.boosts.active.growth).toBeNil()
			T.expect(#named(emitted, "Boosts.Ended")).toBe(0)
			-- a later grant starts the boost fresh
			game.state.boosts.active.growth = { remaining = 0, total = 0 }
			T.expect(Boosts.add(game.state, "growth", 600, ctx)).toBe(true)
			T.expect(Boosts.remaining(game.state, "growth")).toBe(600)
			T.expect(game.state.boosts.active.growth.total).toBe(600)
		end)

		T.it("a save written before round F (legal timers) loads unchanged", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			local saved = {
				active = {
					growth = { remaining = 1800.5, total = 3600 },
					marbling = { remaining = 120, total = 120 },
				},
			}
			game.state.boosts = table.clone(saved)
			game.state.boosts.active = { growth = table.clone(saved.active.growth), marbling = table.clone(saved.active.marbling) }
			Boosts.init(game.state, ctx)
			T.expect(game.state.boosts).toEqual(saved)
		end)

		T.it("onPrestige ends every boost", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx, emitted = makeCtx(game)
			Boosts.add(game.state, "growth", 600, ctx)
			Boosts.add(game.state, "genes", 600, ctx)
			Boosts.onPrestige(game.state, ctx)
			T.expect(game.state.boosts.active).toEqual({})
			T.expect(#named(emitted, "Boosts.Ended")).toBe(2)
		end)

		T.it("Lucky Genes uses the Breeding units (G2) and products' ids stay available (G8)", function()
			local defs = Helpers.newGame().sim.config.BoostDefs
			local got: { [string]: number } = {}
			for _, m in defs.byId.genes.mods do
				got[m.key .. "|" .. m.kind] = m.value
			end
			T.expect(got["breeding.geneBonus|flat"]).toBeCloseTo(0.5, 1e-9)
			T.expect(got["breeding.mutationChance|flat"]).toBeCloseTo(0.03, 1e-9)
			for _, id in { "growth", "marbling", "sell" } do
				T.expect(defs.byId[id].maxSeconds).toBeGreaterThanOrEqual(7200)
			end
			T.expect(defs.byId.praise.maxSeconds).toBeGreaterThanOrEqual(600)
		end)

		T.it("is deterministic", function()
			local a = Helpers.newGame({ seed = 9, now = 100 })
			local b = Helpers.newGame({ seed = 9, now = 100 })
			for _, g in { a, b } do
				grant(g, { boostId = "growth", seconds = 100 })
				g:advance(40, 3)
				grant(g, { boostId = "research", seconds = 500 })
				g:advance(80, 7)
			end
			T.expect(a.state.boosts).toEqual(b.state.boosts)
		end)
	end)
end
