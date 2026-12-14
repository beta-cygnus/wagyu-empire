local L = require("./E1_Lib")
return function(t)
	t.test("probe", function(g)
		local p = L.scenarioJoin(t, g, 32000, 12, { ["cows.sold"] = 6 })
		local app = g:app(p)
		print("tut", L.tut(g, p).questId)
		print("pointed0", L.waitPointed(g, p, 3))
		t.ok(g:openScreen(p, "Facilities"))
		g.world:advance(1.5, 0.1)
		print("pointed1", L.pointed(g, p))
		print("bubble", L.bubble(g, p))
		local lib = g.world.lib
		for _, id in ipairs({ "Facilities.butchery", "Facilities.Upgrade", "Facilities.pens", "Facilities.List" }) do
			for _, d in ipairs(lib.descendants(g:gui(p))) do
				if lib.rec(d).attrs.HintId == id then
					print(id, d.ClassName, "abs", tostring(d.AbsolutePosition), tostring(d.AbsoluteSize), "vis", g:visible(d), "rect", tostring(app.Hints.rect(d)))
				end
			end
		end
		local card = g:findHint(p, "Facilities.butchery")
		print("scrolled", L.scrollIntoView(g, p, card))
		print("after", tostring(card.AbsolutePosition), tostring(app.Hints.rect(card)))
		g.world:advance(1, 0.1)
		local id, inst = L.pointed(g, p)
		print("pointed2", id, inst and g:buttonOf(inst) and g:buttonOf(inst):GetFullName())
		print("card text", L.texts(g, p, inst))
		local lib = g.world.lib
		for _, d in ipairs(lib.descendants(inst)) do if lib.isA(lib.rec(d).class, "GuiButton") then print("btn", d:GetFullName(), g:visible(d), d.Active, L.texts(g, p, d)) end end
		if inst then print("click", g:click(p, inst)) g.world:advance(2, 0.1) end
		for i, w in ipairs(g.world.report.warnings) do if i > #g.world.report.warnings - 4 then print("WARN", string.sub(tostring(w), 1, 200)) end end
		print("butchery level", (g:serverState(p, true).facilities.levels or {}).butchery, "unlock", g:serverState(p, true).unlocks["sys.processing"])
		local vp = g.world.workspace.CurrentCamera.ViewportSize
		print("viewport", tostring(vp))
	end)
end
