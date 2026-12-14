--!nonstrict
-- E4 scratch probe (temporary): environment discovery for the multiplayer / world tests.
local L = require("./E4_Lib")
return function(t)
	t.test("probe ticker after A5", function(g)
		local a = g:join({ userId = 4501 })
		local b = g:join({ userId = 4502 })
		local ca = L.countGlobals(g, b)
		t.ok(g:openScreen(a, "CalfShop"))
		g:tap(a, "CalfShop.Buy")
		g:expectWait(function()
			return next(g:serverState(a).herd.cows) ~= nil
		end, 5)
		g:closeScreen(a, "CalfShop")
		local cowId, label = L.makeA5Cow(g, a)
		print("label", label)
		local ok, r = g:command(a, "Market.SellCow", { cowId = cowId })
		print("sold", ok, type(r) == "table" and r.grade and r.grade.label)
		for i = 1, 16 do
			g:advance(1)
			local tk = g:findHint(b, "Hud.Ticker")
			print(i, "B ticker:", tk and L.texts(g, tk), "A ticker:", L.texts(g, g:findHint(a, "Hud.Ticker") or g.world.workspace), ca["Global.A5Landed"])
		end
		for _, o in ipairs(g.world.report.output) do
			if string.find(o, "A5", 1, true) then
				print("OUT", o)
			end
		end
	end)
end
