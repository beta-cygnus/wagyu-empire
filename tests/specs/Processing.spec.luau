--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Market = require("../../src/shared/Core/Systems/Market")
local Cattle = require("../../src/shared/Core/Lib/Cattle")
local Herd = require("../../src/shared/Core/Systems/Herd")
local Inventory = require("../../src/shared/Core/Systems/Inventory")
local Processing = require("../../src/shared/Core/Systems/Processing")
local Cuts = require("../../src/shared/Config/Cuts")
local Tuning = require("../../src/shared/Config/ProcessingTuning")

-- Small deterministic rng for the direct-call test ctx (Herd.addCow does not need real randomness).
local function fakeRng(seed: number): any
	local s = seed
	local rng = {}
	function rng.next(_self: any): number
		s = (s * 1103515245 + 12345) % 2147483648
		return s / 2147483648
	end
	function rng.range(self: any, a: number, b: number): number
		return a + (b - a) * self:next()
	end
	function rng.int(self: any, a: number, b: number): number
		return math.min(b, a + math.floor((b - a + 1) * self:next()))
	end
	function rng.chance(self: any, p: number): boolean
		return self:next() < p
	end
	function rng.normal(self: any, mean: number, _sd: number): number
		return mean
	end
	function rng.pick(self: any, list: { any }): any
		return list[self:int(1, #list)]
	end
	function rng.weighted(self: any, list: { any }, _w: any): any
		return list[self:int(1, #list)]
	end
	return rng
end

local function testCtx(game: any): any
	return {
		now = game.now,
		dt = 0,
		offline = false,
		server = true,
		rng = fakeRng(11),
		config = game.sim.config,
		emit = function(_name: string, _payload: any?) end,
	}
end

local cowCounter = 0
local function addFinishedCow(game: any, stage: string?): string
	cowCounter += 1
	local config = game.sim.config
	local cow = Cattle.newCow({
		id = "tcow" .. tostring(cowCounter),
		name = "Test Cow " .. tostring(cowCounter),
		breedId = config.Breeds.list[1].id,
		sex = "F",
		genes = { marbling = 70, growth = 60, frame = 60, temperament = 60, vitality = 60 },
		gen = 0,
	}, config)
	cow.stage = (stage or "finished") :: any
	cow.age = 900
	cow.weight = Cattle.targetWeight(cow, config)
	cow.marbling = 75
	cow.stress = 5
	cow.health = 95
	cow.fat = 80
	cow.calm = 90
	local ok = Herd.addCow(game.state, cow, testCtx(game))
	assert(ok, "test cow did not fit the pens")
	-- addCow may repair fields; pin the ones these tests rely on afterwards
	local live = Herd.getCow(game.state, cow.id) :: any
	live.stage = stage or "finished"
	live.lock = nil
	live.keep = nil
	return cow.id
end

local function findEvent(events: { any }, name: string): any
	for _, e in events do
		if e.name == name then
			return e.payload
		end
	end
	return nil
end

local function secondsFor(game: any, jobId: string): number
	local job = game.state.processing.jobs[jobId]
	return math.ceil(job.work / Processing.speed(game.state)) + 2
end

return function(T: TestKit.T)
	T.describe("Processing", function()
		T.describe("config", function()
			T.it("ships at least ten cuts whose shares sum to one", function()
				T.expect(#Cuts.list).toBeGreaterThanOrEqual(10)
				local sum = 0
				for _, cut in Cuts.list do
					sum += cut.share
					T.expect(cut.priceMult).toBeGreaterThan(0)
					T.expect(cut.demand).toBeGreaterThan(0)
					T.expect(type(cut.name)).toBe("string")
					T.expect(type(cut.desc)).toBe("string")
					T.expect(Cuts.byId[cut.id]).toBe(cut)
				end
				T.expect(sum).toBeCloseTo(1, 1e-6)
				T.expect(Cuts.WEIGHTED_PRICE).toBeCloseTo(1, 0.05)
			end)

			T.it("splits a carcass into cuts by share and yield", function()
				local game = Helpers.newGame({ unlockAll = true })
				local yields, total = Processing.yieldsFor(game.state, 300, nil)
				T.expect(total).toBeCloseTo(300 * Processing.yieldMult(game.state), 1)
				T.expect(yields.ribeye).toBeCloseTo(300 * 0.085 * Processing.yieldMult(game.state), 0.1)
			end)
		end)

		T.describe("Processing.Send", function()
			T.it("is locked before the butchery exists", function()
				local game = Helpers.newGame()
				local cowId = addFinishedCow(game)
				local ok, code = game:cmd("Processing.Send", { cowId = cowId })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Locked")
				T.expect(Herd.getCow(game.state, cowId)).never.toBeNil()
			end)

			T.it("rejects hostile args", function()
				local game = Helpers.newGame({ unlockAll = true })
				for _, args in { (nil :: any), {}, { cowId = 5 }, { cowId = 0 / 0 }, { cowId = { "x" } } } do
					local ok, code = game:cmd("Processing.Send", args)
					T.expect(ok).toBe(false)
					T.expect(code).toBe("BadArgs")
				end
				local ok, code = game:cmd("Processing.Send", { cowId = "ghost" })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("NotFound")
			end)

			T.it("only takes finished, unlocked cattle", function()
				local game = Helpers.newGame({ unlockAll = true })
				local young = addFinishedCow(game, "grower")
				local ok, code = game:cmd("Processing.Send", { cowId = young })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("NotReady")
				local busy = addFinishedCow(game)
				Herd.setLock(game.state, busy, "breeding")
				local ok2, code2 = game:cmd("Processing.Send", { cowId = busy })
				T.expect(ok2).toBe(false)
				T.expect(code2).toBe("Busy")
				T.expect(Herd.getCow(game.state, busy)).never.toBeNil()
			end)

			T.it("grades the animal, removes it and queues the work", function()
				local game = Helpers.newGame({ unlockAll = true })
				local cowId = addFinishedCow(game)
				game:events()
				local ok, result = game:cmd("Processing.Send", { cowId = cowId })
				T.expect(ok).toBe(true)
				T.expect(type(result.jobId)).toBe("string")
				T.expect(Herd.getCow(game.state, cowId)).toBeNil()
				T.expect(game.state.processing.jobs[result.jobId]).never.toBeNil()
				T.expect(#game.state.processing.order).toBe(1)
				T.expect(game.state.stats["cows.processed"]).toBe(1)
				T.expect(game.state.stats["cows.graded." .. result.label]).toBe(1)
				local payload = findEvent(game:events(), "Processing.CowProcessed")
				T.expect(payload).never.toBeNil()
				T.expect(payload.cow.id).toBe(cowId)
				T.expect(payload.channel).toBe("butchery")
				T.expect(payload.total).toBe(0)
				T.expect(payload.auto).toBe(false)
				T.expect(payload.grade.label).toBe(result.label)
				T.expect(type(payload.lines)).toBe("table")
				T.expect(#payload.lines).toBeGreaterThan(0)
				T.expect(type(payload.lines[1].label)).toBe("string")
				T.expect(type(payload.lines[1].value)).toBe("number")
				T.expect(type(payload.personalBest)).toBe("boolean")
			end)

			T.it("refuses when the queue is full", function()
				local game = Helpers.newGame({ unlockAll = true })
				local p = game.state.processing
				local slots = Processing.slots(game.state)
				for i = 1, Processing.queueMax(game.state) do
					local id = "pjfake" .. tostring(i)
					p.jobs[id] = {
						id = id,
						seq = i,
						cow = { id = "x" .. tostring(i), name = "X", breedId = "b", stars = 1, sex = "F", gen = 0 },
						label = "C1",
						quality = 1,
						bms = 1,
						carcassKg = 100,
						work = 1e6,
						progress = 0,
						started = i <= slots,
						yields = {},
						kg = 0,
						auto = false,
					}
					table.insert(p.order, id)
				end
				local cowId = addFinishedCow(game)
				local ok, code = game:cmd("Processing.Send", { cowId = cowId })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Full")
				T.expect(Herd.getCow(game.state, cowId)).never.toBeNil()
			end)
		end)

		T.describe("butchery queue", function()
			T.it("turns the carcass into cuts at the animal's quality", function()
				local game = Helpers.newGame({ unlockAll = true })
				local cowId = addFinishedCow(game)
				local _, result = game:cmd("Processing.Send", { cowId = cowId })
				local seconds = secondsFor(game, result.jobId)
				game:events()
				game:advance(seconds, 1)
				T.expect(game.state.processing.jobs[result.jobId]).toBeNil()
				T.expect(#game.state.processing.order).toBe(0)
				local stored = 0
				for _, cut in Cuts.list do
					stored += Inventory.amount(game.state, cut.id, result.quality)
				end
				T.expect(stored + Processing.outputKg(game.state)).toBeCloseTo(result.kg, 0.05)
				local ready = findEvent(game:events(), "Processing.BatchReady")
				T.expect(ready).never.toBeNil()
				T.expect(ready.jobId).toBe(result.jobId)
				T.expect(#game.state.processing.history).toBe(1)
			end)

			T.it("finishes at the same moment for any step size", function()
				local function run(stepDt: number): any
					local game = Helpers.newGame({ unlockAll = true, seed = 21 })
					local cowId = addFinishedCow(game)
					local _, result = game:cmd("Processing.Send", { cowId = cowId })
					game:advance(secondsFor(game, result.jobId), stepDt)
					return game
				end
				local a = run(1)
				local b = run(10)
				T.expect(#a.state.processing.order).toBe(0)
				T.expect(#b.state.processing.order).toBe(0)
				T.expect(Inventory.lotsKg(a.state)).toBeCloseTo(Inventory.lotsKg(b.state), 0.05)
			end)

			T.it("is deterministic for the same seed and inputs", function()
				local function run(): any
					local game = Helpers.newGame({ unlockAll = true, seed = 99 })
					cowCounter = 1000
					local cowId = addFinishedCow(game)
					game:cmd("Processing.Send", { cowId = cowId })
					game:advance(30, 1)
					return game.state.processing
				end
				T.expect(run()).toEqual(run())
			end)

			T.it("parks cuts that do not fit cold storage and sells them on request", function()
				local game = Helpers.newGame({ unlockAll = true })
				Inventory.add(game.state, "trim", 1, Inventory.capacityKg(game.state), nil)
				local cowId = addFinishedCow(game)
				local _, result = game:cmd("Processing.Send", { cowId = cowId })
				game:advance(secondsFor(game, result.jobId), 5)
				T.expect(Processing.outputKg(game.state)).toBeGreaterThan(0)
				local before = game.state.stats["sales.cuts.kg"] or 0
				local ok, sold = game:cmd("Processing.SellOutput", {})
				T.expect(ok).toBe(true)
				T.expect(sold.kg).toBeGreaterThan(0)
				T.expect(Processing.outputKg(game.state)).toBe(0)
				T.expect(game.state.stats["sales.cuts.kg"]).toBeCloseTo(before + sold.kg, 0.01)
				local ok2, code2 = game:cmd("Processing.SellOutput", {})
				T.expect(ok2).toBe(false)
				T.expect(code2).toBe("NotFound")
			end)
		end)

		T.describe("wholesale", function()
			T.it("sells part of a lot and then the rest", function()
				local game = Helpers.newGame({ unlockAll = true })
				Inventory.add(game.state, "ribeye", 5, 10, nil)
				local yenBefore = game.state.wallet.yen
				local ok, result = game:cmd("Processing.SellCuts", { cutId = "ribeye", quality = 5, kg = 4 })
				T.expect(ok).toBe(true)
				T.expect(result.kg).toBeCloseTo(4, 0.001)
				T.expect(result.yen).toBeGreaterThanOrEqual(0)
				T.expect(game.state.wallet.yen).toBe(yenBefore + result.yen)
				T.expect(Inventory.amount(game.state, "ribeye", 5)).toBeCloseTo(6, 0.001)
				T.expect(game.state.stats["sales.cuts.kg"]).toBeCloseTo(4, 0.001)
				local ok2, result2 = game:cmd("Processing.SellCuts", { cutId = "ribeye", quality = 5 })
				T.expect(ok2).toBe(true)
				T.expect(result2.kg).toBeCloseTo(6, 0.001)
				T.expect(Inventory.amount(game.state, "ribeye", 5)).toBe(0)
			end)

			T.it("rejects hostile sell requests without changing anything", function()
				local game = Helpers.newGame({ unlockAll = true })
				Inventory.add(game.state, "ribeye", 5, 10, nil)
				local cases: { { any } } = {
					{ nil, "BadArgs" },
					{ { cutId = "ribeye", quality = 5, kg = 0 / 0 }, "BadArgs" },
					{ { cutId = "ribeye", quality = 5, kg = -1 }, "BadArgs" },
					{ { cutId = "ribeye", quality = 5, kg = 0 }, "BadArgs" },
					{ { cutId = "ribeye", quality = 7, kg = 1 }, "BadArgs" },
					{ { cutId = "ribeye", quality = 1.5, kg = 1 }, "BadArgs" },
					{ { cutId = 12, quality = 5, kg = 1 }, "BadArgs" },
					{ { cutId = "nope", quality = 5, kg = 1 }, "NotFound" },
					{ { cutId = "ribeye", quality = 4, kg = 1 }, "NotFound" },
					{ { cutId = "ribeye", quality = 5, kg = 1e12 }, "Invalid" },
				}
				for _, case in cases do
					local ok, code = game:cmd("Processing.SellCuts", case[1])
					T.expect(ok).toBe(false)
					T.expect(code).toBe(case[2])
				end
				T.expect(Inventory.amount(game.state, "ribeye", 5)).toBeCloseTo(10, 0.001)
			end)

			T.it("selling a lot in slices never pays more than selling it whole", function()
				local whole = Helpers.newGame({ unlockAll = true, seed = 7 })
				local sliced = Helpers.newGame({ unlockAll = true, seed = 7 })
				Inventory.add(whole.state, "trim", 1, 10, nil)
				Inventory.add(sliced.state, "trim", 1, 10, nil)
				local okW, resW = whole:cmd("Processing.SellCuts", { cutId = "trim", quality = 1 })
				T.expect(okW).toBe(true)
				local paid = 0
				while Inventory.amount(sliced.state, "trim", 1) > 0.25 + 1e-9 do
					local ok, res = sliced:cmd("Processing.SellCuts", { cutId = "trim", quality = 1, kg = 0.25 })
					T.expect(ok).toBe(true)
					paid += res.yen
				end
				local okR, resR = sliced:cmd("Processing.SellCuts", { cutId = "trim", quality = 1 })
				T.expect(okR).toBe(true)
				paid += resR.yen
				T.expect(paid).toBeLessThanOrEqual(resW.yen + 1)
				T.expect(sliced.state.processing.till >= 0 and sliced.state.processing.till < 1).toBe(true)
			end)

			T.it("refuses slices below the minimum unless they empty the lot", function()
				local game = Helpers.newGame({ unlockAll = true })
				Inventory.add(game.state, "ribeye", 5, 10, nil)
				local ok, code = game:cmd("Processing.SellCuts", { cutId = "ribeye", quality = 5, kg = 0.05 })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Invalid")
				T.expect(Inventory.amount(game.state, "ribeye", 5)).toBeCloseTo(10, 0.001)
				Inventory.add(game.state, "tongue", 4, 0.05, nil)
				local ok2, res2 = game:cmd("Processing.SellCuts", { cutId = "tongue", quality = 4, kg = 0.05 })
				T.expect(ok2).toBe(true)
				T.expect(res2.kg).toBeCloseTo(0.05, 0.001)
				T.expect(Inventory.amount(game.state, "tongue", 4)).toBe(0)
			end)

			T.it("sell-all keeps what accepted contracts still need", function()
				local game = Helpers.newGame({ unlockAll = true })
				game.state.contracts.active["ctKeep"] = {
					id = "ctKeep",
					buyerId = "hinode_diner",
					lines = { { cutId = "chuck", minQuality = 2, kg = 5, delivered = 0 } },
					yen = 100,
					rep = 5,
					deadline = 600,
					remaining = 600,
				}
				Inventory.add(game.state, "chuck", 3, 8, nil)
				Inventory.add(game.state, "round", 2, 4, nil)
				local ok, result = game:cmd("Processing.SellAll", {})
				T.expect(ok).toBe(true)
				T.expect(result.kg).toBeCloseTo(7, 0.01)
				T.expect(Inventory.amount(game.state, "chuck", 3)).toBeCloseTo(5, 0.01)
				T.expect(Inventory.amount(game.state, "round", 2)).toBe(0)
				local ok2, result2 = game:cmd("Processing.SellAll", { keepReserved = false })
				T.expect(ok2).toBe(true)
				T.expect(result2.kg).toBeCloseTo(5, 0.01)
				local ok3, code3 = game:cmd("Processing.SellAll", {})
				T.expect(ok3).toBe(false)
				T.expect(code3).toBe("NotFound")
				local ok4, code4 = game:cmd("Processing.SellAll", { keepReserved = "yes" })
				T.expect(ok4).toBe(false)
				T.expect(code4).toBe("BadArgs")
			end)

			T.it("sells an aging rack at its aged premium", function()
				local game = Helpers.newGame({ unlockAll = true })
				game.state.runStats["facility.cold_storage"] = 1
				game.state.stats["facility.cold_storage"] = 1
				Inventory.add(game.state, "ribeye", 5, 20, nil)
				local _, started = game:cmd("Inventory.StartAging", { cutId = "ribeye", quality = 5, kg = 20 })
				game:advance(Tuning.AGING.FULL_SECONDS, 10)
				local ok, result = game:cmd("Processing.SellAged", { rackId = started.rackId })
				T.expect(ok).toBe(true)
				T.expect(result.valueMult).toBeGreaterThan(1)
				T.expect(result.kg).toBeLessThan(20)
				T.expect(Inventory.getRack(game.state, started.rackId)).toBeNil()
				local ok2, code2 = game:cmd("Processing.SellAged", { rackId = started.rackId })
				T.expect(ok2).toBe(false)
				T.expect(code2).toBe("NotFound")
				local ok3, code3 = game:cmd("Processing.SellAged", { rackId = 4 })
				T.expect(ok3).toBe(false)
				T.expect(code3).toBe("BadArgs")
			end)
		end)

		T.describe("Processing.SetAuto", function()
			T.it("stores the player's auto-queue policy", function()
				local game = Helpers.newGame({ unlockAll = true })
				local ok, result = game:cmd("Processing.SetAuto", { enabled = false, minBms = 6 })
				T.expect(ok).toBe(true)
				T.expect(result.enabled).toBe(false)
				T.expect(game.state.processing.auto.minBms).toBe(6)
			end)
			T.it("rejects invalid policies", function()
				local game = Helpers.newGame({ unlockAll = true })
				for _, args in { (nil :: any), {}, { enabled = 1 }, { minBms = 13 }, { minBms = -1 }, { minBms = 2.5 }, { minBms = 0 / 0 } } do
					local ok, code = game:cmd("Processing.SetAuto", args)
					T.expect(ok).toBe(false)
					T.expect(code).toBe("BadArgs")
				end
				T.expect(game.state.processing.auto.enabled).toBe(true)
				T.expect(game.state.processing.auto.minBms).toBe(0)
			end)
		end)

		T.describe("init and prestige", function()
			T.it("repairs a partial slice and is idempotent", function()
				local game = Helpers.newGame({ unlockAll = true })
				local ctx = testCtx(game)
				game.state.processing = {
					jobs = {
						pj500 = {
							seq = 2,
							cow = { id = "a", name = "A", breedId = "b", stars = 1, sex = "F", gen = 0 },
							label = "B3",
							quality = 3,
							bms = 4,
							carcassKg = 200,
							work = 56,
							progress = 80,
							started = true,
							yields = { ribeye = 17, nope = 4 },
							kg = 21,
							auto = false,
						},
						pj501 = { quality = 9 },
					},
					order = { "pj501", "pjmissing" },
					output = { ["ribeye:3"] = 2, ["bad"] = 1 },
					auto = { enabled = "yes", minBms = 40 },
				}
				Processing.init(game.state, ctx)
				local snapshot = table.clone(game.state.processing)
				Processing.init(game.state, ctx)
				local p = game.state.processing
				T.expect(p.order).toEqual({ "pj500" })
				T.expect(p.jobs.pj501).toBeNil()
				T.expect(p.jobs.pj500.progress).toBe(56)
				T.expect(p.jobs.pj500.yields.nope).toBeNil()
				T.expect(p.output["bad"]).toBeNil()
				T.expect(p.output["ribeye:3"]).toBe(2)
				T.expect(p.auto.enabled).toBe(true)
				T.expect(p.auto.minBms).toBe(12) -- clamped into 0..12
				T.expect(p.order).toEqual(snapshot.order)
			end)

			T.it("clears the queue on prestige but keeps the policy", function()
				local game = Helpers.newGame({ unlockAll = true })
				local cowId = addFinishedCow(game)
				game:cmd("Processing.Send", { cowId = cowId })
				game:cmd("Processing.SetAuto", { minBms = 5 })
				Processing.onPrestige(game.state, testCtx(game))
				T.expect(#game.state.processing.order).toBe(0)
				T.expect(next(game.state.processing.jobs)).toBeNil()
				T.expect(game.state.processing.auto.minBms).toBe(5)
			end)
		end)

		T.describe("pedigree and load bounds (round C)", function()
			T.it("a carcass's cuts keep the animal's pedigree, and SellCuts pays it", function()
				local game = Helpers.newGame({ unlockAll = true })
				local cowId = addFinishedCow(game)
				local live = Herd.getCow(game.state, cowId) :: any
				live.stars = 5
				local expected = Inventory.clampPedigree(Market.pedigreeMult(live, game.sim.config))
				T.expect(expected).toBeGreaterThan(1)
				local ok, res = game:cmd("Processing.Send", { cowId = cowId })
				T.expect(ok).toBe(true)
				T.expect(game.state.processing.jobs[res.jobId].pedigree).toBeCloseTo(expected, 1e-9)
				game:advance(secondsFor(game, res.jobId), 1)
				local q = res.quality
				T.expect(Inventory.pedigree(game.state, "chuck", q)).toBeCloseTo(expected, 1e-9)
				local kg = Inventory.amount(game.state, "chuck", q)
				local ctx = testCtx(game)
				local base = Market.quoteCuts(game.state, "chuck", q, kg, ctx)
				local shown = Processing.quoteLot(game.state, "chuck", q, ctx)
				T.expect(shown).toBe(math.floor(base * expected + 0.5))
				local yen0 = game.state.wallet.yen
				local okSell, sold = game:cmd("Processing.SellCuts", { cutId = "chuck", quality = q })
				T.expect(okSell).toBe(true)
				T.expect(sold.yen).toBe(shown)
				T.expect(game.state.wallet.yen - yen0).toBe(shown)
			end)

			T.it("bounds a loaded job's carcass, yields and work, and the queue length (RT4)", function()
				local game = Helpers.newGame({ unlockAll = true })
				local ctx = testCtx(game)
				local jobs = {}
				for i = 1, Tuning.PROCESSING.QUEUE_HARD_CAP + 4 do
					jobs["pj" .. tostring(1000 + i)] = {
						seq = i,
						cow = { id = "c" .. i, name = "C", breedId = "mizuho_black", stars = 1, sex = "F", gen = 0 },
						label = "B3", quality = 3, bms = 4, carcassKg = 1e9, work = 1e9, progress = 0,
						started = i == 1, yields = { chuck = 1e9, ribeye = 5 }, kg = 1e9, auto = false, pedigree = 1e9,
					}
				end
				game.state.processing.jobs = jobs
				Processing.init(game.state, ctx)
				local p = game.state.processing
				T.expect(#p.order).toBe(Tuning.PROCESSING.QUEUE_HARD_CAP)
				local job = p.jobs[p.order[1]]
				local maxCarcass = Tuning.PROCESSING.MAX_CARCASS_KG
				T.expect(job.carcassKg).toBe(maxCarcass)
				T.expect(job.yields.chuck).toBeLessThanOrEqual(maxCarcass * Cuts.byId.chuck.share * Tuning.PROCESSING.MAX_YIELD + 0.2)
				T.expect(job.yields.ribeye).toBe(5)
				T.expect(job.kg).toBeCloseTo(job.yields.chuck + 5, 0.01)
				T.expect(job.work).toBeCloseTo(Processing.workFor(maxCarcass, ctx), 0.01)
				T.expect(job.pedigree).toBe(Tuning.INVENTORY.PEDIGREE_MAX)
			end)

			T.it("bounds the waiting output after load (RT4)", function()
				local game = Helpers.newGame({ unlockAll = true })
				local ctx = testCtx(game)
				game.state.processing.output = { ["ribeye:4"] = 1e9, ["chuck:2"] = 40 }
				game.state.processing.outputPedigree = { ["ribeye:4"] = 3, ["gone:1"] = 2 }
				Processing.init(game.state, ctx)
				local p = game.state.processing
				local bound = Tuning.PROCESSING.OUTPUT_BLOCK_KG + Tuning.PROCESSING.MAX_CARCASS_KG * Tuning.PROCESSING.MAX_YIELD
				T.expect(Processing.outputKg(game.state)).toBeLessThanOrEqual(bound + 0.001)
				T.expect(p.output["chuck:2"]).toBe(40)
				T.expect(p.outputPedigree["ribeye:4"]).toBe(3)
				T.expect(p.outputPedigree["gone:1"]).toBeNil()
			end)

			T.it("a finished job holds its slot while too much meat waits for storage", function()
				local game = Helpers.newGame({ unlockAll = true })
				local cowId = addFinishedCow(game)
				local ok, res = game:cmd("Processing.Send", { cowId = cowId })
				T.expect(ok).toBe(true)
				-- cold storage full and the output at the blocking threshold
				Inventory.add(game.state, "trim", 1, Inventory.capacityKg(game.state), nil)
				game.state.processing.output = { ["trim:2"] = Tuning.PROCESSING.OUTPUT_BLOCK_KG }
				game:advance(secondsFor(game, res.jobId), 1)
				local job = game.state.processing.jobs[res.jobId]
				T.expect(job).never.toBeNil()
				T.expect(job.progress).toBe(job.work)
				T.expect(Processing.outputKg(game.state)).toBe(Tuning.PROCESSING.OUTPUT_BLOCK_KG)
				game:cmd("Processing.SellOutput", {})
				game:advance(2, 1)
				T.expect(game.state.processing.jobs[res.jobId]).toBeNil()
			end)
		end)

		T.describe("butchery quote and glyphs (round D)", function()
			T.it("derived.processing.quotes shows what the butchery would pay for each finished animal", function()
				local game = Helpers.newGame({ unlockAll = true })
				local cowId = addFinishedCow(game)
				local ctx = testCtx(game)
				Processing.derive(game.state, ctx)
				local q = game.state.derived.processing.quotes[cowId]
				T.expect(q).never.toBeNil()
				T.expect(q.value).toBeGreaterThan(0)
				T.expect(q.kg).toBeGreaterThan(0)
				T.expect(q.canSend).toBe(true)
				T.expect(q.reason).toBeNil()
				T.expect(type(q.label)).toBe("string")
				T.expect(q.seconds).toBeGreaterThan(0)
				-- the per-kg cache used by derive agrees with exact per-cut quotes to within a yen per cut
				local direct = Processing.quoteCow(game.state, Herd.getCow(game.state, cowId), ctx)
				-- (each cut's whole-yen rounding is scaled by the pedigree)
				T.expect(math.abs(direct.value - q.value)).toBeLessThanOrEqual(#Cuts.list * math.max(1, q.pedigree))
				T.expect(direct.kg).toBe(q.kg)
				-- a quote is a preview: it never changes the herd or the rng
				local rngBefore = game.state.meta.rng.s
				Processing.derive(game.state, ctx)
				T.expect(game.state.meta.rng.s).toBe(rngBefore)
				T.expect(Herd.getCow(game.state, cowId)).never.toBeNil()
			end)

			T.it("quotes nothing before the butchery is open", function()
				local game = Helpers.newGame()
				addFinishedCow(game)
				Processing.derive(game.state, testCtx(game))
				T.expect(next(game.state.derived.processing.quotes)).toBeNil()
			end)

			T.it("a high-star animal's butchery quote carries its pedigree (BH: 4-star cuts were ~2 % of auction)", function()
				local game = Helpers.newGame({ unlockAll = true })
				local cowId = addFinishedCow(game)
				local ctx = testCtx(game)
				local live = Herd.getCow(game.state, cowId) :: any
				live.stars = 1
				local one = Processing.quoteCow(game.state, live, ctx)
				live.stars = 4
				local four = Processing.quoteCow(game.state, live, ctx)
				local expected = Inventory.clampPedigree(Market.pedigreeMult(live, game.sim.config))
				T.expect(four.pedigree).toBeCloseTo(expected, 0.001)
				T.expect(four.pedigree).toBeGreaterThan(one.pedigree)
				-- stars may also move the estimated grade, so the value grows at least by the pedigree step
				T.expect(four.value / one.value).toBeGreaterThan(expected / one.pedigree * 0.9)
				local auction = Market.quoteCow(game.state, live, ctx).total
				T.expect(auction).toBeGreaterThan(0)
				T.expect(four.value / auction).toBeGreaterThan(0.5)
				-- and Send's grade-reveal value lands near the quote (only the reveal roll differs)
				Processing.derive(game.state, ctx)
				local shown = game.state.derived.processing.quotes[cowId].value
				local ok, res = game:cmd("Processing.Send", { cowId = cowId })
				T.expect(ok).toBe(true)
				T.expect(res.value).toBeGreaterThan(shown * 0.4)
				T.expect(res.value).toBeLessThan(shown * 2.5)
			end)

			T.it("cut and buyer icons are single code points the real engine draws (STUDIO round C)", function()
				-- Emoji_Presentation=Yes, one code point, Unicode <= 10: no U+FE0F, no joiners, no Unicode 12 squares.
				local SAFE: { [number]: boolean } = {}
				for _, cp in
					{
						0x1F451, 0x1F969, 0x1F356, 0x1F953, 0x1F362, 0x1F445, 0x1F52A, 0x1F372, 0x1F958, 0x1F959,
						0x1F35C, 0x1F4E6, 0x1F373, 0x1F3EE, 0x1F371, 0x1F525, 0x1F354, 0x1F6C1, 0x1F3E8, 0x1F962,
						0x1F3EC, 0x1F684, 0x1F363, 0x1F6A2, 0x1F5FC, 0x1F426,
					}
				do
					SAFE[cp] = true
				end
				local Buyers = require("../../src/shared/Config/Buyers") :: any
				local seen: { [string]: string } = {}
				local function check(kind: string, id: string, icon: any)
					T.expect(type(icon)).toBe("string")
					local n = 0
					local first = 0
					for _, cp in utf8.codes(icon) do
						n += 1
						first = cp
					end
					if n ~= 1 or not SAFE[first] then
						error(`{kind} {id}: icon {icon} is not a single engine-safe emoji (U+{string.format("%X", first)})`)
					end
					-- one icon per concept: no two cuts (or two buyers) share an icon
					local tag = kind .. icon
					if seen[tag] ~= nil then
						error(`{kind} {id} reuses the icon of {seen[tag]}`)
					end
					seen[tag] = id
				end
				for _, cut in Cuts.list do
					check("cut", cut.id, cut.icon)
				end
				for _, buyer in Buyers.list do
					check("buyer", buyer.id, buyer.icon)
				end
			end)
		end)

		T.describe("lifetime records (round F)", function()
			T.it("exposes cows.processed and aging.sold in derived.processing.records", function()
				local game = Helpers.newGame({ unlockAll = true })
				game.state.stats["cows.processed"] = 7
				game.state.stats["aging.sold"] = 3
				Processing.derive(game.state, testCtx(game))
				local rec = game.state.derived.processing.records
				T.expect(rec.processed).toBe(7)
				T.expect(rec.agedSold).toBe(3)
			end)

			T.it("reads a save without these stats as zero", function()
				local game = Helpers.newGame({ unlockAll = true })
				game.state.stats["cows.processed"] = nil
				game.state.stats["aging.sold"] = nil
				Processing.derive(game.state, testCtx(game))
				T.expect(game.state.derived.processing.records.processed).toBe(0)
				T.expect(game.state.derived.processing.records.agedSold).toBe(0)
			end)
		end)
	end)
end
