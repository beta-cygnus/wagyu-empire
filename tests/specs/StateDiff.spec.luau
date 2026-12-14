--!strict
local TestKit = require("../TestKit")
local StateDiff = require("../../src/shared/Core/StateDiff")
local Util = require("../../src/shared/Core/Util")
local Rng = require("../../src/shared/Core/Rng")

return function(T: TestKit.T)
	local expect = T.expect

	local function roundTrip(old: any, new: any): any
		local target = Util.deepCopy(old)
		StateDiff.apply(target, StateDiff.diff(old, new))
		return target
	end

	local function opsByPath(ops: { any }): { [string]: any }
		local out = {}
		for _, op in ops do
			out[op.p] = op
		end
		return out
	end

	T.describe("StateDiff.diff", function()
		T.it("equal states produce no ops", function()
			local s = { a = 1, b = { c = { 1, 2 }, d = "x" } }
			expect(#StateDiff.diff(s, Util.deepCopy(s))).toBe(0)
			expect(#StateDiff.diff({}, {})).toBe(0)
		end)

		T.it("emits a set for a changed scalar at its full path", function()
			local ops = StateDiff.diff({ herd = { cows = { c12 = { weight = 400 } } } }, { herd = { cows = { c12 = { weight = 412.5 } } } })
			expect(ops).toEqual({ { p = "herd/cows/c12/weight", v = 412.5 } })
		end)

		T.it("emits sets for added keys and deletes (no v) for removed keys", function()
			local ops = StateDiff.diff({ a = 1, b = { x = 1 } }, { b = { x = 1, y = { z = 2 } } })
			local byPath = opsByPath(ops)
			expect(#ops).toBe(2)
			expect(byPath["a"].v).toBeNil()
			expect(byPath["b/y"].v).toEqual({ z = 2 })
		end)

		T.it("replaces arrays whole", function()
			local ops = StateDiff.diff({ list = { 1, 2, 3 } }, { list = { 1, 2, 4 } })
			expect(ops).toEqual({ { p = "list", v = { 1, 2, 4 } } })
			local grow = StateDiff.diff({ list = {} }, { list = { 7 } })
			expect(grow).toEqual({ { p = "list", v = { 7 } } })
			local toDict = StateDiff.diff({ x = { 1, 2 } }, { x = { a = 1 } })
			expect(toDict).toEqual({ { p = "x", v = { a = 1 } } })
		end)

		T.it("op values never alias the new state", function()
			local new = { a = { b = { 1, 2 } } }
			local ops = StateDiff.diff({}, new)
			new.a.b[1] = 99
			expect(ops[1].v).toEqual({ b = { 1, 2 } })
		end)

		T.it("non-table roots yield a root replacement", function()
			expect(StateDiff.diff(1, 2)).toEqual({ { p = "", v = 2 } })
			expect(#StateDiff.diff(1, 1)).toBe(0)
		end)
	end)

	T.describe("StateDiff.apply", function()
		T.it("creates missing intermediate tables for sets", function()
			local target: any = {}
			StateDiff.apply(target, { { p = "a/b/c", v = 5 } })
			expect(target).toEqual({ a = { b = { c = 5 } } })
		end)

		T.it("deletes, and a delete under a missing parent is a no-op", function()
			local target: any = { a = { b = 1, c = 2 } }
			StateDiff.apply(target, { { p = "a/b" }, { p = "x/y/z" } })
			expect(target).toEqual({ a = { c = 2 } })
		end)

		T.it("skips malformed ops", function()
			local target: any = { a = 1 }
			StateDiff.apply(target, { {} :: any, { p = 5 } :: any, "junk" :: any, { p = "b", v = 2 } })
			expect(target).toEqual({ a = 1, b = 2 })
			expect(StateDiff.apply(target, nil :: any)).toEqual({ a = 1, b = 2 })
		end)

		T.it("root op replaces contents but keeps the target table", function()
			local target: any = { old = true }
			local same = StateDiff.apply(target, { { p = "", v = { a = 1 } } })
			expect(same == target).toBe(true)
			expect(target).toEqual({ a = 1 })
		end)

		T.it("returns the target", function()
			local target = {}
			expect(StateDiff.apply(target, {}) == target).toBe(true)
		end)
	end)

	T.describe("StateDiff round trips", function()
		local KEYS = { "a", "b", "c", "d", "e" }

		local function gen(r: any, depth: number): any
			local t: any = {}
			for _, k in KEYS do
				local roll = r:next()
				if roll < 0.2 then
					continue
				elseif roll < 0.45 then
					t[k] = r:int(0, 3)
				elseif roll < 0.55 then
					t[k] = "s" .. r:int(0, 2)
				elseif roll < 0.62 then
					t[k] = r:chance(0.5)
				elseif roll < 0.75 then
					t[k] = { r:int(0, 2), r:int(0, 2) }
				elseif depth < 3 then
					t[k] = gen(r, depth + 1)
				else
					t[k] = 0
				end
			end
			return t
		end

		local function mutate(t: any, r: any, depth: number)
			for _, k in KEYS do
				local roll = r:next()
				if roll < 0.12 then
					t[k] = nil
				elseif roll < 0.25 then
					t[k] = r:int(0, 3)
				elseif roll < 0.3 then
					t[k] = if depth < 3 then gen(r, depth + 1) else {}
				elseif roll < 0.35 then
					t[k] = { r:int(0, 2) }
				elseif type(t[k]) == "table" and not Util.isArray(t[k]) then
					mutate(t[k], r, depth + 1)
				end
			end
		end

		T.it("apply(old, diff(old, new)) == new for mutated states", function()
			local r = Rng.new(2024)
			local allOk = true
			for _ = 1, 150 do
				local old = gen(r, 0)
				local new = Util.deepCopy(old)
				mutate(new, r, 0)
				if not Util.deepEqual(roundTrip(old, new), new) then
					allOk = false
				end
			end
			expect(allOk).toBe(true)
		end)

		T.it("apply(old, diff(old, new)) == new for unrelated states", function()
			local r = Rng.new(77)
			local allOk = true
			for _ = 1, 80 do
				local old = gen(r, 0)
				local new = gen(r, 0)
				if not Util.deepEqual(roundTrip(old, new), new) then
					allOk = false
				end
			end
			expect(allOk).toBe(true)
		end)

		T.it("sequential patches keep a mirror in sync", function()
			local r = Rng.new(5)
			local server = gen(r, 0)
			local client = Util.deepCopy(server)
			local lastSent = Util.deepCopy(server)
			for _ = 1, 60 do
				mutate(server, r, 0)
				local ops = StateDiff.diff(lastSent, server)
				StateDiff.apply(client, ops)
				StateDiff.apply(lastSent, Util.deepCopy(ops))
			end
			expect(client).toEqual(server)
			expect(lastSent).toEqual(server)
		end)
	end)
end
