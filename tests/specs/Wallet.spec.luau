--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Wallet = require("../../src/shared/Core/Wallet")
local Stats = require("../../src/shared/Core/Stats")
local Balance = require("../../src/shared/Config/Balance")

return function(T: TestKit.T)
	local expect = T.expect
	local CTX: any = { config = {} }

	local function walletState(yen: number): any
		return { wallet = { yen = yen, incomeEma = 0 }, stats = {}, runStats = {} }
	end

	T.describe("Wallet balance / canAfford / spend", function()
		T.it("balance is 0 without a wallet", function()
			expect(Wallet.balance({} :: any)).toBe(0)
			expect(Wallet.balance({ wallet = { yen = 0 / 0 } } :: any)).toBe(0)
		end)

		T.it("canAfford rounds and rejects hostile amounts", function()
			local s = walletState(100)
			expect(Wallet.canAfford(s, 100)).toBe(true)
			expect(Wallet.canAfford(s, 100.4)).toBe(true)
			expect(Wallet.canAfford(s, 100.6)).toBe(false)
			expect(Wallet.canAfford(s, -1)).toBe(false)
			expect(Wallet.canAfford(s, 0 / 0)).toBe(false)
			expect(Wallet.canAfford(s, math.huge)).toBe(false)
			expect(Wallet.canAfford(s, "5" :: any)).toBe(false)
		end)

		T.it("spend removes rounded yen and bumps yen.spent", function()
			local s = walletState(100)
			expect(Wallet.spend(s, 10.5, "test", CTX)).toBe(true)
			expect(Wallet.balance(s)).toBe(89)
			expect(Stats.get(s, "yen.spent")).toBe(11)
			expect(Stats.getRun(s, "yen.spent")).toBe(11)
		end)

		T.it("spend refuses insufficient or invalid amounts without any change", function()
			local s = walletState(100)
			expect(Wallet.spend(s, 101, "test", CTX)).toBe(false)
			expect(Wallet.spend(s, -5, "test", CTX)).toBe(false)
			expect(Wallet.spend(s, 0 / 0, "test", CTX)).toBe(false)
			expect(Wallet.spend(s, math.huge, "test", CTX)).toBe(false)
			expect(Wallet.balance(s)).toBe(100)
			expect(Stats.get(s, "yen.spent")).toBe(0)
		end)

		T.it("spending 0 succeeds without a stat", function()
			local s = walletState(100)
			expect(Wallet.spend(s, 0, "test", CTX)).toBe(true)
			expect(s.stats["yen.spent"]).toBeNil()
		end)
	end)

	T.describe("Wallet.earn", function()
		T.it("adds rounded yen, bumps yen.earned and returns the amount", function()
			local s = walletState(0)
			expect(Wallet.earn(s, 1234.5, "sale", CTX)).toBe(1235)
			expect(Wallet.balance(s)).toBe(1235)
			expect(Stats.get(s, "yen.earned")).toBe(1235)
		end)

		T.it("returns 0 for non-positive or invalid amounts", function()
			local s = walletState(10)
			expect(Wallet.earn(s, 0, "x", CTX)).toBe(0)
			expect(Wallet.earn(s, -5, "x", CTX)).toBe(0)
			expect(Wallet.earn(s, 0 / 0, "x", CTX)).toBe(0)
			expect(Wallet.earn(s, math.huge, "x", CTX)).toBe(0)
			expect(Wallet.earn(s, 0.4, "x", CTX)).toBe(0)
			expect(Wallet.balance(s)).toBe(10)
		end)

		T.it("caps the wallet at YEN_MAX", function()
			local s = walletState(Balance.YEN_MAX - 10)
			expect(Wallet.earn(s, 100, "x", CTX)).toBe(10)
			expect(Wallet.balance(s)).toBe(Balance.YEN_MAX)
			expect(Wallet.earn(s, 100, "x", CTX)).toBe(0)
		end)

		T.it("creates a wallet when missing", function()
			local s: any = {}
			expect(Wallet.earn(s, 5, "x", CTX)).toBe(5)
			expect(s.wallet.yen).toBe(5)
		end)

		T.it("bumps yen.organic for played income only, never for purchased, gifted or reward yen (G8)", function()
			local s = walletState(0)
			expect(Wallet.ORGANIC_STAT).toBe("yen.organic")
			Wallet.earn(s, 100, "auction", CTX)
			Wallet.earn(s, 50.4, "retail", CTX)
			for _, reason in { "iap:pack_s", "gift:vip_daily", "quest:q1", "daily:login:day7", "achievement:a:1", "collection.c1" } do
				Wallet.earn(s, 1000, reason, CTX)
			end
			Wallet.refund(s, 500, "research_cancel", CTX)
			expect(Stats.get(s, "yen.organic")).toBe(150)
			expect(Stats.getRun(s, "yen.organic")).toBe(150)
			expect(Stats.get(s, "yen.earned")).toBe(6150)
			-- a capped earn counts only what was actually added
			local full = walletState(Balance.YEN_MAX - 10)
			Wallet.earn(full, 100, "auction", CTX)
			expect(Stats.get(full, "yen.organic")).toBe(10)
		end)
	end)

	T.describe("Wallet income average", function()
		T.it("an earn goes to the pending pool first and reaches the average tick by tick", function()
			local s = walletState(0)
			Wallet.earn(s, 1200, "sale", CTX)
			expect(Wallet.incomePerMin(s)).toBe(0)
			expect(s.wallet.incomePending).toBe(1200)
			Wallet.tick(s, 1, CTX)
			local drained = 1200 * (1 - 0.5 ^ (1 / Balance.INCOME_SPREAD_HALFLIFE))
			local expected = drained * 60 * (1 - 0.5 ^ (1 / Balance.INCOME_EMA_HALFLIFE))
			expect(s.wallet.incomePending).toBeCloseTo(1200 - drained, 1e-9)
			expect(Wallet.incomePerMin(s)).toBeCloseTo(expected, 1e-9)
			Wallet.tick(s, Balance.INCOME_SPREAD_HALFLIFE, CTX)
			expect(s.wallet.incomePending).toBeCloseTo((1200 - drained) / 2, 1e-6)
			Wallet.tick(s, Balance.INCOME_SPREAD_HALFLIFE * 40, CTX)
			Wallet.tick(s, Balance.INCOME_EMA_HALFLIFE * 40, CTX)
			expect(s.wallet.incomePending).toBe(0)
			expect(Wallet.incomePerMin(s)).toBe(0)
		end)

		T.it("one lump sale never reads as more than a small share of itself per minute (RT1)", function()
			local s = walletState(0)
			local lump = 319251
			Wallet.earn(s, lump, "market:sell", CTX)
			expect(Wallet.incomePerMin(s)).toBe(0)
			local peak, peakAt = 0, 0
			for t = 1, 3600 do
				Wallet.tick(s, 1, CTX)
				local v = Wallet.incomePerMin(s)
				if v > peak then
					peak, peakAt = v, t
				end
			end
			expect(peak).toBeGreaterThan(0)
			-- 29 reward-minutes at the very peak still pay less than the sale itself
			expect(peak * 29).toBeLessThan(lump)
			expect(peakAt).toBeGreaterThan(60)
		end)

		T.it("with no income the average decays by half every half-life", function()
			local s = walletState(0)
			s.wallet.incomeEma = 800
			Wallet.tick(s, Balance.INCOME_EMA_HALFLIFE, CTX)
			expect(Wallet.incomePerMin(s)).toBeCloseTo(400, 1e-6)
			Wallet.tick(s, Balance.INCOME_EMA_HALFLIFE * 40, CTX)
			expect(Wallet.incomePerMin(s)).toBe(0)
		end)

		T.it("ignores purchased and gifted yen", function()
			local s = walletState(0)
			Wallet.earn(s, 5000, "iap:yen_small", CTX)
			Wallet.earn(s, 700, "gift:vip_daily", CTX)
			expect(Wallet.balance(s)).toBe(5700)
			expect(Stats.get(s, "yen.earned")).toBe(5700)
			expect(Wallet.incomePerMin(s)).toBe(0)
		end)

		T.it("uses the injected Balance half-lives", function()
			local s = walletState(0)
			local ctx = { config = { Balance = { INCOME_EMA_HALFLIFE = 60, INCOME_SPREAD_HALFLIFE = 30 } } }
			Wallet.earn(s, 600, "sale", ctx)
			Wallet.tick(s, 30, ctx)
			expect(s.wallet.incomePending).toBeCloseTo(300, 1e-9)
			expect(Wallet.incomePerMin(s)).toBeCloseTo(300 / 30 * 60 * (1 - 0.5 ^ 0.5), 1e-9)
		end)

		T.it("tick ignores bad dt and incomePerMin is never negative", function()
			local s = walletState(0)
			s.wallet.incomeEma = 100
			Wallet.tick(s, 0 / 0, CTX)
			Wallet.tick(s, -5, CTX)
			expect(Wallet.incomePerMin(s)).toBe(100)
			s.wallet.incomeEma = -3
			expect(Wallet.incomePerMin(s)).toBe(0)
		end)

		T.it("steady income of r yen/s converges to about r * 60 per minute in the kernel", function()
			local earner: any = { name = "Earner" }
			function earner.step(state, dt, ctx)
				Wallet.earn(state, 10 * dt, "test", ctx)
			end
			local game = Helpers.newGame({ systems = { earner }, config = {} })
			game:advance(14400, 1)
			expect(Wallet.incomePerMin(game.state)).toBeCloseTo(600, 1)
		end)

		T.it("reset sets the balance and clears the average", function()
			local s = walletState(50)
			s.wallet.incomeEma = 99
			s.wallet.incomePending = 5000
			Wallet.reset(s, 3000.4)
			expect(s.wallet.incomePending).toBe(0)
			expect(Wallet.balance(s)).toBe(3000)
			expect(Wallet.incomePerMin(s)).toBe(0)
			Wallet.reset(s, 0 / 0)
			expect(Wallet.balance(s)).toBe(0)
		end)

		T.it("ignores quest, daily, achievement and collection reward payouts", function()
			local s = walletState(0)
			Wallet.earn(s, 1000, "quest:q_first_sale", CTX)
			Wallet.earn(s, 1000, "daily:3", CTX)
			Wallet.earn(s, 1000, "achievement:herd_size:2", CTX)
			Wallet.earn(s, 1000, "collection.akaushi", CTX)
			expect(Wallet.balance(s)).toBe(4000)
			expect(Stats.get(s, "yen.earned")).toBe(4000)
			Wallet.tick(s, 60, CTX)
			expect(Wallet.incomePerMin(s)).toBe(0)
			Wallet.earn(s, 100, "questline", CTX)
			expect(s.wallet.incomePending).toBe(100)
			Wallet.tick(s, 60, CTX)
			expect(Wallet.incomePerMin(s)).toBeGreaterThan(0)
		end)
	end)

	T.describe("Wallet.incomeAvgPerMin (slow companion, BH round D)", function()
		T.it("steady income reads exactly 60r on both averages; a pause dents the slow one less", function()
			local s = walletState(0)
			for _ = 1, 4 * 3600 do
				Wallet.earn(s, 10, "market:sell", CTX)
				Wallet.tick(s, 1, CTX)
			end
			expect(Wallet.incomePerMin(s)).toBeCloseTo(600, 1)
			expect(Wallet.incomeAvgPerMin(s)).toBeCloseTo(600, 5)
			-- a 5-minute pause: the slow figure moves less than the fast one and keeps over 95 %
			for _ = 1, 300 do
				Wallet.tick(s, 1, CTX)
			end
			expect(Wallet.incomePerMin(s)).toBeLessThan(600 * 0.95)
			expect(Wallet.incomeAvgPerMin(s)).toBeGreaterThan(Wallet.incomePerMin(s))
			expect(Wallet.incomeAvgPerMin(s)).toBeGreaterThan(600 * 0.95)
		end)

		T.it("one lump sale never reads as more than about 0.012 of itself per minute", function()
			local s = walletState(0)
			local lump = 319251
			Wallet.earn(s, lump, "market:sell", CTX)
			expect(Wallet.incomeAvgPerMin(s)).toBe(0)
			local peak, peakAt = 0, 0
			for t = 1, 4 * 3600 do
				Wallet.tick(s, 1, CTX)
				local v = Wallet.incomeAvgPerMin(s)
				if v > peak then
					peak, peakAt = v, t
				end
			end
			expect(peak).toBeGreaterThan(0)
			expect(peak).toBeLessThan(lump * 0.0125)
			expect(peakAt).toBeGreaterThan(1500)
			expect(peakAt).toBeLessThan(2100)
		end)

		T.it("decays by half every INCOME_AVG_HALFLIFE without income; ignores excluded reasons", function()
			local s = walletState(0)
			s.wallet.incomeAvg = 800
			Wallet.tick(s, Balance.INCOME_AVG_HALFLIFE, CTX)
			expect(Wallet.incomeAvgPerMin(s)).toBeCloseTo(400, 1e-6)
			Wallet.tick(s, Balance.INCOME_AVG_HALFLIFE * 40, CTX)
			expect(Wallet.incomeAvgPerMin(s)).toBe(0)
			Wallet.earn(s, 5000, "iap:yen_small", CTX)
			Wallet.earn(s, 5000, "daily:7", CTX)
			Wallet.tick(s, 60, CTX)
			expect(Wallet.incomeAvgPerMin(s)).toBe(0)
		end)

		T.it("is 0 for a missing, negative or non-finite field and uses the injected half-life", function()
			expect(Wallet.incomeAvgPerMin({} :: any)).toBe(0)
			expect(Wallet.incomeAvgPerMin({ wallet = { incomeAvg = 0 / 0 } } :: any)).toBe(0)
			expect(Wallet.incomeAvgPerMin({ wallet = { incomeAvg = -4 } } :: any)).toBe(0)
			local s = walletState(0)
			local ctx = { config = { Balance = { INCOME_AVG_HALFLIFE = 60 } } }
			s.wallet.incomeAvg = 100
			Wallet.tick(s, 60, ctx)
			expect(Wallet.incomeAvgPerMin(s)).toBeCloseTo(50, 1e-9)
		end)

		T.it("reset clears it", function()
			local s = walletState(0)
			s.wallet.incomeAvg = 123
			Wallet.reset(s, 10)
			expect(Wallet.incomeAvgPerMin(s)).toBe(0)
		end)
	end)

	T.describe("Wallet.refund", function()
		T.it("credits rounded yen and takes it back off yen.spent without counting as income", function()
			local s = walletState(1000)
			expect(Wallet.spend(s, 800, "research", CTX)).toBe(true)
			expect(Wallet.refund(s, 500.4, "research_cancel", CTX)).toBe(500)
			expect(Wallet.balance(s)).toBe(700)
			expect(Stats.get(s, "yen.spent")).toBe(300)
			expect(Stats.getRun(s, "yen.spent")).toBe(300)
			expect(Stats.get(s, "yen.earned")).toBe(0)
			expect(Wallet.incomePerMin(s)).toBe(0)
		end)

		T.it("never drives yen.spent below zero", function()
			local s = walletState(0)
			s.stats["yen.spent"] = 200
			s.runStats["yen.spent"] = 50
			expect(Wallet.refund(s, 120, "refund", CTX)).toBe(120)
			expect(Stats.get(s, "yen.spent")).toBe(80)
			expect(Stats.getRun(s, "yen.spent")).toBe(0)
			expect(Wallet.balance(s)).toBe(120)
		end)

		T.it("returns 0 and changes nothing for hostile amounts", function()
			local s = walletState(10)
			s.stats["yen.spent"] = 5
			for _, bad in { 0, -5, 0 / 0, math.huge, -math.huge, "7" :: any } do
				expect(Wallet.refund(s, bad, "refund", CTX)).toBe(0)
			end
			expect(Wallet.balance(s)).toBe(10)
			expect(Stats.get(s, "yen.spent")).toBe(5)
		end)

		T.it("caps the wallet at YEN_MAX and creates a missing wallet", function()
			local s = walletState(Balance.YEN_MAX - 10)
			expect(Wallet.refund(s, 100, "refund", CTX)).toBe(10)
			expect(Wallet.balance(s)).toBe(Balance.YEN_MAX)
			local bare: any = {}
			expect(Wallet.refund(bare, 42, "refund", CTX)).toBe(42)
			expect(Wallet.balance(bare)).toBe(42)
		end)
	end)
end
