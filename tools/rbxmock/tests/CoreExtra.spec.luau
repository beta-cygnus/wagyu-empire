--!nonstrict
-- Integration coverage added by the mock-core integrator: scheduler ordering, yields across remotes and
-- WaitForChild, realm separation, marshalling of datatypes / instances, script loading edge cases,
-- Clone / Destroy semantics.

return function(t)
	t.test("scheduler ordering: spawn inline, defers FIFO (nested ones too), delay(0) waits for a step", function()
		local w = t.world()
		local task = w.envBase.task
		local log = {}
		w:inRealm("server", function()
			task.defer(function()
				table.insert(log, "d1")
				task.defer(function()
					table.insert(log, "d3")
				end)
			end)
			task.spawn(function()
				table.insert(log, "s1")
			end)
			task.defer(function()
				table.insert(log, "d2")
			end)
			task.delay(0, function()
				table.insert(log, "t0")
			end)
			table.insert(log, "body")
		end)
		t.eq(log, { "s1", "body", "d1", "d2", "d3" })
		w:step()
		t.eq(log, { "s1", "body", "d1", "d2", "d3", "t0" })
	end)

	t.test("timers with equal due time keep creation order across realms; cancel removes a waiter", function()
		local w = t.world()
		local p = w:addPlayer({ userId = 3, name = "C" })
		w:startClient(p)
		local task = w.envBase.task
		local log = {}
		local victim
		w:inRealm("client:3", function()
			task.delay(1, function()
				table.insert(log, "c1:" .. w.scheduler:currentRealm())
			end)
		end)
		w:inRealm("server", function()
			task.delay(1, function()
				table.insert(log, "s1:" .. w.scheduler:currentRealm())
			end)
			victim = task.delay(1, function()
				table.insert(log, "never")
			end)
			task.delay(0.5, function()
				table.insert(log, "half")
			end)
		end)
		w:inRealm("server", function()
			task.cancel(victim)
		end)
		w:advance(1.1, 0.1)
		t.eq(log, { "half", "c1:client:3", "s1:server" })
	end)

	t.test("yields: InvokeServer waits for a handler that itself waits; WaitForChild resumes on parent", function()
		local w = t.world()
		local task = w.envBase.task
		local rs = w.game:GetService("ReplicatedStorage")
		local rf = w.lib.new("RemoteFunction")
		rf.Name = "F"
		rf.Parent = rs
		local p = w:addPlayer({ userId = 7, name = "Seven" })
		w:startClient(p)
		w:inRealm("server", function()
			rf.OnServerInvoke = function(player, x)
				task.wait(2)
				return x * 2, player.Name
			end
		end)
		local t0 = w:now()
		local a, b = w:inRealm("client:7", function()
			return rf:InvokeServer(21)
		end)
		t.eq(a, 42)
		t.eq(b, "Seven")
		t.ok(w:now() - t0 >= 2 - 1e-6, "virtual time advanced while the server waited")

		local got = "unset"
		w:inRealm("server", function()
			task.spawn(function()
				got = rs:WaitForChild("Late", 5)
			end)
		end)
		t.eq(got, "unset")
		w:advance(1)
		local f = w.lib.new("Folder")
		f.Name = "Late"
		f.Parent = rs
		w:flush()
		w:step()
		t.ok(got == f, "WaitForChild returned the new child")

		local timedOut = "unset"
		w:inRealm("server", function()
			task.spawn(function()
				timedOut = rs:WaitForChild("Never", 2)
			end)
		end)
		w:advance(2.5)
		t.eq(timedOut, nil)
	end)

	t.test("realms: module cache, _G and shared per realm; LocalPlayer only on clients", function()
		local w = t.world({
			files = {
				["src/shared/Mod.luau"] = [[
_G.loads = (_G.loads or 0) + 1
shared.seen = (shared.seen or 0) + 1
local RunService = game:GetService("RunService")
return { loads = _G.loads, side = RunService:IsServer() and "server" or "client", lp = game:GetService("Players").LocalPlayer }
]],
			},
		})
		local p = w:addPlayer({ userId = 9, name = "Nine" })
		w:startClient(p)
		local mod = w.game:GetService("ReplicatedStorage").Shared.Mod
		local s1 = w:require(mod, "server")
		local s2 = w:require(mod, "server")
		local c1 = w:require(mod, "client:9")
		t.ok(s1 == s2, "cached once per realm")
		t.ok(s1 ~= c1, "each realm gets its own module instance")
		t.eq(s1.loads, 1)
		t.eq(c1.loads, 1)
		t.eq(s1.side, "server")
		t.eq(c1.side, "client")
		t.eq(s1.lp, nil)
		t.ok(c1.lp == p)
	end)

	t.test("remotes: datatypes keep their type, instances cross by reference, nested mixed tables report", function()
		local w = t.world()
		local D = w.D
		local rs = w.game:GetService("ReplicatedStorage")
		local re = w.lib.new("RemoteEvent")
		re.Name = "E"
		re.Parent = rs
		local p = w:addPlayer({ userId = 4, name = "Four" })
		w:startClient(p)
		local got = nil
		w:inRealm("server", function()
			re.OnServerEvent:Connect(function(_, v)
				got = v
			end)
		end)
		local part = w.lib.new("Part")
		part.Parent = w.workspace
		local loose = w.lib.new("Part") -- not in the DataModel: arrives as nil over the network
		local before = #w.report.marshal
		w:inRealm("client:4", function()
			re:FireServer({
				pos = D.Vector3.new(1, 2, 3),
				cf = D.CFrame.new(4, 5, 6),
				color = D.Color3.fromRGB(255, 0, 0),
				part = part,
				loose = loose,
				nested = { { 1, 2, k = 3 } },
			})
		end)
		t.eq(got.loose, nil)
		t.ok(got ~= nil, "delivered")
		t.eq(D.typeof(got.pos), "Vector3")
		t.ok(got.pos == D.Vector3.new(1, 2, 3))
		t.eq(D.typeof(got.cf), "CFrame")
		t.ok(got.cf.Position == D.Vector3.new(4, 5, 6))
		t.eq(D.typeof(got.color), "Color3")
		t.ok(got.part == part, "instances by reference")
		t.eq(got.nested[1], { 1, 2 })
		t.ok(#w.report.marshal > before, "the dropped key was recorded")
	end)

	t.test("script loading: init.luau packages, StarterGui LocalScripts per client, syntax errors recorded", function()
		local project = {
			name = "LoadProject",
			tree = {
				["$className"] = "DataModel",
				ReplicatedStorage = { Shared = { ["$path"] = "src/shared" } },
				ServerScriptService = { Server = { ["$path"] = "src/server" } },
				StarterGui = { Hud = { ["$path"] = "src/gui" } },
				StarterPlayer = { StarterPlayerScripts = { Client = { ["$path"] = "src/client" } } },
			},
		}
		local w = t.world({
			project = project,
			files = {
				["src/shared/Pkg/init.luau"] = "return { name = 'pkg', child = require(script.Child), kind = script.ClassName }\n",
				["src/shared/Pkg/Child.luau"] = "return 'child of ' .. script.Parent.Name\n",
				["src/server/Main.server.luau"] = "local Pkg = require(game:GetService('ReplicatedStorage').Shared.Pkg)\nprint('pkg', Pkg.name, Pkg.child, Pkg.kind)\n",
				["src/server/Broken.server.luau"] = "local x = = 1\n",
				["src/gui/Hello.client.luau"] = "print('gui', game:GetService('Players').LocalPlayer.Name, script.Parent.Parent.Name)\n",
			},
		})
		w:startServer()
		local found = false
		for _, line in ipairs(w.report.output) do
			if line == "pkg pkg child of Pkg ModuleScript" then
				found = true
			end
		end
		t.ok(found, "init.luau package loaded: " .. table.concat(w.report.output, " | "))
		local syntax = false
		for _, e in ipairs(w.report.errors) do
			if string.find(e.message, "Broken", 1, true) then
				syntax = true
			end
		end
		t.ok(syntax, "syntax error recorded with the script name")
		for _, uid in ipairs({ 11, 12 }) do
			local pl = w:addPlayer({ userId = uid, name = "P" .. uid })
			w:startClient(pl)
		end
		local guiLines = {}
		for _, line in ipairs(w.report.output) do
			if string.sub(line, 1, 4) == "gui " then
				table.insert(guiLines, line)
			end
		end
		t.eq(guiLines, { "gui P11 PlayerGui", "gui P12 PlayerGui" })
	end)

	t.test("Clone copies attributes, tags and children but not connections; Destroy locks Parent", function()
		local w = t.world()
		w:inRealm("server", function()
			local m = w.lib.new("Model")
			m.Name = "Cow"
			local p = w.lib.new("Part")
			p.Name = "Body"
			p.Parent = m
			m:SetAttribute("Grade", "A5")
			p:AddTag("Cattle")
			local fired = 0
			p:GetPropertyChangedSignal("Name"):Connect(function()
				fired += 1
			end)
			local c = m:Clone()
			t.ok(c ~= m)
			t.eq(c.Name, "Cow")
			t.eq(c:GetAttribute("Grade"), "A5")
			t.ok(c.Parent == nil, "clone has no parent")
			local cb = c:FindFirstChild("Body")
			t.ok(cb ~= nil and cb ~= p, "children are copied")
			t.ok(cb:HasTag("Cattle"), "tags are copied")
			cb.Name = "Other"
			t.eq(fired, 0, "connections are not copied")
			p.Name = "Renamed"
			t.eq(fired, 1)

			m.Parent = w.workspace
			local destroying = 0
			m.Destroying:Connect(function()
				destroying += 1
			end)
			m:Destroy()
			t.eq(destroying, 1)
			t.ok(m.Parent == nil)
			t.ok(p.Parent == nil, "descendants are unparented too")
			t.throws(function()
				m.Parent = w.workspace
			end, "locked")
			p.Name = "AfterDestroy"
			t.eq(fired, 1, "connections are disconnected by Destroy")
		end)
	end)
end
