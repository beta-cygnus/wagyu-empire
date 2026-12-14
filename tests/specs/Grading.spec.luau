--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Grading = require("../../src/shared/Core/Lib/Grading")
local Cattle = require("../../src/shared/Core/Lib/Cattle")
local Grades = require("../../src/shared/Config/Grades")

-- Deterministic stand-in for the kernel Rng (Park–Miller), so these specs depend only on the Types.Rng shape.
local function fakeRng(seed: number): any
	local s = (math.floor(seed) % 2147483646) + 1
	local rng: any = {}
	function rng:next(): number
		s = (s * 48271) % 2147483647
		return (s - 1) / 2147483646
	end
	function rng:range(a: number, b: number): number
		return a + (b - a) * self:next()
	end
	function rng:int(a: number, b: number): number
		return a + math.floor(self:next() * (b - a + 1))
	end
	function rng:chance(p: number): boolean
		return self:next() < p
	end
	function rng:normal(mean: number, sd: number): number
		local u1 = math.max(1e-12, self:next())
		local u2 = self:next()
		return mean + sd * math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2)
	end
	function rng:pick(list: { any }): any
		return list[self:int(1, #list)]
	end
	function rng:weighted(list: { any }, weightOf: (any) -> number): any
		local total = 0
		for _, v in list do
			total += weightOf(v)
		end
		local r = self:next() * total
		for _, v in list do
			r -= weightOf(v)
			if r < 0 then
				return v
			end
		end
		return list[#list]
	end
	return rng
end

-- An rng that fails the test if anything draws from it.
local function forbiddenRng(): any
	local rng: any = {}
	local function boom(): number
		error("rng must not be used")
	end
	rng.next = boom
	rng.range = boom
	rng.int = boom
	rng.chance = boom
	rng.normal = boom
	rng.pick = boom
	rng.weighted = boom
	return rng
end

local function makeCtx(game: any, rng: any?): any
	return {
		now = game.now,
		dt = 0,
		offline = false,
		server = true,
		rng = rng or fakeRng(7),
		config = game.sim.config,
		emit = function(_name: string, _payload: any?) end,
	}
end

type CowOpts = {
	marbling: number?,
	health: number?,
	calm: number?,
	stress: number?,
	fat: number?,
	frame: number?,
	temperament: number?,
	ageRatio: number?,
	weightRatio: number?,
	stage: string?,
	stars: number?,
}

-- A cow built through the real Cattle.newCow, then set to exact grading inputs.
local function makeCow(game: any, o: CowOpts): any
	local config = game.sim.config
	local breedId = config.Breeds.list[1].id
	local genes = {
		marbling = 50,
		growth = 50,
		frame = o.frame or 50,
		temperament = o.temperament or 50,
		vitality = 50,
	}
	local cow: any = Cattle.newCow({ id = "gt1", name = "Hanako", breedId = breedId, sex = "F", genes = genes }, config)
	cow.stars = o.stars or 1
	cow.stage = o.stage or "finished"
	cow.marbling = o.marbling or 50
	cow.health = o.health or 90
	cow.calm = o.calm or 90
	cow.stress = o.stress or 0
	cow.fat = o.fat or 90
	cow.age = Grading.idealAge(cow.stars, game.state) * (o.ageRatio or 1.2)
	cow.weight = Cattle.targetWeight(cow, config) * (o.weightRatio or 1.02)
	return cow
end

local PERFECT: CowOpts = {
	marbling = 100,
	health = 100,
	calm = 100,
	stress = 0,
	fat = 100,
	frame = 100,
	temperament = 100,
	ageRatio = 1.3,
	weightRatio = 1.02,
}

local function contains(s: string, needle: string): boolean
	return string.find(s, needle, 1, true) ~= nil
end

return function(T: TestKit.T)
	T.describe("Grading.bmsValue / scoreFromPoints", function()
		T.it("maps marbling onto the BMS ladder", function()
			T.expect(Grading.bmsValue(0)).toBe(1)
			T.expect(math.floor(Grading.bmsValue(5.9))).toBe(1)
			T.expect(math.floor(Grading.bmsValue(6))).toBe(2)
			T.expect(math.floor(Grading.bmsValue(52))).toBe(8)
			T.expect(math.floor(Grading.bmsValue(90.9))).toBe(11)
			T.expect(math.floor(Grading.bmsValue(91))).toBe(12)
			T.expect(Grading.bmsValue(100)).toBeLessThan(13)
			T.expect(Grading.bmsValue(48)).toBeCloseTo(7.5, 1e-6)
		end)

		T.it("is monotonic in marbling", function()
			local prev = 0
			for m = 0, 100 do
				local v = Grading.bmsValue(m)
				T.expect(v).toBeGreaterThanOrEqual(prev)
				prev = v
			end
		end)

		T.it("clamps hostile marbling values", function()
			T.expect(Grading.bmsValue(-50)).toBe(1)
			T.expect(Grading.bmsValue(0 / 0)).toBe(1)
			T.expect(math.floor(Grading.bmsValue(1e9))).toBe(12)
		end)

		T.it("turns points into scores 1..5 at the configured thresholds", function()
			T.expect(Grading.scoreFromPoints(0)).toBe(1)
			T.expect(Grading.scoreFromPoints(24.9)).toBe(1)
			T.expect(Grading.scoreFromPoints(25)).toBe(2)
			T.expect(Grading.scoreFromPoints(45)).toBe(3)
			T.expect(Grading.scoreFromPoints(65)).toBe(4)
			T.expect(Grading.scoreFromPoints(81.9)).toBe(4)
			T.expect(Grading.scoreFromPoints(82)).toBe(5)
			T.expect(Grading.scoreFromPoints(100)).toBe(5)
		end)

		T.it("uses the real BMS -> marbling-score mapping", function()
			local expected = { 1, 2, 3, 3, 4, 4, 4, 5, 5, 5, 5, 5 }
			for bms = 1, 12 do
				T.expect(Grades.BMS[bms].score).toBe(expected[bms])
			end
		end)
	end)

	T.describe("Grading.windowPoints", function()
		T.it("is low when young, full inside the window and declines when held too long", function()
			T.expect(Grading.windowPoints(0.2)).toBe(Grades.FIRMNESS.EARLY_POINTS)
			T.expect(Grading.windowPoints(1.0)).toBe(100)
			T.expect(Grading.windowPoints(1.9)).toBe(100)
			T.expect(Grading.windowPoints(3.0)).toBeLessThan(100)
			T.expect(Grading.windowPoints(10)).toBe(Grades.FIRMNESS.LATE_POINTS)
			T.expect(Grading.windowPoints(0.5)).toBeGreaterThan(Grades.FIRMNESS.EARLY_POINTS)
			T.expect(Grading.windowPoints(0.5)).toBeLessThan(100)
		end)

		T.it("does not penalise the fastest growers (G1: best genes and feed finish at about 0.72 x ideal age)", function()
			T.expect(Grading.windowPoints(0.72)).toBe(100)
			T.expect(Grading.windowPoints(Grades.FIRMNESS.WINDOW_START)).toBe(100)
			T.expect(Grading.windowPoints(0.6)).toBeLessThan(100)
		end)
	end)

	T.describe("Grading.evaluate", function()
		T.it("grades a perfectly raised animal A5 BMS 12", function()
			local game = Helpers.newGame({ seed = 11 })
			local cow = makeCow(game, PERFECT)
			local g = Grading.evaluate(cow, game.state, makeCtx(game))
			T.expect(g.bms).toBe(12)
			T.expect(g.quality).toBe(5)
			T.expect(g.yield).toBe("A")
			T.expect(g.label).toBe("A5")
			T.expect(g.scores).toEqual({ marbling = 5, color = 5, firmness = 5, fat = 5 })
			T.expect(g.carcassKg).toBeGreaterThan(0)
		end)

		T.it("sets quality to the lowest sub-score", function()
			local game = Helpers.newGame({ seed = 11 })
			local o = table.clone(PERFECT)
			o.fat = 30 -- fat points 30 -> score 2
			local g = Grading.evaluate(makeCow(game, o), game.state, makeCtx(game))
			T.expect(g.scores.fat).toBe(2)
			T.expect(g.quality).toBe(2)
			T.expect(g.limiting).toBe("fat")
			T.expect(g.label).toBe("A2")
			T.expect(g.bmsCapped).toBe(true)
		end)

		T.it("stress at sale lowers colour", function()
			local game = Helpers.newGame({ seed = 11 })
			local calm = Grading.evaluate(makeCow(game, { health = 85, calm = 85, stress = 0 }), game.state, makeCtx(game))
			local o: CowOpts = { health = 85, calm = 85, stress = 90 }
			local stressed = Grading.evaluate(makeCow(game, o), game.state, makeCtx(game))
			T.expect(stressed.points.color).toBeLessThan(calm.points.color)
			T.expect(stressed.scores.color).toBeLessThan(calm.scores.color)
		end)

		T.it("punishes selling young and holding far too long on firmness", function()
			local game = Helpers.newGame({ seed = 11 })
			local ctx = makeCtx(game)
			local young = Grading.evaluate(makeCow(game, { ageRatio = 0.3 }), game.state, ctx)
			local prime = Grading.evaluate(makeCow(game, { ageRatio = 1.3 }), game.state, ctx)
			local old = Grading.evaluate(makeCow(game, { ageRatio = 6 }), game.state, ctx)
			T.expect(young.scores.firmness).toBe(1)
			T.expect(prime.scores.firmness).toBeGreaterThan(old.scores.firmness)
			T.expect(old.scores.firmness).toBeGreaterThan(young.scores.firmness)
		end)

		T.it("rewards frame and temperament genes on firmness", function()
			local game = Helpers.newGame({ seed = 11 })
			local ctx = makeCtx(game)
			local weak = Grading.evaluate(makeCow(game, { frame = 0, temperament = 0 }), game.state, ctx)
			local strong = Grading.evaluate(makeCow(game, { frame = 100, temperament = 100 }), game.state, ctx)
			T.expect(strong.points.firmness).toBeGreaterThan(weak.points.firmness)
		end)

		T.it("derives yield A/B/C from frame and finish weight", function()
			local game = Helpers.newGame({ seed = 11 })
			local ctx = makeCtx(game)
			local a = Grading.evaluate(makeCow(game, { frame = 100, weightRatio = 1.0 }), game.state, ctx)
			local b = Grading.evaluate(makeCow(game, { frame = 50, weightRatio = 1.0 }), game.state, ctx)
			local c = Grading.evaluate(makeCow(game, { frame = 0, weightRatio = 0.8 }), game.state, ctx)
			local over = Grading.evaluate(makeCow(game, { frame = 50, weightRatio = 1.4 }), game.state, ctx)
			T.expect(a.yield).toBe("A")
			T.expect(b.yield).toBe("B")
			T.expect(c.yield).toBe("C")
			T.expect(over.yieldPct).toBeLessThan(b.yieldPct)
		end)

		T.it("derives carcass weight from live weight", function()
			local game = Helpers.newGame({ seed = 11 })
			local cow = makeCow(game, {})
			local g = Grading.evaluate(cow, game.state, makeCtx(game))
			T.expect(g.carcassKg).toBeGreaterThan(cow.weight * Grades.YIELD.DRESSING_MIN - 0.1)
			T.expect(g.carcassKg).toBeLessThan(cow.weight * Grades.YIELD.DRESSING_MAX + 0.1)
		end)

		T.it("an unfinished animal grades no better on firmness than a finished one", function()
			local game = Helpers.newGame({ seed = 11 })
			local ctx = makeCtx(game)
			local finished = Grading.evaluate(makeCow(game, { stage = "finished" }), game.state, ctx)
			local grower = Grading.evaluate(makeCow(game, { stage = "grower" }), game.state, ctx)
			T.expect(grower.points.firmness).toBeLessThanOrEqual(finished.points.firmness)
		end)

		T.it("always lands inside the estimated BMS window", function()
			local game = Helpers.newGame({ seed = 11 })
			for m = 0, 100, 3 do
				local cow = makeCow(game, { marbling = m })
				local est = Grading.estimate(cow, game.state, makeCtx(game, forbiddenRng()))
				for seed = 1, 25 do
					local g = Grading.evaluate(cow, game.state, makeCtx(game, fakeRng(seed * 31 + m)))
					T.expect(g.bms).toBeGreaterThanOrEqual(est.bmsMin)
					T.expect(g.bms).toBeLessThanOrEqual(est.bmsMax)
				end
			end
		end)

		T.it("works without an rng (central BMS)", function()
			local game = Helpers.newGame({ seed = 11 })
			local cow = makeCow(game, { marbling = 60 })
			local ctx = makeCtx(game)
			ctx.rng = nil
			local g = Grading.evaluate(cow, game.state, ctx)
			local est = Grading.estimate(cow, game.state, ctx)
			T.expect(g.bms).toBe(est.grade.bms)
		end)

		T.it("is deterministic for the same rng seed", function()
			local game = Helpers.newGame({ seed = 11 })
			local cow = makeCow(game, { marbling = 57 })
			local a = Grading.evaluate(cow, game.state, makeCtx(game, fakeRng(99)))
			local b = Grading.evaluate(cow, game.state, makeCtx(game, fakeRng(99)))
			T.expect(a).toEqual(b)
		end)
	end)

	T.describe("Grading.estimate", function()
		T.it("never draws from the rng and is repeatable", function()
			local game = Helpers.newGame({ seed = 11 })
			local cow = makeCow(game, { marbling = 47 })
			local ctx = makeCtx(game, forbiddenRng())
			local a = Grading.estimate(cow, game.state, ctx)
			local b = Grading.estimate(cow, game.state, ctx)
			T.expect(a).toEqual(b)
			T.expect(a.bmsMin).toBeLessThanOrEqual(a.bmsMax)
			T.expect(a.grade.bms).toBeGreaterThanOrEqual(a.bmsMin)
			T.expect(a.grade.bms).toBeLessThanOrEqual(a.bmsMax)
			T.expect(a.label).toBe(a.grade.label)
			T.expect(a.qualityMin).toBeLessThanOrEqual(a.qualityMax)
		end)

		T.it("does not mutate the cow", function()
			local game = Helpers.newGame({ seed = 11 })
			local cow = makeCow(game, { marbling = 47 })
			local before = table.clone(cow)
			Grading.estimate(cow, game.state, makeCtx(game))
			Grading.evaluate(cow, game.state, makeCtx(game))
			T.expect(cow).toEqual(before)
		end)
	end)

	T.describe("Grading.explain", function()
		T.it("leads with the grade and names the limiting sub-score", function()
			local game = Helpers.newGame({ seed = 11 })
			local o = table.clone(PERFECT)
			o.ageRatio = 0.6
			local g = Grading.evaluate(makeCow(game, o), game.state, makeCtx(game))
			local ex = Grading.explain(g)
			T.expect(g.limiting).toBe("firmness")
			T.expect(contains(ex.reasons[1], g.label)).toBe(true)
			T.expect(contains(ex.reasons[1], "Firmness")).toBe(true)
			T.expect(contains(ex.bestImprovement, "ideal finishing age")).toBe(true)
			-- headline + 4 sub-scores + yield (+ optional premium note)
			T.expect(#ex.reasons).toBeGreaterThanOrEqual(6)
		end)

		T.it("lists sub-scores worst first", function()
			local game = Helpers.newGame({ seed = 11 })
			local g = Grading.evaluate(makeCow(game, { fat = 30, health = 70, calm = 70 }), game.state, makeCtx(game))
			local ex = Grading.explain(g)
			T.expect(contains(ex.reasons[2], "Fat Quality")).toBe(true)
		end)

		T.it("celebrates a perfect animal", function()
			local game = Helpers.newGame({ seed = 11 })
			local g = Grading.evaluate(makeCow(game, PERFECT), game.state, makeCtx(game))
			local ex = Grading.explain(g)
			T.expect(contains(ex.reasons[1], "perfect")).toBe(true)
			T.expect(contains(ex.bestImprovement, "perfect A5 BMS 12")).toBe(true)
		end)

		T.it("asks for more marbling once quality is 5 but BMS is below 12", function()
			local ex = Grading.explain({
				bms = 9,
				quality = 5,
				yield = "A",
				label = "A5",
				carcassKg = 300,
				yieldPct = 73,
				scores = { marbling = 5, color = 5, firmness = 5, fat = 5 },
			} :: any)
			T.expect(contains(ex.bestImprovement, "BMS 9")).toBe(true)
		end)

		T.it("copes with a frame-minimum GradeResult (no G3 extras)", function()
			local ex = Grading.explain({
				bms = 3,
				quality = 2,
				yield = "C",
				label = "C2",
				carcassKg = 180,
				yieldPct = 66,
				scores = { marbling = 3, color = 2, firmness = 4, fat = 3 },
			} :: any)
			T.expect(contains(ex.reasons[1], "Colour")).toBe(true)
			T.expect(#ex.bestImprovement).toBeGreaterThan(0)
		end)
	end)
end
