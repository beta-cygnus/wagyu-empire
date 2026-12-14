--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Mods = require("../../src/shared/Core/Mods")
local Util = require("../../src/shared/Core/Util")

return function(T: TestKit.T)
	local expect = T.expect

	local function recomputeWith(fn: (any) -> ()): any
		local sys: any = { name = "Src", contribute = function(_state, add)
			fn(add)
		end }
		local state: any = { derived = {} }
		Mods.recompute(state, { sys }, {}, nil)
		return state
	end

	T.describe("Mods.get / recompute", function()
		T.it("returns base when nothing contributes", function()
			expect(Mods.get({} :: any, "x", 5)).toBe(5)
			expect(Mods.get({ derived = { mods = {} } } :: any, "x", 5)).toBe(5)
			expect(Mods.get({ derived = 3 } :: any, "x", 5)).toBe(5)
		end)

		T.it("computes (base + flat) * (1 + pct) * mult", function()
			local state = recomputeWith(function(add)
				add("k", "flat", 2)
				add("k", "pct", 0.25)
				add("k", "pct", 0.25)
				add("k", "mult", 2)
				add("k", "mult", 1.5)
			end)
			-- (10 + 2) * 1.5 * 3 = 54
			expect(Mods.get(state, "k", 10)).toBeCloseTo(54, 1e-9)
			expect(state.derived.dirty).toBe(false)
			local b = Mods.breakdown(state, "k")
			expect(b.flat).toBe(2)
			expect(b.pct).toBeCloseTo(0.5, 1e-12)
			expect(b.mult).toBeCloseTo(3, 1e-12)
			expect(Mods.breakdown(state, "absent")).toEqual({ flat = 0, pct = 0, mult = 1 })
		end)

		T.it("ignores invalid contributions", function()
			local state = recomputeWith(function(add)
				add("", "flat", 1)
				add("a/b", "flat", 1)
				add("k", "bogus" :: any, 1)
				add("k", "flat", 0 / 0)
				add("k", "pct", math.huge)
				add(5 :: any, "flat", 1)
				add("k", "flat", 1)
			end)
			expect(Util.count(state.derived.mods)).toBe(1)
			expect(Mods.get(state, "k", 1)).toBe(2)
		end)

		T.it("clamps a total pct below -100 % to a zero factor", function()
			local state = recomputeWith(function(add)
				add("k", "pct", -2)
			end)
			expect(Mods.get(state, "k", 10)).toBe(0)
		end)

		T.it("rebuilds from scratch on every recompute", function()
			local level = 1
			local sys: any = { name = "Src", contribute = function(_s, add)
				add("k", "flat", level)
			end }
			local state: any = { derived = {} }
			Mods.recompute(state, { sys }, {}, nil)
			level = 5
			Mods.recompute(state, { sys }, {}, nil)
			expect(Mods.get(state, "k", 0)).toBe(5)
		end)

		T.it("routes contributors through the guard when one is given", function()
			local labels = {}
			local sys: any = { name = "Src", contribute = function(_s, add)
				add("k", "flat", 1)
			end }
			local state: any = { derived = {} }
			Mods.recompute(state, { sys }, {}, function(label: string, fn: any, ...: any)
				table.insert(labels, label)
				fn(...)
			end)
			expect(labels).toEqual({ "Src.contribute" })
			expect(Mods.get(state, "k", 0)).toBe(1)
		end)

		T.it("invalidate marks the state dirty", function()
			local state: any = {}
			expect(Mods.isDirty(state)).toBe(true)
			Mods.recompute(state, {}, {}, nil)
			expect(Mods.isDirty(state)).toBe(false)
			Mods.invalidate(state)
			expect(state.derived.dirty).toBe(true)
		end)
	end)

	T.describe("Mods in the kernel", function()
		local function powerSystem(): any
			local sys: any = { name = "Power" }
			function sys.init(state)
				Util.defaults(state, { power = { level = 0 } })
			end
			function sys.contribute(state, add)
				add("test.power", "pct", 0.1 * state.power.level)
			end
			sys.commands = {
				Up = function(state)
					state.power.level += 1
					Mods.invalidate(state)
					return true
				end,
				UpSilently = function(state)
					state.power.level += 1
					return true
				end,
			}
			return sys
		end

		T.it("recomputes right after a command that invalidated", function()
			local game = Helpers.newGame({ systems = { powerSystem() }, config = {} })
			expect(game:mod("test.power", 100)).toBe(100)
			local ok = game:cmd("Power.Up", {})
			expect(ok).toBe(true)
			expect(game:mod("test.power", 100)).toBeCloseTo(110, 1e-9)
		end)

		T.it("keeps the cached aggregate until something invalidates", function()
			local game = Helpers.newGame({ systems = { powerSystem() }, config = {} })
			game:cmd("Power.UpSilently", {})
			expect(game:mod("test.power", 100)).toBe(100)
			game:cmd("Power.Up", {})
			expect(game:mod("test.power", 100)).toBeCloseTo(120, 1e-9)
		end)
	end)
end
