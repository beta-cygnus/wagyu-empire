--!strict
local TestKit = require("../TestKit")
local Stats = require("../../src/shared/Core/Stats")

return function(T: TestKit.T)
	local expect = T.expect

	T.describe("Stats", function()
		T.it("inc adds 1 by default to lifetime and run, returning lifetime", function()
			local state: any = { stats = { x = 4 }, runStats = {} }
			expect(Stats.inc(state, "x")).toBe(5)
			expect(state.runStats.x).toBe(1)
			expect(Stats.inc(state, "x", 2.5)).toBe(7.5)
			expect(Stats.getRun(state, "x")).toBe(3.5)
		end)

		T.it("inc creates missing tables", function()
			local state: any = {}
			Stats.inc(state, "cows.sold")
			expect(Stats.get(state, "cows.sold")).toBe(1)
			expect(Stats.getRun(state, "cows.sold")).toBe(1)
		end)

		T.it("inc ignores hostile keys and amounts", function()
			local state: any = { stats = { x = 1 }, runStats = { x = 1 } }
			expect(Stats.inc(state, "x", 0 / 0)).toBe(1)
			expect(Stats.inc(state, "x", math.huge)).toBe(1)
			expect(Stats.inc(state, nil :: any)).toBe(0)
			expect(Stats.inc(state, "", 3)).toBe(0)
			expect(state.stats).toEqual({ x = 1 })
			expect(state.runStats).toEqual({ x = 1 })
		end)

		T.it("max raises both counters independently and never lowers", function()
			local state: any = { stats = { best = 10 }, runStats = { best = 2 } }
			expect(Stats.max(state, "best", 5)).toBe(10)
			expect(Stats.getRun(state, "best")).toBe(5)
			expect(Stats.max(state, "best", 12)).toBe(12)
			expect(Stats.getRun(state, "best")).toBe(12)
			expect(Stats.max(state, "best", 1)).toBe(12)
			expect(Stats.getRun(state, "best")).toBe(12)
			expect(Stats.max(state, "best", 0 / 0)).toBe(12)
		end)

		T.it("max records a value for a new key", function()
			local state: any = {}
			expect(Stats.max(state, "rep.tier", 3)).toBe(3)
			expect(Stats.getRun(state, "rep.tier")).toBe(3)
		end)

		T.it("get / getRun return 0 for absent keys, tables or corrupt values", function()
			expect(Stats.get({} :: any, "x")).toBe(0)
			expect(Stats.getRun({} :: any, "x")).toBe(0)
			local state: any = { stats = { x = "oops" }, runStats = { x = 0 / 0 } }
			expect(Stats.get(state, "x")).toBe(0)
			expect(Stats.getRun(state, "x")).toBe(0)
		end)

		T.it("clearRun empties run counters and keeps lifetime ones", function()
			local state: any = {}
			Stats.inc(state, "a", 3)
			Stats.inc(state, "b", 1)
			local runTable = state.runStats
			Stats.clearRun(state)
			expect(Stats.get(state, "a")).toBe(3)
			expect(Stats.getRun(state, "a")).toBe(0)
			expect(next(state.runStats)).toBeNil()
			expect(state.runStats == runTable).toBe(true)
		end)
	end)
end
