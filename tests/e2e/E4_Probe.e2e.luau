--!nonstrict
-- E4 scratch probe (temporary): environment discovery for the multiplayer / world tests.
return function(t)
	t.test("probe eight players speed", function(g)
		local c0 = os.clock()
		local ps = {}
		for i = 1, 8 do
			ps[i] = g:join({ userId = 410 + i })
		end
		print("join8 real s", os.clock() - c0)
		c0 = os.clock()
		g:advance(30)
		print("advance30 real s", os.clock() - c0)
		c0 = os.clock()
		g.world:advance(30, 0.1)
		print("advance30@0.1 real s", os.clock() - c0)
		local lib = g.world.lib
		local plot1 = g.world.workspace.World.Plots.Plot1
		print("summary", plot1:GetAttribute("Summary"))
		print("errors", #g.world.report.errors, "warnings", #g.world.report.warnings)
		for i, w in ipairs(g.world.report.warnings) do
			if i <= 10 then
				print("W", w)
			end
		end
		print("descendants ws", #lib.descendants(g.world.workspace))
		-- what each client's world shows
		for _, cw in ipairs(g.world.workspace:GetChildren()) do
			if cw.Name == "ClientWorld" then
				print("CW", lib.rec(cw).localRealm, #lib.descendants(cw))
			end
		end
	end)
end
