--!strict
local TestKit = require("../TestKit")
local Signal = require("../../src/shared/Core/Lib/Signal")

return function(T: TestKit.T)
	local expect = T.expect

	T.describe("Signal", function()
		T.it("fires handlers in connection order with all arguments", function()
			local s = Signal.new()
			local log = {}
			s:connect(function(a, b)
				table.insert(log, "1:" .. tostring(a) .. tostring(b))
			end)
			s:connect(function(a, b)
				table.insert(log, "2:" .. tostring(a) .. tostring(b))
			end)
			s:fire("x", 7)
			expect(log).toEqual({ "1:x7", "2:x7" })
			expect(s:connectionCount()).toBe(2)
		end)

		T.it("disconnect works as a method or a plain call and is idempotent", function()
			local s = Signal.new()
			local hits = 0
			local c1 = s:connect(function()
				hits += 1
			end)
			local c2 = s:connect(function()
				hits += 10
			end)
			c1:disconnect()
			c2.disconnect()
			c2.disconnect()
			s:fire()
			expect(hits).toBe(0)
			expect(c1.connected).toBe(false)
			expect(s:connectionCount()).toBe(0)
		end)

		T.it("once fires a single time", function()
			local s = Signal.new()
			local hits = 0
			s:once(function()
				hits += 1
			end)
			s:fire()
			s:fire()
			expect(hits).toBe(1)
		end)

		T.it("a throwing handler does not stop the others; the error is re-raised", function()
			local s = Signal.new()
			local after = false
			s:connect(function()
				error("bad handler")
			end)
			s:connect(function()
				after = true
			end)
			expect(function()
				s:fire()
			end).toThrow("bad handler")
			expect(after).toBe(true)
		end)

		T.it("a handler disconnected during a fire is skipped", function()
			local s = Signal.new()
			local hitB = false
			local cB: any
			s:connect(function()
				cB:disconnect()
			end)
			cB = s:connect(function()
				hitB = true
			end)
			s:fire()
			expect(hitB).toBe(false)
		end)

		T.it("a handler connected during a fire waits for the next fire", function()
			local s = Signal.new()
			local late = 0
			s:once(function()
				s:connect(function()
					late += 1
				end)
			end)
			s:fire()
			expect(late).toBe(0)
			s:fire()
			expect(late).toBe(1)
		end)

		T.it("destroy disconnects everything and later connects are inert", function()
			local s = Signal.new()
			local hits = 0
			local c = s:connect(function()
				hits += 1
			end)
			s:destroy()
			local late = s:connect(function()
				hits += 1
			end)
			s:fire()
			expect(hits).toBe(0)
			expect(c.connected).toBe(false)
			expect(late.connected).toBe(false)
		end)

		T.it("connect rejects non-functions", function()
			local s = Signal.new()
			expect(function()
				s:connect(5 :: any)
			end).toThrow("expects a function")
		end)
	end)
end
