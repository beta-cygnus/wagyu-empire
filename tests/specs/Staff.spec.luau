--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Staff = require("../../src/shared/Core/Systems/Staff")
local StaffRoles = require("../../src/shared/Config/StaffRoles")
local Stats = require("../../src/shared/Core/Stats")
local Mods = require("../../src/shared/Core/Mods")
local Wallet = require("../../src/shared/Core/Wallet")
local KitMath = require("../../src/client/UI/Kit/KitMath")

local function findEvent(events: { any }, name: string): any
	for _, e in events do
		if e.name == name then
			return e
		end
	end
	return nil
end

local function testCtx(game: any): any
	return {
		now = game.now,
		dt = 0,
		offline = false,
		server = true,
		rng = nil,
		config = game.sim.config,
		emit = function(_name: string, _payload: any) end,
	}
end

-- A game with the Bunkhouse built to `bunk` and the staff gate open.
local function staffGame(yen: number?, bunk: number?): any
	local game = Helpers.newGame({ yen = yen or 10000000 })
	game:unlock("sys.facilities")
	game:unlock("sys.staff")
	local level = bunk or 1
	game.state.facilities.levels.bunkhouse = level
	Stats.max(game.state, "facility.bunkhouse", level)
	Mods.invalidate(game.state)
	game:advance(1)
	return game
end

