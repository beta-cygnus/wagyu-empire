--!nonstrict
local Marshal = require("../Marshal")

return function(t)
	local function setup()
		local w = t.world()
		local rs = w.game:GetService("ReplicatedStorage")
		local re = w.lib.new("RemoteEvent")
		re.Name = "State"
		re.Parent = rs
		local rf = w.lib.new("RemoteFunction")
		rf.Name = "Command"
		rf.Parent = rs
		local a = w:addPlayer({ userId = 1, name = "A" })
		local b = w:addPlayer({ userId = 2, name = "B" })
		w:startClient(a)
		w:startClient(b)
		return w, re, rf, a, b
	end

	t.test("realm checks: FireServer from server and FireClient from client error", function()
		local w, re, _, a = setup()
		t.throws(function()
			w:inRealm("server", function()
				re:FireServer(1)
			end)
		end, "FireServer can only be called from the client")
		t.throws(function()
			w:inRealm("client:1", function()
				re:FireClient(a, 1)
			end)
		end, "FireClient can only be called from the server")
	end)

	t.test("client -> server: OnServerEvent gets (player, copied args) at the next resumption point", function()
		local w, re, _, a = setup()
		local got = nil
		w:inRealm("server", function()
			re.OnServerEvent:Connect(function(player, payload)
				got = { player = player, payload = payload, realm = w.scheduler:currentRealm() }
			end)
		end)
		local sent = { n = 5, list = { 1, 2 } }
		w:inRealm("client:1", function()
			re:FireServer(sent)
			t.eq(got, nil) -- not synchronous
		end)
		t.ok(got ~= nil)
		t.ok(got.player == a)
		t.eq(got.realm, "server")
		t.eq(got.payload, sent)
		t.ok(got.payload ~= sent, "deep copy, not the same table")
	end)

	t.test("server -> client: FireClient targets one realm, FireAllClients reaches every client", function()
		local w, re, _, a, b = setup()
		local log = {}
		for _, uid in ipairs({ 1, 2 }) do
			w:inRealm("client:" .. uid, function()
				re.OnClientEvent:Connect(function(kind, v)
					table.insert(log, uid .. ":" .. kind .. ":" .. tostring(v) .. ":" .. w.game:GetService("Players").LocalPlayer.Name)
				end)
			end)
		end
		w:inRealm("server", function()
			re:FireClient(b, "full", 1)
		end)
		t.eq(log, { "2:full:1:B" })
		w:inRealm("server", function()
			re:FireAllClients("patch", 2)
		end)
		t.eq(log, { "2:full:1:B", "1:patch:2:A", "2:patch:2:B" })
	end)

	t.test("events fired before anyone listens are queued and delivered on connect", function()
		local w, re, _, a = setup()
		w:inRealm("server", function()
			re:FireClient(a, "early")
		end)
		local got = {}
		w:inRealm("client:1", function()
			re.OnClientEvent:Connect(function(v)
				table.insert(got, v)
			end)
		end)
		w:flush()
		t.eq(got, { "early" })
	end)

	t.test("marshalling drops functions and metatables, keeps array part, stringifies keys, records it", function()
		local w, re = setup()
		local got = nil
		w:inRealm("server", function()
			re.OnServerEvent:Connect(function(_, v, fn)
				got = { v = v, fn = fn }
			end)
		end)
		local mixed = { 10, 20, extra = true }
		local withMeta = setmetatable({ x = 1 }, { __index = function() return 0 end })
		w:inRealm("client:1", function()
			re:FireServer({ mixed = mixed, meta = withMeta, [5] = "five", f = function() end }, function() end)
		end)
		t.eq(got.v.mixed, { 10, 20 })
		t.eq(getmetatable(got.v.meta), nil)
		t.eq(got.v.meta.x, 1)
		t.eq(got.v["5"], "five")
		t.eq(got.v.f, nil)
		t.eq(got.fn, nil)
		local problems = {}
		for _, m in ipairs(w.report.marshal) do
			table.insert(problems, m.problem)
		end
		local joined = table.concat(problems, "\n")
		t.ok(string.find(joined, "mixed table", 1, true), joined)
		t.ok(string.find(joined, "metatable dropped", 1, true), joined)
		t.ok(string.find(joined, "stringified", 1, true), joined)
		t.ok(string.find(joined, "function cannot be sent", 1, true), joined)
		t.ok(string.find(w.report.marshal[1].where, "RemoteEvent ReplicatedStorage.State:FireServer", 1, true), w.report.marshal[1].where)
	end)

	t.test("cyclic tables error at the sender", function()
		local w, re = setup()
		local cyc = {}
		cyc.self = cyc
		t.throws(function()
			w:inRealm("client:1", function()
				re:FireServer(cyc)
			end)
		end, "cyclic")
		local shared = { 1 }
		local v = Marshal.value({ a = shared, b = shared }, { report = w.report })
		t.eq(v, { a = { 1 }, b = { 1 } })
	end)

	t.test("InvokeServer yields until OnServerInvoke returns; errors propagate to the caller", function()
		local w, _, rf, a = setup()
		w:inRealm("server", function()
			rf.OnServerInvoke = function(player, name, args)
				if name == "fail" then
					error("nope")
				end
				w.envBase.task.wait(0.5)
				return true, { who = player.Name, echo = args.x }
			end
		end)
		local ok, res = w:inRealm("client:1", function()
			return rf:InvokeServer("Herd.BuyCalf", { x = 3 })
		end)
		t.eq(ok, true)
		t.eq(res, { who = "A", echo = 3 })
		t.throws(function()
			w:inRealm("client:1", function()
				return rf:InvokeServer("fail", {})
			end)
		end, "nope")
		t.ok(#w.report.errors >= 1)
		t.eq(w.report.errors[#w.report.errors].realm, "server")
	end)

	t.test("InvokeServer before OnServerInvoke is set waits for the callback", function()
		local w, _, rf = setup()
		local result = nil
		w.scheduler:spawnRealm("client:2", function()
			result = rf:InvokeServer(5)
		end)
		w:advance(1)
		t.eq(result, nil)
		w:inRealm("server", function()
			rf.OnServerInvoke = function(_, n)
				return n * 2
			end
		end)
		w:flush()
		w:step()
		t.eq(result, 10)
	end)

	t.test("InvokeClient runs OnClientInvoke in the client realm", function()
		local w, _, rf, a = setup()
		w:inRealm("client:1", function()
			rf.OnClientInvoke = function(q)
				return q .. "!" .. w.scheduler:currentRealm()
			end
		end)
		local r = w:inRealm("server", function()
			return rf:InvokeClient(a, "hi")
		end)
		t.eq(r, "hi!client:1")
	end)

	t.test("latency delays delivery by virtual time", function()
		local w = t.world({ latency = 0.1 })
		local re = w.lib.new("RemoteEvent")
		re.Parent = w.game:GetService("ReplicatedStorage")
		local p = w:addPlayer({ userId = 9 })
		w:startClient(p)
		local got = false
		w:inRealm("server", function()
			re.OnServerEvent:Connect(function()
				got = true
			end)
		end)
		w:inRealm("client:9", function()
			re:FireServer()
		end)
		t.eq(got, false)
		w:step(0.05)
		t.eq(got, false)
		w:step(0.06)
		t.eq(got, true)
	end)

	t.test("BindableEvent copies arguments; BindableFunction returns values", function()
		local w = t.world()
		local be = w.lib.new("BindableEvent")
		local bf = w.lib.new("BindableFunction")
		local orig = { a = { 1 } }
		local got = nil
		w:inRealm("server", function()
			be.Event:Connect(function(v)
				got = v
			end)
			bf.OnInvoke = function(x, y)
				return x + y, "sum"
			end
			be:Fire(orig)
		end)
		t.eq(got, orig)
		t.ok(got ~= orig)
		local s, label = w:inRealm("server", function()
			return bf:Invoke(2, 3)
		end)
		t.eq(s, 5)
		t.eq(label, "sum")
	end)
end
