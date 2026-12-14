--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Rewards = require("../../src/shared/Core/Lib/Rewards")
local Reputation = require("../../src/shared/Core/Systems/Reputation")
local Boosts = require("../../src/shared/Core/Systems/Boosts")
local Unlocks = require("../../src/shared/Core/Unlocks")
local Wallet = require("../../src/shared/Core/Wallet")

-- A command-like ctx whose emitted events are captured locally (Rewards is a library: tests call it directly).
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

local function find(events: { any }, name: string): any?
	for _, e in events do
		if e.name == name then
			return e
		end
	end
	return nil
end

return function(T: TestKit.T)
	T.describe("Rewards", function()
		T.it("grants flat yen through the wallet and reports it", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx, emitted = makeCtx(game)
			local before = Wallet.balance(game.state)
			local got = Rewards.grant(game.state, { yen = 500 }, "test", ctx)
			T.expect(got.yen).toBe(500)
			T.expect(got.rep).toBe(0)
			T.expect(Wallet.balance(game.state)).toBe(before + 500)
			local ev = find(emitted, "Rewards.Granted")
			T.expect(ev).never.toBeNil()
			T.expect(ev.payload.reason).toBe("test")
			T.expect(ev.payload.yen).toBe(500)
			T.expect(ev.payload.rep).toBe(0)
		end)

		T.it("rounds fractional yen", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			local got = Rewards.grant(game.state, { yen = 10.6 }, "test", ctx)
			T.expect(got.yen).toBe(11)
		end)

		T.it("pays yenMinutes at the floored income rate", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			local rate = Rewards.incomeRate(game.state, game.sim.config)
			T.expect(rate).toBeGreaterThanOrEqual(game.sim.config.Balance.REWARD_MIN_INCOME_PER_MIN)
			local got = Rewards.grant(game.state, { yenMinutes = 2 }, "test", ctx)
			T.expect(got.yen).toBe(math.floor(rate * 2 + 0.5))
		end)

		T.it("prices yenMinutes at the lower of the fast income average and the slow 30-min reference (BH)", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			local cfg = game.sim.config
			local floor = cfg.Balance.REWARD_MIN_INCOME_PER_MIN
			-- a big sale just lifted the fast average far above the organic income of the last 30 minutes
			game.state.wallet.incomeEma = 3_300_000
			game.state.monetization.income.ref = 400_000
			-- a full 30-min window of steady organic income behind that reference (2,000,000 yen per 5-min bucket)
			game.state.monetization.income.win = { 2_000_000, 2_000_000, 2_000_000, 2_000_000, 2_000_000, 2_000_000 }
			T.expect(Rewards.incomeRate(game.state, cfg)).toBe(400_000)
			local got = Rewards.grant(game.state, { yenMinutes = 2 }, "quest:test", ctx)
			T.expect(got.yen).toBe(800_000)
			T.expect(Rewards.yenValue(game.state, { yenMinutes = 2 }, cfg)).toBe(800_000)
			-- the fast average is the lower one: it prices the reward
			game.state.wallet.incomeEma = 250_000
			T.expect(Rewards.incomeRate(game.state, cfg)).toBe(250_000)
			-- both below the floor: the floor
			game.state.wallet.incomeEma = floor * 10
			game.state.monetization.income.ref = 0
			T.expect(Rewards.incomeRate(game.state, cfg)).toBe(floor)
			-- an unreadable reference is ignored, never lifts the rate: the kernel's slow average stands in (round E)
			game.state.wallet.incomeAvg = floor * 4
			game.state.monetization.income.ref = 0 / 0
			T.expect(Rewards.incomeRate(game.state, cfg)).toBe(floor * 4)
			game.state.monetization.income.ref = -5
			T.expect(Rewards.incomeRate(game.state, cfg)).toBe(floor * 4)
			game.state.wallet.incomeAvg = floor * 20
			T.expect(Rewards.incomeRate(game.state, cfg)).toBe(floor * 10)
			-- a bare state without the Monetization slice: lower of the fast and the slow kernel average
			local bare: any = { wallet = { yen = 0, incomeEma = floor * 3, incomeAvg = floor * 2 }, stats = {}, runStats = {} }
			T.expect(Rewards.incomeRate(bare, cfg)).toBe(floor * 2)
			bare.wallet.incomeAvg = floor * 9
			T.expect(Rewards.incomeRate(bare, cfg)).toBe(floor * 3)
			bare.wallet.incomeEma = 1
			T.expect(Rewards.incomeRate(bare, cfg)).toBe(floor)
		end)

		T.it("never prices off the fast average alone when the organic window is unreadable (K, round E)", function()
			local game = Helpers.newGame({ seed = 1 })
			local cfg = game.sim.config
			local floor = cfg.Balance.REWARD_MIN_INCOME_PER_MIN
			-- one lump sale has lifted the fast average; the 30-min kernel average has barely moved
			game.state.wallet.incomeEma = 2_000_000
			game.state.wallet.incomeAvg = 150_000
			game.state.monetization.income = nil
			T.expect(Rewards.incomeRate(game.state, cfg)).toBe(150_000)
			T.expect(Rewards.yenValue(game.state, { yenMinutes = 3 }, cfg)).toBe(450_000)
			-- a corrupt kernel average never lifts the rate above the floor
			game.state.wallet.incomeAvg = 0 / 0
			T.expect(Rewards.incomeRate(game.state, cfg)).toBe(floor)
			-- a readable window keeps priority over the kernel average (it is the stricter, offline-free one)
			game.state.monetization.income = { ref = 300_000 }
			game.state.wallet.incomeAvg = 100_000
			T.expect(Rewards.incomeRate(game.state, cfg)).toBe(300_000)
		end)

		T.it("a lump sale prices a reward-minute at no more than 1/30 of itself (RT_Money, round F)", function()
			local game = Helpers.newGame({ seed = 1 })
			local cfg = game.sim.config
			local floor = cfg.Balance.REWARD_MIN_INCOME_PER_MIN
			local windowMinutes = cfg.Products.INCOME_WINDOW_BUCKETS * cfg.Products.INCOME_BUCKET_SECONDS / 60
			local lump = 5_220_000
			-- one sale 8 minutes ago is the only organic income: G8's reference divides it by 20 minutes
			local win = table.create(cfg.Products.INCOME_WINDOW_BUCKETS, 0)
			win[1] = lump
			game.state.monetization.income.win = win
			game.state.monetization.income.ref = lump / 20
			game.state.wallet.incomeEma = lump / 4
			game.state.wallet.incomeAvg = lump / 4
			local rate = Rewards.incomeRate(game.state, cfg)
			T.expect(rate).toBe(lump / windowMinutes)
			-- login + three achievement tiers + VIP gift = 24 reward-minutes: less than the sale itself
			T.expect(Rewards.yenValue(game.state, { yenMinutes = 24 }, cfg)).toBeLessThan(lump)
			-- steady income r per minute over a full window still reads exactly r
			local r = 12_000
			game.state.monetization.income.win = table.create(cfg.Products.INCOME_WINDOW_BUCKETS, r * cfg.Products.INCOME_BUCKET_SECONDS / 60)
			game.state.monetization.income.ref = r
			game.state.wallet.incomeEma = r * 3
			T.expect(Rewards.incomeRate(game.state, cfg)).toBe(r)
			-- an unreadable window (wrong length, NaN or negative bucket) never lifts the rate: ref alone prices it
			game.state.monetization.income.win = { 1e15 }
			T.expect(Rewards.incomeRate(game.state, cfg)).toBe(r)
			local bad = table.create(cfg.Products.INCOME_WINDOW_BUCKETS, 0)
			bad[2] = 0 / 0
			game.state.monetization.income.win = bad
			T.expect(Rewards.incomeRate(game.state, cfg)).toBe(r)
			bad[2] = -1e15
			T.expect(Rewards.incomeRate(game.state, cfg)).toBe(r)
			-- an empty window and no income: the floor
			game.state.monetization.income.win = table.create(cfg.Products.INCOME_WINDOW_BUCKETS, 0)
			T.expect(Rewards.incomeRate(game.state, cfg)).toBe(floor)
		end)

		T.it("accepts fractional yenMinutes and always returns { yen, rep } (G6b)", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			local rate = Rewards.incomeRate(game.state, game.sim.config)
			local got = Rewards.grant(game.state, { yenMinutes = 1.25 }, "daily:1", ctx)
			T.expect(got.yen).toBe(math.floor(rate * 1.25 + 0.5))
			T.expect(got.rep).toBe(0)
			local empty = Rewards.grant(game.state, {}, "x", ctx)
			T.expect(empty.yen).toBe(0)
			T.expect(empty.rep).toBe(0)
			local bad = Rewards.grant(game.state, nil :: any, "x", ctx)
			T.expect(bad.yen).toBe(0)
			T.expect(bad.rep).toBe(0)
			for _, id in { "growth", "marbling", "sell", "genes", "care", "feed", "research", "reputation" } do
				Rewards.grant(game.state, { boost = { id = id, seconds = 60 } }, "x", ctx)
				T.expect(Boosts.remaining(game.state, id)).toBeGreaterThan(0)
			end
		end)

		T.it("yenValue matches what grant pays", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			local reward = { yen = 100, yenMinutes = 3 }
			local preview = Rewards.yenValue(game.state, reward, game.sim.config)
			local got = Rewards.grant(game.state, reward, "test", ctx)
			T.expect(got.yen).toBe(preview)
		end)

		T.it("adds reputation through Reputation.add", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx = makeCtx(game)
			local got = Rewards.grant(game.state, { rep = 40 }, "quest:first", ctx)
			T.expect(got.rep).toBeCloseTo(40 * game:mod("reputation.gain", 1), 0.01)
			T.expect(Reputation.points(game.state)).toBeCloseTo(got.rep, 0.01)
		end)

		T.it("starts a boost, grants an unlock, emits legacy and straw events", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx, emitted = makeCtx(game)
			Rewards.grant(game.state, {
				boost = { id = "growth", seconds = 300 },
				unlock = "perm.test_reward",
				legacy = 3,
				straw = { breedId = "some_breed", quality = 0.7 },
			}, "achievement", ctx)
			T.expect(Boosts.remaining(game.state, "growth")).toBeGreaterThan(0)
			T.expect(Unlocks.has(game.state, "perm.test_reward")).toBe(true)
			local legacy = find(emitted, "Rewards.LegacyGranted")
			T.expect(legacy).never.toBeNil()
			T.expect(legacy.payload.points).toBe(3)
			local straw = find(emitted, "Rewards.StrawGranted")
			T.expect(straw).never.toBeNil()
			T.expect(straw.payload.breedId).toBe("some_breed")
			T.expect(straw.payload.quality).toBeCloseTo(0.7, 1e-9)
		end)

		T.it("skips invalid parts and never throws on hostile rewards", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx, emitted = makeCtx(game)
			local before = Wallet.balance(game.state)
			local got = Rewards.grant(game.state, {
				yen = 0 / 0,
				yenMinutes = -5,
				rep = math.huge,
				boost = { id = "nope", seconds = 10 },
				legacy = 0.5,
				straw = { breedId = 5 :: any, quality = 1 },
			} :: any, "bad", ctx)
			T.expect(got.yen).toBe(0)
			T.expect(got.rep).toBe(0)
			T.expect(Wallet.balance(game.state)).toBe(before)
			T.expect(Boosts.remaining(game.state, "nope")).toBe(0)
			T.expect(find(emitted, "Rewards.LegacyGranted")).toBeNil()
			T.expect(find(emitted, "Rewards.StrawGranted")).toBeNil()
			T.expect(find(emitted, "Rewards.Granted")).never.toBeNil()
			local none = Rewards.grant(game.state, nil :: any, "nil", ctx)
			T.expect(none.yen).toBe(0)
			T.expect(none.rep).toBe(0)
		end)

		T.it("clamps straw quality to 0..1", function()
			local game = Helpers.newGame({ seed = 1 })
			local ctx, emitted = makeCtx(game)
			Rewards.grant(game.state, { straw = { breedId = "x", quality = 7 } }, "t", ctx)
			local straw = find(emitted, "Rewards.StrawGranted")
			T.expect(straw.payload.quality).toBe(1)
		end)

		T.it("describes every part of a reward", function()
			local text = Rewards.describe({
				yen = 5000,
				yenMinutes = 10,
				rep = 50,
				boost = { id = "growth", seconds = 900 },
				legacy = 2,
				straw = { breedId = "unknown_breed", quality = 0.5 },
				unlock = "perm.x",
			})
			T.expect(string.find(text, "min of income", 1, true)).never.toBeNil()
			T.expect(string.find(text, "reputation", 1, true)).never.toBeNil()
			T.expect(string.find(text, "Spring Pasture", 1, true)).never.toBeNil()
			T.expect(string.find(text, "Legacy", 1, true)).never.toBeNil()
			T.expect(string.find(text, "straw", 1, true)).never.toBeNil()
			T.expect(Rewards.describe({})).toBe("")
			T.expect(Rewards.describe(nil :: any)).toBe("")
		end)

		T.it("scales yen, minutes and reputation only", function()
			local r = Rewards.scaled({ yen = 100, yenMinutes = 2, rep = 10, legacy = 1, boost = { id = "sell", seconds = 60 } }, 1.5)
			T.expect(r.yen).toBe(150)
			T.expect(r.yenMinutes).toBeCloseTo(3, 1e-9)
			T.expect(r.rep).toBeCloseTo(15, 1e-9)
			T.expect(r.legacy).toBe(1)
			T.expect((r.boost :: any).seconds).toBe(60)
			local same = Rewards.scaled({ yen = 100 }, 0 / 0)
			T.expect(same.yen).toBe(100)
		end)

		T.it("is deterministic", function()
			local a = Helpers.newGame({ seed = 7, now = 1000 })
			local b = Helpers.newGame({ seed = 7, now = 1000 })
			local reward = { yen = 300, yenMinutes = 1, rep = 120, boost = { id = "sell", seconds = 60 } }
			Rewards.grant(a.state, reward, "x", (makeCtx(a)))
			Rewards.grant(b.state, reward, "x", (makeCtx(b)))
			T.expect(a.state.wallet.yen).toBe(b.state.wallet.yen)
			T.expect(a.state.reputation).toEqual(b.state.reputation)
			T.expect(a.state.boosts).toEqual(b.state.boosts)
		end)
	end)
end
