--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Prestige = require("../../src/shared/Core/Systems/Prestige")
local Reputation = require("../../src/shared/Core/Systems/Reputation")
local Boosts = require("../../src/shared/Core/Systems/Boosts")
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

-- Gives the game a run that qualifies for a Legacy reset: tier 4 reputation and `earnings` run yen.
local function qualify(game: any, earnings: number?)
	local ctx = makeCtx(game)
	Reputation.add(game.state, 20000, "test", ctx)
	Stats.inc(game.state, "yen.earned", earnings or 1e9)
end

local function giveLegacy(game: any, points: number)
	local ctx = makeCtx(game)
	Prestige.onEvent(game.state, "Rewards.LegacyGranted", { points = points }, ctx)
end

return function(T: TestKit.T)
	T.describe("Prestige", function()
		T.it("ships at least eighteen well-formed perks", function()
			local cfg = Helpers.newGame().sim.config.PrestigePerks
			T.expect(#cfg.list).toBeGreaterThanOrEqual(18)
			for _, def in cfg.list do
				T.expect(def.maxRank).toBeGreaterThanOrEqual(1)
				T.expect(def.baseCost).toBeGreaterThanOrEqual(1)
				T.expect(cfg.branchById[def.branch]).never.toBeNil()
				for _, req in def.requires do
					T.expect(cfg.byId[req.id]).never.toBeNil()
					T.expect(req.rank).toBeLessThanOrEqual(cfg.byId[req.id].maxRank)
				end
				for _, flag in def.flags do
					T.expect(string.sub(flag, 1, 5)).toBe("perm.")
					-- the paid starter-pack tag (Products.FOUNDER_UNLOCK) must never be earnable with Legacy Points
					T.expect(flag).never.toBe("perm.founder")
				end
			end
		end)

		T.it("visible G6a texts carry no variation selector, joiner or rare glyph (Studio round C)", function()
			-- On the real engine VS16 (U+FE0F), ZWJ (U+200D) and Unicode 13+ emoji (U+1FA70..) can draw a box.
			local config = Helpers.newGame().sim.config
			local function check(where: string, text: any)
				if type(text) ~= "string" then
					return
				end
				for _, cp in utf8.codes(text) do
					if cp == 0xFE0F or cp == 0x200D or (cp >= 0x1FA70 and cp <= 0x1FAFF) then
						T.fail(`{where}: U+{string.format("%04X", cp)} in "{text}"`)
					end
				end
			end
			for _, list in { config.ReputationTiers.list, config.BoostDefs.list, config.PrestigePerks.list, config.PrestigePerks.branches } do
				for _, def in list do
					check(tostring(def.id), def.icon)
					check(tostring(def.id), def.name)
					check(tostring(def.id), def.desc)
				end
			end
		end)

		T.it("every perk flag is one somebody checks: perm.start.<facility> of a shipped facility", function()
			-- Verifier round C (g): a flag that is granted but never read is a dead promise in the perk text.
			local config = Helpers.newGame().sim.config
			local facilities = config.Facilities.byId
			for _, def in config.PrestigePerks.list do
				for _, flag in def.flags do
					local fid = string.match(flag, "^perm%.start%.([%w_]+)$")
					T.expect(fid).never.toBeNil()
					T.expect(facilities[fid :: string]).never.toBeNil()
				end
			end
			T.expect(#config.PrestigePerks.byId.x_founder.flags).toBe(0)
		end)

		T.it("Legacy curve: ~10 at ¥1B, ~30 at ¥100B, concave, safe on bad input", function()
			local config = Helpers.newGame().sim.config
			T.expect(Prestige.pointsFor(1e9, 1, config)).toBe(10)
			T.expect(Prestige.pointsFor(1e11, 1, config)).toBe(30)
			T.expect(Prestige.pointsFor(1e9, 1.5, config)).toBe(15)
			T.expect(Prestige.pointsFor(0, 1, config)).toBe(0)
			T.expect(Prestige.pointsFor(0 / 0, 1, config)).toBe(0)
			T.expect(Prestige.pointsFor(-5, 1, config)).toBe(0)
			T.expect(Prestige.pointsFor(1e9, 0 / 0, config)).toBe(0)
			local a = Prestige.pointsFor(1e10, 1, config) - Prestige.pointsFor(1e9, 1, config)
			local b = Prestige.pointsFor(1e11, 1, config) - Prestige.pointsFor(1e10, 1, config)
			T.expect(a).toBeGreaterThan(0)
			T.expect(b).toBeGreaterThan(0)
			local e = Prestige.earningsFor(11, 1, config)
			T.expect(Prestige.pointsFor(e, 1, config)).toBeGreaterThanOrEqual(11)
			T.expect(Prestige.pointsFor(e * 0.98, 1, config)).toBeLessThan(11)
		end)

		T.it("Preview explains why a fresh ranch cannot reset", function()
			local game = Helpers.newGame({ seed = 1 })
			local ok, pv = game:cmd("Prestige.Preview", {})
			T.expect(ok).toBe(true)
			T.expect(pv.canReset).toBe(false)
			T.expect(pv.missing).toContain("unlock:sys.prestige")
			T.expect(pv.points).toBe(0)
			T.expect(pv.startYen).toBe(game.sim.config.Balance.START_YEN)
		end)

		T.it("Reset rejects bad args, locked and unqualified runs without mutating", function()
			local game = Helpers.newGame({ seed = 1 })
			local ok, code = game:cmd("Prestige.Reset", nil)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("BadArgs")
			ok, code = game:cmd("Prestige.Reset", { confirm = "yes" })
			T.expect(code).toBe("BadArgs")
			ok, code = game:cmd("Prestige.Reset", { confirm = true })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Locked")
			local ctx = makeCtx(game)
			Reputation.add(game.state, 20000, "test", ctx)
			Stats.inc(game.state, "yen.earned", 1000)
			ok, code = game:cmd("Prestige.Reset", { confirm = true })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Requirements")
			T.expect(game.state.prestige.count).toBe(0)
			T.expect(game.state.prestige.points).toBe(0)
		end)

		T.it("Reset grants Legacy Points and the kernel starts a new run", function()
			local game = Helpers.newGame({ seed = 1 })
			qualify(game, 1e9)
			local ctx = makeCtx(game)
			Boosts.add(game.state, "growth", 600, ctx)
			game:events()
			local ok, res = game:cmd("Prestige.Reset", { confirm = true })
			T.expect(ok).toBe(true)
			T.expect(res.points).toBe(10)
			local s = game.state.prestige
			T.expect(s.count).toBe(1)
			T.expect(s.points).toBe(10)
			T.expect(s.earned).toBe(10)
			T.expect(#s.history).toBe(1)
			T.expect(s.history[1].earnings).toBe(1e9)
			T.expect(s.history[1].tier).toBe(4)
			T.expect(Stats.get(game.state, "prestige.count")).toBe(1)
			T.expect(Stats.get(game.state, "legacy.earned")).toBe(10)
			-- kernel reset happened
			T.expect(Stats.getRun(game.state, "yen.earned")).toBe(0)
			T.expect(game.state.wallet.yen).toBe(game.sim.config.Balance.START_YEN)
			T.expect(Reputation.points(game.state)).toBe(0)
			T.expect(Reputation.tier(game.state)).toBe(1)
			T.expect(Boosts.remaining(game.state, "growth")).toBe(0)
			T.expect(Unlocks.has(game.state, "perm.legacy")).toBe(true)
			T.expect(Unlocks.has(game.state, "sys.prestige")).toBe(true)
			local events = game:events()
			T.expect(#named(events, "Prestige.Completed")).toBe(1)
			T.expect(#named(events, "Kernel.PrestigeDone")).toBe(1)
			-- a second reset right away is refused: the new run has not qualified
			local ok2, code2 = game:cmd("Prestige.Reset", { confirm = true })
			T.expect(ok2).toBe(false)
			T.expect(code2).toBe("Requirements")
		end)

		T.it("BuyPerk validates hostile args", function()
			local game = Helpers.newGame({ seed = 1 })
			local cases: { any } = { "x", {}, { perkId = 5 }, { perkId = true }, { perkId = 0 / 0 } }
			for _, args in cases do
				local ok, code = game:cmd("Prestige.BuyPerk", args)
				T.expect(ok).toBe(false)
				T.expect(code).toBe("BadArgs")
			end
			local okNil, codeNil = game:cmd("Prestige.BuyPerk", nil)
			T.expect(okNil).toBe(false)
			T.expect(codeNil).toBe("BadArgs")
			local ok, code = game:cmd("Prestige.BuyPerk", { perkId = "no_such_perk" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("NotFound")
			ok, code = game:cmd("Prestige.BuyPerk", { perkId = "h_growth" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("InsufficientFunds")
		end)

		T.it("BuyPerk spends points, raises ranks, applies modifiers and respects caps and prerequisites", function()
			local game = Helpers.newGame({ seed = 1 })
			giveLegacy(game, 100)
			T.expect(Prestige.points(game.state)).toBe(100)
			local ok, code = game:cmd("Prestige.BuyPerk", { perkId = "h_welfare" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Requirements")
			local before = game:mod("cattle.growthRate", 1)
			local ok1, res = game:cmd("Prestige.BuyPerk", { perkId = "h_growth" })
			T.expect(ok1).toBe(true)
			T.expect(res.rank).toBe(1)
			T.expect(res.cost).toBe(1)
			T.expect(Prestige.points(game.state)).toBe(99)
			T.expect(game:mod("cattle.growthRate", 1)).toBeGreaterThan(before)
			for _ = 2, 5 do
				T.expect((game:cmd("Prestige.BuyPerk", { perkId = "h_growth" }))).toBe(true)
			end
			T.expect(Prestige.rank(game.state, "h_growth")).toBe(5)
			T.expect(game.state.prestige.spent).toBe(1 + 2 + 3 + 4 + 5)
			T.expect(Prestige.points(game.state)).toBe(100 - 15)
			local okMax, codeMax = game:cmd("Prestige.BuyPerk", { perkId = "h_growth" })
			T.expect(okMax).toBe(false)
			T.expect(codeMax).toBe("Limit")
			T.expect((game:cmd("Prestige.BuyPerk", { perkId = "h_welfare" }))).toBe(true)
			T.expect(Stats.get(game.state, "prestige.perks")).toBe(6)
		end)

		T.it("contributes perk modifiers by rank (perRank and byRank)", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			game.state.prestige.perks = { c_sell = 3, e_startyen = 2 }
			local got: { [string]: number } = {}
			Prestige.contribute(game.state, function(key: string, kind: string, value: number)
				got[key .. "|" .. kind] = (got[key .. "|" .. kind] or 0) + value
			end :: any, ctx)
			T.expect(got["market.sellPrice|pct"]).toBeCloseTo(0.15, 1e-9)
			T.expect(got["prestige.startYen|flat"]).toBe(100000)
		end)

		T.it("perk flags are granted and survive the reset; starting yen and kept reputation apply", function()
			local game = Helpers.newGame({ seed = 1 })
			giveLegacy(game, 200)
			for _, id in { "e_startyen", "e_pens", "e_butchery", "c_rep", "c_rep", "c_keeprep" } do
				local ok = game:cmd("Prestige.BuyPerk", { perkId = id })
				T.expect(ok).toBe(true)
			end
			T.expect(Unlocks.has(game.state, "perm.start.butchery")).toBe(true)
			qualify(game, 1e9)
			local pv = Prestige.preview(game.state, game.sim.config)
			T.expect(pv.canReset).toBe(true)
			T.expect(pv.startYen).toBe(game.sim.config.Balance.START_YEN + 20000)
			local repBefore = Reputation.points(game.state)
			T.expect(pv.keepRep).toBe(math.floor(repBefore * 0.1))
			local ok = game:cmd("Prestige.Reset", { confirm = true })
			T.expect(ok).toBe(true)
			T.expect(Unlocks.has(game.state, "perm.start.butchery")).toBe(true)
			T.expect(game.state.wallet.yen).toBe(game.sim.config.Balance.START_YEN + 20000)
			T.expect(Reputation.points(game.state)).toBe(math.floor(repBefore * 0.1))
			T.expect(Reputation.tier(game.state)).toBe(Reputation.tierFor(math.floor(repBefore * 0.1), game.sim.config))
			T.expect(Stats.getRun(game.state, "rep.tier")).toBe(Reputation.tier(game.state))
			T.expect(Prestige.rank(game.state, "c_rep")).toBe(2)
		end)

		T.it("Legacy rewards add points and unlock the perk tree", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx, emitted = makeCtx(game)
			Prestige.onEvent(game.state, "Rewards.LegacyGranted", { points = 3.7 }, ctx)
			T.expect(Prestige.points(game.state)).toBe(3)
			T.expect(Unlocks.has(game.state, "perm.legacy")).toBe(true)
			T.expect(Unlocks.has(game.state, "sys.prestige")).toBe(true)
			T.expect(#named(emitted, "Prestige.PointsGained")).toBe(1)
			Prestige.onEvent(game.state, "Rewards.LegacyGranted", { points = 0 / 0 }, ctx)
			Prestige.onEvent(game.state, "Rewards.LegacyGranted", { points = -4 }, ctx)
			Prestige.onEvent(game.state, "Rewards.LegacyGranted", "bad", ctx)
			T.expect(Prestige.points(game.state)).toBe(3)
		end)

		T.it("init repairs old saves: unknown perks, ranks, spent, overspending, history cap", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			local history = {}
			for i = 1, 15 do
				table.insert(history, { n = i, at = i, seconds = 100, earnings = 1e9, points = 10, tier = 4, rep = 1 })
			end
			game.state.prestige = {
				earned = 50,
				points = 999,
				perks = { h_growth = 9, ghost = 2, c_sell = 0 / 0 },
				history = history,
			}
			Prestige.init(game.state, ctx)
			local s = game.state.prestige
			T.expect(s.perks.h_growth).toBe(5)
			T.expect(s.perks.ghost).toBeNil()
			T.expect(s.perks.c_sell).toBeNil()
			T.expect(s.spent).toBe(15)
			T.expect(s.points).toBe(35)
			T.expect(#s.history).toBe(game.sim.config.PrestigePerks.HISTORY_MAX)
			T.expect(s.history[1].n).toBe(6)
			T.expect(s.count).toBe(0)
			T.expect(s.best).toEqual({ points = 0, earnings = 0, seconds = 0 })
			local copy = table.clone(s)
			Prestige.init(game.state, ctx)
			T.expect(game.state.prestige.points).toBe(copy.points)
			T.expect(game.state.prestige.spent).toBe(copy.spent)
			-- spent more than ever earned: tree refunded
			game.state.prestige = { earned = 2, perks = { h_growth = 5 } }
			Prestige.init(game.state, ctx)
			T.expect(game.state.prestige.perks).toEqual({})
			T.expect(game.state.prestige.points).toBe(2)
			game.state.prestige = nil
			Prestige.init(game.state, ctx)
			T.expect(Prestige.points(game.state)).toBe(0)
		end)

		T.it("init clamps a hostile save: counts, history, best and out-of-order perks", function()
			-- Verifier round C (a): loading must clamp, drop or repair what it loads.
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			local cfg = game.sim.config.PrestigePerks
			local s = game.state.prestige
			s.earned = 100
			s.count = 1e300
			s.runStartedAt = -5
			s.perks = { x_founder = 1, c_sell = 1, h_growth = 0 / 0 }
			s.history = { { n = 1e300, at = -1, seconds = 1 / 0, earnings = 1e300, points = 1e300, tier = 99, rep = -3 } }
			s.best = { points = 1e300, earnings = 1e300, seconds = -1 }
			Prestige.init(game.state, ctx)
			-- x_founder's prerequisites are not held: dropped and refunded; c_sell (a root perk) kept
			T.expect(s.perks.x_founder).toBeNil()
			T.expect(s.perks.h_growth).toBeNil()
			T.expect(s.perks.c_sell).toBe(1)
			T.expect(s.spent).toBe(Prestige.perkTotalCost(cfg.byId.c_sell, 1))
			T.expect(s.points).toBe(100 - s.spent)
			T.expect(s.count).toBeLessThanOrEqual(1e6)
			T.expect(s.runStartedAt).toBeGreaterThanOrEqual(0)
			local h = s.history[1]
			T.expect(h.n).toBeLessThanOrEqual(1e6)
			T.expect(h.at).toBe(0)
			T.expect(h.seconds).toBe(0)
			T.expect(h.earnings).toBeLessThanOrEqual(1e18)
			T.expect(h.points).toBeLessThanOrEqual(cfg.POINTS_CAP)
			T.expect(h.tier).toBe(6)
			T.expect(h.rep).toBe(0)
			T.expect(s.best.points).toBeLessThanOrEqual(cfg.POINTS_CAP)
			T.expect(s.best.earnings).toBeLessThanOrEqual(1e18)
			T.expect(s.best.seconds).toBe(0)
		end)

		T.it("onPrestige keeps every lifetime field", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			giveLegacy(game, 20)
			game:cmd("Prestige.BuyPerk", { perkId = "c_sell" })
			local before = table.clone(game.state.prestige)
			Prestige.onPrestige(game.state, ctx)
			T.expect(game.state.prestige.points).toBe(before.points)
			T.expect(game.state.prestige.perks).toEqual(before.perks)
			T.expect(game.state.prestige.earned).toBe(before.earned)
		end)

		T.it("is deterministic", function()
			local a = Helpers.newGame({ seed = 5, now = 1000 })
			local b = Helpers.newGame({ seed = 5, now = 1000 })
			for _, g in { a, b } do
				giveLegacy(g, 30)
				g:cmd("Prestige.BuyPerk", { perkId = "c_sell" })
				qualify(g, 5e9)
				g:cmd("Prestige.Reset", { confirm = true })
			end
			T.expect(a.state.prestige).toEqual(b.state.prestige)
			T.expect(a.state.reputation).toEqual(b.state.reputation)
		end)
	end)
end
