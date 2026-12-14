--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Inventory = require("../../src/shared/Core/Systems/Inventory")
local Tuning = require("../../src/shared/Config/ProcessingTuning")

local function openColdStorage(game: any)
	game.state.runStats["facility.cold_storage"] = 1
	game.state.stats["facility.cold_storage"] = 1
end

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

return function(T: TestKit.T)
	T.describe("Inventory", function()
		T.describe("keys", function()
			T.it("builds and parses lot keys", function()
				T.expect(Inventory.key("ribeye", 5)).toBe("ribeye:5")
				local cutId, q = Inventory.parseKey("short_rib:3")
				T.expect(cutId).toBe("short_rib")
				T.expect(q).toBe(3)
			end)
			T.it("rejects malformed keys", function()
				local a = Inventory.parseKey("ribeye")
				T.expect(a).toBeNil()
				local b = Inventory.parseKey("ribeye:12")
				T.expect(b).toBeNil()
				local c = Inventory.parseKey((5 :: any))
				T.expect(c).toBeNil()
			end)
		end)

		T.describe("add / remove / amount", function()
			T.it("stores kg and reports totals", function()
				local game = Helpers.newGame({ unlockAll = true })
				local stored = Inventory.add(game.state, "ribeye", 5, 12.5, nil)
				T.expect(stored).toBeCloseTo(12.5, 0.001)
				T.expect(Inventory.amount(game.state, "ribeye", 5)).toBeCloseTo(12.5, 0.001)
				T.expect(Inventory.cutTotal(game.state, "ribeye")).toBeCloseTo(12.5, 0.001)
				T.expect(Inventory.totalKg(game.state)).toBeCloseTo(12.5, 0.001)
				T.expect(game.state.inventory.lots["ribeye:5"]).toBeCloseTo(12.5, 0.001)
			end)

			T.it("never stores more than the free capacity", function()
				local game = Helpers.newGame({ unlockAll = true })
				local cap = Inventory.capacityKg(game.state)
				T.expect(cap).toBeGreaterThanOrEqual(Tuning.INVENTORY.BASE_CAPACITY_KG)
				local stored = Inventory.add(game.state, "trim", 1, cap + 500, nil)
				T.expect(stored).toBeLessThanOrEqual(cap)
				T.expect(Inventory.totalKg(game.state)).toBeLessThanOrEqual(cap)
				T.expect(Inventory.add(game.state, "chuck", 2, 10, nil)).toBe(0)
				T.expect(Inventory.freeKg(game.state)).toBeLessThan(0.01)
			end)

			T.it("capacity follows the inventory.capacityKg modifier", function()
				local game = Helpers.newGame({ unlockAll = true })
				T.expect(Inventory.capacityKg(game.state)).toBe(
					math.floor(game:mod("inventory.capacityKg", Tuning.INVENTORY.BASE_CAPACITY_KG))
				)
			end)

			T.it("ignores invalid input", function()
				local game = Helpers.newGame({ unlockAll = true })
				T.expect(Inventory.add(game.state, "nope", 3, 5, nil)).toBe(0)
				T.expect(Inventory.add(game.state, "ribeye", 0, 5, nil)).toBe(0)
				T.expect(Inventory.add(game.state, "ribeye", 6, 5, nil)).toBe(0)
				T.expect(Inventory.add(game.state, "ribeye", 2.5, 5, nil)).toBe(0)
				T.expect(Inventory.add(game.state, "ribeye", 3, 0 / 0, nil)).toBe(0)
				T.expect(Inventory.add(game.state, "ribeye", 3, -4, nil)).toBe(0)
				T.expect(Inventory.add(game.state, "ribeye", 3, math.huge, nil)).toBe(0)
				T.expect(Inventory.totalKg(game.state)).toBe(0)
			end)

			T.it("removes exactly and refuses overdrafts without changing anything", function()
				local game = Helpers.newGame({ unlockAll = true })
				Inventory.add(game.state, "brisket", 2, 10, nil)
				T.expect(Inventory.remove(game.state, "brisket", 2, 11)).toBe(false)
				T.expect(Inventory.amount(game.state, "brisket", 2)).toBeCloseTo(10, 0.001)
				T.expect(Inventory.remove(game.state, "brisket", 2, 4)).toBe(true)
				T.expect(Inventory.amount(game.state, "brisket", 2)).toBeCloseTo(6, 0.001)
				T.expect(Inventory.remove(game.state, "brisket", 2, 6)).toBe(true)
				T.expect(game.state.inventory.lots["brisket:2"]).toBeNil()
				T.expect(Inventory.remove(game.state, "brisket", 2, 0 / 0)).toBe(false)
				T.expect(Inventory.remove(game.state, "brisket", 2, -1)).toBe(false)
			end)
		end)

		T.describe("contract reservations", function()
			T.it("keeps qualifying stock owed to an accepted contract", function()
				local game = Helpers.newGame({ unlockAll = true })
				game.state.contracts.active["ctX"] = {
					id = "ctX",
					buyerId = "hinode_diner",
					lines = { { cutId = "ribeye", minQuality = 3, kg = 10, delivered = 2 } },
					yen = 100,
					rep = 5,
					deadline = 600,
					remaining = 600,
				}
				Inventory.add(game.state, "ribeye", 4, 10, nil)
				Inventory.add(game.state, "ribeye", 2, 5, nil)
				local reserved, minQ = Inventory.reservation(game.state, "ribeye")
				T.expect(reserved).toBeCloseTo(8, 0.001)
				T.expect(minQ).toBe(3)
				T.expect(Inventory.sellableKg(game.state, "ribeye", 4)).toBeCloseTo(2, 0.001)
				T.expect(Inventory.sellableKg(game.state, "ribeye", 2)).toBeCloseTo(5, 0.001)
				T.expect(Inventory.sellableKg(game.state, "chuck", 2)).toBe(0)
			end)
			T.it("reserves nothing without contracts", function()
				local game = Helpers.newGame({ unlockAll = true })
				Inventory.add(game.state, "sirloin", 5, 7, nil)
				local reserved = Inventory.reservation(game.state, "sirloin")
				T.expect(reserved).toBe(0)
				T.expect(Inventory.sellableKg(game.state, "sirloin", 5)).toBeCloseTo(7, 0.001)
			end)
		end)

		T.describe("Inventory.StartAging", function()
			T.it("is locked until the cold storage is built", function()
				local game = Helpers.newGame({ unlockAll = true })
				game.state.runStats["facility.cold_storage"] = 0
				game.state.stats["facility.cold_storage"] = 0
				Inventory.add(game.state, "ribeye", 5, 20, nil)
				local ok, code = game:cmd("Inventory.StartAging", { cutId = "ribeye", quality = 5, kg = 10 })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Locked")
			end)

			T.it("moves meat from a lot onto a rack", function()
				local game = Helpers.newGame({ unlockAll = true })
				openColdStorage(game)
				Inventory.add(game.state, "ribeye", 5, 20, nil)
				local ok, result = game:cmd("Inventory.StartAging", { cutId = "ribeye", quality = 5, kg = 15 })
				T.expect(ok).toBe(true)
				T.expect(type(result.rackId)).toBe("string")
				T.expect(Inventory.amount(game.state, "ribeye", 5)).toBeCloseTo(5, 0.001)
				local rack = Inventory.getRack(game.state, result.rackId)
				T.expect(rack).never.toBeNil()
				T.expect((rack :: any).kg).toBeCloseTo(15, 0.001)
				T.expect((rack :: any).progress).toBe(0)
				-- the total in storage is unchanged: racks share the cold room
				T.expect(Inventory.totalKg(game.state)).toBeCloseTo(20, 0.001)
			end)

			T.it("rejects hostile and invalid requests", function()
				local game = Helpers.newGame({ unlockAll = true })
				openColdStorage(game)
				Inventory.add(game.state, "ribeye", 5, 100, nil)
				Inventory.add(game.state, "chuck", 3, 20, nil)
				local cases: { { any } } = {
					{ nil, "BadArgs" },
					{ { cutId = 5, quality = 5, kg = 5 }, "BadArgs" },
					{ { cutId = "ribeye", quality = "5", kg = 5 }, "BadArgs" },
					{ { cutId = "ribeye", quality = 5, kg = 0 / 0 }, "BadArgs" },
					{ { cutId = "ribeye", quality = 5, kg = -3 }, "BadArgs" },
					{ { cutId = "ribeye", quality = 5, kg = math.huge }, "BadArgs" },
					{ { cutId = "ribeye", quality = 5, kg = 0.2 }, "BadArgs" },
					{ { cutId = "nope", quality = 5, kg = 5 }, "NotFound" },
					{ { cutId = "chuck", quality = 3, kg = 5 }, "Invalid" },
					{ { cutId = "ribeye", quality = 5, kg = 1000 }, "Limit" },
					{ { cutId = "ribeye", quality = 4, kg = 5 }, "NotFound" },
				}
				for _, case in cases do
					local ok, code = game:cmd("Inventory.StartAging", case[1])
					T.expect(ok).toBe(false)
					T.expect(code).toBe(case[2])
				end
				T.expect(Inventory.amount(game.state, "ribeye", 5)).toBeCloseTo(100, 0.001)
			end)

			T.it("refuses more than the stock and fills up every rack", function()
				local game = Helpers.newGame({ unlockAll = true })
				openColdStorage(game)
				Inventory.add(game.state, "sirloin", 4, 8, nil)
				local ok, code = game:cmd("Inventory.StartAging", { cutId = "sirloin", quality = 4, kg = 9 })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Invalid")
				Inventory.add(game.state, "sirloin", 5, 200, nil)
				for _ = 1, Inventory.rackCount(game.state) do
					local okRack = game:cmd("Inventory.StartAging", { cutId = "sirloin", quality = 5, kg = 5 })
					T.expect(okRack).toBe(true)
				end
				local okFull, codeFull = game:cmd("Inventory.StartAging", { cutId = "sirloin", quality = 5, kg = 5 })
				T.expect(okFull).toBe(false)
				T.expect(codeFull).toBe("Full")
			end)

			T.it("ages over time: value up, weight down, independent of step size", function()
				local function run(stepDt: number): any
					local game = Helpers.newGame({ unlockAll = true, seed = 3 })
					openColdStorage(game)
					Inventory.add(game.state, "ribeye", 5, 20, nil)
					local _, result = game:cmd("Inventory.StartAging", { cutId = "ribeye", quality = 5, kg = 20 })
					game:advance(600, stepDt)
					return Inventory.getRack(game.state, result.rackId), game
				end
				local a, gameA = run(1)
				local b = run(10)
				T.expect(a.progress).toBeGreaterThan(0)
				T.expect(a.progress).toBeCloseTo(b.progress, 0.01)
				T.expect(a.kg).toBeLessThan(20)
				T.expect(a.kg).toBeCloseTo(b.kg, 0.05)
				T.expect(Inventory.rackValueMult(gameA.state, a)).toBeGreaterThan(1)
				gameA:advance(3 * Tuning.AGING.FULL_SECONDS, 10)
				T.expect(a.progress).toBe(1)
				T.expect(a.kg).toBeCloseTo(20 * (1 - Tuning.AGING.WEIGHT_LOSS), 0.01)
			end)
		end)

		T.describe("init and prestige", function()
			T.it("sanitizes an old or partial slice and is idempotent", function()
				local game = Helpers.newGame({ unlockAll = true })
				local ctx = quietCtx(game)
				game.state.inventory = {
					lots = {
						["ribeye:5"] = 3,
						["bogus:2"] = 4,
						["chuck:9"] = 2,
						["round:2"] = 0 / 0,
						["flank"] = 1,
					},
				}
				Inventory.init(game.state, ctx)
				local first = table.clone(game.state.inventory.lots)
				Inventory.init(game.state, ctx)
				T.expect(game.state.inventory.lots).toEqual(first)
				T.expect(game.state.inventory.lots["ribeye:5"]).toBe(3)
				T.expect(game.state.inventory.lots["bogus:2"]).toBeNil()
				T.expect(game.state.inventory.lots["chuck:9"]).toBeNil()
				T.expect(game.state.inventory.lots["round:2"]).toBeNil()
				T.expect(game.state.inventory.lots["flank"]).toBeNil()
				T.expect(type(game.state.inventory.racks)).toBe("table")
			end)

			T.it("drops malformed racks", function()
				local game = Helpers.newGame({ unlockAll = true })
				game.state.inventory.racks = {
					rk900 = { cutId = "ribeye", quality = 5, kg = 9, startKg = 10, progress = 2 },
					rk901 = { cutId = "ribeye", quality = 5, kg = 0 / 0, startKg = 10, progress = 0 },
					rk902 = { cutId = "nope", quality = 5, kg = 1, startKg = 1, progress = 0 },
				}
				Inventory.init(game.state, quietCtx(game))
				T.expect(game.state.inventory.racks.rk900).never.toBeNil()
				T.expect(game.state.inventory.racks.rk900.progress).toBe(1)
				T.expect(game.state.inventory.racks.rk901).toBeNil()
				T.expect(game.state.inventory.racks.rk902).toBeNil()
			end)

			T.it("empties cold storage on prestige", function()
				local game = Helpers.newGame({ unlockAll = true })
				openColdStorage(game)
				Inventory.add(game.state, "ribeye", 5, 30, nil)
				game:cmd("Inventory.StartAging", { cutId = "ribeye", quality = 5, kg = 10 })
				Inventory.onPrestige(game.state, quietCtx(game))
				T.expect(Inventory.totalKg(game.state)).toBe(0)
				T.expect(next(game.state.inventory.racks)).toBeNil()
			end)

			T.it("publishes display values in state.derived.inventory", function()
				local game = Helpers.newGame({ unlockAll = true })
				Inventory.add(game.state, "ribeye", 5, 10, nil)
				Inventory.add(game.state, "ribeye", 3, 5, nil)
				Inventory.derive(game.state, quietCtx(game))
				local d = game.state.derived.inventory
				T.expect(d.totalKg).toBeCloseTo(15, 0.05)
				T.expect(d.byCut.ribeye).toBeCloseTo(15, 0.05)
				T.expect(d.capacityKg).toBe(Inventory.capacityKg(game.state))
			end)
		end)

		T.describe("pedigree and load bounds (round C)", function()
			T.it("merges a lot's pedigree kg-weighted and forgets it with the lot", function()
				local game = Helpers.newGame({ unlockAll = true })
				Inventory.add(game.state, "ribeye", 4, 10, nil, 30)
				T.expect(Inventory.pedigree(game.state, "ribeye", 4)).toBeCloseTo(30, 1e-9)
				Inventory.add(game.state, "ribeye", 4, 10, nil)
				T.expect(Inventory.pedigree(game.state, "ribeye", 4)).toBeCloseTo(15.5, 1e-9)
				T.expect(Inventory.pedigree(game.state, "ribeye", 3)).toBe(1)
				T.expect(Inventory.remove(game.state, "ribeye", 4, 20)).toBe(true)
				T.expect(game.state.inventory.pedigree["ribeye:4"]).toBeNil()
				T.expect(Inventory.clampPedigree(1e12)).toBe(Tuning.INVENTORY.PEDIGREE_MAX)
				T.expect(Inventory.clampPedigree(0 / 0)).toBe(1)
			end)

			T.it("moves the lot's pedigree onto an aging rack", function()
				local game = Helpers.newGame({ unlockAll = true })
				openColdStorage(game)
				Inventory.add(game.state, "ribeye", 4, 10, nil, 12)
				local ok, res = game:cmd("Inventory.StartAging", { cutId = "ribeye", quality = 4, kg = 10 })
				T.expect(ok).toBe(true)
				T.expect(game.state.inventory.racks[res.rackId].pedigree).toBeCloseTo(12, 1e-9)
			end)

			T.it("trims a corrupted lot to capacity after load and keeps ordinary lots (RT4)", function()
				local game = Helpers.newGame({ unlockAll = true })
				local ctx = quietCtx(game)
				game.state.inventory.lots["chuck:3"] = 1e9
				game.state.inventory.lots["ribeye:2"] = 10
				game.state.inventory.pedigree["ribeye:2"] = 1e9
				game.state.inventory.pedigree["ghost:1"] = 3
				Inventory.init(game.state, ctx)
				T.expect(game.state.inventory.pedigree["ghost:1"]).toBeNil()
				T.expect(game.state.inventory.pedigree["ribeye:2"]).toBe(Tuning.INVENTORY.PEDIGREE_MAX)
				Inventory.derive(game.state, ctx)
				local cap = Inventory.capacityKg(game.state)
				T.expect(Inventory.totalKg(game.state)).toBeLessThanOrEqual(cap + 0.001)
				T.expect(Inventory.amount(game.state, "ribeye", 2)).toBe(10)
				T.expect(Inventory.amount(game.state, "chuck", 3)).toBeCloseTo(cap - 10, 0.01)
			end)

			T.it("never trims during play: the capacity check runs once per load", function()
				local game = Helpers.newGame({ unlockAll = true })
				local ctx = quietCtx(game)
				Inventory.init(game.state, ctx)
				Inventory.derive(game.state, ctx)
				game.state.inventory.lots["chuck:3"] = Inventory.capacityKg(game.state) + 50
				Inventory.derive(game.state, ctx)
				Inventory.step(game.state, 1, ctx)
				T.expect(Inventory.amount(game.state, "chuck", 3)).toBe(Inventory.capacityKg(game.state) + 50)
			end)
		end)
	end)
end
