--!nonstrict
-- M3b: TweenService validation, playback, easing, repeat / reverse / delay, types.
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
			return w, w.game:GetService("TweenService"), w.D, w.Enum
		end
		local function part(w)
			local p = w.lib.new("Part")
			p.Transparency = 0
			p.Parent = w.workspace
			return p
		end

		t.test("Create validates object, TweenInfo, property existence and types", function()
			local w, TS, D, E = setup()
			local p = part(w)
			local info = D.TweenInfo.new(1)
			t.throws(function()
				TS:Create("x", info, { Transparency = 1 })
			end, "Unable to cast value to Object")
			t.throws(function()
				TS:Create(p, 1, { Transparency = 1 })
			end, "TweenInfo")
			t.throws(function()
				TS:Create(p, info, { Transparency = D.Vector3.new(1, 1, 1) })
			end, "type mismatch")
			t.throws(function()
				TS:Create(p, info, { Destroy = 1 })
			end, "no property named 'Destroy'")
			local label = w.lib.new("TextLabel")
			t.throws(function()
				TS:Create(label, info, { Text = "x" })
			end, "not tweenable")
			local tw = TS:Create(p, info, { Transparency = 1 })
			t.eq(tw.PlaybackState, E.PlaybackState.Begin)
			t.eq(tw.Instance, p)
			t.throws(function()
				tw.PlaybackState = E.PlaybackState.Playing
			end, "read only")
		end)

		t.test("number tween on the virtual clock, exact end value, Completed(Completed)", function()
			local w, TS, D, E = setup()
			local p = part(w)
			local tw = TS:Create(p, D.TweenInfo.new(1, E.EasingStyle.Linear), { Transparency = 1 })
			local got = nil
			tw.Completed:Connect(function(state)
				got = state
			end)
			tw:Play()
			t.eq(tw.PlaybackState, E.PlaybackState.Playing)
			w:advance(0.5)
			t.near(p.Transparency, 0.5, 1e-6)
			w:advance(0.5)
			t.eq(p.Transparency, 1)
			t.eq(got, E.PlaybackState.Completed)
			t.eq(tw.PlaybackState, E.PlaybackState.Completed)
		end)

		t.test("every EasingStyle and direction: exact ends, known midpoints", function()
			local w, TS, _, E = setup()
			local styles = { "Linear", "Sine", "Back", "Quad", "Quart", "Quint", "Bounce", "Elastic", "Exponential", "Circular", "Cubic" }
			for _, s in ipairs(styles) do
				for _, d in ipairs({ "In", "Out", "InOut" }) do
					t.eq(TS:GetValue(0, E.EasingStyle[s], E.EasingDirection[d]), 0, s .. d .. "(0)")
					t.eq(TS:GetValue(1, E.EasingStyle[s], E.EasingDirection[d]), 1, s .. d .. "(1)")
				end
			end
			t.near(TS:GetValue(0.5, E.EasingStyle.Quad, E.EasingDirection.Out), 0.75)
			t.near(TS:GetValue(0.5, E.EasingStyle.Quad, E.EasingDirection.In), 0.25)
			t.near(TS:GetValue(0.5, E.EasingStyle.Sine, E.EasingDirection.In), 1 - math.cos(math.pi / 4))
			t.near(TS:GetValue(0.5, E.EasingStyle.Back, E.EasingDirection.In), 2.70158 * 0.125 - 1.70158 * 0.25)
			t.near(TS:GetValue(0.5, E.EasingStyle.Cubic, E.EasingDirection.InOut), 0.5)
			t.near(TS:GetValue(0.5, E.EasingStyle.Bounce, E.EasingDirection.Out), 0.765625)
			-- an overshooting style still lands exactly
			local p = part(w)
			local tw = TS:Create(p, w.D.TweenInfo.new(0.7, E.EasingStyle.Elastic, E.EasingDirection.Out), { Transparency = 0.25 })
			tw:Play()
			w:advance(1)
			t.eq(p.Transparency, 0.25)
		end)

		t.test("Vector3, CFrame, Color3, UDim2, UDim, Vector2, Rect, boolean interpolate", function()
			local w, TS, D, E = setup()
			local lin = D.TweenInfo.new(1, E.EasingStyle.Linear)
			local p = part(w)
			p.CFrame = D.CFrame.new(0, 0, 0)
			local f = w.lib.new("Frame")
			f.Size = D.UDim2.fromOffset(0, 0)
			f.BackgroundColor3 = D.Color3.new(0, 0, 0)
			local pad = w.lib.new("UIPadding")
			local img = w.lib.new("ImageLabel")
			img.SliceCenter = D.Rect.new(0, 0, 0, 0)
			TS:Create(p, lin, { CFrame = D.CFrame.new(10, 0, 0) }):Play()
			TS:Create(f, lin, { Size = D.UDim2.new(1, 100, 0, 50), BackgroundColor3 = D.Color3.new(1, 0.5, 0), AnchorPoint = D.Vector2.new(1, 1), Visible = false }):Play()
			TS:Create(pad, lin, { PaddingTop = D.UDim.new(1, 10) }):Play()
			TS:Create(img, lin, { SliceCenter = D.Rect.new(0, 0, 10, 10) }):Play()
			w:advance(0.5)
			t.near(p.Position.X, 5, 1e-6)
			t.near(f.Size.X.Offset, 50, 1e-6)
			t.near(f.Size.X.Scale, 0.5, 1e-6)
			t.near(f.BackgroundColor3.R, 0.5, 1e-6)
			t.near(f.AnchorPoint.Y, 0.5, 1e-6)
			t.eq(f.Visible, true, "booleans switch at the end")
			t.near(pad.PaddingTop.Offset, 5, 1e-6)
			t.near(img.SliceCenter.Max.X, 5, 1e-6)
			w:advance(0.5)
			t.eq(f.Visible, false)
			t.eq(f.Size, D.UDim2.new(1, 100, 0, 50))
			t.eq(p.CFrame, D.CFrame.new(10, 0, 0))
		end)

		t.test("RepeatCount, Reverses and DelayTime (delay before every repetition)", function()
			local w, TS, D, E = setup()
			local p = part(w)
			local tw = TS:Create(p, D.TweenInfo.new(1, E.EasingStyle.Linear, E.EasingDirection.In, 1, true, 0.5), { Transparency = 1 })
			local done = 0
			tw.Completed:Connect(function()
				done = done + 1
			end)
			tw:Play()
			t.eq(tw.PlaybackState, E.PlaybackState.Delayed)
			w:advance(0.25)
			t.eq(p.Transparency, 0)
			w:advance(1.25)
			t.near(p.Transparency, 1, 1e-6)
			w:advance(0.5)
			t.near(p.Transparency, 0.5, 1e-6)
			w:advance(1)
			t.eq(tw.PlaybackState, E.PlaybackState.Delayed)
			w:advance(2.1)
			t.eq(done, 1)
			t.eq(p.Transparency, 0, "reversing tween ends on the start value")
		end)

		t.test("Pause / resume, Cancel, newer tween overrides older", function()
			local w, TS, D, E = setup()
			local p = part(w)
			local lin = D.TweenInfo.new(1, E.EasingStyle.Linear)
			local tw = TS:Create(p, lin, { Transparency = 1 })
			tw:Play()
			w:advance(0.3)
			tw:Pause()
			t.eq(tw.PlaybackState, E.PlaybackState.Paused)
			w:advance(1)
			t.near(p.Transparency, 0.3, 1e-6)
			tw:Play()
			w:advance(0.7)
			t.eq(p.Transparency, 1)
			p.Transparency = 0
			local states = {}
			local tw2 = TS:Create(p, lin, { Transparency = 1 })
			tw2.Completed:Connect(function(s)
				table.insert(states, s)
			end)
			tw2:Play()
			w:advance(0.4)
			tw2:Cancel()
			t.eq(states, { E.PlaybackState.Cancelled })
			t.near(p.Transparency, 0.4, 1e-6)
			local a = TS:Create(p, D.TweenInfo.new(2), { Transparency = 1 })
			local b = TS:Create(p, lin, { Transparency = 0 })
			a:Play()
			w:advance(0.5)
			b:Play()
			t.eq(a.PlaybackState, E.PlaybackState.Cancelled)
			w:advance(1)
			t.eq(p.Transparency, 0)
		end)

		t.test("tweening a GuiObject invalidates layout; legacy TweenSize callback", function()
			local w, TS, D, E = setup()
			local pl = w:addPlayer({ userId = 7 })
			local sg = w.lib.new("ScreenGui")
			sg.Parent = w.lib.findChild(pl, "PlayerGui")
			local f = w.lib.new("Frame")
			f.Size = D.UDim2.fromOffset(100, 10)
			f.Parent = sg
			t.eq(f.AbsoluteSize.X, 100)
			TS:Create(f, D.TweenInfo.new(1, E.EasingStyle.Linear), { Size = D.UDim2.fromOffset(200, 10) }):Play()
			w:advance(1)
			t.eq(f.AbsoluteSize.X, 200)
			local status = nil
			t.eq(f:TweenSize(D.UDim2.fromOffset(50, 10), E.EasingDirection.Out, E.EasingStyle.Quad, 0.5, false, function(s)
				status = s
			end), true)
			t.eq(f:TweenSize(D.UDim2.fromOffset(60, 10), nil, nil, 0.5, false), false, "running legacy tween without override")
			w:advance(0.6)
			t.eq(status, E.TweenStatus.Completed)
			t.eq(f.AbsoluteSize.X, 50)
		end)
	end
end
