--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Inventory = require("../../src/shared/Core/Systems/Inventory")
local Retail = require("../../src/shared/Core/Systems/Retail")
local Market = require("../../src/shared/Core/Systems/Market")

local function quietCtx(game: any): any
	return {
		now = game.now,
		dt = 0,
		offline = false,
		server = true,
		rng = nil,
		config = game.sim.config,
		emit = function(_name: string, _payload: any?) end,
	}
end

local function countKeys(t: any): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

local function countEvents(events: { any }, name: string): number
	local n = 0
	for _, e in events do
		if e.name == name then
			n += 1
		end
	end
	return n
end

-- kg of ribeye sold in `seconds` with the given menu (all items stocked generously).
local function ribeyeSold(menu: { string }, seconds: number, stepDt: number): number
	local game = Helpers.newGame({ unlockAll = true, seed = 4 })
	for _, cutId in menu do
		Inventory.add(game.state, cutId, 3, 50, nil)
		game:cmd("Retail.SetItem", { cutId = cutId, on = true })
	end
	game:advance(seconds, stepDt)
	return 50 - Inventory.amount(game.state, "ribeye", 3)
end

return function(T: TestKit.T)
	T.describe("Retail", function()
		T.describe("Retail.SetItem", function()
			T.it("is locked before the farm shop exists", function()
				local game = Helpers.newGame()
				local ok, code = game:cmd("Retail.SetItem", { cutId = "ribeye", on = true })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Locked")
			end)

			T.it("adds, updates and removes menu items within the slot limit", function()
				local game = Helpers.newGame({ unlockAll = true })
				local ok, result = game:cmd("Retail.SetItem", { cutId = "ribeye", on = true, quality = 4 })
				T.expect(ok).toBe(true)
				T.expect(result.menuCount).toBe(1)
				T.expect(game.state.retail.menu.ribeye.q).toBe(4)
				local okUpd = game:cmd("Retail.SetItem", { cutId = "ribeye", on = true, quality = 0 })
				T.expect(okUpd).toBe(true)
				T.expect(game.state.retail.menu.ribeye.q).toBe(0)
				local all = { "sirloin", "chuck", "round", "brisket", "flank", "shank", "trim", "tongue", "zabuton", "short_rib", "tenderloin" }
				local slots = Retail.menuSlots(game.state)
				local i = 1
				while countKeys(game.state.retail.menu) < slots do
					local okAdd = game:cmd("Retail.SetItem", { cutId = all[i], on = true })
					T.expect(okAdd).toBe(true)
					i += 1
				end
				local okFull, codeFull = game:cmd("Retail.SetItem", { cutId = all[i], on = true })
				T.expect(okFull).toBe(false)
				T.expect(codeFull).toBe("Full")
				local okOff, off = game:cmd("Retail.SetItem", { cutId = "ribeye", on = false })
				T.expect(okOff).toBe(true)
				T.expect(off.menuCount).toBe(slots - 1)
				local okGone, codeGone = game:cmd("Retail.SetItem", { cutId = "ribeye", on = false })
				T.expect(okGone).toBe(false)
				T.expect(codeGone).toBe("NotFound")
			end)

			T.it("rejects hostile args", function()
				local game = Helpers.newGame({ unlockAll = true })
				local cases: { { any } } = {
					{ nil, "BadArgs" },
					{ { cutId = "ribeye" }, "BadArgs" },
					{ { cutId = "ribeye", on = "yes" }, "BadArgs" },
					{ { cutId = 4, on = true }, "BadArgs" },
					{ { cutId = "ribeye", on = true, quality = 6 }, "BadArgs" },
					{ { cutId = "ribeye", on = true, quality = -1 }, "BadArgs" },
					{ { cutId = "ribeye", on = true, quality = 0 / 0 }, "BadArgs" },
					{ { cutId = "nope", on = true }, "NotFound" },
				}
				for _, case in cases do
					local ok, code = game:cmd("Retail.SetItem", case[1])
					T.expect(ok).toBe(false)
					T.expect(code).toBe(case[2])
				end
				T.expect(next(game.state.retail.menu)).toBeNil()
			end)

			T.it("clears the menu", function()
				local game = Helpers.newGame({ unlockAll = true })
				game:cmd("Retail.SetItem", { cutId = "ribeye", on = true })
				local ok, result = game:cmd("Retail.ClearMenu", {})
				T.expect(ok).toBe(true)
				T.expect(result.menuCount).toBe(0)
				T.expect(next(game.state.retail.menu)).toBeNil()
			end)
		end)

		T.describe("passive sales", function()
			T.it("sells menu cuts from storage at the shop rate and pays yen", function()
				local game = Helpers.newGame({ unlockAll = true })
				Inventory.add(game.state, "ribeye", 4, 10, nil)
				game:cmd("Retail.SetItem", { cutId = "ribeye", on = true })
				local rate = Retail.itemRate(game.state, "ribeye", 1, quietCtx(game))
				game:advance(60, 1)
				local sold = 10 - Inventory.amount(game.state, "ribeye", 4)
				T.expect(sold).toBeCloseTo(math.min(10, rate), 0.01)
				T.expect(game.state.stats["sales.retail.kg"]).toBeCloseTo(sold, 0.01)
				T.expect(game.state.stats["sales.retail.yen"] or 0).toBeGreaterThanOrEqual(0)
				T.expect(game.state.retail.till).toBeLessThan(1)
				T.expect(game.state.retail.sold.ribeye).toBeCloseTo(sold, 0.01)
			end)

			T.it("prices retail above wholesale", function()
				local game = Helpers.newGame({ unlockAll = true })
				local ctx = quietCtx(game)
				local perKg = Retail.pricePerKg(game.state, "sirloin", 4, ctx)
				local wholesale = Market.quoteCuts(game.state, "sirloin", 4, 10, ctx) / 10
				T.expect(perKg).toBeGreaterThanOrEqual(wholesale)
			end)

			T.it("a varied menu sells each item faster than a single item", function()
				local single = ribeyeSold({ "ribeye" }, 120, 1)
				local varied = ribeyeSold({ "ribeye", "chuck", "round" }, 120, 1)
				T.expect(varied).toBeGreaterThan(single)
			end)

			T.it("is robust to step size", function()
				local a = ribeyeSold({ "ribeye", "chuck" }, 600, 1)
				local b = ribeyeSold({ "ribeye", "chuck" }, 600, 10)
				T.expect(a).toBeCloseTo(b, 0.05)
			end)

			T.it("sells only the chosen quality", function()
				local game = Helpers.newGame({ unlockAll = true })
				Inventory.add(game.state, "sirloin", 3, 10, nil)
				Inventory.add(game.state, "sirloin", 5, 10, nil)
				game:cmd("Retail.SetItem", { cutId = "sirloin", on = true, quality = 3 })
				game:advance(120, 1)
				T.expect(Inventory.amount(game.state, "sirloin", 5)).toBeCloseTo(10, 0.001)
				T.expect(Inventory.amount(game.state, "sirloin", 3)).toBeLessThan(10)
			end)

			T.it("never sells meat owed to an accepted contract", function()
				local game = Helpers.newGame({ unlockAll = true })
				game.state.contracts.active["ctR"] = {
					id = "ctR",
					buyerId = "kumo_izakaya",
					lines = { { cutId = "short_rib", minQuality = 2, kg = 10, delivered = 0 } },
					yen = 100,
					rep = 5,
					deadline = 100000,
					remaining = 100000,
				}
				Inventory.add(game.state, "short_rib", 4, 10, nil)
				game:cmd("Retail.SetItem", { cutId = "short_rib", on = true })
				game:advance(120, 1)
				T.expect(Inventory.amount(game.state, "short_rib", 4)).toBeCloseTo(10, 0.001)
			end)

			T.it("announces an empty shelf once", function()
				local game = Helpers.newGame({ unlockAll = true })
				Inventory.add(game.state, "trim", 2, 0.5, nil)
				game:cmd("Retail.SetItem", { cutId = "trim", on = true })
				game:events()
				game:advance(120, 1)
				T.expect(countEvents(game:events(), "Retail.OutOfStock")).toBe(1)
				T.expect(game.state.retail.menu.trim.empty).toBe(true)
			end)
		end)

		T.describe("state", function()
			T.it("sanitizes a damaged slice and is idempotent", function()
				local game = Helpers.newGame({ unlockAll = true })
				local ctx = quietCtx(game)
				game.state.retail = {
					menu = { ribeye = { q = 9 }, nope = { q = 1 }, chuck = 5 },
					till = 0 / 0,
				}
				Retail.init(game.state, ctx)
				local once = table.clone(game.state.retail.menu)
				Retail.init(game.state, ctx)
				local r = game.state.retail
				T.expect(r.menu).toEqual(once)
				T.expect(r.menu.ribeye.q).toBe(0)
				T.expect(r.menu.ribeye.empty).toBe(false)
				T.expect(r.menu.nope).toBeNil()
				T.expect(r.menu.chuck).toBeNil()
				T.expect(r.till).toBe(0)
				T.expect(type(r.sold)).toBe("table")
			end)

			T.it("keeps the menu but resets takings on prestige", function()
				local game = Helpers.newGame({ unlockAll = true })
				game:cmd("Retail.SetItem", { cutId = "ribeye", on = true })
				game.state.retail.sold.ribeye = 12
				Retail.onPrestige(game.state, quietCtx(game))
				T.expect(game.state.retail.menu.ribeye).never.toBeNil()
				T.expect(next(game.state.retail.sold)).toBeNil()
				T.expect(game.state.retail.till).toBe(0)
			end)

			T.it("publishes shop figures in state.derived.retail", function()
				local game = Helpers.newGame({ unlockAll = true })
				Inventory.add(game.state, "chuck", 2, 20, nil)
				game:cmd("Retail.SetItem", { cutId = "chuck", on = true })
				Retail.derive(game.state, quietCtx(game))
				local d = game.state.derived.retail
				T.expect(d.menuCount).toBe(1)
				T.expect(d.items.chuck.stockKg).toBeCloseTo(20, 0.05)
				T.expect(d.items.chuck.kgPerMin).toBeGreaterThan(0)
				T.expect(d.items.chuck.quality).toBe(2)
			end)
		end)

		T.describe("pedigree (round C)", function()
			T.it("prices a pedigree lot at its premium", function()
				local game = Helpers.newGame({ unlockAll = true })
				local ctx = quietCtx(game)
				Inventory.add(game.state, "chuck", 2, 20, nil)
				Inventory.add(game.state, "chuck", 3, 20, nil, 4)
				local plain = Retail.pricePerKg(game.state, "chuck", 2, ctx)
				local qualityRatio = Market.quoteCuts(game.state, "chuck", 3, 10, ctx) / Market.quoteCuts(game.state, "chuck", 2, 10, ctx)
				T.expect(Retail.pricePerKg(game.state, "chuck", 3, ctx)).toBeCloseTo(plain * qualityRatio * 4, 0.01)
			end)
		end)

		T.describe("lifetime records (round F)", function()
			T.it("exposes retail kg and yen in derived.retail.records", function()
				local game = Helpers.newGame({ unlockAll = true })
				Inventory.add(game.state, "ribeye", 4, 10, nil)
				game:cmd("Retail.SetItem", { cutId = "ribeye", on = true })
				game:advance(60, 1)
				Retail.derive(game.state, quietCtx(game))
				local rec = game.state.derived.retail.records
				T.expect(rec.kgSold).toBeGreaterThan(0)
				T.expect(rec.kgSold).toBeCloseTo(game.state.stats["sales.retail.kg"], 0.06)
				T.expect(rec.yenEarned).toBe(math.floor((game.state.stats["sales.retail.yen"] or 0) + 0.5))
			end)

			T.it("reads a save without retail stats as zero", function()
				local game = Helpers.newGame({ unlockAll = true })
				game.state.stats["sales.retail.kg"] = nil
				game.state.stats["sales.retail.yen"] = nil
				Retail.derive(game.state, quietCtx(game))
				T.expect(game.state.derived.retail.records.kgSold).toBe(0)
				T.expect(game.state.derived.retail.records.yenEarned).toBe(0)
			end)
		end)
	end)
end
