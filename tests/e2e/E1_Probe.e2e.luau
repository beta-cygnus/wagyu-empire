local L = require("./E1_Lib")
return function(t)
	t.test("probe", function(g)
		local p = L.scenarioJoin(t, g, 5000, 3, {})
		local app = g:app(p)
		g:closeScreen(p, "Daily")
		L.buyCalf(g, p)
		g.world:advance(1, 0.1)
		print("tut", L.tut(g, p).questId, L.tut(g, p).ready)
		local carrier = L.worldCarrier(g, "World.Cow")
		local prompt = L.walkTo(g, p, carrier, "DetailPrompt")
		g.world.input.trigger(prompt, p)
		local feed
		for i = 1, 8 do
			g.world:advance(0.5, 0.1)
			feed = g:findHint(p, "CowDetail.Feed")
			local left = feed and feed.Parent
			while left and not left:IsA("ScrollingFrame") do left = left.Parent end
			print(i * 0.5, "open", app.Screens.isOpen("CowDetail"), "top", app.Screens.top(), "blocking", app.Screens.isBlocking(), "feedY", feed and feed.AbsolutePosition.Y, "canvas", left and tostring(left.CanvasPosition), "pointed", L.pointed(g, p), "bubble", L.bubble(g, p), "find", app.Hints.find("CowDetail.Feed") ~= nil)
		end
	end)
end
