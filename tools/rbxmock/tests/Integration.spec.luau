--!nonstrict
-- MI integration: what Mock.new builds by default, the options that leave pieces out, and the core changes
-- requested in tools/rbxmock/requests/{M2,M3a,M3b}.md.
local Mock = require("../Mock")
local D = require("../DataTypes")
local Enums = require("../Enums")

return function(t)
	local function bare(opts)
		opts = opts or {}
		opts.root = "tools/rbxmock/tests/.tmp"
		opts.project = opts.project or { name = "Empty", tree = { ["$className"] = "DataModel" } }
		return Mock.new(opts)
	end

	t.test("Mock.new installs the class database, platform and visual services by default", function()
		local w = bare()
		t.ok(w.classes ~= nil, "class database")
		t.eq(w.strict, "warn")
		t.ok(w.datastore ~= nil and w.market ~= nil and w.platform ~= nil, "platform services")
		t.ok(w.m3b ~= nil and w.m3b.Gui ~= nil and w.m3b.TweenService ~= nil, "visual services")
		t.ok(w.input and w.input.click and w.input.type and w.input.key and w.input.trigger, "input helpers")
		t.eq(#w.report.errors, 0)
		t.eq(#w.report.unknown, 0)
	end)

	t.test("options leave each piece out", function()
		local w = bare({ classes = false, platform = false, visual = false })
		t.ok(w.classes == nil and w.datastore == nil and w.m3b == nil)
		local w2 = bare({ loadServices = false })
		t.ok(w2.classes ~= nil and w2.datastore == nil and w2.m3b == nil)
		local w3 = bare({ visual = false })
		t.ok(w3.datastore ~= nil and w3.m3b == nil)
		local w4 = bare({ loadServices = false, platform = true })
		t.ok(w4.datastore ~= nil and w4.m3b == nil)
		local w5 = bare({ strict = "error" })
		t.eq(w5.strict, "error")
		t.throws(function()
			w5.lib.new("Part").NoSuchProperty = 1
		end, "not a valid member")
	end)

	t.test("world:click / type / key / trigger run the interaction services' implementations", function()
		local w = bare()
		local seen = {}
		for _, n in ipairs({ "click", "type", "key", "trigger" }) do
			local orig = w.input[n]
			w.input[n] = function(...)
				seen[n] = true
				return orig(...)
			end
		end
		-- call through the Mock methods themselves (the services also shadow them with instance fields)
		local p = w:addPlayer({ userId = 7 })
		w:startClient(p)
		local pg = w.lib.findChild(p, "PlayerGui")
		local sg = w.lib.new("ScreenGui")
		sg.Parent = pg
		local b = w.lib.new("TextButton")
		b.Size = D.UDim2.fromOffset(50, 50)
		b.Parent = sg
		local box = w.lib.new("TextBox")
		box.Parent = sg
		Mock.World.click(w, b)
		Mock.World.type(w, box, "hi")
		Mock.World.key(w, p, D.Enum.KeyCode.E, true)
		local part = w.lib.new("Part")
		part.Parent = w.workspace
		local prompt = w.lib.new("ProximityPrompt")
		prompt.Parent = part
		Mock.World.trigger(w, prompt, p)
		t.eq(seen, { click = true, type = true, key = true, trigger = true })
		t.eq(box.Text, "hi")
	end)

	t.test("buttons and text boxes are Active by default under the class database", function()
		local w = bare()
		t.eq(w.lib.new("TextButton").Active, true)
		t.eq(w.lib.new("ImageButton").Active, true)
		t.eq(w.lib.new("TextBox").Active, true)
		t.eq(w.lib.new("Frame").Active, false)
	end)

	t.test("every enum item the game can see carries the value in Enums.luau (no stale seed values)", function()
		Mock.defaultClasses()
		local bad = {}
		for enumName, items in pairs(Enums) do
			for itemName, value in pairs(items) do
				local item = D.Enum[enumName]:FromName(itemName)
				if item == nil or item.Value ~= value then
					table.insert(bad, enumName .. "." .. itemName)
				end
			end
		end
		table.sort(bad)
		t.eq(bad, {})
		t.eq(D.Enum.HumanoidStateType.Seated.Value, 13)
	end)

	t.test("integration enums exist: LightingStyle, ReverbType, RtlTextSupport, BulkMoveMode, CurrencyType, TeleportResult", function()
		local w = bare()
		t.eq(w.game:GetService("Lighting").LightingStyle, D.Enum.LightingStyle.Realistic)
		t.eq(w.game:GetService("SoundService").AmbientReverb, D.Enum.ReverbType.NoReverb)
		t.eq(w.game:GetService("StarterGui").RtlTextSupport, D.Enum.RtlTextSupport.Default)
		t.eq(D.Enum.BulkMoveMode.FireCFrameChanged.Value, 1)
		t.eq(D.Enum.CurrencyType.Robux.Value, 1)
		t.eq(D.Enum.TeleportResult.GameFull.Value, 4)
		t.eq(#w.report.unknown, 0)
	end)

	t.test("permissive mode knows the DataStore / Pages hierarchy and that UserService is a service", function()
		local w = bare({ classes = false })
		t.ok(w.lib.isA("OrderedDataStore", "GlobalDataStore"))
		t.ok(w.lib.isA("DataStorePages", "Pages"))
		t.ok(w.lib.isA("FriendPages", "Pages"))
		t.throws(function()
			w.lib.new("UserService")
		end, "Unable to create")
		t.ok(w.game:GetService("UserService") ~= nil)
	end)

	t.test("lib.propHooks see every write, Name and Parent included, with old and new values", function()
		local w = bare({ classes = false, loadServices = false })
		local log = {}
		table.insert(w.lib.propHooks, function(inst, key, old, new)
			table.insert(log, key .. ":" .. tostring(old) .. ">" .. tostring(new))
		end)
		local f = w.lib.new("Folder")
		f.Name = "A"
		f.Name = "A"
		f:SetAttribute("x", 1)
		local v = w.lib.new("IntValue")
		v.Value = 3
		t.eq(log, { "Name:Folder>A", "Value:0>3" })
	end)

	t.test("UIListLayout with SortOrder = Name re-sorts after a rename", function()
		local w = bare()
		local p = w:addPlayer({ userId = 9 })
		local sg = w.lib.new("ScreenGui")
		sg.Parent = w.lib.findChild(p, "PlayerGui")
		local holder = w.lib.new("Frame")
		holder.Size = D.UDim2.fromOffset(100, 300)
		holder.Parent = sg
		local l = w.lib.new("UIListLayout")
		l.SortOrder = D.Enum.SortOrder.Name
		l.Parent = holder
		local a, b = w.lib.new("Frame"), w.lib.new("Frame")
		a.Name, b.Name = "a", "b"
		a.Size, b.Size = D.UDim2.fromOffset(10, 10), D.UDim2.fromOffset(10, 10)
		a.Parent, b.Parent = holder, holder
		w:step()
		t.ok(a.AbsolutePosition.Y < b.AbsolutePosition.Y, "a above b")
		a.Name = "c"
		w:step()
		t.ok(a.AbsolutePosition.Y > b.AbsolutePosition.Y, "renamed a sorts below b")
	end)

	t.test("a rejoin starts a clean client: the old session's threads, connections and queues stay dead", function()
		local w = t.world({ files = {
			["src/server/Main.server.luau"] = [[
				local ev = Instance.new("RemoteEvent")
				ev.Name = "Ping"
				ev.Parent = game:GetService("ReplicatedStorage")
			]],
			["src/client/Main.client.luau"] = [[
				local uid = game:GetService("Players").LocalPlayer.UserId
				local ev = game:GetService("ReplicatedStorage"):WaitForChild("Ping")
				ev.OnClientEvent:Connect(function()
					workspace:SetAttribute("pings", (workspace:GetAttribute("pings") or 0) + 1)
				end)
				while true do
					task.wait(1)
					workspace:SetAttribute("loops", (workspace:GetAttribute("loops") or 0) + 1)
				end
			]],
		} })
		w:startServer()
		local p = w:addPlayer({ userId = 5 })
		w:startClient(p)
		w:advance(3)
		w:removePlayer(p)
		w:advance(3)
		local loopsAfterLeave = w.workspace:GetAttribute("loops")
		t.eq(loopsAfterLeave, 3)
		local p2 = w:addPlayer({ userId = 5 })
		w:startClient(p2)
		w:advance(3)
		t.eq(w.workspace:GetAttribute("loops"), 6, "one loop per second, not two")
		w:inRealm("server", function()
			w.game.ReplicatedStorage.Ping:FireClient(p2)
		end)
		w:flush()
		t.eq(w.workspace:GetAttribute("pings"), 1, "the old session's handler is gone")
		t.eq(#w.report.errors, 0)
	end)

	t.test("world.requireHooks see each module load once per realm, with its file", function()
		local w = t.world({ files = {
			["src/shared/Thing.luau"] = "return { n = 1 }",
			["src/server/Main.server.luau"] = "require(game:GetService('ReplicatedStorage').Shared.Thing)",
		} })
		local seen = {}
		w.requireHooks = { function(_inst, realm, value, file)
			table.insert(seen, realm .. ":" .. tostring(file) .. ":" .. tostring(value.n))
		end }
		w:startServer()
		w:require(w.game.ReplicatedStorage.Shared.Thing, "server")
		w:require(w.game.ReplicatedStorage.Shared.Thing, "client:1")
		t.eq(seen, { "server:src/shared/Thing.luau:1", "client:1:src/shared/Thing.luau:1" })
	end)

	t.test("respawn resets PlayerGui guis with ResetOnSpawn = true and keeps the others", function()
		local w = bare()
		local starter = w.lib.new("ScreenGui")
		starter.Name = "FromStarter"
		starter.Parent = w.services.StarterGui
		local p = w:addPlayer({ userId = 11 })
		w:startClient(p)
		local pg = w.lib.findChild(p, "PlayerGui")
		local keep = w.lib.new("ScreenGui")
		keep.Name = "Keep"
		keep.ResetOnSpawn = false
		keep.Parent = pg
		local drop = w.lib.new("ScreenGui")
		drop.Name = "Drop"
		drop.Parent = pg
		local before = pg:FindFirstChild("FromStarter")
		t.ok(before ~= nil)
		w:inRealm("server", function()
			p:LoadCharacter()
		end)
		t.ok(pg:FindFirstChild("Keep") == keep, "ResetOnSpawn = false survives")
		t.ok(pg:FindFirstChild("Drop") == nil, "ResetOnSpawn = true is destroyed")
		local after = pg:FindFirstChild("FromStarter")
		t.ok(after ~= nil and after ~= before, "StarterGui copy re-cloned")
	end)
end
