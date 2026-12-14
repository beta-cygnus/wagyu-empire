--!strict
local TestKit = require("../TestKit")
local Util = require("../../src/shared/Core/Util")

return function(T: TestKit.T)
	local expect = T.expect

	T.describe("Util numbers", function()
		T.it("clamps, tolerating swapped bounds and NaN", function()
			expect(Util.clamp(5, 0, 3)).toBe(3)
			expect(Util.clamp(-1, 0, 3)).toBe(0)
			expect(Util.clamp(2, 0, 3)).toBe(2)
			expect(Util.clamp(5, 3, 0)).toBe(3)
			expect(Util.clamp(0 / 0, 1, 3)).toBe(1)
		end)

		T.it("lerps", function()
			expect(Util.lerp(0, 10, 0.25)).toBe(2.5)
			expect(Util.lerp(4, 4, 0.7)).toBe(4)
		end)

		T.it("rounds half away from zero, with decimals", function()
			expect(Util.round(2.5)).toBe(3)
			expect(Util.round(-2.5)).toBe(-3)
			expect(Util.round(2.4)).toBe(2)
			expect(Util.round(1.234, 2)).toBeCloseTo(1.23, 1e-12)
			expect(Util.round(1.235, 1)).toBeCloseTo(1.2, 1e-12)
			local r = Util.round(0 / 0)
			expect(r ~= r).toBe(true)
			expect(Util.round(math.huge)).toBe(math.huge)
		end)

		T.it("isFiniteNumber rejects NaN, infinities and non-numbers", function()
			expect(Util.isFiniteNumber(1.5)).toBe(true)
			expect(Util.isFiniteNumber(0 / 0)).toBe(false)
			expect(Util.isFiniteNumber(math.huge)).toBe(false)
			expect(Util.isFiniteNumber(-math.huge)).toBe(false)
			expect(Util.isFiniteNumber("1")).toBe(false)
			expect(Util.isFiniteNumber(nil)).toBe(false)
		end)

		T.it("isInt checks wholeness and optional range", function()
			expect(Util.isInt(3)).toBe(true)
			expect(Util.isInt(-3)).toBe(true)
			expect(Util.isInt(3.5)).toBe(false)
			expect(Util.isInt(0 / 0)).toBe(false)
			expect(Util.isInt(math.huge)).toBe(false)
			expect(Util.isInt("3")).toBe(false)
			expect(Util.isInt(5, 1, 10)).toBe(true)
			expect(Util.isInt(0, 1)).toBe(false)
			expect(Util.isInt(11, 1, 10)).toBe(false)
		end)

		T.it("approach moves by at most |maxDelta| without overshoot", function()
			expect(Util.approach(0, 10, 3)).toBe(3)
			expect(Util.approach(9, 10, 3)).toBe(10)
			expect(Util.approach(10, 0, -4)).toBe(6)
			expect(Util.approach(1, 0, 5)).toBe(0)
		end)

		T.it("dayIndex is floor(now / 86400)", function()
			expect(Util.dayIndex(0)).toBe(0)
			expect(Util.dayIndex(86399)).toBe(0)
			expect(Util.dayIndex(86400)).toBe(1)
			expect(Util.dayIndex(1700000000)).toBe(19675)
			expect(Util.dayIndex(1700000000.75)).toBe(19675)
		end)

		T.it("sums arrays, optionally through a function", function()
			expect(Util.sum({ 1, 2, 3 })).toBe(6)
			expect(Util.sum({})).toBe(0)
			expect(Util.sum({ { v = 2 }, { v = 5 } }, function(x)
				return x.v
			end)).toBe(7)
		end)
	end)

	T.describe("Util strings and shapes", function()
		T.it("isString with optional max length", function()
			expect(Util.isString("abc")).toBe(true)
			expect(Util.isString(1)).toBe(false)
			expect(Util.isString("abc", 2)).toBe(false)
			expect(Util.isString("ab", 2)).toBe(true)
		end)

		T.it("isId follows the id pattern", function()
			expect(Util.isId("c12")).toBe(true)
			expect(Util.isId("breed:x.y-z_1")).toBe(true)
			expect(Util.isId("a/b")).toBe(false)
			expect(Util.isId("")).toBe(false)
			expect(Util.isId("has space")).toBe(false)
			expect(Util.isId(string.rep("a", 65))).toBe(false)
			expect(Util.isId(5)).toBe(false)
		end)

		T.it("isTable / isArray", function()
			expect(Util.isTable({})).toBe(true)
			expect(Util.isTable("x")).toBe(false)
			expect(Util.isArray({})).toBe(true)
			expect(Util.isArray({ 1, 2, 3 })).toBe(true)
			expect(Util.isArray({ a = 1 })).toBe(false)
			expect(Util.isArray({ 1, 2, x = 1 })).toBe(false)
			expect(Util.isArray({ [2] = 1 })).toBe(false)
			expect(Util.isArray("x")).toBe(false)
		end)

		T.it("count / sortedKeys / mapValues / shallowCopy", function()
			expect(Util.count({ a = 1, b = 2, 3 })).toBe(3)
			expect(Util.count({})).toBe(0)
			expect(Util.sortedKeys({ b = 1, a = 2, [2] = 0, [1] = 0 })).toEqual({ 1, 2, "a", "b" })
			expect(Util.mapValues({ a = 1, b = 2 }, function(v, k)
				return k .. v
			end)).toEqual({ a = "a1", b = "b2" })
			local inner = { x = 1 }
			local src = { inner = inner, n = 2 }
			local c = Util.shallowCopy(src)
			expect(c == src).toBe(false)
			expect(c.inner == inner).toBe(true)
			expect(c.n).toBe(2)
		end)
	end)

	T.describe("Util deep data", function()
		T.it("deepCopy produces an independent structure", function()
			local src = { a = { b = { 1, 2, { c = 3 } } }, s = "x" }
			local c = Util.deepCopy(src)
			expect(c).toEqual(src)
			c.a.b[3].c = 99
			expect(src.a.b[3].c).toBe(3)
			expect(Util.deepCopy(5)).toBe(5)
			expect(Util.deepCopy("s")).toBe("s")
		end)

		T.it("deepCopy refuses cycles instead of hanging", function()
			local t: any = {}
			t.self = t
			expect(function()
				Util.deepCopy(t)
			end).toThrow("deepCopy")
		end)

		T.it("deepEqual compares structure, treating NaN as equal to NaN", function()
			expect(Util.deepEqual({ a = { 1, 2 } }, { a = { 1, 2 } })).toBe(true)
			expect(Util.deepEqual({ a = { 1, 2 } }, { a = { 1, 3 } })).toBe(false)
			expect(Util.deepEqual({ a = 1 }, { a = 1, b = 2 })).toBe(false)
			expect(Util.deepEqual({ a = 1, b = 2 }, { a = 1 })).toBe(false)
			expect(Util.deepEqual(0 / 0, 0 / 0)).toBe(true)
			expect(Util.deepEqual(1, "1")).toBe(false)
			expect(Util.deepEqual(nil, nil)).toBe(true)
		end)

		T.it("defaults fills missing fields without touching existing ones", function()
			local defs = { a = 1, nested = { x = 0, y = { z = 5 } }, list = { 1, 2 }, flag = false }
			local target: any = { a = 7, nested = { x = 3 }, list = { 9 } }
			Util.defaults(target, defs)
			expect(target.a).toBe(7)
			expect(target.nested.x).toBe(3)
			expect(target.nested.y.z).toBe(5)
			expect(target.list).toEqual({ 9 })
			expect(target.flag).toBe(false)
		end)

		T.it("defaults copies default tables and replaces non-table values where a table is expected", function()
			local defs = { slice = { items = {} } }
			local a: any = {}
			local b: any = { slice = 5 }
			Util.defaults(a, defs)
			Util.defaults(b, defs)
			a.slice.items.x = 1
			expect(defs.slice.items.x).toBeNil()
			expect(b.slice).toEqual({ items = {} })
		end)

		T.it("defaults is idempotent", function()
			local defs = { a = 1, n = { b = 2 } }
			local t: any = {}
			Util.defaults(t, defs)
			local once = Util.deepCopy(t)
			Util.defaults(t, defs)
			expect(t).toEqual(once)
		end)
	end)
end
