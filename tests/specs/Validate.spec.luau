--!strict
local TestKit = require("../TestKit")
local Validate = require("../../src/shared/Core/Validate")
local Migrations = require("../../src/shared/Core/Migrations")

return function(T: TestKit.T)
	local expect = T.expect

	T.describe("Validate.sanitize", function()
		T.it("returns 0 for clean plain data and changes nothing", function()
			local s: any = { a = 1, b = { "x", "y" }, c = { d = true, e = { f = 2.5 } } }
			expect(Validate.sanitize(s)).toBe(0)
			expect(s).toEqual({ a = 1, b = { "x", "y" }, c = { d = true, e = { f = 2.5 } } })
		end)

		T.it("turns non-finite numbers into 0", function()
			local s: any = { a = 0 / 0, b = { c = math.huge, d = -math.huge }, e = 3 }
			expect(Validate.sanitize(s)).toBe(3)
			expect(s).toEqual({ a = 0, b = { c = 0, d = 0 }, e = 3 })
		end)

		T.it("removes functions, threads and other non-plain values", function()
			local s: any = { f = function() end, t = coroutine.create(function() end), keep = "ok" }
			expect(Validate.sanitize(s)).toBe(2)
			expect(s).toEqual({ keep = "ok" })
		end)

		T.it("removes keys containing '/', non-string keys and fractional numeric keys", function()
			local s: any = { ["a/b"] = 1, ok = 2 }
			s[true] = 1
			s[{}] = 1
			s[1.5] = 1
			expect(Validate.sanitize(s)).toBe(4)
			expect(s).toEqual({ ok = 2 })
		end)

		T.it("caps depth", function()
			local root: any = {}
			local t = root
			for _ = 1, 10 do
				t.child = {}
				t = t.child
			end
			expect(Validate.sanitize(root, 3)).toBe(1)
			expect(root.child.child.child).toEqual({})
		end)

		T.it("breaks cycles", function()
			local s: any = { a = {} }
			s.a.back = s
			s.self = s
			expect(Validate.sanitize(s)).toBe(2)
			expect(s).toEqual({ a = {} })
		end)

		T.it("ignores non-tables", function()
			expect(Validate.sanitize(5)).toBe(0)
			expect(Validate.sanitize(nil)).toBe(0)
		end)
	end)

	T.describe("Validate.check / jsonSize", function()
		T.it("accepts plain data", function()
			local ok, problem = Validate.check({ a = { 1, 2 }, b = { c = "x" }, d = false })
			expect(ok).toBe(true)
			expect(problem).toBeNil()
		end)

		T.it("reports the first problem with its path", function()
			local ok1, p1 = Validate.check({ a = { b = 0 / 0 } })
			expect(ok1).toBe(false)
			expect(p1).toContain("/a/b")
			local _, p2 = Validate.check({ list = { 1, 2, x = 3 } })
			expect(p2).toContain("mixed")
			local _, p3 = Validate.check({ list = { [1] = 1, [3] = 3 } })
			expect(p3).toContain("sparse")
			local _, p4 = Validate.check({ f = print })
			expect(p4).toContain("function")
			local _, p5 = Validate.check({ ["a/b"] = 1 })
			expect(p5).toContain("bad key")
		end)

		T.it("approximates JSON length", function()
			expect(Validate.jsonSize({ a = 1 })).toBe(7) -- {"a":1}
			expect(Validate.jsonSize({ 1, 2, 3 })).toBe(7) -- [1,2,3]
			expect(Validate.jsonSize("ab")).toBe(4)
			expect(Validate.jsonSize(true)).toBe(4)
			expect(Validate.jsonSize({})).toBe(2)
		end)
	end)

	T.describe("Migrations", function()
		T.it("CURRENT is 1", function()
			expect(Migrations.CURRENT).toBe(1)
		end)

		T.it("returns nil for unusable data", function()
			expect(Migrations.migrate(nil)).toBeNil()
			expect(Migrations.migrate("x")).toBeNil()
			expect(Migrations.migrate(42)).toBeNil()
			expect(Migrations.migrate({})).toBeNil()
			expect(Migrations.migrate({ v = "1" })).toBeNil()
			expect(Migrations.migrate({ v = -1 })).toBeNil()
			expect(Migrations.migrate({ v = 0 / 0, herd = {} })).toBeNil()
		end)

		T.it("reads a corrupted version field on a ranch (meta table present) as a version, never as garbage (RT4)", function()
			for _, bad in { "1" :: any, -1, 1.5, 0 / 0, true, math.huge, "9", "x", {} } do
				local data: any = { v = bad, meta = { nextId = 3 }, wallet = { yen = 5 } }
				local out = Migrations.migrate(data)
				expect(out == data).toBe(true)
				expect((out :: any).v).toBe(Migrations.CURRENT)
				expect((out :: any).wallet.yen).toBe(5)
				expect(Migrations.isTooNew(data)).toBe(false)
			end
			local zero: any = { v = "0", meta = {} }
			expect((Migrations.migrate(zero) :: any).v).toBe(Migrations.CURRENT)
		end)

		T.it("isTooNew is true only for an integral version above CURRENT", function()
			expect(Migrations.isTooNew({ v = Migrations.CURRENT + 1, meta = {} })).toBe(true)
			expect(Migrations.isTooNew({ v = 99 })).toBe(true)
			expect(Migrations.isTooNew({ v = Migrations.CURRENT, meta = {} })).toBe(false)
			expect(Migrations.isTooNew({ v = 2.5, meta = {} })).toBe(false)
			expect(Migrations.isTooNew({ v = "5", meta = {} })).toBe(false)
			expect(Migrations.isTooNew({ v = math.huge, meta = {} })).toBe(false)
			expect(Migrations.isTooNew({ v = Migrations.CURRENT + Migrations.MAX_FUTURE_GAP, meta = {} })).toBe(true)
			expect(Migrations.isTooNew({ v = Migrations.CURRENT + Migrations.MAX_FUTURE_GAP + 1, meta = {} })).toBe(false)
			local absurd: any = { v = 1e301, meta = {} }
			expect((Migrations.migrate(absurd) :: any).v).toBe(Migrations.CURRENT)
			expect(Migrations.isTooNew("x")).toBe(false)
			expect(Migrations.isTooNew(nil)).toBe(false)
		end)

		T.it("keeps a ranch that lost its meta table and version (STUDIO dataNoMeta)", function()
			for _, bad in { "missing" :: any, "1", -1, 0 / 0, true } do
				local data: any = { herd = { cows = { c1 = { id = "c1" } } }, wallet = { yen = 5 } }
				if bad ~= "missing" then
					data.v = bad
				end
				expect(Migrations.isRanch(data)).toBe(true)
				local out = Migrations.migrate(data)
				expect(out == data).toBe(true)
				expect((out :: any).v).toBe(Migrations.CURRENT)
				expect((out :: any).herd.cows.c1.id).toBe("c1")
				expect((out :: any).wallet.yen).toBe(5)
			end
			-- empty slices, scalars, array junk and a lone derived cache are not a ranch
			expect(Migrations.isRanch({ herd = {}, note = "x" })).toBe(false)
			expect(Migrations.isRanch({ { 1, 2 } })).toBe(false)
			expect(Migrations.isRanch({ derived = { dirty = true } })).toBe(false)
			expect(Migrations.isRanch({ meta = {} })).toBe(true)
			expect(Migrations.isRanch("x")).toBe(false)
			expect(Migrations.migrate({ derived = { dirty = true } })).toBeNil()
		end)

		T.it("upgrades an unversioned save with a meta table", function()
			local data: any = { meta = { nextId = 4 }, herd = {} }
			local out = Migrations.migrate(data)
			expect(out ~= nil).toBe(true)
			expect((out :: any).v).toBe(1)
			expect((out :: any).meta.nextId).toBe(4)
		end)

		T.it("passes a current save through unchanged", function()
			local data: any = { v = 1, meta = {}, wallet = { yen = 5 } }
			local out = Migrations.migrate(data)
			expect(out == data).toBe(true)
			expect((out :: any).wallet.yen).toBe(5)
		end)

		T.it("keeps a save from a newer build untouched", function()
			local data: any = { v = 99, meta = {}, future = { x = 1 } }
			local out = Migrations.migrate(data)
			expect(out == data).toBe(true)
			expect((out :: any).v).toBe(99)
		end)
	end)
end
