--!strict
-- Genetics lib + Breeds / BreedingTuning config validation (pure; no kernel state needed).
local TestKit = require("../TestKit")
local Genetics = require("../../src/shared/Core/Lib/Genetics")
local Breeds = require("../../src/shared/Config/Breeds")
local BreedingTuning = require("../../src/shared/Config/BreedingTuning")
local ReputationTiers = require("../../src/shared/Config/ReputationTiers")

-- Small deterministic Rng with the Types.Rng shape (Park-Miller), so this spec is independent of Core/Rng.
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
	function rng:pick(list: { any }): any
		return list[self:int(1, #list)]
	end
	return rng
end

-- Rng whose next() always returns a fixed value (for exact boundary checks).
local function fixedRng(v: number, chanceResult: boolean?): any
	local rng: any = {}
	function rng:next(): number
		return v
	end
	function rng:int(a: number, _b: number): number
		return a
	end
	function rng:chance(_p: number): boolean
		return chanceResult == true
	end
	return rng
end

local function genes(m: number, g: number, f: number, t: number, v: number): any
	return { marbling = m, growth = g, frame = f, temperament = t, vitality = v }
end

local function uniform(x: number): any
	return genes(x, x, x, x, x)
end

local TRAITS = { "marbling", "growth", "frame", "temperament", "vitality" }

return function(T: TestKit.T)
	T.describe("Genetics", function()
		T.it("exposes the five traits in contract order", function()
			T.expect(Genetics.TRAITS).toEqual(TRAITS)
		end)

		T.describe("random", function()
			T.it("stays inside every breed range as integers, for all breeds and qualities", function()
				local rng = makeRng(11)
				for _, breed in Breeds.list do
					for _, q in { 0, 0.25, 0.5, 0.75, 1 } do
						for _ = 1, 20 do
							local g: any = Genetics.random(breed, q, rng)
							for _, trait in TRAITS do
								local r = breed.ranges[trait]
								T.expect(g[trait] >= r.min and g[trait] <= r.max).toBe(true)
								T.expect(g[trait] == math.floor(g[trait])).toBe(true)
							end
						end
					end
				end
			end)

			T.it("quality shifts the draw window upward", function()
				local breed = Breeds.byId.kurogane
				local function avg(q: number): number
					local rng = makeRng(5)
					local total = 0
					for _ = 1, 200 do
						total += Genetics.score(Genetics.random(breed, q, rng))
					end
					return total / 200
				end
				T.expect(avg(1)).toBeGreaterThan(avg(0.5))
				T.expect(avg(0.5)).toBeGreaterThan(avg(0))
			end)

			T.it("quality 0 draws from the bottom and quality 1 from the top of the range", function()
				local breed = Breeds.byId.mizuho_black
				local low: any = Genetics.random(breed, 0, fixedRng(0))
				local high: any = Genetics.random(breed, 1, fixedRng(0.999999))
				for _, trait in TRAITS do
					T.expect(low[trait]).toBe(breed.ranges[trait].min)
					T.expect(high[trait]).toBe(breed.ranges[trait].max)
				end
			end)

			T.it("tolerates hostile breed and quality values", function()
				local rng = makeRng(3)
				local g = Genetics.random(nil, 0 / 0, rng)
				T.expect(Genetics.isGenes(g)).toBe(true)
				local g2 = Genetics.random({ ranges = { marbling = { min = 90, max = 10 } } }, 1e9, rng)
				T.expect(Genetics.isGenes(g2)).toBe(true)
				T.expect((g2 :: any).marbling).toBe(90)
			end)

			T.it("is deterministic for the same seed", function()
				local a = Genetics.random(Breeds.byId.kinsei_imperial, 0.6, makeRng(42))
				local b = Genetics.random(Breeds.byId.kinsei_imperial, 0.6, makeRng(42))
				T.expect(a).toEqual(b)
			end)
		end)

		T.describe("combine", function()
			T.it("lands inside offspringRanges when no mutation can happen", function()
				local rng = makeRng(7)
				local dam = genes(40, 55, 30, 70, 20)
				local sire = genes(80, 35, 60, 50, 90)
				for _, bonus in { 0, 0.5, 2 } do
					local opts = { mutationChance = 0, bonus = bonus }
					local ranges = Genetics.offspringRanges(dam, sire, opts)
					for _ = 1, 300 do
						local child: any, mutated = Genetics.combine(dam, sire, opts, rng)
						T.expect(mutated).toBeNil()
						for _, trait in TRAITS do
							T.expect(child[trait]).toBeGreaterThanOrEqual(ranges[trait].min)
							T.expect(child[trait]).toBeLessThanOrEqual(ranges[trait].max)
						end
					end
				end
			end)

			T.it("hits both range ends exactly at the extremes of the noise draw", function()
				local dam, sire = uniform(40), uniform(60)
				local opts = { mutationChance = 0, bonus = 0 }
				local ranges: any = Genetics.offspringRanges(dam, sire, opts)
				local lo: any = Genetics.combine(dam, sire, opts, fixedRng(0))
				local hi: any = Genetics.combine(dam, sire, opts, fixedRng(0.9999999))
				T.expect(lo.marbling).toBe(ranges.marbling.min)
				T.expect(hi.marbling).toBe(ranges.marbling.max)
				T.expect(ranges.marbling.min).toBe(40)
				T.expect(ranges.marbling.max).toBe(60)
			end)

			T.it("gene bonus narrows the noise and lifts the centre", function()
				local dam, sire = uniform(50), uniform(50)
				local r0: any = Genetics.offspringRanges(dam, sire, { mutationChance = 0, bonus = 0 })
				local r1: any = Genetics.offspringRanges(dam, sire, { mutationChance = 0, bonus = 1 })
				T.expect(r1.marbling.max - r1.marbling.min).toBeLessThan(r0.marbling.max - r0.marbling.min)
				T.expect(r1.marbling.min).toBeGreaterThan(r0.marbling.min)
				local half, lift = Genetics.noise(1000)
				T.expect(half).toBe(BreedingTuning.NOISE_MIN_HALF_WIDTH)
				T.expect(lift).toBe(BreedingTuning.MAX_LIFT)
				local h0, l0 = Genetics.noise(-5)
				T.expect(h0).toBe(BreedingTuning.NOISE_HALF_WIDTH)
				T.expect(l0).toBe(0)
			end)

			T.it("gene bonus is measured in gene points (a +3 boost lifts the centre by 3)", function()
				local half3, lift3 = Genetics.noise(3)
				T.expect(lift3).toBeCloseTo(3 * BreedingTuning.LIFT_PER_BONUS, 1e-9)
				T.expect(lift3).toBeLessThan(BreedingTuning.MAX_LIFT)
				local s = BreedingTuning.NOISE_BONUS_SCALE
				T.expect(half3).toBeCloseTo(BreedingTuning.NOISE_HALF_WIDTH * s / (s + 3), 1e-9)
				-- Small contributions (collection: 0.2 per breed) still move the needle a little.
				local halfSmall, liftSmall = Genetics.noise(0.2)
				T.expect(halfSmall).toBeLessThan(BreedingTuning.NOISE_HALF_WIDTH)
				T.expect(liftSmall).toBeGreaterThan(0)
				-- Monotonic: more bonus never widens the noise or lowers the lift.
				local prevHalf, prevLift = Genetics.noise(0)
				for b = 1, 20 do
					local h, l = Genetics.noise(b)
					T.expect(h).toBeLessThanOrEqual(prevHalf)
					T.expect(l).toBeGreaterThanOrEqual(prevLift)
					prevHalf, prevLift = h, l
				end
			end)

			T.it("clamps to 0..100 for extreme parents", function()
				local rng = makeRng(9)
				for _ = 1, 100 do
					local hi: any = Genetics.combine(uniform(100), uniform(100), { mutationChance = 1, bonus = 5 }, rng)
					local lo: any = Genetics.combine(uniform(0), uniform(0), { mutationChance = 0, bonus = 0 }, rng)
					for _, trait in TRAITS do
						T.expect(hi[trait]).toBeLessThanOrEqual(100)
						T.expect(lo[trait]).toBeGreaterThanOrEqual(0)
					end
				end
			end)

			T.it("a guaranteed mutation raises exactly one trait by the configured amount", function()
				local dam, sire = uniform(50), uniform(50)
				local base: any = Genetics.combine(dam, sire, { mutationChance = 0, bonus = 0 }, fixedRng(0.5))
				local child: any, mutated = Genetics.combine(dam, sire, { mutationChance = 1, bonus = 0 }, fixedRng(0.5, true))
				T.expect(mutated).toBe("marbling") -- fixedRng:int returns the lower bound => first eligible trait
				T.expect(child.marbling - base.marbling).toBe(BreedingTuning.MUTATION_MIN)
				for _, trait in TRAITS do
					if trait ~= "marbling" then
						T.expect(child[trait]).toBe(base[trait])
					end
				end
			end)

			T.it("mutations never lower a trait and skip traits already at 100", function()
				local rng = makeRng(21)
				local dam = genes(100, 100, 100, 100, 40)
				for _ = 1, 50 do
					local child: any, mutated = Genetics.combine(dam, dam, { mutationChance = 1, bonus = 6 }, rng)
					if child.marbling == 100 and child.growth == 100 and child.frame == 100 and child.temperament == 100 then
						T.expect(mutated == nil or mutated == "vitality").toBe(true)
					end
					T.expect(child.vitality).toBeGreaterThanOrEqual(40 - BreedingTuning.NOISE_HALF_WIDTH)
				end
			end)

			T.it("clamps the mutation chance and survives hostile opts", function()
				T.expect(Genetics.clampChance(5)).toBe(BreedingTuning.MUTATION_MAX_CHANCE)
				T.expect(Genetics.clampChance(-1)).toBe(0)
				T.expect(Genetics.clampChance(0 / 0)).toBe(0)
				local child = Genetics.combine({} :: any, nil :: any, nil :: any, makeRng(1))
				T.expect(Genetics.isGenes(child)).toBe(true)
			end)

			T.it("mutation frequency matches the chance", function()
				local rng = makeRng(99)
				local hits = 0
				for _ = 1, 2000 do
					local _, mutated = Genetics.combine(uniform(50), uniform(50), { mutationChance = 0.25, bonus = 0 }, rng)
					if mutated then
						hits += 1
					end
				end
				T.expect(hits).toBeGreaterThan(400)
				T.expect(hits).toBeLessThan(600)
			end)

			T.it("is deterministic for the same seed", function()
				local opts = { mutationChance = 0.3, bonus = 0.4 }
				local a, ma = Genetics.combine(genes(10, 20, 30, 40, 50), uniform(70), opts, makeRng(8))
				local b, mb = Genetics.combine(genes(10, 20, 30, 40, 50), uniform(70), opts, makeRng(8))
				T.expect(a).toEqual(b)
				T.expect(ma).toBe(mb)
			end)
		end)

		T.describe("score and stars", function()
			T.it("scores the extremes 0 and 100", function()
				T.expect(Genetics.score(uniform(0))).toBe(0)
				T.expect(Genetics.score(uniform(100))).toBe(100)
				T.expect(Genetics.score(uniform(50))).toBe(50)
			end)

			T.it("weights marbling the most", function()
				local m = Genetics.score(genes(80, 40, 40, 40, 40))
				local g = Genetics.score(genes(40, 80, 40, 40, 40))
				T.expect(m).toBeGreaterThan(g)
			end)

			T.it("maps scores to stars through the configured thresholds", function()
				T.expect(Genetics.starsForScore(0)).toBe(1)
				T.expect(Genetics.starsForScore(29.9)).toBe(1)
				T.expect(Genetics.starsForScore(30)).toBe(2)
				T.expect(Genetics.starsForScore(45)).toBe(3)
				T.expect(Genetics.starsForScore(60)).toBe(4)
				T.expect(Genetics.starsForScore(75)).toBe(5)
				T.expect(Genetics.starsForScore(100)).toBe(5)
				T.expect(Genetics.stars(uniform(0))).toBe(1)
				T.expect(Genetics.stars(uniform(100))).toBe(5)
			end)

			T.it("honours a tuning override", function()
				local t = table.clone(BreedingTuning) :: any
				t.STAR_THRESHOLDS = { 10, 20, 30, 40 }
				T.expect(Genetics.stars(uniform(35), t)).toBe(4)
			end)

			T.it("never throws on hostile genes", function()
				T.expect(Genetics.score(nil :: any)).toBe(0)
				T.expect(Genetics.score({ marbling = 0 / 0, growth = math.huge } :: any)).toBe(0)
				T.expect(Genetics.stars("x" :: any)).toBe(1)
				T.expect(Genetics.isGenes({ marbling = 1 })).toBe(false)
				T.expect(Genetics.sanitize({ marbling = 150.6, growth = -3, frame = 0 / 0 })).toEqual(genes(100, 0, 0, 0, 0))
			end)
		end)

		T.describe("preview", function()
			T.it("reports ranges, odds and star bounds consistent with combine", function()
				local dam, sire = genes(60, 50, 55, 45, 50), genes(70, 60, 65, 55, 60)
				local opts = { mutationChance = 0.1, bonus = 0 }
				local p = Genetics.preview(dam, sire, opts)
				T.expect(p.ranges).toEqual(Genetics.offspringRanges(dam, sire, opts))
				T.expect(p.mutationChance).toBe(0.1)
				T.expect(p.mutationMin).toBe(BreedingTuning.MUTATION_MIN)
				T.expect(p.mutationMax).toBe(BreedingTuning.MUTATION_MAX)
				T.expect(p.scoreMin).toBeLessThanOrEqual(p.scoreMax)
				T.expect(p.starsMin).toBeLessThanOrEqual(p.starsMax)
				T.expect(p.starsMax).toBeLessThanOrEqual(p.starsMaxMutated)
				local rng = makeRng(17)
				for _ = 1, 200 do
					local child = Genetics.combine(dam, sire, opts, rng)
					local s = Genetics.stars(child)
					T.expect(s >= p.starsMin and s <= p.starsMaxMutated).toBe(true)
				end
			end)

			T.it("reports no mutation upside when the chance is zero", function()
				local p = Genetics.preview(uniform(50), uniform(50), { mutationChance = 0, bonus = 0 })
				T.expect(p.starsMaxMutated).toBe(p.starsMax)
			end)
		end)
	end)

	T.describe("Breeds config", function()
		local coats = { black = true, brown = true, red = true, white = true, silver = true, gold = true }
		local horns = { none = true, nub = true, short = true, long = true }

		T.it("ships at least twelve bloodlines over five tiers with unique ids", function()
			T.expect(#Breeds.list).toBeGreaterThanOrEqual(12)
			local seen: { [string]: boolean } = {}
			local tiers: { [number]: number } = {}
			for _, b in Breeds.list do
				T.expect(seen[b.id]).toBeNil()
				seen[b.id] = true
				T.expect(string.match(b.id, "^[%w_]+$")).toBe(b.id)
				T.expect(Breeds.byId[b.id]).toBe(b)
				tiers[b.tier] = (tiers[b.tier] or 0) + 1
			end
			for tier = 1, 5 do
				T.expect(tiers[tier] or 0).toBeGreaterThanOrEqual(2)
			end
		end)

		T.it("every breed is well formed", function()
			for _, b in Breeds.list do
				T.expect(type(b.name) == "string" and #b.name > 0).toBe(true)
				T.expect(type(b.desc) == "string" and #b.desc > 20).toBe(true)
				T.expect(type(b.icon) == "string" and #b.icon > 0).toBe(true)
				T.expect(coats[b.coat]).toBe(true)
				T.expect(horns[b.horns]).toBe(true)
				T.expect(horns[b.look.horns]).toBe(true)
				T.expect(string.match(b.look.coat, "^#%x%x%x%x%x%x$")).toBe(b.look.coat)
				T.expect(string.match(b.look.accent, "^#%x%x%x%x%x%x$")).toBe(b.look.accent)
				T.expect(b.priceMult).toBeGreaterThan(0)
				-- sizeMult (read by G1 Cattle.targetWeight) is optional but every shipped breed sets a sane one.
				T.expect(type(b.sizeMult)).toBe("number")
				T.expect(b.sizeMult :: number).toBeGreaterThanOrEqual(0.9)
				T.expect(b.sizeMult :: number).toBeLessThanOrEqual(1.2)
				T.expect(b.signature ~= b.weakness).toBe(true)
				T.expect(table.find(TRAITS, b.signature) ~= nil).toBe(true)
				T.expect(table.find(TRAITS, b.weakness) ~= nil).toBe(true)
				for _, trait in TRAITS do
					local r = b.ranges[trait]
					T.expect(r).never.toBeNil()
					T.expect(r.min >= 0 and r.max <= 100 and r.min < r.max).toBe(true)
				end
				T.expect(b.ranges[b.signature].max).toBeGreaterThan(b.ranges[b.weakness].max)
			end
		end)

		T.it("tier 1 lines need no unlock and higher tiers all have one", function()
			for _, b in Breeds.list do
				if b.tier == 1 then
					T.expect(b.unlock).toBeNil()
				else
					T.expect(b.unlock).never.toBeNil()
				end
			end
		end)

		T.it("a mid-range animal's stars track its tier", function()
			for _, b in Breeds.list do
				local mid: any = {}
				for _, trait in TRAITS do
					mid[trait] = (b.ranges[trait].min + b.ranges[trait].max) / 2
				end
				local s = Genetics.stars(mid)
				T.expect(math.abs(s - b.tier)).toBeLessThanOrEqual(1)
			end
		end)

		T.it("price multipliers rise with tier on average", function()
			local sum: { [number]: number }, n: { [number]: number } = {}, {}
			for _, b in Breeds.list do
				sum[b.tier] = (sum[b.tier] or 0) + b.priceMult
				n[b.tier] = (n[b.tier] or 0) + 1
			end
			for tier = 2, 5 do
				T.expect(sum[tier] / n[tier]).toBeGreaterThan(sum[tier - 1] / n[tier - 1])
			end
		end)
	end)

	T.describe("BreedingTuning config", function()
		T.it("milestones are unique, well formed and reference real breeds", function()
			local kinds = { discovered = true, owned = true, tier = true, stars = true, grade = true }
			local seen: { [string]: boolean } = {}
			for _, m in BreedingTuning.list do
				T.expect(seen[m.id]).toBeNil()
				seen[m.id] = true
				T.expect(BreedingTuning.byId[m.id]).toBe(m)
				T.expect(kinds[m.kind]).toBe(true)
				T.expect(m.count).toBeGreaterThan(0)
				T.expect(m.count).toBeLessThanOrEqual(#Breeds.list)
				if m.kind == "tier" then
					T.expect(m.tier).never.toBeNil()
				end
				if m.kind == "stars" or m.kind == "grade" then
					T.expect(m.min).never.toBeNil()
				end
				if m.reward.straw then
					T.expect(Breeds.byId[m.reward.straw.breedId]).never.toBeNil()
				end
			end
		end)

		T.it("milestone yen stays a garnish: capped per milestone, small in total, late value in Legacy/boosts/straws (BH)", function()
			local cap = BreedingTuning.MILESTONE_MAX_YEN_MINUTES
			T.expect(cap).toBeLessThanOrEqual(20)
			local total, legacy = 0, 0
			for _, m in BreedingTuning.list do
				local mins = m.reward.yenMinutes or 0
				T.expect(mins).toBeGreaterThanOrEqual(0)
				T.expect(mins).toBeLessThanOrEqual(cap)
				total += mins
				legacy += m.reward.legacy or 0
				if m.kind == "tier" and m.tier == 5 or m.count == #Breeds.list then
					-- the endgame milestones must pay in something other than yen
					local other = (m.reward.legacy or 0) > 0 or m.reward.boost ~= nil or m.reward.straw ~= nil
					T.expect(other).toBe(true)
				end
			end
			-- all milestones together pay at most two hours of income (the round C tree paid 610 minutes)
			T.expect(total).toBeLessThanOrEqual(120)
			-- Legacy from the whole lifetime collection stays below one first run's worth (~10 points)
			T.expect(legacy).toBeGreaterThan(0)
			T.expect(legacy).toBeLessThanOrEqual(10)
		end)

		T.it("early collection reputation stays at or under 5% of the tier-4 threshold (BAL round G)", function()
			local tier4 = ReputationTiers.list[4].points
			local limit = tier4 * BreedingTuning.EARLY_REP_SHARE
			T.expect(BreedingTuning.EARLY_REP_SHARE).toBeLessThanOrEqual(0.05)
			local early = 0
			for _, m in BreedingTuning.list do
				local rep = m.reward.rep or 0
				T.expect(rep).toBeGreaterThanOrEqual(0)
				if not BreedingTuning.LATE_REP_MILESTONES[m.id] then
					early += 1
					T.expect(rep).toBeLessThanOrEqual(limit)
				end
			end
			-- the five lines BAL measured are early; only the endgame set is exempt
			for _, id in { "grade4_5", "own_10", "tier_3", "discover_all", "stars4_3" } do
				T.expect(BreedingTuning.LATE_REP_MILESTONES[id]).toBe(nil)
				T.expect(BreedingTuning.byId[id] ~= nil).toBe(true)
			end
			for id in BreedingTuning.LATE_REP_MILESTONES do
				T.expect(BreedingTuning.byId[id] ~= nil).toBe(true)
			end
			T.expect(early).toBe(#BreedingTuning.list - 5)
		end)

		T.it("has one gestation length per tier and sane thresholds", function()
			T.expect(#BreedingTuning.GESTATION_SECONDS).toBe(5)
			T.expect(#BreedingTuning.STRAW_PRICE_BY_TIER).toBe(5)
			T.expect(#BreedingTuning.STAR_THRESHOLDS).toBe(4)
			for i = 2, 4 do
				T.expect(BreedingTuning.STAR_THRESHOLDS[i]).toBeGreaterThan(BreedingTuning.STAR_THRESHOLDS[i - 1])
			end
			T.expect(BreedingTuning.STRAW_HARD_CAP).toBeGreaterThanOrEqual(BreedingTuning.STRAW_LOT_CAP)
		end)
	end)
end
