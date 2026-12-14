--!nonstrict
local Instance = require("../Instance")
local D = require("../DataTypes")

return function(t)
	t.test("creation, defaults, member lookup order, tostring, typeof", function()
		local w = t.world()
		local new = w.lib.new
		local f = new("Folder")
		t.eq(f.Name, "Folder")
		t.eq(f.ClassName, "Folder")
		t.eq(f.Parent, nil)
		t.eq(D.typeof(f), "Instance")
		t.eq(type(f), "userdata")
		local c = new("Part")
		c.Name = "Child"
		c.Parent = f
		t.ok(f.Child == c, "child by name")
		t.ok(f:FindFirstChild("Child") == c)
		t.eq(tostring(c), "Child")
		t.ok(c:IsA("BasePart") and c:IsA("Instance") and not c:IsA("GuiObject"))
		f.Name = "Name" -- property beats child of the same name
		local named = new("Folder")
		named.Name = "Name"
		named.Parent = f
		t.eq(f.Name, "Name")
		t.eq(new("Frame").Visible, true)
		t.eq(new("IntValue").Value, 0)
		t.throws(function()
			f.ClassName = "X"
		end, "read only")
		t.throws(function()
			new("Players")
		end, "Unable to create")
	end)

	t.test("hierarchy signals fire in order with the right arguments", function()
		local w = t.world()
		local new = w.lib.new
		local root, mid, leaf = new("Folder"), new("Folder"), new("Part")
		root.Name, mid.Name, leaf.Name = "Root", "Mid", "Leaf"
		leaf.Parent = mid
		local log = {}
		w:inRealm("server", function()
			root.ChildAdded:Connect(function(c)
				table.insert(log, "ChildAdded " .. c.Name)
			end)
			root.DescendantAdded:Connect(function(d)
				table.insert(log, "DescendantAdded " .. d.Name)
			end)
			root.DescendantRemoving:Connect(function(d)
				table.insert(log, "DescendantRemoving " .. d.Name)
			end)
			root.ChildRemoved:Connect(function(c)
				table.insert(log, "ChildRemoved " .. c.Name)
			end)
			leaf.AncestryChanged:Connect(function(c, p)
				table.insert(log, "Ancestry " .. c.Name .. " -> " .. (p and p.Name or "nil"))
			end)
			mid.Parent = root
			mid.Parent = nil
		end)
		t.eq(log, {
			"Ancestry Mid -> Root",
			"ChildAdded Mid",
			"DescendantAdded Mid",
			"DescendantAdded Leaf",
			"DescendantRemoving Mid",
			"DescendantRemoving Leaf",
			"Ancestry Mid -> nil",
			"ChildRemoved Mid",
		})
		t.eq(#root:GetDescendants(), 0)
		t.throws(function()
			root.Parent = root
		end, "own parent")
		mid.Parent = root
		t.throws(function()
			root.Parent = leaf
		end, "circular")
		t.eq(leaf:GetFullName(), "Root.Mid.Leaf")
		t.ok(root:IsAncestorOf(leaf) and leaf:IsDescendantOf(root))
		t.ok(leaf:FindFirstAncestor("Root") == root)
		t.ok(root:FindFirstChild("Leaf", true) == leaf)
		t.ok(root:FindFirstChildWhichIsA("BasePart", true) == leaf)
	end)

	t.test("Changed / GetPropertyChangedSignal / ValueBase.Changed", function()
		local w = t.world()
		local part = w.lib.new("Part")
		local iv = w.lib.new("IntValue")
		local log = {}
		w:inRealm("server", function()
			part.Changed:Connect(function(prop)
				table.insert(log, "changed " .. prop)
			end)
			part:GetPropertyChangedSignal("Transparency"):Connect(function()
				table.insert(log, "transparency " .. part.Transparency)
			end)
			iv.Changed:Connect(function(v)
				table.insert(log, "value " .. tostring(v))
			end)
			part.Transparency = 0.5
			part.Transparency = 0.5 -- unchanged: no event
			iv.Value = 7
			iv.Name = "Renamed" -- ValueBase.Changed only fires for Value
		end)
		t.eq(log, { "changed Transparency", "transparency 0.5", "value 7" })
	end)

	t.test("attributes and tags", function()
		local w = t.world()
		local p = w.lib.new("Part")
		local log = {}
		w:inRealm("server", function()
			p.AttributeChanged:Connect(function(name)
				table.insert(log, name)
			end)
			p:GetAttributeChangedSignal("Hp"):Connect(function()
				table.insert(log, "hp=" .. tostring(p:GetAttribute("Hp")))
			end)
			p:SetAttribute("Hp", 10)
			p:SetAttribute("Hp", 10)
			p:SetAttribute("Pos", D.Vector3.one)
		end)
		t.eq(log, { "Hp", "hp=10", "Pos" })
		t.eq(p:GetAttributes().Hp, 10)
		t.throws(function()
			p:SetAttribute("Bad", {})
		end, "not a supported attribute type")
		t.throws(function()
			p:SetAttribute("has space", 1)
		end, "invalid")
		local added = {}
		w:inRealm("server", function()
			w.lib.TagAdded:Connect(function(inst, tag)
				table.insert(added, tag)
			end)
			p:AddTag("Cow")
			p:AddTag("Cow")
		end)
		t.ok(p:HasTag("Cow"))
		t.eq(p:GetTags(), { "Cow" })
		t.eq(added, { "Cow" })
		p:RemoveTag("Cow")
		t.ok(not p:HasTag("Cow"))
	end)

	t.test("Clone: deep copy, parent nil, archivable, remapped references, no connections", function()
		local w = t.world()
		local new = w.lib.new
		local model = new("Model")
		model.Name = "Cow"
		local body = new("Part")
		body.Name = "Body"
		body.Transparency = 0.25
		body:SetAttribute("Weight", 400)
		body:AddTag("Cattle")
		body.Parent = model
		local ref = new("ObjectValue")
		ref.Name = "Ref"
		ref.Value = body
		ref.Parent = model
		local hidden = new("Folder")
		hidden.Name = "Hidden"
		hidden.Archivable = false
		hidden.Parent = model
		model.Parent = w.workspace
		local fired = 0
		w:inRealm("server", function()
			body.Changed:Connect(function()
				fired = fired + 1
			end)
		end)
		local copy = model:Clone()
		t.eq(copy.Parent, nil)
		t.eq(copy.Name, "Cow")
		t.ok(copy.Body ~= body)
		t.eq(copy.Body.Transparency, 0.25)
		t.eq(copy.Body:GetAttribute("Weight"), 400)
		t.ok(copy.Body:HasTag("Cattle"))
		t.ok(copy.Ref.Value == copy.Body, "reference inside the clone is remapped")
		t.eq(copy:FindFirstChild("Hidden"), nil)
		copy.Body.Transparency = 1
		t.eq(fired, 0)
		t.eq(body.Transparency, 0.25)
	end)

	t.test("Destroy: Destroying, removal, parent lock, disconnect, descendants", function()
		local w = t.world()
		local new = w.lib.new
		local folder = new("Folder")
		local child = new("Part")
		child.Parent = folder
		folder.Parent = w.workspace
		local log = {}
		local conn
		w:inRealm("server", function()
			folder.Destroying:Connect(function()
				table.insert(log, "destroying")
			end)
			w.workspace.ChildRemoved:Connect(function(c)
				table.insert(log, "removed " .. c.Name)
			end)
			conn = child.Changed:Connect(function() end)
			folder:Destroy()
		end)
		t.eq(log, { "destroying", "removed Folder" })
		t.eq(folder.Parent, nil)
		t.eq(child.Parent, nil)
		t.eq(conn.Connected, false)
		t.throws(function()
			folder.Parent = w.workspace
		end, "locked")
		folder:Destroy() -- second Destroy is a no-op
		local holder = new("Folder")
		for i = 1, 3 do
			local c = new("Part")
			c.Parent = holder
		end
		holder:ClearAllChildren()
		t.eq(#holder:GetChildren(), 0)
	end)

	t.test("WaitForChild yields, times out, and warns about infinite yields", function()
		local w = t.world()
		local new = w.lib.new
		local folder = new("Folder")
		local got, timedOut = nil, "unset"
		w.scheduler:spawnRealm("server", function()
			got = folder:WaitForChild("Later")
		end)
		w.scheduler:spawnRealm("server", function()
			timedOut = folder:WaitForChild("Never", 1)
		end)
		w:advance(0.5, 0.1)
		t.eq(got, nil)
		local later = new("Part")
		later.Name = "Later"
		later.Parent = folder
		t.ok(got == later)
		w:advance(1, 0.1)
		t.eq(timedOut, nil)
		w.scheduler:spawnRealm("server", function()
			folder:WaitForChild("Ghost")
		end)
		w:advance(6, 0.5)
		local warned = false
		for _, m in ipairs(w.report.warnings) do
			if string.find(m, "Infinite yield possible", 1, true) and string.find(m, "Ghost", 1, true) then
				warned = true
			end
		end
		t.ok(warned)
		t.ok(folder:WaitForChild("Later") == later, "existing child returns without yielding")
	end)

	t.test("services on demand, GetService identity, DataModel members", function()
		local w = t.world()
		local game = w.game
		t.ok(game:GetService("Workspace") == w.workspace)
		t.ok(game:GetService("ReplicatedStorage") == game:GetService("ReplicatedStorage"))
		local custom = game:GetService("TweenService")
		t.eq(custom.Parent, game)
		t.ok(game:FindService("TweenService") == custom)
		t.eq(game:GetService("RunService").Name, "Run Service")
		t.eq(game.PlaceId, 1)
		t.eq(w.workspace.CurrentCamera.ViewportSize, D.Vector2.new(1280, 720))
	end)

	t.test("registerMethods / Getters / Setters / Init are inherited by subclasses", function()
		local w = t.world()
		local lib = w.lib
		local inits = 0
		lib.registerMethods("GuiObject", {
			Ping = function(self)
				return "pong:" .. self.ClassName
			end,
		})
		lib.registerGetters("GuiButton", {
			Pressed = function(self)
				return lib.rawGet(self, "_pressed") == true
			end,
		})
		lib.registerSetters("GuiObject", {
			Size = function(self, v)
				Instance.rawSet(self, "Size", v)
				Instance.rawSet(self, "SizeSetCount", (lib.rawGet(self, "SizeSetCount") or 0) + 1)
			end,
		})
		lib.registerInit("GuiObject", function(self, world)
			inits = inits + 1
			t.ok(world == w)
		end)
		local b = lib.new("TextButton")
		t.eq(inits, 1)
		t.eq(b:Ping(), "pong:TextButton")
		t.eq(b.Pressed, false)
		b.Size = D.UDim2.fromScale(1, 1)
		t.eq(b.SizeSetCount, 1)
		t.ok(b.Size == D.UDim2.fromScale(1, 1))
		local frame = lib.new("Frame")
		t.eq(frame.Pressed, nil) -- getter registered on GuiButton only
		t.eq(inits, 2)
	end)

	t.test("class database switches on validation (warn / error / unimplemented)", function()
		local defs = {
			Instance = { name = "Instance", creatable = false, props = { Name = { type = "string" } }, events = {}, methods = {} },
			Part = {
				name = "Part", super = "Instance", creatable = true,
				props = { Transparency = { type = "number", default = 0 }, Size = { type = "Vector3" }, Mass = { type = "number", readonly = true } },
				events = { Touched = true }, methods = { GetMass = true },
			},
			Workspace = { name = "Workspace", super = "Instance", creatable = false, service = true, props = {}, events = {}, methods = {} },
		}
		local ClassDB = {
			services = { Workspace = true, Players = true, RunService = true, ReplicatedStorage = true, ReplicatedFirst = true, ServerScriptService = true, ServerStorage = true, StarterGui = true, StarterPack = true, StarterPlayer = true, Lighting = true, SoundService = true, Teams = true, Chat = true },
			get = function(n)
				return defs[n]
			end,
			isA = function(a, b)
				local c = a
				while c do
					if c == b then
						return true
					end
					c = defs[c] and defs[c].super
				end
				return false
			end,
		}
		local w = t.world({ classes = ClassDB, strict = "warn" })
		local p = w.lib.new("Part")
		t.eq(p.Transparency, 0)
		p.Bogus = 1
		t.eq(#w.report.unknown, 1)
		t.eq(w.report.unknown[1].member, "Bogus")
		t.throws(function()
			p.Mass = 3
		end, "read only")
		t.throws(function()
			p.Size = "big"
		end, "Vector3 expected")
		p.Transparency = "0.5"
		t.eq(p.Transparency, 0.5)
		t.eq(p:GetMass(), nil)
		t.eq(w.report.unimplemented["Part.GetMass"], 1)
		w.lib.new("Gizmo")
		t.eq(w.report.unknown[2].kind, "class")
		t.throws(function()
			w.game:GetService("NotAService")
		end, "not a valid Service")
		local we = t.world({ classes = ClassDB, strict = "error" })
		t.throws(function()
			we.lib.new("Part").Bogus = 1
		end, "not a valid member")
	end)
end
