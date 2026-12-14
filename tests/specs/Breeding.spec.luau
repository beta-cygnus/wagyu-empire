--!strict
-- Breeding system: commands, gestation, nursery, catalogue, straws, unlocks, persistence.
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Breeding = require("../../src/shared/Core/Systems/Breeding")
local Herd = require("../../src/shared/Core/Systems/Herd")
local Cattle = require("../../src/shared/Core/Lib/Cattle")
local Genetics = require("../../src/shared/Core/Lib/Genetics")
local Ids = require("../../src/shared/Core/Ids")
local Stats = require("../../src/shared/Core/Stats")
local Unlocks = require("../../src/shared/Core/Unlocks")

local TRAITS = { "marbling", "growth", "frame", "temperament", "vitality" }

local function makeRng(seed: number): any
	local rng: any = { s = (seed % 2147483646) + 1 }
	function rng:next(): number
		self.s = (self.s * 16807) % 2147483647
		return (self.s - 1) / 2147483646
	end
	function rng:range(a: number, b: number): number
		return a + self:next() * (b - a)
	end
	function rng:int(a: number, b: number): number
		return a + math.floor(self:next() * (b - a + 1))
	end
	function rng:chance(p: number): boolean
		return self:next() < p
	end
	function rng:normal(mean: number, _sd: number): number
		return mean
	end
	function rng:pick(list: { any }): any
		return list[self:int(1, #list)]
	end
	function rng:weighted(list: { any }, weightOf: (any) -> number): any
		local total = 0
		for _, v in list do
			total += weightOf(v)
		end
		local x = self:next() * total
		for _, v in list do
			x -= weightOf(v)
			if x < 0 then
				return v
			end
		end
		return list[#list]
	end
	return rng
end

local function deepCopy(v: any): any
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, x in v do
		out[k] = deepCopy(x)
	end
	return out
end

-- Test-side ctx for calling library / system functions directly (events are dropped).
local function makeCtx(game: any, seed: number?): any
	return {
		now = game.now,
		dt = 0,
		offline = false,
		server = true,
		rng = makeRng(seed or 77),
		config = game.sim.config,
		emit = function(_name: string, _payload: any) end,
	}
end

local function uniform(x: number): any
	return { marbling = x, growth = x, frame = x, temperament = x, vitality = x }
end

local function addCow(game: any, ctx: any, sex: string, stage: string, breedId: string?, genes: any?): string
	local id = Ids.next(game.state, "c")
	local cow: any = Cattle.newCow({
		id = id,
		name = "Test " .. id,
		breedId = breedId or "mizuho_black",
		sex = sex :: any,
		genes = genes or uniform(40),
		gen = 0,
	}, game.sim.config)
	cow.stage = stage
	local ok = Herd.addCow(game.state, cow, ctx)
	assert(ok, "herd full while adding a test cow")
	return id
end

local function addLot(game: any, id: string, breedId: string?, genes: any?, uses: number?): string
	local g = genes or uniform(60)
	game.state.breeding.straws[id] = {
		id = id,
		breedId = breedId or "mizuho_black",
		name = "Test Sire",
		genes = g,
		stars = Genetics.stars(g),
		uses = uses or 2,
		gen = 0,
		source = "reward",
		acquiredAt = 0,
	}
	return id
end

local function newGame(seed: number?): (any, any)
	local game = Helpers.newGame({ seed = seed or 1, yen = 10000000 })
	game:unlock("sys.breeding")
	return game, makeCtx(game, seed)
end

local function count(d: any): number
	local n = 0
	for _ in d do
		n += 1
	end
	return n
end

local function fillHerd(game: any, ctx: any)
	for _ = 1, 200 do
		if not Herd.hasSpace(game.state, 1) then
			return
		end
		addCow(game, ctx, "F", "grower")
	end
end

local function firstJob(game: any): any
	for _, job in game.state.breeding.jobs do
		return job
	end
	return nil
end

local function finishGestation(game: any)
	local job = firstJob(game)
	local speed = Breeding.speed(game.state, game.sim.config)
	game:advance(math.ceil(job.seconds / speed) + 3)
end

return function(T: TestKit.T)
	T.describe("Breeding", function()
		T.describe("gating and hostile args", function()
			T.it("every gated command is Locked without sys.breeding", function()
				local game = Helpers.newGame({ seed = 3 })
				game.state.unlocks["sys.breeding"] = nil
				for _, name in { "Breeding.Preview", "Breeding.Start", "Breeding.BuyStraw", "Breeding.RerollCatalogue", "Breeding.RegisterSire" } do
					local ok, code = game:cmd(name, { damId = "x", lotId = "y", offerId = "z", cowId = "c" })
					T.expect(ok).toBe(false)
					T.expect(code).toBe("Locked")
				end
			end)

			T.it("rejects malformed args with BadArgs", function()
				local game = newGame()
				local bad: { any } = {
					nil, 5, "x", {}, { damId = 5, lotId = "a" }, { damId = "", lotId = "a" },
					{ damId = string.rep("a", 100), lotId = "a" }, { damId = 0 / 0, lotId = math.huge },
				}
				for i = 1, 8 do
					local ok, code = game:cmd("Breeding.Start", bad[i])
					T.expect(ok).toBe(false)
					T.expect(code).toBe("BadArgs")
				end
				for _, name in { "Breeding.Cancel", "Breeding.ClaimCalf", "Breeding.BuyStraw", "Breeding.RegisterSire", "Breeding.DiscardStraw", "Breeding.ReleaseCalf" } do
					local ok, code = game:cmd(name, { jobId = 1, nurseryId = false, offerId = {}, cowId = 0 / 0, lotId = 3 })
					T.expect(ok).toBe(false)
					T.expect(code).toBe("BadArgs")
				end
			end)

			T.it("reports NotFound, Invalid, NotReady and Busy dams precisely", function()
				local game, ctx = newGame()
				local lot = addLot(game, "lotA")
				local ok1, c1 = game:cmd("Breeding.Start", { damId = "nope", lotId = lot })
				T.expect(ok1).toBe(false)
				T.expect(c1).toBe("NotFound")
				local male = addCow(game, ctx, "M", "grower")
				local _, c2 = game:cmd("Breeding.Start", { damId = male, lotId = lot })
				T.expect(c2).toBe("Invalid")
				local calf = addCow(game, ctx, "F", "calf")
				local _, c3 = game:cmd("Breeding.Start", { damId = calf, lotId = lot })
				T.expect(c3).toBe("NotReady")
				Herd.setLock(game.state, calf, nil)
				game.state.herd.cows[calf].stage = "grower"
				Herd.setLock(game.state, calf, "processing")
				local _, c4 = game:cmd("Breeding.Start", { damId = calf, lotId = lot })
				T.expect(c4).toBe("Busy")
				Herd.setLock(game.state, calf, nil)
				local _, c5 = game:cmd("Breeding.Start", { damId = calf, lotId = "missingLot" })
				T.expect(c5).toBe("NotFound")
			end)
		end)

		T.describe("preview and start", function()
			T.it("preview shows exact ranges and odds without mutating state", function()
				local game, ctx = newGame()
				local dam = addCow(game, ctx, "F", "grower", "mizuho_black", uniform(30))
				local lot = addLot(game, "lotP", "kasumi_red", uniform(50))
				local before = deepCopy({ b = game.state.breeding, h = game.state.herd })
				local ok, p = game:cmd("Breeding.Preview", { damId = dam, lotId = lot })
				T.expect(ok).toBe(true)
				T.expect({ b = game.state.breeding, h = game.state.herd }).toEqual(before)
				local opts = Breeding.currentOpts(game.state, game.sim.config)
				T.expect(p.ranges).toEqual(Genetics.offspringRanges(game.state.herd.cows[dam].genes, uniform(50), opts))
				T.expect(p.mutationChance).toBe(opts.mutationChance)
				T.expect(p.breedId).toBe("kasumi_red") -- higher-tier parent wins
				T.expect(p.seconds).toBe(game.sim.config.BreedingTuning.GESTATION_SECONDS[2])
				T.expect(p.canStart).toBe(true)
				T.expect(p.starsMin <= p.starsMax and p.starsMax <= p.starsMaxMutated).toBe(true)
			end)

			T.it("start locks the dam, spends a straw use and bumps breeding.started", function()
				local game, ctx = newGame()
				local dam = addCow(game, ctx, "F", "grower")
				local lot = addLot(game, "lotS", nil, nil, 2)
				local ok, res = game:cmd("Breeding.Start", { damId = dam, lotId = lot })
				T.expect(ok).toBe(true)
				T.expect(game.state.breeding.jobs[res.jobId]).never.toBeNil()
				T.expect(game.state.herd.cows[dam].lock).toBe("pregnant")
				T.expect(game.state.breeding.straws[lot].uses).toBe(1)
				T.expect(Stats.get(game.state, "breeding.started")).toBe(1)
				local again, code = game:cmd("Breeding.Start", { damId = dam, lotId = lot })
				T.expect(again).toBe(false)
				T.expect(code).toBe("Busy")
			end)

			T.it("the last use deletes the lot", function()
				local game, ctx = newGame()
				local dam = addCow(game, ctx, "F", "finisher")
				local lot = addLot(game, "lotOne", nil, nil, 1)
				local ok = game:cmd("Breeding.Start", { damId = dam, lotId = lot })
				T.expect(ok).toBe(true)
				T.expect(game.state.breeding.straws[lot]).toBeNil()
			end)

			T.it("refuses with Full when every slot is busy", function()
				local game, ctx = newGame()
				local slots = Breeding.slots(game.state, game.sim.config)
				local lot = addLot(game, "lotF", nil, nil, 20)
				for _ = 1, slots do
					local dam = addCow(game, ctx, "F", "grower")
					T.expect((game:cmd("Breeding.Start", { damId = dam, lotId = lot }))).toBe(true)
				end
				if Herd.hasSpace(game.state, 1) then
					local dam = addCow(game, ctx, "F", "grower")
					local ok, code = game:cmd("Breeding.Start", { damId = dam, lotId = lot })
					T.expect(ok).toBe(false)
					T.expect(code).toBe("Full")
					local okP, p = game:cmd("Breeding.Preview", { damId = dam, lotId = lot })
					T.expect(okP).toBe(true)
					T.expect(p.canStart).toBe(false)
				end
			end)
		end)

		T.describe("gestation and birth", function()
			T.it("delivers a calf inside the previewed ranges and frees the dam", function()
				local game, ctx = newGame(5)
				local dam = addCow(game, ctx, "F", "grower", "mizuho_black", uniform(30))
				local lot = addLot(game, "lotB", "mizuho_black", uniform(70))
				local _, p = game:cmd("Breeding.Preview", { damId = dam, lotId = lot })
				local before = Herd.count(game.state)
				T.expect((game:cmd("Breeding.Start", { damId = dam, lotId = lot }))).toBe(true)
				finishGestation(game)
				T.expect(count(game.state.breeding.jobs)).toBe(0)
				T.expect(Herd.count(game.state)).toBe(before + 1)
				T.expect(game.state.herd.cows[dam].lock).toBeNil()
				T.expect(Stats.get(game.state, "cows.born")).toBe(1)
				local calf: any = nil
				for id, cow in game.state.herd.cows do
					if id ~= dam and cow.damName == game.state.herd.cows[dam].name then
						calf = cow
					end
				end
				T.expect(calf).never.toBeNil()
				T.expect(calf.breedId).toBe("mizuho_black")
				T.expect(calf.gen).toBe(1)
				T.expect(calf.sireName).toBe("Test Sire")
				local mutationMax = game.sim.config.BreedingTuning.MUTATION_MAX
				for _, trait in TRAITS do
					T.expect(calf.genes[trait]).toBeGreaterThanOrEqual(p.ranges[trait].min)
					T.expect(calf.genes[trait]).toBeLessThanOrEqual(p.ranges[trait].max + mutationMax)
				end
			end)

			T.it("progress is stable across step sizes", function()
				local function run(stepDt: number): number
					local game, ctx = newGame(9)
					local dam = addCow(game, ctx, "F", "grower")
					local lot = addLot(game, "lotD")
					game:cmd("Breeding.Start", { damId = dam, lotId = lot })
					game:advance(60, stepDt)
					return firstJob(game).progress
				end
				T.expect(run(1)).toBeCloseTo(run(10), 0.02)
			end)

			T.it("gestation and breed unlock checks progress during a time skip (ctx.now frozen)", function()
				local game, ctx = newGame(13)
				local dam = addCow(game, ctx, "F", "grower", "mizuho_black", uniform(30))
				local lot = addLot(game, "lotFF", "mizuho_black", uniform(60))
				T.expect((game:cmd("Breeding.Start", { damId = dam, lotId = lot }))).toBe(true)
				local job = firstJob(game)
				local speed = Breeding.speed(game.state, game.sim.config)
				Stats.inc(game.state, "cows.sold", 5)
				game:fastForward(math.ceil(job.seconds / speed) + 10)
				T.expect(count(game.state.breeding.jobs)).toBe(0)
				T.expect(Stats.get(game.state, "cows.born")).toBe(1)
				T.expect(game.state.herd.cows[dam].lock).toBeNil()
				T.expect(Unlocks.has(game.state, "breed.kasumi_red")).toBe(true)
			end)

			T.it("sends the calf to the nursery when the pens are full, then ClaimCalf moves it", function()
				local game, ctx = newGame(4)
				local dam = addCow(game, ctx, "F", "grower")
				local lot = addLot(game, "lotN")
				T.expect((game:cmd("Breeding.Start", { damId = dam, lotId = lot }))).toBe(true)
				fillHerd(game, ctx)
				finishGestation(game)
				T.expect(count(game.state.breeding.nursery)).toBe(1)
				local nurseryId: string = ""
				for id in game.state.breeding.nursery do
					nurseryId = id
				end
				local okFull, codeFull = game:cmd("Breeding.ClaimCalf", { nurseryId = nurseryId })
				T.expect(okFull).toBe(false)
				T.expect(codeFull).toBe("Full")
				local _, codeNF = game:cmd("Breeding.ClaimCalf", { nurseryId = "nope" })
				T.expect(codeNF).toBe("NotFound")
				local victim: string = ""
				for id in game.state.herd.cows do
					if id ~= dam then
						victim = id
					end
				end
				Herd.removeCow(game.state, victim, "released", ctx)
				local ok, res = game:cmd("Breeding.ClaimCalf", { nurseryId = nurseryId })
				T.expect(ok).toBe(true)
				T.expect(game.state.herd.cows[res.cowId]).never.toBeNil()
				T.expect(count(game.state.breeding.nursery)).toBe(0)
			end)

			T.it("waits at full term when both pens and nursery are full", function()
				local game, ctx = newGame(6)
				local dam = addCow(game, ctx, "F", "grower")
				local lot = addLot(game, "lotW")
				game:cmd("Breeding.Start", { damId = dam, lotId = lot })
				fillHerd(game, ctx)
				local cap = game.sim.config.BreedingTuning.NURSERY_CAP
				for i = 1, cap do
					local id = "n_fill" .. i
					game.state.breeding.nursery[id] = {
						id = id, breedId = "mizuho_black", genes = uniform(20), sex = "F", gen = 1, stars = 1,
						sireName = "A", damName = "B", bornAt = 0,
					}
				end
				finishGestation(game)
				local job = firstJob(game)
				T.expect(job).never.toBeNil()
				T.expect(job.progress).toBe(1)
				T.expect(job.waiting).toBe(true)
				T.expect(game.state.herd.cows[dam].lock).toBe("pregnant")
				local okR = game:cmd("Breeding.ReleaseCalf", { nurseryId = "n_fill1" })
				T.expect(okR).toBe(true)
				game:advance(2)
				T.expect(firstJob(game)).toBeNil()
				T.expect(count(game.state.breeding.nursery)).toBe(cap)
			end)

			T.it("cancel refunds the straw use and frees the dam", function()
				local game, ctx = newGame()
				local dam = addCow(game, ctx, "F", "grower")
				local lot = addLot(game, "lotC", nil, nil, 1)
				local _, res = game:cmd("Breeding.Start", { damId = dam, lotId = lot })
				T.expect(game.state.breeding.straws[lot]).toBeNil()
				local ok = game:cmd("Breeding.Cancel", { jobId = res.jobId })
				T.expect(ok).toBe(true)
				T.expect(game.state.breeding.straws[lot]).never.toBeNil()
				T.expect(game.state.breeding.straws[lot].uses).toBe(1)
				T.expect(game.state.herd.cows[dam].lock).toBeNil()
				T.expect(count(game.state.breeding.jobs)).toBe(0)
				local again, code = game:cmd("Breeding.Cancel", { jobId = res.jobId })
				T.expect(again).toBe(false)
				T.expect(code).toBe("NotFound")
			end)

			T.it("cancel takes back the breeding.started count (a Start / Cancel loop counts nothing)", function()
				local game, ctx = newGame()
				local dam = addCow(game, ctx, "F", "grower")
				local lot = addLot(game, "lotS", nil, nil, 2)
				local before = Stats.get(game.state, "breeding.started")
				for _ = 1, 5 do
					local _, res = game:cmd("Breeding.Start", { damId = dam, lotId = lot })
					T.expect(Stats.get(game.state, "breeding.started")).toBe(before + 1)
					T.expect((game:cmd("Breeding.Cancel", { jobId = res.jobId }))).toBe(true)
				end
				T.expect(Stats.get(game.state, "breeding.started")).toBe(before)
				T.expect(Stats.getRun(game.state, "breeding.started")).toBe(0)
				T.expect(game.state.breeding.straws[lot].uses).toBe(2)
			end)

			T.it("cancel never grows a full straw bank: bought / reward uses pay out, own-sire uses refuse", function()
				local game, ctx = newGame()
				local TT = game.sim.config.BreedingTuning
				local damA = addCow(game, ctx, "F", "grower")
				local damB = addCow(game, ctx, "F", "grower")
				-- bought / reward use: the lot is used up, the bank fills to the cap, Cancel pays the use out
				local reward = addLot(game, "lotR", nil, nil, 1)
				local _, resR = game:cmd("Breeding.Start", { damId = damA, lotId = reward })
				T.expect(resR).never.toBeNil()
				for i = 1, TT.STRAW_LOT_CAP do
					addLot(game, "fill" .. i, nil, nil, 1)
				end
				local yen0 = game.state.wallet.yen
				local okR, out = game:cmd("Breeding.Cancel", { jobId = resR.jobId })
				T.expect(okR).toBe(true)
				local expected = math.floor(Breeding.strawPrice(game.sim.config, "mizuho_black", uniform(60), 1) * TT.OVERFLOW_REFUND_FRACTION)
				T.expect(out.refundYen).toBe(expected)
				T.expect(game.state.wallet.yen - yen0).toBe(expected)
				T.expect(game.state.breeding.straws[reward]).toBeNil()
				T.expect(count(game.state.breeding.straws)).toBe(TT.STRAW_LOT_CAP)
				T.expect(game.state.herd.cows[damA].lock).toBeNil()
				-- own-sire use: refused while the bank is full
				game.state.breeding.straws["fill1"] = nil
				local own = addLot(game, "lotO", nil, nil, 1)
				game.state.breeding.straws[own].source = "own"
				local _, resO = game:cmd("Breeding.Start", { damId = damB, lotId = own })
				T.expect(resO).never.toBeNil()
				addLot(game, "fill1", nil, nil, 1)
				local okO, code = game:cmd("Breeding.Cancel", { jobId = resO.jobId })
				T.expect(okO).toBe(false)
				T.expect(code).toBe("Full")
				T.expect(game.state.herd.cows[damB].lock).toBe("pregnant")
				game.state.breeding.straws["fill1"] = nil
				T.expect((game:cmd("Breeding.Cancel", { jobId = resO.jobId }))).toBe(true)
				T.expect(game.state.breeding.straws[own].source).toBe("own")
			end)
		end)

		T.describe("straws and catalogue", function()
			T.it("generates a catalogue of unlocked breeds with server-derived prices", function()
				local game = newGame(12)
				game:advance(2)
				local cat = game.state.breeding.catalogue
				T.expect(#cat).toBe(game.sim.config.BreedingTuning.CATALOGUE_SIZE)
				for _, offer in cat do
					T.expect(Unlocks.has(game.state, "breed." .. offer.breedId)).toBe(true)
					T.expect(offer.price).toBe(Breeding.strawPrice(game.sim.config, offer.breedId, offer.genes, offer.uses))
					T.expect(offer.stars).toBe(Genetics.stars(offer.genes))
				end
			end)

			T.it("BuyStraw charges the price, stores the lot and removes the offer", function()
				local game = newGame(13)
				game:advance(2)
				local offer = game.state.breeding.catalogue[1]
				local yen = game.state.wallet.yen
				local ok, res = game:cmd("Breeding.BuyStraw", { offerId = offer.id })
				T.expect(ok).toBe(true)
				T.expect(game.state.wallet.yen).toBe(yen - offer.price)
				local lot = game.state.breeding.straws[res.lotId]
				T.expect(lot.genes).toEqual(offer.genes)
				T.expect(lot.uses).toBe(offer.uses)
				T.expect(lot.source).toBe("catalogue")
				T.expect(#game.state.breeding.catalogue).toBe(game.sim.config.BreedingTuning.CATALOGUE_SIZE - 1)
				local _, code = game:cmd("Breeding.BuyStraw", { offerId = offer.id })
				T.expect(code).toBe("NotFound")
			end)

			T.it("BuyStraw refuses when broke or when the straw bank is full", function()
				local game = newGame(14)
				game:advance(2)
				local offer = game.state.breeding.catalogue[1]
				game.state.wallet.yen = 0
				local ok, code = game:cmd("Breeding.BuyStraw", { offerId = offer.id })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("InsufficientFunds")
				game:give(100000000)
				for i = 1, game.sim.config.BreedingTuning.STRAW_LOT_CAP do
					addLot(game, "capLot" .. i)
				end
				local ok2, code2 = game:cmd("Breeding.BuyStraw", { offerId = offer.id })
				T.expect(ok2).toBe(false)
				T.expect(code2).toBe("Full")
			end)

			T.it("RerollCatalogue charges the reroll cost and replaces every offer", function()
				local game = newGame(15)
				game:advance(2)
				local oldIds: { [string]: boolean } = {}
				for _, o in game.state.breeding.catalogue do
					oldIds[o.id] = true
				end
				local cost = Breeding.rerollCost(game.state, game.sim.config)
				local yen = game.state.wallet.yen
				local ok, res = game:cmd("Breeding.RerollCatalogue", {})
				T.expect(ok).toBe(true)
				T.expect(res.cost).toBe(cost)
				T.expect(game.state.wallet.yen).toBe(yen - cost)
				for _, o in game.state.breeding.catalogue do
					T.expect(oldIds[o.id]).toBeNil()
				end
				game.state.wallet.yen = 0
				local ok2, code2 = game:cmd("Breeding.RerollCatalogue", nil)
				T.expect(ok2).toBe(false)
				T.expect(code2).toBe("InsufficientFunds")
			end)

			T.it("RegisterSire retires a finished male into a multi-use lot", function()
				local game, ctx = newGame()
				local bull = addCow(game, ctx, "M", "finished", "hillside_brown", uniform(45))
				local ok, res = game:cmd("Breeding.RegisterSire", { cowId = bull })
				T.expect(ok).toBe(true)
				T.expect(Herd.getCow(game.state, bull)).toBeNil()
				local lot = game.state.breeding.straws[res.lotId]
				local tuning = game.sim.config.BreedingTuning
				T.expect(lot.source).toBe("own")
				T.expect(lot.breedId).toBe("hillside_brown")
				T.expect(lot.uses).toBe(tuning.OWN_SIRE_USES_BASE + tuning.OWN_SIRE_USES_PER_STAR * Genetics.stars(uniform(45)))
				local cow = addCow(game, ctx, "F", "finished")
				local _, c1 = game:cmd("Breeding.RegisterSire", { cowId = cow })
				T.expect(c1).toBe("Invalid")
				local young = addCow(game, ctx, "M", "grower")
				local _, c2 = game:cmd("Breeding.RegisterSire", { cowId = young })
				T.expect(c2).toBe("NotReady")
				local _, c3 = game:cmd("Breeding.RegisterSire", { cowId = "ghost" })
				T.expect(c3).toBe("NotFound")
			end)

			T.it("DiscardStraw frees a lot", function()
				local game = newGame()
				addLot(game, "lotX")
				T.expect((game:cmd("Breeding.DiscardStraw", { lotId = "lotX" }))).toBe(true)
				T.expect(game.state.breeding.straws.lotX).toBeNil()
				local _, code = game:cmd("Breeding.DiscardStraw", { lotId = "lotX" })
				T.expect(code).toBe("NotFound")
			end)

			T.it("Rewards.StrawGranted adds a reward lot, falls back on unknown breeds, refunds past the hard cap", function()
				local game, ctx = newGame()
				Breeding.onEvent(game.state, "Rewards.StrawGranted", { breedId = "kurogane", quality = 0.8 }, ctx)
				local found: any = nil
				for _, lot in game.state.breeding.straws do
					found = lot
				end
				T.expect(found.breedId).toBe("kurogane")
				T.expect(found.source).toBe("reward")
				T.expect(found.uses).toBe(game.sim.config.BreedingTuning.REWARD_STRAW_USES)
				Breeding.onEvent(game.state, "Rewards.StrawGranted", { breedId = "not_a_breed", quality = 0 / 0 }, ctx)
				Breeding.onEvent(game.state, "Rewards.StrawGranted", nil, ctx)
				T.expect(count(game.state.breeding.straws)).toBe(3)
				for i = 1, game.sim.config.BreedingTuning.STRAW_HARD_CAP do
					addLot(game, "hard" .. i)
				end
				local n = count(game.state.breeding.straws)
				local yen = game.state.wallet.yen
				Breeding.onEvent(game.state, "Rewards.StrawGranted", { breedId = "kurogane", quality = 1 }, ctx)
				T.expect(count(game.state.breeding.straws)).toBe(n)
				T.expect(game.state.wallet.yen).toBeGreaterThan(yen)
			end)
		end)

		T.describe("unlocks, determinism and persistence", function()
			T.it("grants tier 1 breeds at start and higher tiers when their requirement is met", function()
				local game = newGame()
				for _, id in { "mizuho_black", "hillside_brown", "riverbend_polled" } do
					T.expect(Unlocks.has(game.state, "breed." .. id)).toBe(true)
				end
				T.expect(Unlocks.has(game.state, "breed.kasumi_red")).toBe(false)
				Stats.inc(game.state, "cows.sold", 5)
				game:advance(2)
				T.expect(Unlocks.has(game.state, "breed.kasumi_red")).toBe(true)
			end)

			T.it("same seed and inputs give identical breeding state", function()
				local function run(): any
					local game, ctx = newGame(21)
					local dam = addCow(game, ctx, "F", "grower")
					addLot(game, "lotZ", "kasumi_red", uniform(55), 3)
					game:advance(3)
					local offer = game.state.breeding.catalogue[2]
					game:cmd("Breeding.BuyStraw", { offerId = offer.id })
					game:cmd("Breeding.Start", { damId = dam, lotId = "lotZ" })
					game:advance(400, 5)
					return { b = game.state.breeding, born = Stats.get(game.state, "cows.born") }
				end
				T.expect(run()).toEqual(run())
			end)

			T.it("init is idempotent and repairs a partial / corrupted slice", function()
				local game, ctx = newGame()
				local goodLot = {
					id = "keep", breedId = "kurogane", name = "Old", genes = uniform(66), stars = 4, uses = 2,
					gen = 1, source = "catalogue", acquiredAt = 5,
				}
				game.state.breeding = {
					straws = { keep = goodLot, junk = { breedId = 3 }, empty = { breedId = "kurogane", genes = uniform(1), uses = 0 } },
					jobs = { broken = { damId = 7 } },
				}
				Breeding.init(game.state, ctx)
				local b = game.state.breeding
				T.expect(b.straws.keep).never.toBeNil()
				T.expect(b.straws.keep.genes).toEqual(uniform(66))
				T.expect(b.straws.junk).toBeNil()
				T.expect(b.straws.empty).toBeNil()
				T.expect(count(b.jobs)).toBe(0)
				T.expect(type(b.catalogue)).toBe("table")
				T.expect(type(b.nursery)).toBe("table")
				local snapshot = deepCopy(b)
				Breeding.init(game.state, ctx)
				T.expect(game.state.breeding).toEqual(snapshot)
			end)

			T.it("init clears stray pregnant locks", function()
				local game, ctx = newGame()
				local dam = addCow(game, ctx, "F", "grower")
				Herd.setLock(game.state, dam, "pregnant")
				Breeding.init(game.state, ctx)
				T.expect(game.state.herd.cows[dam].lock).toBeNil()
			end)

			-- Round C (verifier (a)): nothing loaded is trusted beyond what the game itself can produce.
			T.it("loaded straws and nursery calves are clamped, re-starred and never duplicated", function()
				local game, ctx = newGame(41)
				local BT = game.sim.config.BreedingTuning
				addLot(game, "lotA", nil, { marbling = 1e308, growth = -40, frame = 50, temperament = 50, vitality = 50 }, 2)
				local a: any = game.state.breeding.straws.lotA
				a.stars = 5
				a.gen = 1e12
				a.source = "hax"
				a.name = string.rep("x", 500)
				-- the same lot stored a second time under another key
				game.state.breeding.straws.zz_copy = deepCopy(a)
				addLot(game, "lotUnknown", "no_such_breed")
				game.state.breeding.nursery.n1 = {
					id = "n1", breedId = "mizuho_black", genes = uniform(1e300), sex = "M", gen = -4, stars = 1,
					sireName = 7, damName = "D", bornAt = 0,
				}
				game.state.breeding.nursery.n_copy = deepCopy(game.state.breeding.nursery.n1)
				Breeding.init(game.state, ctx)
				local b = game.state.breeding
				T.expect(b.straws.zz_copy).toBeNil()
				T.expect(b.straws.lotUnknown).toBeNil()
				T.expect(a.genes.marbling).toBe(100)
				T.expect(a.genes.growth).toBe(0)
				T.expect(a.stars).toBe(Genetics.stars(a.genes, BT))
				T.expect(a.gen).toBeLessThanOrEqual(9999)
				T.expect(a.source).toBe("catalogue")
				T.expect(a.name).toBe("Sire")
				T.expect(b.nursery.n_copy).toBeNil()
				local calf = b.nursery.n1
				T.expect(calf.genes.marbling).toBe(100)
				T.expect(calf.stars).toBe(Genetics.stars(calf.genes, BT))
				T.expect(calf.gen).toBe(0)
				T.expect(calf.sireName).toBe("Sire")
			end)

			T.it("loaded catalogue offers are rebuilt: server price, uses in range, junk dropped", function()
				local game, ctx = newGame(42)
				local BT = game.sim.config.BreedingTuning
				local genes = uniform(55)
				game.state.breeding.catalogue = {
					{ id = "o1", breedId = "mizuho_black", name = "Taro", genes = genes, stars = 5, score = 99, uses = 1e9, price = -500 },
					{ id = "o1", breedId = "mizuho_black", name = "Dup", genes = genes, stars = 1, score = 1, uses = 1, price = 1 },
					{ id = "o2", breedId = "no_such_breed", name = "X", genes = genes, stars = 1, score = 1, uses = 1, price = 1 },
					"garbage",
				}
				Breeding.init(game.state, ctx)
				local cat = game.state.breeding.catalogue
				T.expect(#cat).toBe(1)
				local o = cat[1]
				T.expect(o.uses).toBe(BT.CATALOGUE_USES.max)
				T.expect(o.price).toBe(Breeding.strawPrice(game.sim.config, "mizuho_black", o.genes, o.uses))
				T.expect(o.stars).toBe(Genetics.stars(o.genes, BT))
				local yen = game.state.wallet.yen
				local ok, res = game:cmd("Breeding.BuyStraw", { offerId = "o1" })
				T.expect(ok).toBe(true)
				T.expect(res.price).toBeGreaterThan(0)
				T.expect(game.state.wallet.yen).toBe(yen - res.price)
			end)

			-- Round F (RT_Gates "a saved sire catalogue entry of a breed the ranch has not unlocked is not sold").
			T.it("a loaded catalogue entry of a locked breed is dropped and BuyStraw refuses locked breeds", function()
				local game = Helpers.newGame({ yen = 1e9 })
				game:unlock("sys.breeding")
				game:advance(2)
				T.expect(Unlocks.has(game.state, "breed.kasumi_red")).toBe(false)
				local save = game:copy()
				T.expect(#save.breeding.catalogue).toBeGreaterThan(1)
				local keptId = save.breeding.catalogue[2].id
				local tamperedId = save.breeding.catalogue[1].id
				save.breeding.catalogue[1].breedId = "kasumi_red"
				game.state = game.sim:prepare(save, game.now)
				game:events()
				for _, e in game.state.breeding.catalogue do
					T.expect(e.breedId).never.toBe("kasumi_red")
					T.expect(e.id).never.toBe(tamperedId)
				end
				local kept = false
				for _, e in game.state.breeding.catalogue do
					kept = kept or e.id == keptId
				end
				T.expect(kept).toBe(true)
				-- runtime defence: an entry slipped in after load is still refused, and nothing is charged
				local entry = deepCopy(game.state.breeding.catalogue[1])
				entry.id = "locked_entry"
				entry.breedId = "kasumi_red"
				table.insert(game.state.breeding.catalogue, entry)
				local yen = game.state.wallet.yen
				local ok, code = game:cmd("Breeding.BuyStraw", { offerId = "locked_entry" })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Locked")
				T.expect(game.state.wallet.yen).toBe(yen)
			end)

			T.it("a save written before round F keeps its unlocked catalogue and a newly earned line", function()
				local game = Helpers.newGame({ yen = 1e9 })
				game:unlock("sys.breeding")
				game:advance(2)
				local save = game:copy()
				local before = deepCopy(save.breeding.catalogue)
				-- the requirement of kasumi_red is met in the save but its flag was not granted yet (it is due at
				-- the next unlock check): a catalogue entry of that line must survive the load.
				Stats.inc(save, "cows.sold", 5)
				save.breeding.catalogue[1].breedId = "kasumi_red"
				game.state = game.sim:prepare(save, game.now)
				game:events()
				T.expect(Unlocks.has(game.state, "breed.kasumi_red")).toBe(true)
				local cat = game.state.breeding.catalogue
				T.expect(#cat).toBe(#before)
				T.expect(cat[1].breedId).toBe("kasumi_red")
				for i = 2, #before do
					T.expect(cat[i].id).toBe(before[i].id)
					T.expect(cat[i].genes).toEqual(before[i].genes)
				end
				local ok = game:cmd("Breeding.BuyStraw", { offerId = cat[1].id })
				T.expect(ok).toBe(true)
			end)

			T.it("a loaded pregnancy cannot be shortened, boosted, doubled or orphaned", function()
				local game, ctx = newGame(43)
				local BT = game.sim.config.BreedingTuning
				local dam = addCow(game, ctx, "F", "grower")
				addLot(game, "lotP", nil, nil, 3)
				local ok, res = game:cmd("Breeding.Start", { damId = dam, lotId = "lotP" })
				T.expect(ok).toBe(true)
				local b = game.state.breeding
				local job: any = b.jobs[res.jobId]
				local gestation = job.seconds
				job.seconds = 0.001
				job.bonus = 1e9
				job.mutationChance = 1
				job.damGenes = uniform(1e300)
				-- a second pregnancy of the same dam under another key, and one whose dam does not exist
				local copy = deepCopy(job)
				copy.id = "zz_twin"
				b.jobs.zz_twin = copy
				local ghost = deepCopy(job)
				ghost.id = "zz_ghost"
				ghost.damId = "c_missing"
				b.jobs.zz_ghost = ghost
				Breeding.init(game.state, ctx)
				T.expect(count(b.jobs)).toBe(1)
				T.expect(b.jobs[res.jobId]).never.toBeNil()
				T.expect(job.seconds).toBe(gestation)
				T.expect(job.bonus).toBeLessThanOrEqual(BT.JOB_BONUS_MAX)
				T.expect(job.mutationChance).toBeLessThanOrEqual(BT.MUTATION_MAX_CHANCE)
				T.expect(job.damGenes.marbling).toBe(100)
				T.expect(game.state.herd.cows[dam].lock).toBe("pregnant")
				-- a pregnancy whose dam lost its lock in the save is re-locked (the dam cannot be sold mid-gestation)
				Herd.setLock(game.state, dam, nil)
				Breeding.init(game.state, ctx)
				T.expect(game.state.herd.cows[dam].lock).toBe("pregnant")
				-- one dam, one calf
				local before = Stats.get(game.state, "cows.born")
				finishGestation(game)
				T.expect(Stats.get(game.state, "cows.born")).toBe(before + 1)
			end)

			T.it("onPrestige resets run data and keeps the straw bank", function()
				local game, ctx = newGame()
				local dam = addCow(game, ctx, "F", "grower")
				addLot(game, "bank", nil, nil, 3)
				game:advance(2)
				game:cmd("Breeding.Start", { damId = dam, lotId = "bank" })
				Breeding.onPrestige(game.state, ctx)
				local b = game.state.breeding
				T.expect(count(b.jobs)).toBe(0)
				T.expect(count(b.nursery)).toBe(0)
				T.expect(#b.catalogue).toBe(0)
				T.expect(b.straws.bank.uses).toBe(2)
			end)

			T.it("derive publishes slots, timers and per-job remaining time", function()
				local game, ctx = newGame()
				local dam = addCow(game, ctx, "F", "grower")
				addLot(game, "lotV")
				local _, res = game:cmd("Breeding.Start", { damId = dam, lotId = "lotV" })
				Breeding.derive(game.state, ctx)
				local d = game.state.derived.breeding
				T.expect(d.unlocked).toBe(true)
				T.expect(d.slotsUsed).toBe(1)
				T.expect(d.jobs[res.jobId].remaining).toBeGreaterThan(0)
				T.expect(d.rerollCost).toBeGreaterThanOrEqual(game.sim.config.BreedingTuning.REROLL_MIN_COST)
			end)
		end)
	end)
end
