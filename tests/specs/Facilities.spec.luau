--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Facilities = require("../../src/shared/Core/Systems/Facilities")
local FacilitiesConfig = require("../../src/shared/Config/Facilities")
local Stats = require("../../src/shared/Core/Stats")
local Mods = require("../../src/shared/Core/Mods")
local Unlocks = require("../../src/shared/Core/Unlocks")
local Wallet = require("../../src/shared/Core/Wallet")
local KitMath = require("../../src/client/UI/Kit/KitMath")

local REQUIRED_IDS = {
	"pens",
	"barn",
	"feed_mill",
	"butchery",
	"cold_storage",
	"sales_office",
	"bunkhouse",
	"genetics_lab",
	"research_institute",
	"farm_shop",
	"ranch_house",
}

local GATES = {
	butchery = "sys.processing",
	sales_office = "sys.contracts",
	bunkhouse = "sys.staff",
	genetics_lab = "sys.breeding",
	research_institute = "sys.research",
	farm_shop = "sys.retail",
}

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

-- set a level directly (test setup), then let the kernel recompute modifiers
local function setLevel(game: any, id: string, level: number)
	game.state.facilities.levels[id] = level
	Stats.max(game.state, "facility." .. id, level)
	Mods.invalidate(game.state)
	game:advance(1)
end

local function openGame(yen: number?): any
	local game = Helpers.newGame({ yen = yen or 10000000 })
	game:unlock("sys.facilities")
	return game
end

