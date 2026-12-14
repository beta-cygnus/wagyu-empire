local L = require("./E1_Lib")
return function(t)
	t.test("probe", function(g)
		local p = g:join()
		local c = g:clientState(p)
		print("derived", c.derived ~= nil, c.derived and c.derived.quests ~= nil)
		local tut = L.tut(g, p)
		print("tut", tut and tut.questId)
		local s = g:serverState(p)
		print("server tut", s.derived and s.derived.quests and s.derived.quests.tutorial and s.derived.quests.tutorial.questId)
		g:advance(2)
		tut = L.tut(g, p)
		print("tut2", tut and tut.questId)
		local ks = {} for k in pairs(g:serverState(p).derived) do table.insert(ks, k) end print("derived keys", table.concat(ks, " "))
		for _, e in ipairs(g:errors()) do print("ERR", e.realm, string.sub(tostring(e.message), 1, 300)) end
		for i, w in ipairs(g.world.report.warnings) do if i < 8 then print("WARN", string.sub(tostring(w), 1, 300)) end end
	end)
end
