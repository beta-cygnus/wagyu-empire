--!nonstrict
-- End-to-end: a temporary Rojo project on disk, booted through Mock (Loader + Env + Players + remotes).

local FILES = {
	["src/shared/Counter.luau"] = [[
local Counter = { loads = 0, owner = nil }
Counter.loads += 1
return Counter
]],
	["src/shared/Util.luau"] = [[
local Counter = require("./Counter")
local Util = {}
function Util.double(x: number): number
	return x * 2
end
Util.counter = Counter
return Util
]],
	["src/shared/Bad/TwoValues.luau"] = "return 1, 2\n",
	["src/shared/Bad/Boom.luau"] = "error('module exploded')\nreturn {}\n",
	["src/shared/Bad/CycleA.luau"] = "local B = require('./CycleB')\nreturn {}\n",
	["src/shared/Bad/CycleB.luau"] = "local A = require('./CycleA')\nreturn {}\n",
	["src/server/Main.server.luau"] = [[
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = require(Shared.Util)
local Counter = require(Shared.Counter)
Counter.owner = "server"
print("server boot", Util.double(21), Util.counter == Counter, tostring(Players.LocalPlayer))
local remote = Instance.new("RemoteEvent")
remote.Name = "Hello"
remote.Parent = ReplicatedStorage
remote.OnServerEvent:Connect(function(player, msg)
	print("server got", player.Name, msg)
	remote:FireClient(player, "welcome " .. player.Name)
end)
Players.PlayerAdded:Connect(function(player)
	print("joined", player.Name, player.UserId)
end)
Players.PlayerRemoving:Connect(function(player)
	print("leaving", player.Name)
end)
game:BindToClose(function()
	task.wait(1)
	print("closed cleanly")
end)
local Sibling = require(script.Parent.Lib.Helper)
print("helper", Sibling.name)
wait(0.1)
print("after deprecated wait", typeof(Vector3.new()), os.time())
]],
	["src/server/Lib/Helper.luau"] = "return { name = script.Name .. ':' .. script.Parent.Name }\n",
	["src/server/Crash.server.luau"] = "local x = nil\nprint(x.field)\n",
	["src/client/Main.client.luau"] = [[
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Counter = require(ReplicatedStorage.Shared.Counter)
local me = Players.LocalPlayer
print("client boot", me.Name, tostring(Counter.owner), RunService:IsClient(), RunService:IsServer())
local remote = ReplicatedStorage:WaitForChild("Hello")
remote.OnClientEvent:Connect(function(msg)
	print("client got", me.Name, msg)
end)
remote:FireServer("hi from " .. me.Name)
local gui = Instance.new("ScreenGui")
gui.Name = "Hud"
local button = Instance.new("TextButton")
button.Name = "Buy"
button.Parent = gui
button.Activated:Connect(function()
	print("clicked", Players.LocalPlayer.Name, RunService:IsClient())
end)
gui.Parent = me:WaitForChild("PlayerGui")
]],
}

local function has(list, needle)
	for _, line in ipairs(list) do
		if string.find(line, needle, 1, true) then
			return true
		end
	end
	return false
end

