local L = require("./E1_Lib")
return function(t)
	t.test("probe", function(g)
		local p = g:join()
		local app = g:app(p)
		L.buyCalf(g, p)
		L.buyCalf(g, p)
		-- force the tutorial forward through real claims (setup)
		g:inServer(function()
			local s = g:serverState(p, true)
			s.stats["care.actions"] = 3
		end)
		for i = 1, 4 do
			g.world:advance(1.5, 0.1)
			local tut = L.tut(g, p)
			print("tut", tut.questId, tut.ready)
			if tut.ready then
				print("claim", g:command(p, "Quests.Claim", { questId = tut.questId }))
			end
		end
		g.world:advance(2, 0.1)
		print("now", L.tut(g, p).questId, L.tut(g, p).ready)
		local carrier = L.worldCarrier(g, "World.Cow")
		local prompt = L.walkTo(g, p, carrier, "DetailPrompt")
		print("detail prompt", prompt and prompt:GetFullName())
		if prompt then print("trigger", g.world.input.trigger(prompt, p)) end
		g.world:advance(1.5, 0.1)
		print("CowDetail open", app.Screens.isOpen("CowDetail"), "top", app.Screens.top(), "current", app.Screens.current())
		local feed = g:findHint(p, "CowDetail.Feed")
		print("feed hint visible", feed ~= nil, feed and tostring(app.Hints.rect(feed)))
		local lib = g.world.lib
		for _, d in ipairs(lib.descendants(g:gui(p))) do
			if lib.rec(d).attrs.HintId == "CowDetail.Feed" then print("feed elem", d:GetFullName(), "visible", g:visible(d), "abs", tostring(d.AbsolutePosition), tostring(d.AbsoluteSize)) end
		end
		print("pointed", L.pointed(g, p))
		print("bubble", L.bubble(g, p))
		local vp = workspace and nil
		for _, e in ipairs(g:errors()) do print("ERR", e.realm, string.sub(tostring(e.message), 1, 200)) end
	end)
end