return function(T: TestKit.T)
	T.describe("Facilities config", function()
		T.it("ships every pinned facility id with sane levels", function()
			T.expect(#FacilitiesConfig.list >= 11).toBe(true)
			for _, id in REQUIRED_IDS do
				local f = FacilitiesConfig.byId[id]
				T.expect(f).never.toBeNil()
				T.expect(f.maxLevel).toBe(#f.levels)
				T.expect(f.maxLevel >= 5).toBe(true)
				-- GAME_FRAME §9 growth 1.35-1.6; Pens are the herd anchor and the one tested exception (round G: 2.2)
				if id == "pens" then
					T.expect(f.growth).toBe(2.2)
				else
					T.expect(f.growth >= 1.35 and f.growth <= 1.6).toBe(true)
				end
				T.expect(#f.name > 0 and #f.desc > 0 and #f.icon > 0).toBe(true)
				local prevCost = 0
				local prevTier = 0
				for i, lv in f.levels do
					T.expect(lv.level).toBe(i)
					T.expect(lv.cost > prevCost).toBe(true)
					T.expect(lv.cost).toBe(math.floor(lv.cost))
					T.expect(lv.visualTier >= prevTier and lv.visualTier <= 4).toBe(true)
					T.expect(#lv.name > 0 and #lv.desc > 0).toBe(true)
					for _, m in lv.mods do
						T.expect(m.kind == "flat" or m.kind == "pct" or m.kind == "mult").toBe(true)
						T.expect(m.value == m.value).toBe(true)
					end
					prevCost = lv.cost
					prevTier = lv.visualTier
				end
				T.expect(f.levels[1].visualTier).toBe(0)
				T.expect(f.levels[f.maxLevel].visualTier).toBe(4)
			end
		end)

		T.it("grants every system gate at level 1 of its building", function()
			for id, flag in GATES do
				local unlocks = FacilitiesConfig.byId[id].levels[1].unlocks
				T.expect(unlocks).toContain(flag)
			end
		end)

		T.it("renames the farm shop to a steakhouse at higher levels", function()
			local shop = FacilitiesConfig.byId.farm_shop
			T.expect(shop.levels[1].name).never.toBe(shop.levels[shop.maxLevel].name)
			T.expect(string.find(shop.levels[shop.maxLevel].name, "Steakhouse") ~= nil).toBe(true)
		end)

		T.it("maxLevel accepts the aggregator or the module", function()
			local game = Helpers.newGame()
			T.expect(Facilities.maxLevel(game.sim.config, "pens")).toBe(FacilitiesConfig.byId.pens.maxLevel)
			T.expect(Facilities.maxLevel(FacilitiesConfig, "pens")).toBe(FacilitiesConfig.byId.pens.maxLevel)
			T.expect(Facilities.maxLevel(FacilitiesConfig, "nope")).toBe(0)
		end)
	end)

	T.describe("Facilities gate", function()
		T.it("is locked before the first sale", function()
			local game = Helpers.newGame({ yen = 100000 })
			local ok, code = game:cmd("Facilities.Upgrade", { facilityId = "pens" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Locked")
			T.expect(Facilities.level(game.state, "pens")).toBe(0)
		end)

		T.it("opens when the run stat cows.sold reaches 1", function()
			local game = Helpers.newGame()
			T.expect(Unlocks.has(game.state, "sys.facilities")).toBe(false)
			Stats.inc(game.state, "cows.sold", 1)
			game:advance(1)
			T.expect(Unlocks.has(game.state, "sys.facilities")).toBe(true)
		end)

		T.it("opens on a Market.CowSold event", function()
			local game = Helpers.newGame()
			Facilities.onEvent(game.state, "Market.CowSold", { total = 3000 }, testCtx(game))
			T.expect(Unlocks.has(game.state, "sys.facilities")).toBe(true)
		end)
	end)

	T.describe("Facilities.Upgrade", function()
		T.it("builds the pens, charges the price and adds capacity", function()
			local game = openGame(100000)
			game:events()
			local capBefore = game:mod("herd.capacity", 2)
			local spentBefore = Stats.get(game.state, "yen.spent")
			local ok, res = game:cmd("Facilities.Upgrade", { facilityId = "pens" })
			T.expect(ok).toBe(true)
			T.expect(res.level).toBe(1)
			T.expect(res.cost).toBe(FacilitiesConfig.byId.pens.levels[1].cost)
			T.expect(Stats.get(game.state, "yen.spent") - spentBefore).toBe(res.cost)
			T.expect(Facilities.level(game.state, "pens")).toBe(1)
			T.expect(game:mod("herd.capacity", 2) - capBefore).toBeCloseTo(2)
			T.expect(Stats.get(game.state, "facilities.built")).toBe(1)
			T.expect(Stats.get(game.state, "facilities.levels")).toBe(1)
			T.expect(Stats.get(game.state, "facility.pens")).toBe(1)
			-- round F: the facility.<id> STAT is the gate; no facility.<id> flag is granted any more
			T.expect(Unlocks.has(game.state, "facility.pens")).toBe(false)
			local e = findEvent(game:events(), "Facilities.Upgraded")
			T.expect(e).never.toBeNil()
			T.expect(e.payload.facilityId).toBe("pens")
			T.expect(e.payload.level).toBe(1)
			T.expect(e.payload.built).toBe(true)
		end)

		T.it("levels up a built facility without re-counting it as built", function()
			local game = openGame()
			T.expect((game:cmd("Facilities.Upgrade", { facilityId = "barn" }))).toBe(true)
			local ok, res = game:cmd("Facilities.Upgrade", { facilityId = "barn" })
			T.expect(ok).toBe(true)
			T.expect(res.level).toBe(2)
			T.expect(Stats.get(game.state, "facilities.built")).toBe(1)
			T.expect(Stats.get(game.state, "facilities.levels")).toBe(2)
			T.expect(Stats.get(game.state, "facility.barn")).toBe(2)
		end)

		T.it("building the butchery grants sys.processing", function()
			local game = openGame()
			Stats.inc(game.state, "cows.finished", 10)
			local ok = game:cmd("Facilities.Upgrade", { facilityId = "butchery" })
			T.expect(ok).toBe(true)
			T.expect(Unlocks.has(game.state, "sys.processing")).toBe(true)
			T.expect(Stats.getRun(game.state, "facility.butchery")).toBe(1)
		end)

		T.it("rejects unmet requirements with the missing list", function()
			local game = openGame()
			local ok, code, detail = game:cmd("Facilities.Upgrade", { facilityId = "butchery" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Requirements")
			if detail ~= nil then
				T.expect(type(detail)).toBe("table")
			end
			T.expect(Facilities.level(game.state, "butchery")).toBe(0)
		end)

		T.it("rejects when the player cannot afford it, without charging", function()
			local game = openGame(0)
			local ok, code = game:cmd("Facilities.Upgrade", { facilityId = "pens" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("InsufficientFunds")
			T.expect(Facilities.level(game.state, "pens")).toBe(0)
			T.expect(Wallet.balance(game.state) >= 0).toBe(true)
		end)

		T.it("rejects past the max level", function()
			local game = openGame()
			setLevel(game, "ranch_house", FacilitiesConfig.byId.ranch_house.maxLevel)
			local ok, code = game:cmd("Facilities.Upgrade", { facilityId = "ranch_house" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Limit")
		end)

		T.it("rejects hostile args", function()
			local game = openGame()
			local bad: { any } = {
				{},
				{ facilityId = 5 },
				{ facilityId = "" },
				{ facilityId = string.rep("x", 500) },
				{ facilityId = 0 / 0 },
				{ facilityId = true },
				{ facilityId = { "pens" } },
			}
			for _, args in bad do
				local ok, code = game:cmd("Facilities.Upgrade", args)
				T.expect(ok).toBe(false)
				T.expect(code).toBe("BadArgs")
			end
			local ok1, code1 = game:cmd("Facilities.Upgrade", nil)
			T.expect(ok1).toBe(false)
			T.expect(code1).toBe("BadArgs")
			local ok2, code2 = game:cmd("Facilities.Upgrade", { facilityId = "space_elevator" })
			T.expect(ok2).toBe(false)
			T.expect(code2).toBe("NotFound")
		end)
	end)

	T.describe("Facilities queries and derived", function()
		T.it("reports visual tiers (0 when unbuilt)", function()
			local game = openGame()
			T.expect(Facilities.visualTier(game.state, "pens")).toBe(0)
			setLevel(game, "pens", 1)
			T.expect(Facilities.visualTier(game.state, "pens")).toBe(0)
			setLevel(game, "pens", FacilitiesConfig.byId.pens.maxLevel)
			T.expect(Facilities.visualTier(game.state, "pens")).toBe(4)
		end)

		T.it("is safe on a state without the slice", function()
			T.expect(Facilities.level({} :: any, "pens")).toBe(0)
			T.expect(Facilities.totalLevels({} :: any)).toBe(0)
		end)

		T.it("writes next costs and affordability to state.derived", function()
			local game = openGame(2000)
			game:advance(1)
			local d = game.state.derived.facilities
			T.expect(d).never.toBeNil()
			T.expect(d.unlocked).toBe(true)
			T.expect(#d.order).toBe(#FacilitiesConfig.list)
			local pens = d.byId.pens
			T.expect(pens.nextCost).toBe(FacilitiesConfig.byId.pens.levels[1].cost)
			T.expect(type(pens.canAfford)).toBe("boolean")
			T.expect(#pens.nextEffects > 0).toBe(true)
			T.expect(d.byId.butchery.requirementsMet).toBe(false)
			T.expect(#d.byId.butchery.missing > 0).toBe(true)
		end)
	end)

	T.describe("Facilities lifecycle", function()
		T.it("init repairs a partial old slice and is idempotent", function()
			local game = openGame()
			game.state.facilities = { levels = { pens = 3.7, bogus = 2, barn = -1, feed_mill = 999, cold_storage = 0 / 0 } }
			local ctx = testCtx(game)
			Facilities.init(game.state, ctx)
			local levels = game.state.facilities.levels
			T.expect(levels.pens).toBe(3)
			T.expect(levels.bogus).toBeNil()
			T.expect(levels.barn).toBeNil()
			T.expect(levels.cold_storage).toBeNil()
			-- round F: a level above the top level is impossible; this run never reached any feed mill level
			T.expect(levels.feed_mill).toBeNil()
			local snapshot = table.clone(levels)
			Facilities.init(game.state, ctx)
			T.expect(game.state.facilities.levels).toEqual(snapshot)
			T.expect(Stats.getRun(game.state, "facility.pens")).toBe(3)
		end)

		T.it("init creates the slice on a state that has none", function()
			local game = Helpers.newGame()
			game.state.facilities = nil
			Facilities.init(game.state, testCtx(game))
			T.expect(game.state.facilities.levels).toEqual({})
		end)

		T.it("re-grants gate flags for built levels (old saves)", function()
			local game = Helpers.newGame()
			game.state.facilities.levels.sales_office = 2
			Facilities.init(game.state, testCtx(game))
			T.expect(Unlocks.has(game.state, "sys.contracts")).toBe(true)
			T.expect(Unlocks.has(game.state, "sys.facilities")).toBe(true)
			T.expect(Stats.getRun(game.state, "facility.sales_office")).toBe(2)
		end)

		T.it("perm.start.<id> builds the facility at level 1 for free in every run", function()
			local game = openGame(0)
			game.state.facilities.levels = {}
			game:unlock("perm.start.butchery")
			local builtBefore = Stats.getRun(game.state, "facilities.built")
			game:advance(1)
			T.expect(Facilities.level(game.state, "butchery")).toBe(1)
			T.expect(Unlocks.has(game.state, "sys.processing")).toBe(true)
			T.expect(Stats.getRun(game.state, "facility.butchery")).toBe(1)
			T.expect(Stats.getRun(game.state, "facilities.built")).toBe(builtBefore)
			T.expect(Wallet.balance(game.state)).toBe(0)
			-- survives a Legacy reset: perm flags are kept, init re-applies the perk
			game.sim:prestigeReset(game.state, game.now)
			T.expect(Facilities.level(game.state, "butchery")).toBe(1)
			T.expect(Unlocks.has(game.state, "sys.processing")).toBe(true)
			T.expect(Stats.getRun(game.state, "facility.butchery")).toBe(1)
			-- an already higher level is never lowered
			setLevel(game, "butchery", 3)
			Facilities.init(game.state, testCtx(game))
			T.expect(Facilities.level(game.state, "butchery")).toBe(3)
		end)

		T.it("resets on prestige", function()
			local game = openGame()
			setLevel(game, "pens", 4)
			game.sim:prestigeReset(game.state, game.now)
			T.expect(Facilities.level(game.state, "pens")).toBe(0)
		end)

		T.it("is deterministic", function()
			local function run(): any
				local game = Helpers.newGame({ seed = 7, now = 1000000, yen = 500000 })
				game:unlock("sys.facilities")
				game:cmd("Facilities.Upgrade", { facilityId = "pens" })
				game:advance(30)
				game:cmd("Facilities.Upgrade", { facilityId = "barn" })
				game:cmd("Facilities.Upgrade", { facilityId = "pens" })
				game:advance(30)
				return game.state
			end
			T.expect(run()).toEqual(run())
		end)

		T.it("contributes the same modifiers for any step size", function()
			local a = openGame()
			local b = openGame()
			a:cmd("Facilities.Upgrade", { facilityId = "feed_mill" })
			b:cmd("Facilities.Upgrade", { facilityId = "feed_mill" })
			a:advance(600, 1)
			b:advance(600, 10)
			T.expect(a:mod("feed.costMult", 1)).toBeCloseTo(b:mod("feed.costMult", 1))
			T.expect(Facilities.level(a.state, "feed_mill")).toBe(Facilities.level(b.state, "feed_mill"))
		end)
	end)

	T.describe("Facilities round D", function()
		T.it("gates pens levels 2-4 on finished cattle (2 / 4 / 8)", function()
			local game = openGame(10000000)
			T.expect((game:cmd("Facilities.Upgrade", { facilityId = "pens" }))).toBe(true)
			for _, step in { { 2, 2 }, { 3, 4 }, { 4, 8 } } do
				local level, need = step[1], step[2]
				local ok, code = game:cmd("Facilities.Upgrade", { facilityId = "pens" })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Requirements")
				T.expect(Facilities.level(game.state, "pens")).toBe(level - 1)
				Stats.inc(game.state, "cows.finished", need - Stats.getRun(game.state, "cows.finished"))
				local ok2, res = game:cmd("Facilities.Upgrade", { facilityId = "pens" })
				T.expect(ok2).toBe(true)
				T.expect(res.level).toBe(level)
			end
			local req = FacilitiesConfig.byId.pens.levels[2].requirement
			T.expect(req.run["cows.finished"]).toBe(2)
		end)

		T.it("uses only icons the real engine renders (no U+FE0F, no ZWJ, nothing newer than Unicode 12)", function()
			for _, f in FacilitiesConfig.list do
				T.expect(KitMath.glyphIssues(f.icon)).toEqual({})
				T.expect(KitMath.glyphIssues(f.name .. " " .. f.desc)).toEqual({})
				for _, lv in f.levels do
					T.expect(KitMath.glyphIssues(lv.name .. " " .. lv.desc)).toEqual({})
				end
			end
		end)

		T.it("estimateGain prices modifier deltas against the current income", function()
			local info = { income = 10000, herdCap = 4, wageBill = 2000 }
			local est = FacilitiesConfig.estimateGain
			T.expect(est({ { key = "market.sellPrice", kind = "pct", value = 0.1 } }, info)).toBe(1000)
			T.expect(est({ { key = "herd.capacity", kind = "flat", value = 2 } }, info)).toBe(4000)
			T.expect(est({ { key = "feed.costMult", kind = "pct", value = -0.04 } }, info)).toBe(100)
			T.expect(est({ { key = "staff.wageMult", kind = "pct", value = -0.1 } }, info)).toBe(200)
			T.expect(est({ { key = "auto.feed", kind = "flat", value = 1 } }, info)).toBe(0)
			T.expect(est({ { key = "market.sellPrice", kind = "pct", value = 0.1 } }, { income = 0 / 0, herdCap = 0, wageBill = -5 })).toBe(0)
			T.expect(FacilitiesConfig.paybackMinutes(6000, 1000)).toBe(6)
			T.expect(FacilitiesConfig.paybackMinutes(6000, 0)).toBeNil()
		end)

		T.it("derive shows the next level's estimated yen/min and payback minutes", function()
			local game = openGame(10000000)
			game.state.wallet.incomeEma = 4000 -- test setup: a steady 4,000 yen/min
			Facilities.derive(game.state, testCtx(game))
			local d = game.state.derived.facilities
			T.expect(d.incomePerMin).toBe(4000)
			local pens = d.byId.pens
			local cap = game:mod("herd.capacity", 2)
			local expected = math.round(4000 / cap * 2 * 0.8)
			T.expect(pens.nextGainPerMin).toBe(expected)
			T.expect(pens.nextPaybackMin).toBeCloseTo(math.round(pens.nextCost / expected * 10) / 10, 0.01)
			-- the Bunkhouse level 1 only unlocks a system: nothing to price
			T.expect(d.byId.bunkhouse.nextGainPerMin).toBe(0)
			T.expect(d.byId.bunkhouse.nextPaybackMin).toBeNil()
			-- with no income yet there is no estimate at all
			game.state.wallet.incomeEma = 0
			Facilities.derive(game.state, testCtx(game))
			T.expect(game.state.derived.facilities.byId.pens.nextPaybackMin).toBeNil()
		end)
	end)

	T.describe("Facilities round F", function()
		T.it("an impossible saved level (1e308, inf) loads as the level the run reached, never the top level", function()
			local game = openGame()
			setLevel(game, "pens", 2)
			setLevel(game, "barn", 1)
			local save = game:copy()
			save.facilities.levels.pens = 1e308 -- the run reached pens 2
			save.facilities.levels.barn = 999 -- the run reached barn 1
			save.facilities.levels.ranch_house = math.huge -- never built (the save sanitiser may drop inf first)
			save.facilities.levels.feed_mill = 1e308 -- never built this run
			save.facilities.levels.cold_storage = 1e308
			save.runStats["facility.cold_storage"] = 1e308 -- the reached-level stat is corrupt as well
			save.facilities.levels.butchery = -3
			game.state = game.sim:prepare(save, game.now)
			game:events()
			T.expect(Facilities.level(game.state, "pens")).toBe(2)
			T.expect(Facilities.level(game.state, "barn")).toBe(1)
			T.expect(Facilities.level(game.state, "feed_mill")).toBe(0)
			T.expect(Facilities.level(game.state, "cold_storage")).toBe(0)
			T.expect(Facilities.level(game.state, "butchery")).toBe(0)
			T.expect(Facilities.level(game.state, "ranch_house")).toBe(0)
			for _, f in FacilitiesConfig.list do
				T.expect(Facilities.level(game.state, f.id) <= f.maxLevel).toBe(true)
			end
			-- the top level's modifiers are not handed out: pens 2 gives what pens 2 gives
			local expectCap = openGame()
			setLevel(expectCap, "pens", 2)
			T.expect(game:mod("herd.capacity", 2)).toBeCloseTo(expectCap:mod("herd.capacity", 2))
		end)

		T.it("loads a save written before round F (facility.<id> flags present) without changing it", function()
			local game = openGame()
			setLevel(game, "pens", 3)
			setLevel(game, "barn", 2)
			local save = game:copy()
			save.unlocks["facility.pens"] = true -- granted by every build before round F
			save.unlocks["facility.barn"] = true
			game.state = game.sim:prepare(save, game.now)
			game:events()
			T.expect(Facilities.level(game.state, "pens")).toBe(3)
			T.expect(Facilities.level(game.state, "barn")).toBe(2)
			T.expect(Stats.getRun(game.state, "facility.pens")).toBe(3)
			-- old flags are left alone (persisted data is never removed), new builds add none
			T.expect(Unlocks.has(game.state, "facility.pens")).toBe(true)
			Stats.inc(game.state, "cows.finished", 10) -- pens 4 and the butchery need finished cattle
			T.expect((game:cmd("Facilities.Upgrade", { facilityId = "pens" }))).toBe(true)
			T.expect(Facilities.level(game.state, "pens")).toBe(4)
			T.expect((game:cmd("Facilities.Upgrade", { facilityId = "butchery" }))).toBe(true)
			T.expect(Unlocks.has(game.state, "facility.butchery")).toBe(false)
			T.expect(Stats.getRun(game.state, "facility.butchery")).toBe(1)
		end)
	end)

	T.describe("Facilities round G (balance)", function()
		T.it("prices Pens at 2,000 x 2.2 per level so each pen level costs about twice the last", function()
			local pens = FacilitiesConfig.byId.pens
			T.expect(pens.baseCost).toBe(2000)
			T.expect(pens.growth).toBe(2.2)
			-- the levels the balance runs measured: L1 2,000, L2 4,400, L3 9,700 (2 significant digits)
			T.expect(pens.levels[1].cost).toBe(2000)
			T.expect(pens.levels[2].cost).toBe(4400)
			T.expect(pens.levels[3].cost).toBe(9700)
			-- income grows about x2,500 over the pen levels: every step costs at least 1.9x the one before
			for i = 2, pens.maxLevel do
				T.expect(pens.levels[i].cost / pens.levels[i - 1].cost >= 1.9).toBe(true)
			end
		end)

		T.it("prices the Bunkhouse at 300,000 so the first staff hire lands near the 60 minute anchor", function()
			local bunk = FacilitiesConfig.byId.bunkhouse
			T.expect(bunk.baseCost).toBe(300000)
			T.expect(bunk.levels[1].cost).toBe(300000)
			-- the chain stays ordered: the Sales Office (its prerequisite) is cheaper, the Research Institute dearer
			T.expect(FacilitiesConfig.byId.sales_office.levels[1].cost < bunk.levels[1].cost).toBe(true)
			T.expect(FacilitiesConfig.byId.research_institute.levels[1].cost > bunk.levels[1].cost).toBe(true)
		end)

		T.it("charges the new prices when a save written before round G builds its next level", function()
			-- costs are config, never persisted: an old save at pens 1 / no bunkhouse pays the new price
			local game = openGame(10000000)
			setLevel(game, "pens", 1)
			setLevel(game, "sales_office", 1)
			local save = game:copy()
			game.state = game.sim:prepare(save, game.now)
			game:events()
			Stats.inc(game.state, "cows.finished", 2)
			local before = game.state.wallet.yen
			local ok, res = game:cmd("Facilities.Upgrade", { facilityId = "pens" })
			T.expect(ok).toBe(true)
			T.expect(res.cost).toBe(4400)
			T.expect(before - game.state.wallet.yen).toBe(4400)
			local ok2, res2 = game:cmd("Facilities.Upgrade", { facilityId = "bunkhouse" })
			T.expect(ok2).toBe(true)
			T.expect(res2.cost).toBe(300000)
			T.expect(Facilities.level(game.state, "bunkhouse")).toBe(1)
		end)
	end)
end
