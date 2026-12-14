--!nonstrict
-- TEMPORARY exploration probe (E2). Deleted before the round ends.
return function(t)
	local spec = require("./E2_EveryScreen.e2e")
	local fake = setmetatable({ test = function() end }, { __index = t })
	spec(fake)
	local H = fake.E2_helpers
	t.test("probe rich desktop", function(g)
		local p = g:join({ viewport = { 1920, 1080 } })
		local r = H.richSave(g, p)
		print("FAILED " .. table.concat(r.failed, " "))
		print("GRANTED " .. table.concat(r.granted, " "))
		local s = g:serverState(p)
		local n = 0
		for _ in pairs(s.herd.cows) do
			n += 1
		end
		print("COWS " .. n .. " yen " .. s.wallet.yen)
		local app = g:app(p)
		print("TOP " .. tostring(app.Screens.top()))
		H.closeAll(g, p)
		for _, e in ipairs(H.errorsSince(g, 0)) do
			print("E " .. e)
		end
	end)
end
