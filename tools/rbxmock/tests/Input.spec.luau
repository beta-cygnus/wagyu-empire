--!nonstrict
-- M3b: UserInputService / ContextActionService via world:key, StarterGui core calls, ProximityPrompt
-- via world:trigger, CollectionService, Debris, Sound.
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
		local function setup(popts)
			local w = t.world()
			InstallVisual(w, w.lib, w.D, w.Enum)
			local p = w:addPlayer(popts or { userId = 101 })
			return w, p, w.D, w.Enum
		end
		local REALM = "client:101"

		t.test("world:key fires InputBegan / InputEnded in the player's realm only, IsKeyDown", function()
			local w, p, _, E = setup()
			local uis = w.game:GetService("UserInputService")
			local got = {}
			w:inRealm(REALM, function()
				uis.InputBegan:Connect(function(io, gp)
					table.insert(got, { io.KeyCode, gp, io.UserInputState })
				end)
			end)
			local serverGot = 0
			uis.InputBegan:Connect(function()
				serverGot = serverGot + 1
			end)
			w:key(p, E.KeyCode.E)
			t.eq(#got, 1)
			t.ok(got[1][1] == E.KeyCode.E and got[1][2] == false and got[1][3] == E.UserInputState.Begin)
			t.eq(serverGot, 0)
			t.eq(w:inRealm(REALM, function()
				return uis:IsKeyDown(E.KeyCode.E)
			end), true)
			w:key(p, E.KeyCode.E, false)
			t.eq(w:inRealm(REALM, function()
				return uis:IsKeyDown(E.KeyCode.E)
			end), false)
			t.eq(#got, 1, "key up is InputEnded")
		end)

		t.test("ContextActionService: priority order, Pass continues, Sink marks gameProcessed", function()
			local w, p, _, E = setup()
			local uis = w.game:GetService("UserInputService")
			local cas = w.game:GetService("ContextActionService")
			local calls, gpSeen = {}, nil
			w:inRealm(REALM, function()
				cas:BindAction("low", function(name, state)
					table.insert(calls, name .. ":" .. state.Name)
					return E.ContextActionResult.Sink
				end, false, E.KeyCode.F)
				cas:BindActionAtPriority("high", function(name)
					table.insert(calls, name)
					return E.ContextActionResult.Pass
				end, false, 3000, E.KeyCode.F)
				uis.InputBegan:Connect(function(_, gp)
					gpSeen = gp
				end)
			end)
			w:key(p, E.KeyCode.F)
			t.eq(calls, { "high", "low:Begin" })
			t.eq(gpSeen, true)
			w:inRealm(REALM, function()
				cas:UnbindAction("low")
			end)
			calls = {}
			w:key(p, E.KeyCode.F)
			t.eq(calls, { "high" })
			t.eq(gpSeen, false)
			t.eq(w:inRealm(REALM, function()
				return cas:GetBoundActionInfo("high").priorityLevel
			end), 3000)
		end)

		t.test("focused TextBox makes keys gameProcessed; device flags per player", function()
			local w, p, D, E = setup()
			local uis = w.game:GetService("UserInputService")
			local sg = w.lib.new("ScreenGui")
			sg.Parent = w.lib.findChild(p, "PlayerGui")
			local tb = w.lib.new("TextBox")
			tb.Parent = sg
			local gpSeen = nil
			w:inRealm(REALM, function()
				uis.InputBegan:Connect(function(_, gp)
					gpSeen = gp
				end)
				tb:CaptureFocus()
			end)
			w:key(p, E.KeyCode.Q)
			t.eq(gpSeen, true)
			local touch = w:addPlayer({ userId = 102, touch = true })
			t.eq(w:inRealm("client:102", function()
				return { uis.TouchEnabled, uis.MouseEnabled, uis:GetLastInputType() }
			end), { true, false, E.UserInputType.Touch })
			local changed = nil
			w:inRealm(REALM, function()
				uis.LastInputTypeChanged:Connect(function(tp)
					changed = tp
				end)
			end)
			w:key(p, E.KeyCode.ButtonX)
			t.eq(changed, E.UserInputType.Gamepad1)
			local _ = touch
			local _2 = D
		end)

		t.test("StarterGui SetCore / GetCore / SetCoreGuiEnabled are client-only and recorded", function()
			local w, _, _, E = setup()
			local sgs = w.game:GetService("StarterGui")
			t.throws(function()
				sgs:SetCore("SendNotification", { Title = "a", Text = "b" })
			end, "client")
			w:inRealm(REALM, function()
				sgs:SetCore("SendNotification", { Title = "Hi", Text = "There" })
				sgs:SetCore("ResetButtonCallback", false)
				sgs:SetCoreGuiEnabled(E.CoreGuiType.Backpack, false)
			end)
			t.eq(#w.coreGui.calledWith("SendNotification", REALM), 1)
			t.eq(w:inRealm(REALM, function()
				return sgs:GetCore("ResetButtonCallback")
			end), false)
			t.throws(function()
				w:inRealm(REALM, function()
					sgs:SetCore("Bogus", 1)
				end)
			end, "has not been registered by the CoreScripts")
			t.eq(w:inRealm(REALM, function()
				return { sgs:GetCoreGuiEnabled(E.CoreGuiType.Backpack), sgs:GetCoreGuiEnabled(E.CoreGuiType.PlayerList) }
			end), { false, true })
			t.eq(sgs:GetCoreGuiEnabled(E.CoreGuiType.Backpack), true, "other realms unaffected")
		end)

		t.test("ProximityPrompt: distance, Enabled, HoldDuration on the virtual clock, event order", function()
			local w, p, D = setup()
			local part = w.lib.new("Part")
			part.Anchored = true
			part.Position = D.Vector3.new(5, 5, 0)
			part.Parent = w.workspace
			local prompt = w.lib.new("ProximityPrompt")
			prompt.HoldDuration = 1
			prompt.Parent = part
			local pps = w.game:GetService("ProximityPromptService")
			local log = {}
			prompt.PromptButtonHoldBegan:Connect(function()
				table.insert(log, "HoldBegan")
			end)
			prompt.Triggered:Connect(function(who)
				table.insert(log, who == p and "Triggered" or "Triggered?")
			end)
			pps.PromptTriggered:Connect(function(pr)
				table.insert(log, pr == prompt and "PromptTriggered" or "?")
			end)
			prompt.PromptButtonHoldEnded:Connect(function()
				table.insert(log, "HoldEnded")
			end)
			prompt.TriggerEnded:Connect(function()
				table.insert(log, "TriggerEnded")
			end)
			local shown = 0
			w:inRealm(REALM, function()
				prompt.PromptShown:Connect(function()
					shown = shown + 1
				end)
			end)
			local t0 = w:now()
			t.eq(w:trigger(prompt, p), true)
			t.near(w:now() - t0, 1, 1e-6)
			t.eq(log, { "HoldBegan", "Triggered", "PromptTriggered", "HoldEnded", "TriggerEnded" })
			t.eq(shown, 1)
			prompt.MaxActivationDistance = 2
			t.eq(w:trigger(prompt, p), false)
			prompt.MaxActivationDistance = 10
			prompt.Enabled = false
			t.eq(w:trigger(prompt, p), false)
			prompt.Enabled = true
			w.input.moveCharacter(p, D.Vector3.new(100, 5, 0))
			t.eq(w:trigger(prompt, p), false)
		end)

		t.test("CollectionService: GetTagged and instance added / removed signals", function()
			local w = setup()
			local cs = w.game:GetService("CollectionService")
			local addedN, removedN = 0, 0
			cs:GetInstanceAddedSignal("T"):Connect(function()
				addedN = addedN + 1
			end)
			cs:GetInstanceRemovedSignal("T"):Connect(function()
				removedN = removedN + 1
			end)
			local a = w.lib.new("Part")
			cs:AddTag(a, "T")
			t.eq(addedN, 0, "not in the DataModel yet")
			a.Parent = w.workspace
			t.eq(addedN, 1)
			t.eq(cs:GetTagged("T"), { a })
			cs:RemoveTag(a, "T")
			t.eq(removedN, 1)
			cs:AddTag(a, "T")
			t.eq(addedN, 2)
			a:Destroy()
			t.eq(removedN, 2)
			t.eq(#cs:GetTagged("T"), 0)
			t.eq(cs:HasTag(a, "T"), true)
		end)

		t.test("Debris destroys on the virtual clock", function()
			local w = setup()
			local part = w.lib.new("Part")
			part.Parent = w.workspace
			w.game:GetService("Debris"):AddItem(part, 2)
			w:advance(1.9)
			t.eq(part.Parent, w.workspace)
			w:advance(0.2)
			t.eq(part.Parent, nil)
		end)

		t.test("Sound: Play, TimePosition, Ended, Looped DidLoop, Stop", function()
			local w = setup()
			local s = w.lib.new("Sound")
			s.SoundId = "rbxassetid://1"
			s.Parent = w.workspace
			w.sounds.setLength("rbxassetid://1", 1)
			local ended, loops, stopped = 0, 0, 0
			s.Ended:Connect(function()
				ended = ended + 1
			end)
			s.DidLoop:Connect(function()
				loops = loops + 1
			end)
			s.Stopped:Connect(function()
				stopped = stopped + 1
			end)
			s:Play()
			t.eq(s.IsPlaying, true)
			t.eq(s.TimeLength, 1)
			w:advance(0.5)
			t.near(s.TimePosition, 0.5, 1e-6)
			w:advance(0.6)
			t.eq(ended, 1)
			t.eq(s.IsPlaying, false)
			s.Looped = true
			s:Play()
			w:advance(2.5)
			t.eq(loops, 2)
			t.eq(s.Playing, true)
			s:Stop()
			t.eq(stopped, 1)
			t.eq(#w.sounds.log, 2)
		end)
	end
end
