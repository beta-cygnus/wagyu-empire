--!nonstrict
-- TEMPORARY exploration probe (E2). Deleted before the round ends.
return function(t)
	local spec = require("./E2_EveryScreen.e2e")
	local fake = setmetatable({ test = function() end }, { __index = t })
	spec(fake)
	local H = fake.E2_helpers
	H.TRACE = true
	H.TRACE_FILE = "C:/Users/JHNgo/AppData/Local/Temp/claude/s/858390834560/scratchpad/trace.txt"
	H.LEAK_CYCLES = 5
	t.test("probe leak timing", function(g)
		H.leakSweep(g, t, { name = "desktop", viewport = { 1920, 1080 }, touch = false }, { Herd = true, Market = true, Facilities = true })
	end, { viewport = { 1920, 1080 } })
end
