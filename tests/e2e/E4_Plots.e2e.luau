--!nonstrict
-- E4 multiplayer: plots. Eight players get eight plots, the ninth plays without one, a leaving player's plot
-- is released and reused, plots show their owner's public ranch summary and follow the owner's progress on
-- every client.   node tools/luau-node/run.mjs --co tests/e2e/run.luau E4_Plots
local L = require("./E4_Lib")

return function(t)
	t.test("eight players get eight plots, the ninth plays without one, a freed plot is reused", function(g)
		local ps = L.joinMany(g, 8, 4100)
		local seen = {}
		for _, p in ipairs(ps) do
			local idx = p:GetAttribute("PlotIndex")
			t.ok(type(idx) == "number" and idx >= 1 and idx <= 8, p.Name .. " has a plot index")
			t.ok(not seen[idx], "plot " .. tostring(idx) .. " assigned once")
			seen[idx] = true
			local a = L.plotAttrs(g, idx)
			t.eq(a.owner, p.UserId, "plot owner id")
			t.eq(a.name, p.DisplayName, "plot owner name")
			-- what everybody sees on the ranch sign
			local sign = L.plot(g, idx).Sign.Board
			t.ok(string.find(L.texts(g, sign), p.DisplayName, 1, true), "sign shows the owner: " .. L.texts(g, sign))
			-- the character was sent to its own ranch
			local spawn = L.plot(g, idx).Anchors.Spawn
			local pos = L.rootPos(p)
			t.ok(pos and (pos - spawn.Position).Magnitude < 12, p.Name .. " stands on its own ranch")
			-- the client knows which plot is its own
			local cw = L.clientWorld(g, p)
			t.ok(cw, "client world built for " .. p.Name)
			local own = cw.Plots:FindFirstChild("Plot" .. idx)
			t.ok(own and own:GetAttribute("IsLocal") == true, "client marks plot " .. idx .. " as its own")
		end
		-- the valley board in town lists every rancher
		g:advance(6)
		local valley = L.texts(g, g.world.workspace.World.Town.Leaderboards.Board_valley)
		for _, p in ipairs(ps) do
			t.ok(string.find(valley, p.DisplayName, 1, true), "valley board lists " .. p.DisplayName .. ": " .. valley)
		end

		-- a ninth player (above the designed server size of 8): plays from the HUD without a ranch plot
		local p9 = g:join({ userId = 4109, name = "Ranch4109" })
		t.ok(g:isReady(p9), "ninth player gets the HUD")
		t.eq(p9:GetAttribute("PlotIndex"), nil, "ninth player has no plot")
		t.ok(g:serverState(p9) ~= nil, "ninth player has a session")
		local warned = false
		for _, w in ipairs(g.world.report.warnings) do
			if string.find(w, "no free plot", 1, true) then
				warned = true
			end
		end
		t.ok(warned, "PlotService reports the full valley")
		-- every plot still belongs to its original owner
		for _, p in ipairs(ps) do
			t.eq(L.plotAttrs(g, p:GetAttribute("PlotIndex")).owner, p.UserId)
		end

		-- a leaving player's plot is released on the server and on every client
		local leaver = ps[3]
		local freed = leaver:GetAttribute("PlotIndex")
		g:leave(leaver)
		g:expectWait(function()
			local a = L.plotAttrs(g, freed)
			return a.owner == 0 and a.name == "" and a.summary == ""
		end, 5, "plot " .. freed .. " released")
		t.ok(string.find(L.texts(g, L.plot(g, freed).Sign.Board), "Unclaimed", 1, true), "sign shows the plot vacant")
		g:expectWait(function()
			local cw = L.clientWorld(g, ps[1])
			local v = cw and cw.Plots:FindFirstChild("Plot" .. freed)
			return v ~= nil and (v:GetAttribute("OwnerUserId") or 0) == 0
		end, 5, "other clients show plot " .. freed .. " vacant")

		-- the next player to join takes the freed plot (lowest free index)
		local p10 = g:join({ userId = 4110, name = "Ranch4110" })
		t.eq(p10:GetAttribute("PlotIndex"), freed, "newcomer gets the freed plot")
		t.eq(L.plotAttrs(g, freed).owner, p10.UserId)
		t.ok(string.find(L.texts(g, L.plot(g, freed).Sign.Board), p10.DisplayName, 1, true), "sign shows the new owner")
		g:advance(6)
		local valley2 = L.texts(g, g.world.workspace.World.Town.Leaderboards.Board_valley)
		t.ok(not string.find(valley2, leaver.DisplayName, 1, true), "valley board dropped the leaver")
		t.ok(string.find(valley2, p10.DisplayName, 1, true), "valley board lists the newcomer")
		g:expectNoErrors({ allow = {} })
	end)

	t.test("a plot shows its owner's herd on every client and follows the owner's progress", function(g)
		local a = g:join({ userId = 4201, name = "Ranch4201" })
		local b = g:join({ userId = 4202, name = "Ranch4202" })
		local ia, ib = a:GetAttribute("PlotIndex"), b:GetAttribute("PlotIndex")
		t.ok(ia and ib and ia ~= ib, "two plots")
		g:expectWait(function()
			local s = L.summary(g, ia)
			return s ~= nil and s.cowCount == 0
		end, 5, "empty summary published")

		-- A buys a calf through the Calf Shop
		t.ok(g:openScreen(a, "CalfShop"), "CalfShop opens")
		g:tap(a, "CalfShop.Buy")
		g:expectWait(function()
			local s = L.summary(g, ia)
			return s ~= nil and s.cowCount == 1 and #s.cows == 1
		end, 6, "summary shows the calf")
		local cowId = next(g:serverState(a).herd.cows)
		local s = L.summary(g, ia)
		t.eq(s.cows[1].id, cowId, "summary cow id")
		t.eq(s.cows[1].stage, "calf")
		-- the summary never carries private data
		t.ok(s.cows[1].name == nil and s.wallet == nil and s.cows[1].genes == nil, "summary is public data only")

		-- A's client: an own cow model (from its state); B's client: a look-only cow (from the summary)
		g:closeScreen(a, "CalfShop")
		g:expectWait(function()
			return #L.cowModels(g, a, ia) == 1 and #L.cowModels(g, b, ia) == 1
		end, 8, "both clients render A's calf")
		local mineA = L.cowModels(g, a, ia)[1]
		local seenB = L.cowModels(g, b, ia)[1]
		t.eq(mineA:GetAttribute("Own"), true, "A's own cow")
		t.eq(mineA:GetAttribute("CowId"), cowId)
		t.ok(seenB:GetAttribute("Own") ~= true, "B sees a neighbour's cow")
		t.eq(seenB:GetAttribute("BreedId"), mineA:GetAttribute("BreedId"), "same breed on both clients")
		t.eq(#L.cowModels(g, b, ib), 0, "B's own pasture is empty")
		t.eq(#L.cowModels(g, a, ib), 0, "A sees B's empty pasture")

		-- A progresses: a second calf and growth (server fast-forward, the time-skip path)
		t.ok(g:openScreen(a, "CalfShop"))
		g:tap(a, "CalfShop.Buy")
		g:closeScreen(a, "CalfShop")
		g:expectWait(function()
			return #L.cowModels(g, b, ia) == 2
		end, 8, "B sees A's second calf")
		local size0 = L.summary(g, ia).cows[1].size
		local GameService = g:_module("src/server/Services/GameService.luau", "server")
		g:inServer(function()
			GameService.fastForward(a, 1800)
		end)
		g:expectWait(function()
			local s2 = L.summary(g, ia)
			return s2 ~= nil and s2.cows[1].size > size0
		end, 8, "summary sizes grow with the herd")
		local stageNow = g:serverState(a).herd.cows[cowId].stage
		g:expectWait(function()
			for _, m in ipairs(L.cowModels(g, b, ia)) do
				if m:GetAttribute("Stage") == stageNow then
					return true
				end
			end
			return false
		end, 8, "B's view of A's cow follows its stage (" .. tostring(stageNow) .. ")")
		g:expectNoErrors()
	end)
end