return function(t)
	t.test("project mapping builds the instance tree with script classes", function()
		local w = t.world({ files = FILES })
		local rs = w.game:GetService("ReplicatedStorage")
		local shared = rs:FindFirstChild("Shared")
		t.ok(shared ~= nil, "ReplicatedStorage.Shared")
		t.eq(shared.ClassName, "Folder")
		t.eq(shared.Util.ClassName, "ModuleScript")
		t.eq(shared.Bad.Boom.ClassName, "ModuleScript")
		local server = w.game:GetService("ServerScriptService").Server
		t.eq(server.Main.ClassName, "Script")
		t.eq(server.Lib.Helper.ClassName, "ModuleScript")
		local client = w.game:GetService("StarterPlayer").StarterPlayerScripts.Client
		t.eq(client.Main.ClassName, "LocalScript")
		t.eq(w.workspace.FilteringEnabled, true)
		t.eq(#w.report.errors, 0)
	end)

	t.test("server boot: scripts run in the server realm, errors are isolated and recorded", function()
		local w = t.world({ files = FILES })
		w:startServer()
		local out = w.report.output
		t.ok(has(out, "server boot 42 true nil"), table.concat(out, " | "))
		t.ok(has(out, "helper Helper:Lib"), table.concat(out, " | "))
		w:advance(0.2)
		t.ok(has(out, "after deprecated wait Vector3 1765000000"), table.concat(out, " | "))
		t.ok(has(w.report.warnings, "deprecated global 'wait'"))
		t.eq(#w.report.errors, 1)
		t.eq(w.report.errors[1].realm, "server")
		t.ok(string.find(w.report.errors[1].message, "Crash.server.luau", 1, true), w.report.errors[1].message)
		t.ok(string.find(w.report.errors[1].message, "field", 1, true), w.report.errors[1].message)
	end)

	t.test("players, clients, realm-separated module caches, LocalPlayer, remotes both ways", function()
		local w = t.world({ files = FILES })
		w:startServer()
		local a = w:addPlayer({ userId = 101, name = "Rancher101" })
		t.ok(has(w.report.output, "joined Rancher101 101"))
		t.ok(a.Character ~= nil and a.Character.Parent == w.workspace, "character auto-loads")
		w:startClient(a)
		local out = w.report.output
		-- client realm has its own module instance: owner set on the server copy is not visible
		t.ok(has(out, "client boot Rancher101 nil true false"), table.concat(out, " | "))
		t.ok(has(out, "server got Rancher101 hi from Rancher101"), table.concat(out, " | "))
		t.ok(has(out, "client got Rancher101 welcome Rancher101"), table.concat(out, " | "))
		local b = w:addPlayer({ userId = 202, name = "Rancher202" })
		w:startClient(b)
		t.ok(has(out, "client got Rancher202 welcome Rancher202"))
		-- each realm loaded Counter exactly once
		local serverCounter = w:require(w.game.ReplicatedStorage.Shared.Counter, "server")
		local clientCounter = w:require(w.game.ReplicatedStorage.Shared.Counter, "client:101")
		t.ok(serverCounter ~= clientCounter)
		t.eq(serverCounter.loads, 1)
		t.eq(serverCounter.owner, "server")
		t.eq(clientCounter.owner, nil)
		t.ok(w:require(w.game.ReplicatedStorage.Shared.Counter, "server") == serverCounter)
		-- PlayerGui got the client-built gui; clicking runs the handler in that client's realm
		local button = a.PlayerGui.Hud.Buy
		t.ok(w:click(button))
		t.ok(has(out, "clicked Rancher101 true"), table.concat(out, " | "))
		button.Visible = false
		t.eq(w:click(button), false)
		w:removePlayer(a)
		t.ok(has(out, "leaving Rancher101"))
		t.eq(#w.game:GetService("Players"):GetPlayers(), 1)
		t.ok(w.scheduler:isDead("client:101"))
	end)

	t.test("require: string paths, two-value modules, errors and cycles", function()
		local w = t.world({ files = FILES })
		local bad = w.game.ReplicatedStorage.Shared.Bad
		local util = w:require(w.game.ReplicatedStorage.Shared.Util, "server")
		t.eq(util.double(4), 8)
		t.throws(function()
			w:require(bad.TwoValues, "server")
		end, "exactly one value")
		t.throws(function()
			w:require(bad.Boom, "server")
		end, "module exploded")
		t.throws(function()
			w:require(bad.CycleA, "server")
		end, "required recursively")
		t.throws(function()
			w:require("./Nope", "server", w.game.ReplicatedStorage.Shared.Util)
		end, "could not resolve")
		t.ok(w:require("./Counter", "server", w.game.ReplicatedStorage.Shared.Util) == util.counter)
		t.throws(function()
			w:require(w.workspace, "server")
		end, "invalid argument")
	end)

	t.test("modules from Source strings and Instance.new parent deprecation", function()
		local w = t.world()
		local folder = w.lib.new("Folder")
		local m = w.lib.new("ModuleScript")
		m.Name = "Inline"
		m.Source = "return { v = 7, isServer = game:GetService('RunService'):IsServer() }"
		m.Parent = folder
		local v = w:require(m, "server")
		t.eq(v.v, 7)
		t.eq(v.isServer, true)
		w:inRealm("server", function()
			local p = w.envBase.Instance.new("Part", folder)
			t.ok(p.Parent == folder)
		end)
		t.ok(has(w.report.warnings, "deprecated"))
	end)

	t.test("shutdown runs BindToClose callbacks on virtual time", function()
		local w = t.world({ files = FILES })
		w:startServer()
		w:addPlayer({ userId = 7, name = "Seven" })
		t.eq(w:shutdown(), true)
		t.ok(has(w.report.output, "leaving Seven"))
		t.ok(has(w.report.output, "closed cleanly"))
	end)

	t.test("two worlds sharing storage stay independent otherwise", function()
		local storage = {}
		local w1 = t.world({ storage = storage, jobId = "a" })
		local w2 = t.world({ storage = storage, jobId = "b" })
		t.ok(w1.storage == w2.storage)
		t.eq(w1.game.JobId, "a")
		t.eq(w2.game.JobId, "b")
		w1:advance(5, 1)
		t.eq(w2.scheduler:elapsed(), 0)
	end)
end
