--!nonstrict
-- M3b: parts, models, Touched, Workspace queries, Camera, Humanoid, Lighting.
local InstallVisual = require("../Services/InstallVisual")

return function(t0)
	-- every test runs twice: permissive mock, then with the M2 class database (validation on)
	local okC, Classes = pcall(require, "../Classes")
	local DT = require("../DataTypes")
	local db = nil
	for _, classdb in ipairs({ false, true }) do
		if classdb and not okC then
			break
		end
		local t = setmetatable({
			test = function(name, fn)
				t0.test(name .. (classdb and " [classdb]" or ""), fn)
			end,
			world = function(o)
				o = o or {}
				if classdb then
					db = db or Classes.build(DT, DT.Enum)
					o.classes = db
					o.enums = Classes.enums
				end
				return t0.world(o)
			end,
		}, { __index = t0 })
		local function setup()
			local w = t.world()
			InstallVisual(w, w.lib, w.D, w.Enum)
			return w, w.D, w.Enum
		end
		local function part(w, pos, size, parent)
			local p = w.lib.new("Part")
			p.Anchored = true
			p.Size = size or w.D.Vector3.new(2, 2, 2)
			p.Position = pos or w.D.Vector3.zero
			p.Parent = parent or w.workspace
			return p
		end

		t.test("Position / CFrame / Orientation / Size coupling and validation", function()
			local w, D = setup()
			local p = part(w)
			p.Position = D.Vector3.new(1, 2, 3)
			t.eq(p.CFrame.Position, D.Vector3.new(1, 2, 3))
			p.CFrame = D.CFrame.new(4, 5, 6) * D.CFrame.Angles(0, math.rad(90), 0)
			t.eq(p.Position, D.Vector3.new(4, 5, 6))
			t.near(p.Orientation.Y, 90, 1e-6)
			p.Orientation = D.Vector3.new(0, 0, 0)
			t.ok(p.CFrame:FuzzyEq(D.CFrame.new(4, 5, 6)), "orientation reset keeps position")
			p.Size = D.Vector3.new(0, 5, 1)
			t.eq(p.Size, D.Vector3.new(0.001, 5, 1))
			t.throws(function()
				p.Size = 5
			end, "Vector3 expected")
			p.BrickColor = D.BrickColor.new("Bright red")
			t.eq(p.Color, D.BrickColor.new("Bright red").Color)
			p.Color = D.Color3.new(0, 0, 0)
			t.eq(typeof(p.BrickColor) == "BrickColor" or w.D.typeof(p.BrickColor) == "BrickColor", true)
		end)

		t.test("Model pivots: PrimaryPart, PivotTo moves every part, bounding box, WorldPivot", function()
			local w, D = setup()
			local m = w.lib.new("Model")
			local a = part(w, D.Vector3.new(0, 0, 0), nil, m)
			local b = part(w, D.Vector3.new(10, 0, 0), nil, m)
			m.Parent = w.workspace
			m.PrimaryPart = a
			t.eq(m:GetPivot(), a.CFrame)
			m:PivotTo(D.CFrame.new(0, 10, 0))
			t.eq(a.Position, D.Vector3.new(0, 10, 0))
			t.eq(b.Position, D.Vector3.new(10, 10, 0))
			local cf, size = m:GetBoundingBox()
			t.eq(cf.Position, D.Vector3.new(5, 10, 0))
			t.eq(size, D.Vector3.new(12, 2, 2))
			m.PrimaryPart = nil
			t.eq(m:GetPivot().Position, D.Vector3.new(5, 10, 0))
			m.WorldPivot = D.CFrame.new(1, 1, 1)
			t.eq(m:GetPivot(), D.CFrame.new(1, 1, 1))
			m:MoveTo(D.Vector3.new(2, 1, 1))
			t.eq(a.Position, D.Vector3.new(1, 10, 0))
		end)

		t.test("Touched / TouchEnded via world.parts.touch, CanTouch honoured", function()
			local w, D = setup()
			local a = part(w, D.Vector3.new(0, 0, 0))
			local b = part(w, D.Vector3.new(1, 0, 0))
			local hit, ended = nil, nil
			a.Touched:Connect(function(o)
				hit = o
			end)
			a.TouchEnded:Connect(function(o)
				ended = o
			end)
			t.eq(w.parts.touch(a, b), true)
			t.eq(hit, b)
			t.eq(a:GetTouchingParts(), { b })
			w.parts.untouch(a, b)
			t.eq(ended, b)
			hit = nil
			b.CanTouch = false
			t.eq(w.parts.touch(a, b), false)
			t.eq(hit, nil)
		end)

		t.test("Raycast and overlap queries over boxes, with filters", function()
			local w, D, E = setup()
			local wall = part(w, D.Vector3.new(10, 0, 0), D.Vector3.new(2, 10, 10))
			local wall2 = part(w, D.Vector3.new(20, 0, 0), D.Vector3.new(2, 10, 10))
			local r = w.workspace:Raycast(D.Vector3.zero, D.Vector3.new(100, 0, 0))
			t.eq(r.Instance, wall)
			t.eq(r.Position, D.Vector3.new(9, 0, 0))
			t.eq(r.Normal, D.Vector3.new(-1, 0, 0))
			t.eq(r.Distance, 9)
			local params = D.RaycastParams.new()
			params.FilterDescendantsInstances = { wall }
			t.eq(w.workspace:Raycast(D.Vector3.zero, D.Vector3.new(100, 0, 0), params).Instance, wall2)
			params.FilterType = E.RaycastFilterType.Include
			t.eq(w.workspace:Raycast(D.Vector3.zero, D.Vector3.new(100, 0, 0), params).Instance, wall)
			t.eq(w.workspace:Raycast(D.Vector3.zero, D.Vector3.new(5, 0, 0)), nil, "too short")
			t.eq(w.workspace:GetPartBoundsInBox(D.CFrame.new(10, 0, 0), D.Vector3.new(1, 1, 1)), { wall })
			t.eq(w.workspace:GetPartBoundsInRadius(D.Vector3.zero, 9.5), { wall })
			t.eq(#w.workspace:GetPartsInPart(wall), 0)
			t.near(w.workspace:GetServerTimeNow(), w:now(), 1e-9)
			local t0 = w.workspace:GetServerTimeNow()
			w:advance(2)
			t.near(w.workspace:GetServerTimeNow() - t0, 2, 1e-6)
		end)

		t.test("Camera: per-realm ViewportSize and projection", function()
			local w, D = setup()
			w:addPlayer({ userId = 101, viewport = { 1000, 600 } })
			local cam = w.workspace.CurrentCamera
			cam.CFrame = D.CFrame.new(0, 0, 10)
			t.eq(cam.ViewportSize, D.Vector2.new(1280, 720))
			local vp, pt, on = w:inRealm("client:101", function()
				local v, onScreen = cam:WorldToViewportPoint(D.Vector3.zero)
				return cam.ViewportSize, v, onScreen
			end)
			t.eq(vp, D.Vector2.new(1000, 600))
			t.eq(pt, D.Vector3.new(500, 300, 10))
			t.eq(on, true)
		end)

		t.test("Humanoid: Health clamp, Died once, respawn, MoveTo arrival and timeout", function()
			local w, D = setup()
			local p = w:addPlayer({ userId = 101 })
			local char = p.Character
			t.ok(char ~= nil, "character loaded")
			local hum = w.lib.findChild(char, "Humanoid")
			t.ok(w.lib.findChild(hum, "Animator") ~= nil, "Animator added")
			local died, added = 0, 0
			hum.Died:Connect(function()
				died = died + 1
			end)
			p.CharacterAdded:Connect(function()
				added = added + 1
			end)
			hum.Health = 150
			t.eq(hum.Health, 100)
			hum:TakeDamage(30)
			t.eq(hum.Health, 70)
			hum.Health = -5
			t.eq(hum.Health, 0)
			t.eq(died, 1)
			hum:TakeDamage(10)
			t.eq(died, 1)
			w:advance(5.1)
			t.eq(added, 1)
			t.ok(p.Character ~= char, "respawned")
			local hum2 = w.lib.findChild(p.Character, "Humanoid")
			local hrp = w.lib.findChild(p.Character, "HumanoidRootPart")
			local finished = {}
			hum2.MoveToFinished:Connect(function(reached)
				table.insert(finished, reached)
			end)
			hum2:MoveTo(D.Vector3.new(16, 5, 0))
			w:advance(1.1)
			t.eq(finished, { true })
			t.near(hrp.Position.X, 16, 1e-6)
			hum2.WalkSpeed = 0
			hum2:MoveTo(D.Vector3.new(0, 5, 0))
			w:advance(8.1)
			t.eq(finished, { true, false })
			w:inRealm("server", function()
				p:LoadCharacter()
			end)
			t.eq(added, 2)
		end)

		t.test("Mock.new auto-loading Services/ installs every M3b module exactly once", function()
			local w = t.world({ loadServices = true })
			for _, n in ipairs({ "Parts", "Workspace", "Gui", "TweenService", "UserInputService", "Humanoid", "Lighting", "SoundService" }) do
				t.ok(w.m3b and w.m3b[n], "missing " .. n)
			end
			local again = InstallVisual(w, w.lib, w.D, w.Enum)
			t.eq(again.Gui, w.m3b.Gui)
			local mine = { "Parts", "Workspace", "Gui", "Tween", "UserInput", "GuiService", "ContextAction", "StarterGui", "Collection", "Debris", "Sound", "ProximityPrompt", "Lighting", "Humanoid", "InstallVisual" }
			for _, e in ipairs(w.report.errors) do
				for _, n in ipairs(mine) do
					t.ok(not string.find(e.message, "Services/" .. n, 1, true), e.message)
				end
			end
		end)

		t.test("Lighting: ClockTime <-> TimeOfDay, clamped ranges, typed properties", function()
			local w = setup()
			local L = w.game:GetService("Lighting")
			L.ClockTime = 25.5
			t.near(L.ClockTime, 1.5, 1e-9)
			t.eq(L.TimeOfDay, "01:30:00")
			L.TimeOfDay = "18:15:00"
			t.near(L.ClockTime, 18.25, 1e-9)
			t.throws(function()
				L.Brightness = "bright"
			end, "number expected")
			local atmo = w.lib.new("Atmosphere")
			atmo.Density = 5
			t.eq(atmo.Density, 1)
			t.eq(atmo.Haze, 0)
			t.near(L:GetMinutesAfterMidnight(), 18.25 * 60, 1e-9)
		end)
	end
end
