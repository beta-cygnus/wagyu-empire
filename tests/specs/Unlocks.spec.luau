--!strict
local TestKit = require("../TestKit")
local Unlocks = require("../../src/shared/Core/Unlocks")

return function(T: TestKit.T)
	local expect = T.expect

	local function ctxWithLog(): (any, { any })
		local log = {}
		local ctx = {
			emit = function(name: string, payload: any)
				table.insert(log, { name = name, payload = payload })
			end,
		}
		return ctx, log
	end

	T.describe("Unlocks", function()
		T.it("grant returns true once and emits Unlocks.Granted once", function()
			local state: any = { unlocks = {} }
			local ctx, log = ctxWithLog()
			expect(Unlocks.grant(state, "sys.breeding", ctx)).toBe(true)
			expect(Unlocks.grant(state, "sys.breeding", ctx)).toBe(false)
			expect(Unlocks.has(state, "sys.breeding")).toBe(true)
			expect(#log).toBe(1)
			expect(log[1].name).toBe("Unlocks.Granted")
			expect(log[1].payload).toEqual({ flag = "sys.breeding" })
		end)

		T.it("grant works without ctx and creates the table", function()
			local state: any = {}
			expect(Unlocks.grant(state, "feed.hay", nil)).toBe(true)
			expect(state.unlocks["feed.hay"]).toBe(true)
		end)

		T.it("rejects invalid flags", function()
			local state: any = { unlocks = {} }
			local ctx, log = ctxWithLog()
			expect(Unlocks.grant(state, "", ctx)).toBe(false)
			expect(Unlocks.grant(state, "a/b", ctx)).toBe(false)
			expect(Unlocks.grant(state, 5 :: any, ctx)).toBe(false)
			expect(Unlocks.grant(state, string.rep("x", 200), ctx)).toBe(false)
			expect(#log).toBe(0)
			expect(next(state.unlocks)).toBeNil()
		end)

		T.it("has is false for absent flags, non-true values and missing tables", function()
			expect(Unlocks.has({} :: any, "x")).toBe(false)
			expect(Unlocks.has({ unlocks = { x = 1 } } :: any, "x")).toBe(false)
			expect(Unlocks.has({ unlocks = { x = true } } :: any, "x")).toBe(true)
		end)

		T.it("revoke removes a flag", function()
			local state: any = { unlocks = { x = true } }
			expect(Unlocks.revoke(state, "x")).toBe(true)
			expect(Unlocks.revoke(state, "x")).toBe(false)
			expect(Unlocks.has(state, "x")).toBe(false)
		end)

		T.it("list is sorted", function()
			local state: any = { unlocks = { ["sys.b"] = true, ["perm.a"] = true, ["feed.c"] = true } }
			expect(Unlocks.list(state)).toEqual({ "feed.c", "perm.a", "sys.b" })
		end)

		T.it("clearRun keeps only perm.* flags", function()
			local state: any = { unlocks = { ["perm.founder"] = true, ["sys.staff"] = true, ["tech.x"] = true } }
			expect(Unlocks.clearRun(state)).toBe(2)
			expect(state.unlocks).toEqual({ ["perm.founder"] = true })
			expect(Unlocks.isPermanent("perm.x")).toBe(true)
			expect(Unlocks.isPermanent("permanent")).toBe(false)
		end)
	end)
end
