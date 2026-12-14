--!nonstrict
-- E4: instances a client creates are visible only to that client (Roblox: client-made instances never replicate).
return function(t)
	t.test("client-made instances are hidden from the server and other clients", function()
		local w = t.world()
		local ws = w.workspace
		local Instance = w.envBase.Instance
		local made = w:inRealm("client:1", function()
			local f = Instance.new("Folder")
			f.Name = "ClientWorld"
			local p = Instance.new("Part")
			p.Name = "Inner"
			p.Parent = f
			f.Parent = ws
			return f
		end)
		-- the creating client sees it, by name, children and descendants
		t.ok(w:inRealm("client:1", function()
			return ws:FindFirstChild("ClientWorld") == made and ws:FindFirstChild("Inner", true) ~= nil
		end))
		-- the server and another client do not
		t.eq(w:inRealm("server", function()
			return ws:FindFirstChild("ClientWorld")
		end), nil)
		t.eq(w:inRealm("client:2", function()
			local n = 0
			for _, d in ipairs(ws:GetDescendants()) do
				if d.Name == "ClientWorld" or d.Name == "Inner" then
					n += 1
				end
			end
			return n
		end), 0)
		-- a second client creates its own folder of the same name; each realm resolves its own
		local other = w:inRealm("client:2", function()
			local f = Instance.new("Folder")
			f.Name = "ClientWorld"
			f.Parent = ws
			return ws:WaitForChild("ClientWorld", 1)
		end)
		t.ok(other ~= nil and other ~= made)
		t.ok(w:inRealm("client:1", function()
			return ws.ClientWorld == made
		end))
		-- server-made instances stay visible to every client; the test thread sees everything
		w:inRealm("server", function()
			local s = Instance.new("Folder")
			s.Name = "Shared"
			s.Parent = ws
		end)
		t.ok(w:inRealm("client:2", function()
			return ws:FindFirstChild("Shared") ~= nil
		end))
		local count = 0
		for _, c in ipairs(ws:GetChildren()) do
			if c.Name == "ClientWorld" then
				count += 1
			end
		end
		t.eq(count, 2)
	end)
end
