--!strict
local TestKit = require("../TestKit")
local Requirements = require("../../src/shared/Core/Requirements")

return function(T: TestKit.T)
	local expect = T.expect

	local function state(): any
		return {
			stats = { ["cows.sold"] = 12, ["rep.tier"] = 4 },
			runStats = { ["cows.sold"] = 1, ["rep.tier"] = 2 },
			unlocks = { ["sys.staff"] = true },
		}
	end

	T.describe("Requirements", function()
		T.it("nil and empty requirements are met", function()
			expect(Requirements.met(state(), nil)).toBe(true)
			expect(Requirements.met(state(), {})).toBe(true)
			expect(Requirements.missing(state(), nil)).toEqual({})
			expect(Requirements.progress(state(), nil)).toBe(1)
		end)

		T.it("checks unlock flags", function()
			expect(Requirements.met(state(), { unlocks = { "sys.staff" } })).toBe(true)
			expect(Requirements.met(state(), { unlocks = { "sys.staff", "sys.breeding" } })).toBe(false)
		end)

		T.it("distinguishes run stats from lifetime stats", function()
			local s = state()
			expect(Requirements.met(s, { run = { ["cows.sold"] = 3 } })).toBe(false)
			expect(Requirements.met(s, { life = { ["cows.sold"] = 3 } })).toBe(true)
			expect(Requirements.met(s, { run = { ["rep.tier"] = 2 } })).toBe(true)
			expect(Requirements.met(s, { run = { ["never.seen"] = 1 } })).toBe(false)
		end)

		T.it("missing lists unmet conditions in a stable format", function()
			local req = {
				unlocks = { "sys.breeding", "sys.staff" },
				run = { ["rep.tier"] = 3, ["cows.sold"] = 1 },
				life = { ["cows.sold"] = 20, ["rep.tier"] = 1 },
			}
			expect(Requirements.missing(state(), req)).toEqual({
				"unlock:sys.breeding",
				"run:rep.tier>=3",
				"life:cows.sold>=20",
			})
		end)

		T.it("parts reports have / need for the UI", function()
			local parts = Requirements.parts(state(), { unlocks = { "sys.breeding" }, run = { ["rep.tier"] = 3 } })
			expect(#parts).toBe(2)
			expect(parts[1]).toEqual({ kind = "unlock", key = "sys.breeding", have = 0, need = 1, ok = false })
			expect(parts[2]).toEqual({ kind = "run", key = "rep.tier", have = 2, need = 3, ok = false })
		end)

		T.it("progress averages condition completion", function()
			local s = state()
			-- run cows.sold 1/4 = 0.25, flag missing = 0 -> 0.125
			expect(Requirements.progress(s, { unlocks = { "sys.breeding" }, run = { ["cows.sold"] = 4 } })).toBeCloseTo(0.125)
			expect(Requirements.progress(s, { unlocks = { "sys.staff" } })).toBe(1)
		end)

		T.it("a non-table requirement is never met", function()
			expect(Requirements.met(state(), "oops" :: any)).toBe(false)
			expect(Requirements.missing(state(), 5 :: any)).toEqual({ "invalid" })
		end)
	end)
end
