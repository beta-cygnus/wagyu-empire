--!strict
local TestKit = require("../TestKit")
local RateLimiter = require("../../src/server/Services/RateLimiter")

return function(T: TestKit.T)
	T.describe("RateLimiter token bucket", function()
		T.it("allows a full burst and then refuses", function()
			local limiter = RateLimiter.new(30, 12)
			for _ = 1, 30 do
				T.expect(limiter:allow("p", 100)).toBe(true)
			end
			T.expect(limiter:allow("p", 100)).toBe(false)
		end)

		T.it("refills at the configured rate", function()
			local limiter = RateLimiter.new(30, 12)
			for _ = 1, 30 do
				limiter:allow("p", 0)
			end
			T.expect(limiter:allow("p", 0)).toBe(false)
			T.expect(limiter:available("p", 0.5)).toBeCloseTo(6, 1e-9)
			for _ = 1, 6 do
				T.expect(limiter:allow("p", 0.5)).toBe(true)
			end
			T.expect(limiter:allow("p", 0.5)).toBe(false)
		end)

		T.it("never exceeds capacity after a long idle", function()
			local limiter = RateLimiter.new(30, 12)
			limiter:allow("p", 0)
			T.expect(limiter:available("p", 1e6)).toBe(30)
		end)

		T.it("charges the given cost", function()
			local limiter = RateLimiter.new(30, 12)
			T.expect(limiter:allow("p", 0, 5)).toBe(true)
			T.expect(limiter:available("p", 0)).toBe(25)
			for _ = 1, 5 do
				T.expect(limiter:allow("p", 0, 5)).toBe(true)
			end
			T.expect(limiter:allow("p", 0, 5)).toBe(false)
			T.expect(limiter:available("p", 0)).toBe(0)
		end)

		T.it("refuses a cost larger than the bucket", function()
			local limiter = RateLimiter.new(30, 12)
			T.expect(limiter:allow("p", 0, 31)).toBe(false)
			T.expect(limiter:available("p", 0)).toBe(30)
			T.expect(limiter:retryAfter("p", 0, 31)).toBe(math.huge)
		end)

		T.it("treats hostile costs as 1", function()
			local limiter = RateLimiter.new(30, 12)
			limiter:allow("p", 0, 0 / 0)
			T.expect(limiter:available("p", 0)).toBe(29)
			limiter:allow("p", 0, -4)
			T.expect(limiter:available("p", 0)).toBe(28)
			limiter:allow("p", 0, math.huge)
			T.expect(limiter:available("p", 0)).toBe(27)
		end)

		T.it("reports retryAfter", function()
			local limiter = RateLimiter.new(30, 12)
			for _ = 1, 30 do
				limiter:allow("p", 0)
			end
			T.expect(limiter:retryAfter("p", 0, 6)).toBeCloseTo(0.5, 1e-9)
			T.expect(limiter:retryAfter("p", 1, 6)).toBe(0)
		end)

		T.it("does not refill when the clock goes backwards", function()
			local limiter = RateLimiter.new(30, 12)
			for _ = 1, 30 do
				limiter:allow("p", 10)
			end
			T.expect(limiter:allow("p", 5)).toBe(false)
			T.expect(limiter:available("p", 5)).toBe(0)
			-- `last` was not rewound: refill resumes from t = 10
			T.expect(limiter:available("p", 10.5)).toBeCloseTo(6, 1e-9)
		end)

		T.it("ignores non-finite clocks", function()
			local limiter = RateLimiter.new(30, 12)
			for _ = 1, 30 do
				limiter:allow("p", 0)
			end
			T.expect(limiter:allow("p", math.huge)).toBe(false)
			T.expect(limiter:allow("p", 0 / 0)).toBe(false)
			T.expect(limiter:available("p", 1)).toBeCloseTo(12, 1e-9)
		end)

		T.it("isolates keys and resets one key", function()
			local limiter = RateLimiter.new(2, 1)
			T.expect(limiter:allow("a", 0)).toBe(true)
			T.expect(limiter:allow("a", 0)).toBe(true)
			T.expect(limiter:allow("a", 0)).toBe(false)
			T.expect(limiter:allow("b", 0)).toBe(true)
			limiter:reset("a")
			T.expect(limiter:allow("a", 0)).toBe(true)
			T.expect(limiter:available("b", 0)).toBe(1)
		end)

		T.it("accepts table keys", function()
			local limiter = RateLimiter.new(1, 1)
			local k1 = {}
			local k2 = {}
			T.expect(limiter:allow(k1, 0)).toBe(true)
			T.expect(limiter:allow(k1, 0)).toBe(false)
			T.expect(limiter:allow(k2, 0)).toBe(true)
		end)

		T.it("rejects bad constructor arguments", function()
			T.expect(function()
				RateLimiter.new(0, 1)
			end).toThrow()
			T.expect(function()
				RateLimiter.new(10, -1)
			end).toThrow()
			T.expect(function()
				RateLimiter.new(0 / 0, 1)
			end).toThrow()
		end)
	end)

	T.describe("RateLimiter.checkName", function()
		T.it("accepts System.Command names", function()
			T.expect(RateLimiter.checkName("Herd.BuyCalf")).toBe(true)
			T.expect(RateLimiter.checkName("Server.GetStore")).toBe(true)
			T.expect(RateLimiter.checkName("A.b")).toBe(true)
			T.expect(RateLimiter.checkName("Monetization.Claim_Vip2")).toBe(true)
		end)

		T.it("rejects everything else", function()
			T.expect(RateLimiter.checkName(nil)).toBe(false)
			T.expect(RateLimiter.checkName(12)).toBe(false)
			T.expect(RateLimiter.checkName({})).toBe(false)
			T.expect(RateLimiter.checkName("")).toBe(false)
			T.expect(RateLimiter.checkName("Ab")).toBe(false)
			T.expect(RateLimiter.checkName("NoDot")).toBe(false)
			T.expect(RateLimiter.checkName("Herd.Buy.Calf")).toBe(false)
			T.expect(RateLimiter.checkName("1Herd.Buy")).toBe(false)
			T.expect(RateLimiter.checkName("Herd.9Buy")).toBe(false)
			T.expect(RateLimiter.checkName("Herd.Buy Calf")).toBe(false)
			T.expect(RateLimiter.checkName("Herd/x.Buy")).toBe(false)
			T.expect(RateLimiter.checkName("Herd." .. string.rep("a", 60))).toBe(false)
		end)
	end)

	T.describe("RateLimiter.checkArgs", function()
		T.it("accepts nil and well-formed tables", function()
			T.expect(RateLimiter.checkArgs(nil)).toBe(true)
			T.expect(RateLimiter.checkArgs({})).toBe(true)
			T.expect(RateLimiter.checkArgs({ cowId = "c1", count = 2, keep = true })).toBe(true)
			T.expect(RateLimiter.checkArgs({ ids = { "c1", "c2", "c3" } })).toBe(true)
			T.expect(RateLimiter.checkArgs({ a = { b = { c = 1 } } })).toBe(true)
		end)

		T.it("rejects non-tables", function()
			T.expect(RateLimiter.checkArgs("x")).toBe(false)
			T.expect(RateLimiter.checkArgs(5)).toBe(false)
			T.expect(RateLimiter.checkArgs(true)).toBe(false)
		end)

		T.it("enforces the depth limit", function()
			T.expect(RateLimiter.checkArgs({ a = { b = { c = { d = 1 } } } })).toBe(true)
			local ok, reason = RateLimiter.checkArgs({ a = { b = { c = { d = { e = 1 } } } } })
			T.expect(ok).toBe(false)
			T.expect(reason).toBe("too deep")
		end)

		T.it("enforces the node limit", function()
			local big = {}
			for i = 1, 300 do
				big[i] = i
			end
			local ok, reason = RateLimiter.checkArgs({ list = big })
			T.expect(ok).toBe(false)
			T.expect(reason).toBe("too many nodes")
			local small = {}
			for i = 1, 200 do
				small[i] = i
			end
			T.expect(RateLimiter.checkArgs({ list = small })).toBe(true)
		end)

		T.it("rejects NaN, infinities and long strings", function()
			T.expect(RateLimiter.checkArgs({ n = 0 / 0 })).toBe(false)
			T.expect(RateLimiter.checkArgs({ n = math.huge })).toBe(false)
			T.expect(RateLimiter.checkArgs({ n = -math.huge })).toBe(false)
			T.expect(RateLimiter.checkArgs({ s = string.rep("x", 257) })).toBe(false)
			T.expect(RateLimiter.checkArgs({ s = string.rep("x", 256) })).toBe(true)
			T.expect(RateLimiter.checkArgs({ [string.rep("k", 65)] = 1 })).toBe(false)
		end)

		T.it("rejects mixed, sparse and oddly keyed tables", function()
			T.expect(RateLimiter.checkArgs({ 1, 2, x = 3 })).toBe(false)
			T.expect(RateLimiter.checkArgs({ [1] = "a", [3] = "c" })).toBe(false)
			T.expect(RateLimiter.checkArgs({ [0] = "zero" })).toBe(false)
			T.expect(RateLimiter.checkArgs({ [1.5] = "half" })).toBe(false)
			T.expect(RateLimiter.checkArgs({ [true :: any] = 1 })).toBe(false)
		end)

		T.it("rejects functions and cycles", function()
			T.expect(RateLimiter.checkArgs({ f = function() end })).toBe(false)
			local cyclic: { [string]: any } = {}
			cyclic.self = cyclic
			T.expect(RateLimiter.checkArgs(cyclic)).toBe(false)
		end)

		T.it("honours custom limits", function()
			local limits = { maxDepth = 1, maxNodes = 4, maxString = 3, maxKey = 2 }
			T.expect(RateLimiter.checkArgs({ ab = "xyz" }, limits)).toBe(true)
			T.expect(RateLimiter.checkArgs({ ab = "wxyz" }, limits)).toBe(false)
			T.expect(RateLimiter.checkArgs({ abc = 1 }, limits)).toBe(false)
			T.expect(RateLimiter.checkArgs({ a = {} }, limits)).toBe(false)
		end)
	end)
end
