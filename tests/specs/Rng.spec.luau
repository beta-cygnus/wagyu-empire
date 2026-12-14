--!strict
local TestKit = require("../TestKit")
local Rng = require("../../src/shared/Core/Rng")

return function(T: TestKit.T)
	local expect = T.expect

	T.describe("Rng determinism", function()
		T.it("same seed gives the same sequence", function()
			local a, b = Rng.new(42), Rng.new(42)
			local same = true
			for _ = 1, 200 do
				if a:next() ~= b:next() then
					same = false
				end
			end
			expect(same).toBe(true)
		end)

		T.it("neighbouring seeds give unrelated sequences", function()
			local a, b = Rng.new(1), Rng.new(2)
			local same = 0
			for _ = 1, 100 do
				if math.abs(a:next() - b:next()) < 1e-3 then
					same += 1
				end
			end
			expect(same).toBeLessThan(5)
		end)

		T.it("seedState always yields a valid state, even for garbage", function()
			local seeds: { any } = { 0, 1, -5, 1e300, 2 ^ 40 + 3, 0 / 0, math.huge, -math.huge, "x", false }
			local allValid = true
			for _, s in seeds do
				if not Rng.isValidState(Rng.seedState(s)) then
					allValid = false
				end
			end
			expect(allValid).toBe(true)
			expect(Rng.isValidState(Rng.seedState(nil))).toBe(true)
			expect(Rng.isValidState(0)).toBe(false)
			expect(Rng.isValidState(2147483647)).toBe(false)
			expect(Rng.isValidState(1.5)).toBe(false)
		end)

		T.it("getState / setState round-trip and repair", function()
			local a = Rng.new(5) :: any
			a:next()
			local s = a:getState()
			local x = a:next()
			a:setState(s)
			expect(a:next()).toBe(x)
			a:setState(0 / 0)
			expect(Rng.isValidState(a:getState())).toBe(true)
		end)

		T.it("draw counts are fixed: chance uses 1 draw, normal uses 2", function()
			local a, b = Rng.new(9) :: any, Rng.new(9) :: any
			a:chance(0.5)
			a:normal(0, 1)
			b:next()
			b:next()
			b:next()
			expect(a:getState()).toBe(b:getState())
		end)
	end)

	T.describe("Rng state backing", function()
		T.it("forState reads and writes state.meta.rng.s", function()
			local state: any = { meta = { rng = { s = Rng.seedState(9) } } }
			local backed = Rng.forState(state) :: any
			local alone = Rng.new(9) :: any
			expect(backed:next()).toBe(alone:next())
			expect(state.meta.rng.s).toBe(alone:getState())
			-- an external change of the field is honoured by the wrapper
			state.meta.rng.s = Rng.seedState(77)
			expect(backed:next()).toBe((Rng.new(77) :: any):next())
		end)

		T.it("forState creates or repairs a missing / invalid generator field", function()
			local state: any = { meta = { seed = 5 } }
			Rng.forState(state):next()
			expect(Rng.isValidState(state.meta.rng.s)).toBe(true)
			state.meta.rng.s = 0 / 0
			local v = Rng.forState(state):next()
			expect(v >= 0 and v < 1).toBe(true)
			expect(Rng.isValidState(state.meta.rng.s)).toBe(true)
		end)

		T.it("two states fed identical draws stay deep-equal", function()
			local s1: any = { meta = { rng = { s = Rng.seedState(3) } } }
			local s2: any = { meta = { rng = { s = Rng.seedState(3) } } }
			local r1, r2 = Rng.forState(s1), Rng.forState(s2)
			for _ = 1, 50 do
				r1:int(1, 10)
				r2:int(1, 10)
			end
			expect(s1).toEqual(s2)
		end)
	end)

	T.describe("Rng distributions", function()
		T.it("next is in [0,1) with mean ~0.5", function()
			local r = Rng.new(7)
			local sum, ok = 0, true
			for _ = 1, 5000 do
				local v = r:next()
				if v < 0 or v >= 1 then
					ok = false
				end
				sum += v
			end
			expect(ok).toBe(true)
			expect(sum / 5000).toBeCloseTo(0.5, 0.03)
		end)

		T.it("range stays inside [min, max)", function()
			local r = Rng.new(8)
			local ok = true
			for _ = 1, 1000 do
				local v = r:range(10, 20)
				if v < 10 or v >= 20 then
					ok = false
				end
			end
			expect(ok).toBe(true)
		end)

		T.it("int is inclusive and covers every value", function()
			local r = Rng.new(11)
			local counts: { [number]: number } = {}
			local ok = true
			for _ = 1, 1200 do
				local v = r:int(1, 6)
				if v < 1 or v > 6 or v % 1 ~= 0 then
					ok = false
				end
				counts[v] = (counts[v] or 0) + 1
			end
			expect(ok).toBe(true)
			for face = 1, 6 do
				expect(counts[face] or 0).toBeGreaterThan(120)
			end
			expect(r:int(5, 5)).toBe(5)
			local swapped = r:int(6, 1)
			expect(swapped >= 1 and swapped <= 6).toBe(true)
			local floored = r:int(1.9, 3.2)
			expect(floored >= 1 and floored <= 3).toBe(true)
		end)

		T.it("int refuses non-finite bounds", function()
			local r = Rng.new(1)
			expect(function()
				r:int(0, math.huge)
			end).toThrow()
			expect(function()
				r:int(0 / 0, 3)
			end).toThrow()
		end)

		T.it("chance honours 0, 1 and frequencies", function()
			local r = Rng.new(12)
			local never, always, hits = false, true, 0
			for _ = 1, 4000 do
				if r:chance(0) then
					never = true
				end
				if not r:chance(1) then
					always = false
				end
				if r:chance(0.25) then
					hits += 1
				end
			end
			expect(never).toBe(false)
			expect(always).toBe(true)
			expect(hits / 4000).toBeCloseTo(0.25, 0.03)
		end)

		T.it("normal has the requested mean and spread", function()
			local r = Rng.new(13)
			local n = 4000
			local values = {}
			local sum = 0
			for i = 1, n do
				local v = r:normal(10, 2)
				values[i] = v
				sum += v
			end
			local mean = sum / n
			local sq = 0
			for _, v in values do
				sq += (v - mean) ^ 2
			end
			expect(mean).toBeCloseTo(10, 0.15)
			expect(math.sqrt(sq / n)).toBeCloseTo(2, 0.15)
		end)

		T.it("pick returns nil for an empty list and covers all items", function()
			local r = Rng.new(14)
			expect(r:pick({})).toBeNil()
			expect(r:pick({ "a" })).toBe("a")
			local seen: { [string]: boolean } = {}
			for _ = 1, 200 do
				seen[r:pick({ "a", "b", "c" })] = true
			end
			expect(seen.a and seen.b and seen.c).toBe(true)
		end)

		T.it("weighted follows weights and ignores zero / invalid ones", function()
			local r = Rng.new(15)
			local list = { { id = "a", w = 0 }, { id = "b", w = 1 }, { id = "c", w = 3 }, { id = "d", w = 0 / 0 }, { id = "e", w = -2 } }
			local counts: { [string]: number } = {}
			for _ = 1, 4000 do
				local item = r:weighted(list, function(x)
					return x.w
				end)
				counts[item.id] = (counts[item.id] or 0) + 1
			end
			expect(counts.a).toBeNil()
			expect(counts.d).toBeNil()
			expect(counts.e).toBeNil()
			expect((counts.c or 0) / 4000).toBeCloseTo(0.75, 0.04)
			expect(r:weighted({ 1, 2 }, function()
				return 0
			end)).toBeNil()
			expect(r:weighted({}, function()
				return 1
			end)).toBeNil()
		end)

		T.it("shuffle permutes in place", function()
			local r = Rng.new(16) :: any
			local list = { 1, 2, 3, 4, 5, 6, 7, 8 }
			local same = r:shuffle(list)
			expect(same == list).toBe(true)
			local sorted = table.clone(list)
			table.sort(sorted)
			expect(sorted).toEqual({ 1, 2, 3, 4, 5, 6, 7, 8 })
		end)
	end)
end
