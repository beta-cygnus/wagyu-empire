--!nonstrict
-- E4: world:shutdown({ keepPlayers = true }) runs BindToClose while the players are still connected (Roblox
-- order); the default keeps the old order (players removed first).
local SERVER = [[
local Players = game:GetService("Players")
game:BindToClose(function()
	workspace:SetAttribute("PlayersAtClose", #Players:GetPlayers())
	task.wait(1)
	workspace:SetAttribute("PlayersAfterWait", #Players:GetPlayers())
end)
]]

return function(t)
	t.test("keepPlayers: BindToClose sees the players, who leave afterwards", function()
		local w = t.world({ files = { ["src/server/Main.server.luau"] = SERVER } })
		w:startServer()
		w:addPlayer({ userId = 1, name = "A" })
		w:addPlayer({ userId = 2, name = "B" })
		w:advance(0.5)
		t.eq(w:shutdown({ keepPlayers = true }), true)
		t.eq(w.workspace:GetAttribute("PlayersAtClose"), 2)
		t.eq(w.workspace:GetAttribute("PlayersAfterWait"), 2)
		t.eq(#w.players, 0, "players removed after the callbacks")
	end)

	t.test("default: players are removed before BindToClose", function()
		local w = t.world({ files = { ["src/server/Main.server.luau"] = SERVER } })
		w:startServer()
		w:addPlayer({ userId = 1, name = "A" })
		w:advance(0.5)
		t.eq(w:shutdown(), true)
		t.eq(w.workspace:GetAttribute("PlayersAtClose"), 0)
	end)
end