return function(T: TestKit.T)
	T.describe("StaffRoles config", function()
		T.it("ships the seven roles with sane numbers", function()
			local ids = { "ranch_hand", "groomer", "vet", "butcher", "sales_agent", "delivery_driver", "ranch_manager" }
			T.expect(#StaffRoles.list >= 7).toBe(true)
			for _, id in ids do
				local r = StaffRoles.byId[id]
				T.expect(r).never.toBeNil()
				T.expect(r.hireCost > 0 and r.wage > 0).toBe(true)
				T.expect(r.maxCount >= 1 and r.capBase >= 1 and r.capEvery >= 1).toBe(true)
				T.expect(#r.perStaff > 0).toBe(true)
			end
			T.expect(#StaffRoles.WAGE_BY_LEVEL).toBe(StaffRoles.MAX_LEVEL)
			T.expect(#StaffRoles.STRENGTH_BY_LEVEL).toBe(StaffRoles.MAX_LEVEL)
			T.expect(#StaffRoles.TRAIN_COST).toBe(StaffRoles.MAX_LEVEL - 1)
		end)

		T.it("ties the count cap to the bunkhouse level", function()
			local game = staffGame(nil, 1)
			T.expect(Staff.cap(game.state, "ranch_hand", game.sim.config)).toBe(1)
			game.state.facilities.levels.bunkhouse = 10
			T.expect(Staff.cap(game.state, "ranch_hand", game.sim.config)).toBe(StaffRoles.byId.ranch_hand.maxCount)
			game.state.facilities.levels.bunkhouse = nil
			T.expect(Staff.cap(game.state, "ranch_hand", StaffRoles)).toBe(0)
		end)
	end)

	T.describe("Staff.Hire", function()
		T.it("is locked without sys.staff", function()
			local game = Helpers.newGame({ yen = 1000000 })
			local ok, code = game:cmd("Staff.Hire", { roleId = "ranch_hand" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Locked")
		end)

		T.it("hires a ranch hand who switches on auto-feeding", function()
			local game = staffGame()
			game:events()
			local before = game:mod("auto.feed", 0)
			local spentBefore = Stats.get(game.state, "yen.spent")
			local ok, res = game:cmd("Staff.Hire", { roleId = "ranch_hand" })
			T.expect(ok).toBe(true)
			T.expect(res.count).toBe(1)
			T.expect(res.cost).toBe(StaffRoles.byId.ranch_hand.hireCost)
			T.expect(Stats.get(game.state, "yen.spent") - spentBefore).toBe(res.cost)
			T.expect(Staff.count(game.state, "ranch_hand")).toBe(1)
			T.expect(game:mod("auto.feed", 0) - before).toBeCloseTo(1)
			T.expect(Stats.get(game.state, "staff.hired")).toBe(1)
			local e = findEvent(game:events(), "Staff.Hired")
			T.expect(e).never.toBeNil()
			T.expect(e.payload.roleId).toBe("ranch_hand")
		end)

		T.it("refuses beyond the bunkhouse cap", function()
			local game = staffGame()
			T.expect((game:cmd("Staff.Hire", { roleId = "groomer" }))).toBe(true)
			local ok, code = game:cmd("Staff.Hire", { roleId = "groomer" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Full")
			T.expect(Staff.count(game.state, "groomer")).toBe(1)
		end)

		T.it("escalates the price of each extra hire", function()
			local game = staffGame(nil, 10)
			local _, a = game:cmd("Staff.Hire", { roleId = "vet" })
			local _, b = game:cmd("Staff.Hire", { roleId = "vet" })
			T.expect(b.cost > a.cost).toBe(true)
		end)

		T.it("checks role requirements", function()
			local game = staffGame()
			local ok, code = game:cmd("Staff.Hire", { roleId = "butcher" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Requirements")
			local ok2, code2 = game:cmd("Staff.Hire", { roleId = "ranch_manager" })
			T.expect(ok2).toBe(false)
			T.expect(code2).toBe("Requirements")
		end)

		T.it("refuses when the player cannot afford it", function()
			local game = staffGame(0)
			local ok, code = game:cmd("Staff.Hire", { roleId = "ranch_hand" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("InsufficientFunds")
			T.expect(Staff.count(game.state, "ranch_hand")).toBe(0)
		end)

		T.it("rejects hostile args", function()
			local game = staffGame()
			local bad: { any } = { {}, { roleId = 1 }, { roleId = "" }, { roleId = string.rep("a", 300) }, { roleId = 0 / 0 } }
			for _, args in bad do
				local ok, code = game:cmd("Staff.Hire", args)
				T.expect(ok).toBe(false)
				T.expect(code).toBe("BadArgs")
			end
			local okN, codeN = game:cmd("Staff.Hire", nil)
			T.expect(okN).toBe(false)
			T.expect(codeN).toBe("BadArgs")
			local ok, code = game:cmd("Staff.Hire", { roleId = "astronaut" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("NotFound")
			local okT, codeT = game:cmd("Staff.Train", { roleId = 42 })
			T.expect(okT).toBe(false)
			T.expect(codeT).toBe("BadArgs")
			local okD, codeD = game:cmd("Staff.Dismiss", "ranch_hand")
			T.expect(okD).toBe(false)
			T.expect(codeD).toBe("BadArgs")
		end)
	end)

	T.describe("Staff.Train and Staff.Dismiss", function()
		T.it("trains a role, raising strength", function()
			local game = staffGame()
			game:cmd("Staff.Hire", { roleId = "groomer" })
			local before = game:mod("auto.care", 0)
			local ok, res = game:cmd("Staff.Train", { roleId = "groomer" })
			T.expect(ok).toBe(true)
			T.expect(res.level).toBe(2)
			T.expect(game:mod("auto.care", 0) > before).toBe(true)
		end)

		T.it("refuses to train a role nobody holds, or past the max", function()
			local game = staffGame()
			local ok, code = game:cmd("Staff.Train", { roleId = "vet" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Invalid")
			game:cmd("Staff.Hire", { roleId = "vet" })
			for _ = 1, StaffRoles.MAX_LEVEL - 1 do
				T.expect((game:cmd("Staff.Train", { roleId = "vet" }))).toBe(true)
			end
			local ok2, code2 = game:cmd("Staff.Train", { roleId = "vet" })
			T.expect(ok2).toBe(false)
			T.expect(code2).toBe("Limit")
		end)

		T.it("dismisses staff and switches their modifiers off", function()
			local game = staffGame()
			local base = game:mod("auto.sell", 0)
			game:cmd("Staff.Hire", { roleId = "sales_agent" })
			local ok, res = game:cmd("Staff.Dismiss", { roleId = "sales_agent" })
			T.expect(ok).toBe(true)
			T.expect(res.count).toBe(0)
			T.expect(game:mod("auto.sell", 0)).toBeCloseTo(base)
			local ok2, code2 = game:cmd("Staff.Dismiss", { roleId = "sales_agent" })
			T.expect(ok2).toBe(false)
			T.expect(code2).toBe("Invalid")
		end)
	end)

	T.describe("Staff wages", function()
		T.it("charges wages continuously", function()
			local game = staffGame()
			game:cmd("Staff.Hire", { roleId = "ranch_hand" })
			local perMin = Staff.wagePerMin(game.state, game.sim.config)
			T.expect(perMin > 0).toBe(true)
			game:advance(120)
			T.expect(game.state.staff.wagesPaid).toBeCloseTo(perMin * 2, 2)
			T.expect(game.state.derived.staff.wagePerMin).toBe(math.round(perMin))
		end)

		T.it("charges the same for any step size", function()
			local a = staffGame()
			local b = staffGame()
			a:cmd("Staff.Hire", { roleId = "groomer" })
			b:cmd("Staff.Hire", { roleId = "groomer" })
			a:advance(600, 1)
			b:advance(600, 10)
			T.expect(math.abs(a.state.staff.wagesPaid - b.state.staff.wagesPaid) <= 1).toBe(true)
		end)

		T.it("goes idle instead of going negative, then resumes when funded", function()
			local game = staffGame()
			game:cmd("Staff.Hire", { roleId = "ranch_hand" })
			local on = game:mod("auto.feed", 0)
			T.expect(on > 0).toBe(true)
			-- drain the wallet to zero (test setup)
			local bal = Wallet.balance(game.state)
			if bal > 0 then
				game.state.wallet.yen = 0
			end
			game:events()
			game:advance(10)
			T.expect(Wallet.balance(game.state) >= 0).toBe(true)
			T.expect(Staff.isIdle(game.state)).toBe(true)
			T.expect(game.state.derived.staff.idle).toBe(true)
			T.expect(game:mod("auto.feed", 0) < on).toBe(true)
			T.expect(findEvent(game:events(), "Staff.WentIdle")).never.toBeNil()
			game:give(1000000)
			game:advance(2)
			T.expect(Staff.isIdle(game.state)).toBe(false)
			T.expect(game:mod("auto.feed", 0)).toBeCloseTo(on)
			T.expect(findEvent(game:events(), "Staff.Resumed")).never.toBeNil()
		end)

		T.it("keeps auto-sell / auto-process / auto-deliver running unpaid while idle (no death spiral)", function()
			local game = staffGame(nil, 6)
			Stats.max(game.state, "facility.butchery", 1)
			Stats.max(game.state, "facility.sales_office", 1)
			for _, id in { "ranch_hand", "sales_agent", "butcher", "delivery_driver" } do
				local ok = game:cmd("Staff.Hire", { roleId = id })
				T.expect(ok).toBe(true)
			end
			local sell = game:mod("auto.sell", 0)
			local process = game:mod("auto.process", 0)
			local deliver = game:mod("auto.deliver", 0)
			T.expect(sell > 0 and process > 0 and deliver > 0).toBe(true)
			T.expect(game:mod("auto.feed", 0) > 0).toBe(true)
			local speedOn = game:mod("processing.speed", 1)
			T.expect(speedOn > 1).toBe(true)
			game.state.wallet.yen = 0 -- test setup: the feed bill drained the wallet
			game:advance(10)
			T.expect(Staff.isIdle(game.state)).toBe(true)
			-- the jobs that bring money in keep running ...
			T.expect(game:mod("auto.sell", 0)).toBeCloseTo(sell)
			T.expect(game:mod("auto.process", 0)).toBeCloseTo(process)
			T.expect(game:mod("auto.deliver", 0)).toBeCloseTo(deliver)
			-- ... everything else stops, bonuses included
			T.expect(game:mod("auto.feed", 0)).toBe(0)
			T.expect(game:mod("market.auctionPrice", 1)).toBeCloseTo(1)
			T.expect(game:mod("processing.speed", 1) < speedOn).toBe(true)
			local d = game.state.derived.staff
			T.expect(d.idle).toBe(true)
			T.expect(#d.idleWorking).toBe(3)
			-- and no wages are owed while idle: the balance never goes negative, nothing is charged
			local paid = game.state.staff.wagesPaid
			game:advance(120, 5)
			T.expect(Wallet.balance(game.state) >= 0).toBe(true)
			T.expect(game.state.staff.wagesPaid).toBe(paid)
			-- refilled (as auto-sell would) the crew resumes in full
			game:give(1000000)
			game:advance(2)
			T.expect(Staff.isIdle(game.state)).toBe(false)
			T.expect(game:mod("auto.feed", 0) > 0).toBe(true)
			T.expect(#game.state.derived.staff.idleWorking).toBe(0)
		end)

		T.it("derive estimates each hire's yen/min, net of its wage, and the payback", function()
			local game = staffGame()
			game.state.wallet.incomeEma = 500000 -- test setup: 500k yen/min
			Staff.derive(game.state, testCtx(game))
			local d = game.state.derived.staff
			T.expect(d.incomePerMin).toBe(500000)
			local agent = d.byId.sales_agent
			-- +2% auction price at 70% of income through auction
			T.expect(agent.hireGainPerMin).toBe(math.round(500000 * 0.02 * 0.7))
			T.expect(agent.hireNetPerMin).toBe(math.round(agent.hireGainPerMin - agent.wageEach))
			T.expect(agent.automates).toBe(true)
			T.expect(agent.hirePaybackMin).toBeCloseTo(math.round(agent.hireCost / agent.hireNetPerMin * 10) / 10, 0.01)
			-- a hire whose measurable gain does not cover its wage has no payback
			game.state.wallet.incomeEma = 0
			Staff.derive(game.state, testCtx(game))
			T.expect(game.state.derived.staff.byId.sales_agent.hirePaybackMin).toBeNil()
			T.expect(game.state.derived.staff.byId.sales_agent.hireNetPerMin < 0).toBe(true)
		end)

		T.it("uses only role icons the real engine renders (no U+FE0F, no ZWJ, nothing newer than Unicode 12)", function()
			for _, role in StaffRoles.list do
				T.expect(KitMath.glyphIssues(role.icon)).toEqual({})
				T.expect(KitMath.glyphIssues(role.name .. " " .. role.desc)).toEqual({})
			end
		end)

		T.it("ranch managers cut the wage bill and lift efficiency", function()
			local game = staffGame(nil, 6)
			game:cmd("Staff.Hire", { roleId = "groomer" })
			local wageBefore = Staff.wagePerMin(game.state, game.sim.config)
			local effBefore = game:mod("staff.efficiency", 1)
			game:cmd("Staff.Hire", { roleId = "ranch_manager" })
			game:advance(2)
			T.expect(game:mod("staff.efficiency", 1) > effBefore).toBe(true)
			T.expect(game.state.staff.eff > 1).toBe(true)
			-- the manager's own wage is added, but the groomer's share of the bill is discounted
			local groomerWage = StaffRoles.byId.groomer.wage * game:mod("staff.wageMult", 1)
			T.expect(groomerWage < wageBefore).toBe(true)
		end)
	end)

	T.describe("Staff lifecycle", function()
		T.it("init repairs junk and is idempotent", function()
			local game = staffGame()
			game.state.staff = {
				roles = { ranch_hand = { count = 99, level = 9.5 }, ghost = { count = 1, level = 1 }, vet = "x" },
				idle = "yes",
				owed = 0 / 0,
				eff = math.huge,
			}
			local ctx = testCtx(game)
			Staff.init(game.state, ctx)
			local s = game.state.staff
			T.expect(s.roles.ranch_hand.count).toBe(Staff.cap(game.state, "ranch_hand", StaffRoles))
			T.expect(s.roles.ranch_hand.level).toBe(StaffRoles.MAX_LEVEL)
			T.expect(s.roles.ghost).toBeNil()
			T.expect(s.roles.vet).toBeNil()
			T.expect(s.idle).toBe(false)
			T.expect(s.owed).toBe(0)
			T.expect(s.eff).toBe(1)
			local copy = table.clone(s.roles)
			Staff.init(game.state, ctx)
			T.expect(game.state.staff.roles).toEqual(copy)
		end)

		T.it("init clamps loaded counts to the Bunkhouse cap and drops a corrupt wage debt", function()
			local game = staffGame(10000000, 3)
			local cap = Staff.cap(game.state, "vet", StaffRoles)
			T.expect(cap >= 1 and cap < StaffRoles.byId.vet.maxCount).toBe(true)
			game.state.staff.roles = { vet = { count = 1e6, level = 2 }, butcher = { count = -4, level = 3 } }
			game.state.staff.owed = 5e6
			local ctx = testCtx(game)
			Staff.init(game.state, ctx)
			local s = game.state.staff
			T.expect(s.roles.vet.count).toBe(cap)
			T.expect(s.roles.butcher.count).toBe(0)
			T.expect(s.roles.butcher.level).toBe(3)
			T.expect(s.owed).toBe(0)
			-- the crew keeps working: a debt read from the save must not idle it on the first step
			local before = Wallet.balance(game.state)
			game:advance(1)
			T.expect(Staff.isIdle(game.state)).toBe(false)
			T.expect(before - Wallet.balance(game.state) < 1e6).toBe(true)
			-- without a Bunkhouse nobody can be on the books
			game.state.facilities.levels.bunkhouse = nil
			Staff.init(game.state, ctx)
			T.expect(Staff.total(game.state)).toBe(0)
		end)

		T.it("resets on prestige", function()
			local game = staffGame()
			game:cmd("Staff.Hire", { roleId = "ranch_hand" })
			game.sim:prestigeReset(game.state, game.now)
			T.expect(Staff.count(game.state, "ranch_hand")).toBe(0)
			T.expect(Staff.total(game.state)).toBe(0)
		end)

		T.it("is deterministic", function()
			local function run(): any
				local game = Helpers.newGame({ seed = 3, now = 2000000, yen = 5000000 })
				game:unlock("sys.staff")
				game.state.facilities.levels.bunkhouse = 4
				Mods.invalidate(game.state)
				game:cmd("Staff.Hire", { roleId = "ranch_hand" })
				game:cmd("Staff.Hire", { roleId = "groomer" })
				game:advance(300, 5)
				game:cmd("Staff.Train", { roleId = "groomer" })
				game:advance(300)
				return game.state
			end
			T.expect(run()).toEqual(run())
		end)
	end)
end
