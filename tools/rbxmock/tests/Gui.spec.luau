--!nonstrict
-- M3b: Gui layout, change signals, clicks, typing, gamepad selection.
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
			local p = w:addPlayer({ userId = 101, name = "A", viewport = { 1000, 600 } })
			local pg = w.lib.findChild(p, "PlayerGui")
			local sg = w.lib.new("ScreenGui")
			sg.Parent = pg
			return w, p, sg
		end
		local function new(w, cls, props, parent)
			local i = w.lib.new(cls)
			for k, v in pairs(props or {}) do
				i[k] = v
			end
			if parent then
				i.Parent = parent
			end
			return i
		end

		t.test("UDim2 against the viewport minus the top bar inset, AnchorPoint, IgnoreGuiInset", function()
			local w, _, sg = setup()
			local D = w.D
			local f = new(w, "Frame", { Size = D.UDim2.new(0.5, 10, 0.5, 0), Position = D.UDim2.new(0.5, 0, 0.5, 0), AnchorPoint = D.Vector2.new(0.5, 0.5) }, sg)
			t.eq(sg.AbsoluteSize, D.Vector2.new(1000, 542))
			t.eq(f.AbsoluteSize, D.Vector2.new(510, 271))
			t.eq(f.AbsolutePosition, D.Vector2.new(245, 135.5))
			sg.IgnoreGuiInset = true
			t.eq(f.AbsoluteSize, D.Vector2.new(510, 300))
			t.eq(f.AbsolutePosition, D.Vector2.new(245, 92))
			t.throws(function()
				f.AbsoluteSize = D.Vector2.new(1, 1)
			end, "read only")
			t.throws(function()
				f.Size = 5
			end, "UDim2 expected")
		end)

		t.test("UIPadding + UIListLayout: padding, sort order, alignment, AbsoluteContentSize", function()
			local w, _, sg = setup()
			local D, E = w.D, w.Enum
			local f = new(w, "Frame", { Size = D.UDim2.fromOffset(300, 200) }, sg)
			new(w, "UIPadding", { PaddingTop = D.UDim.new(0, 10), PaddingBottom = D.UDim.new(0, 10), PaddingLeft = D.UDim.new(0, 10), PaddingRight = D.UDim.new(0, 10) }, f)
			local list = new(w, "UIListLayout", { Padding = D.UDim.new(0, 5), SortOrder = E.SortOrder.LayoutOrder }, f)
			local c1 = new(w, "Frame", { Size = D.UDim2.new(1, 0, 0, 50), LayoutOrder = 3 }, f)
			local c2 = new(w, "Frame", { Size = D.UDim2.new(1, 0, 0, 50), LayoutOrder = 1 }, f)
			local c3 = new(w, "Frame", { Size = D.UDim2.new(1, 0, 0, 50), LayoutOrder = 2 }, f)
			t.eq(c2.AbsolutePosition, D.Vector2.new(10, 10))
			t.eq(c3.AbsolutePosition, D.Vector2.new(10, 65))
			t.eq(c1.AbsolutePosition, D.Vector2.new(10, 120))
			t.eq(c1.AbsoluteSize, D.Vector2.new(280, 50))
			t.eq(list.AbsoluteContentSize, D.Vector2.new(280, 160))
			list.HorizontalAlignment = E.HorizontalAlignment.Center
			for _, c in ipairs({ c1, c2, c3 }) do
				c.Size = D.UDim2.fromOffset(100, 50)
			end
			t.eq(c2.AbsolutePosition, D.Vector2.new(100, 10))
			t.eq(list.AbsoluteContentSize, D.Vector2.new(100, 160))
			c3.Visible = false
			t.eq(c1.AbsolutePosition, D.Vector2.new(100, 65), "invisible items leave the layout")
		end)

		t.test("UIGridLayout: cells per row, padding, AbsoluteContentSize / CellCount", function()
			local w, _, sg = setup()
			local D = w.D
			local f = new(w, "Frame", { Size = D.UDim2.fromOffset(330, 400) }, sg)
			local grid = new(w, "UIGridLayout", { CellSize = D.UDim2.fromOffset(100, 50), CellPadding = D.UDim2.fromOffset(10, 10) }, f)
			local items = {}
			for i = 1, 5 do
				items[i] = new(w, "Frame", { Name = "I" .. i }, f)
			end
			t.eq(items[3].AbsolutePosition, D.Vector2.new(220, 0))
			t.eq(items[4].AbsolutePosition, D.Vector2.new(0, 60))
			t.eq(items[5].AbsoluteSize, D.Vector2.new(100, 50))
			t.eq(grid.AbsoluteContentSize, D.Vector2.new(320, 110))
			t.eq(grid.AbsoluteCellCount, D.Vector2.new(3, 2))
		end)

		t.test("AutomaticSize grows with list content and padding; Size stays the minimum", function()
			local w, _, sg = setup()
			local D, E = w.D, w.Enum
			local f = new(w, "Frame", { Size = D.UDim2.fromOffset(200, 0), AutomaticSize = E.AutomaticSize.Y }, sg)
			new(w, "UIPadding", { PaddingTop = D.UDim.new(0, 5), PaddingBottom = D.UDim.new(0, 5) }, f)
			new(w, "UIListLayout", {}, f)
			new(w, "Frame", { Size = D.UDim2.new(1, 0, 0, 40) }, f)
			local last = new(w, "Frame", { Size = D.UDim2.new(1, 0, 0, 40) }, f)
			t.eq(f.AbsoluteSize, D.Vector2.new(200, 90))
			t.eq(last.AbsolutePosition, D.Vector2.new(0, 45))
			f.Size = D.UDim2.fromOffset(200, 300)
			t.eq(f.AbsoluteSize, D.Vector2.new(200, 300))
		end)

		t.test("TextBounds, wrapping and AutomaticSize X on labels", function()
			local w, _, sg = setup()
			local D, E = w.D, w.Enum
			local l = new(w, "TextLabel", { Size = D.UDim2.fromOffset(0, 30), AutomaticSize = E.AutomaticSize.X, TextSize = 20, Text = "hello" }, sg)
			t.eq(l.TextBounds, D.Vector2.new(50, 20))
			t.eq(l.AbsoluteSize, D.Vector2.new(50, 30))
			local wrap = new(w, "TextLabel", { Size = D.UDim2.fromOffset(50, 100), TextSize = 10, TextWrapped = true, Text = "aaaa bbbb cccc" }, sg)
			t.eq(wrap.TextBounds, D.Vector2.new(45, 20))
			t.eq(wrap.TextFits, true)
			local rich = new(w, "TextLabel", { Size = D.UDim2.fromOffset(200, 50), TextSize = 10, RichText = true, Text = "<b>ab</b>" }, sg)
			t.eq(rich.ContentText, "ab")
			t.eq(rich.TextBounds, D.Vector2.new(10, 10))
		end)

		t.test("UIScale, UIAspectRatioConstraint, UISizeConstraint", function()
			local w, _, sg = setup()
			local D = w.D
			local a = new(w, "Frame", { Size = D.UDim2.fromOffset(200, 100) }, sg)
			local inner = new(w, "Frame", { Size = D.UDim2.fromOffset(50, 50) }, a)
			new(w, "UIScale", { Scale = 0.5 }, a)
			t.eq(a.AbsoluteSize, D.Vector2.new(100, 50))
			t.eq(inner.AbsoluteSize, D.Vector2.new(25, 25))
			local b = new(w, "Frame", { Size = D.UDim2.fromOffset(300, 300) }, sg)
			new(w, "UIAspectRatioConstraint", { AspectRatio = 2 }, b)
			t.eq(b.AbsoluteSize, D.Vector2.new(300, 150))
			local c = new(w, "Frame", { Size = D.UDim2.fromOffset(300, 50) }, sg)
			new(w, "UISizeConstraint", { MaxSize = D.Vector2.new(100, math.huge) }, c)
			t.eq(c.AbsoluteSize, D.Vector2.new(100, 50))
		end)

		t.test("ScrollingFrame: automatic canvas, clamped CanvasPosition, children offset", function()
			local w, _, sg = setup()
			local D, E = w.D, w.Enum
			local sf = new(w, "ScrollingFrame", { Size = D.UDim2.fromOffset(200, 100), CanvasSize = D.UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = E.AutomaticSize.Y }, sg)
			new(w, "UIListLayout", {}, sf)
			local first
			for i = 1, 5 do
				local c = new(w, "Frame", { Size = D.UDim2.new(1, 0, 0, 50), LayoutOrder = i }, sf)
				first = first or c
			end
			t.eq(sf.AbsoluteCanvasSize, D.Vector2.new(200, 250))
			t.eq(sf.AbsoluteWindowSize, D.Vector2.new(200, 100))
			sf.CanvasPosition = D.Vector2.new(0, 1000)
			t.eq(sf.CanvasPosition, D.Vector2.new(0, 150))
			t.eq(first.AbsolutePosition, D.Vector2.new(0, -150))
		end)

		t.test("AbsoluteSize / AbsolutePosition change signals fire only on real changes", function()
			local w, _, sg = setup()
			local D = w.D
			local f = new(w, "Frame", { Size = D.UDim2.fromOffset(100, 100) }, sg)
			local child = new(w, "Frame", { Position = D.UDim2.fromScale(0.5, 0) }, f)
			local sizeN, posN = 0, 0
			f:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
				sizeN = sizeN + 1
			end)
			child:GetPropertyChangedSignal("AbsolutePosition"):Connect(function()
				posN = posN + 1
			end)
			f.Size = D.UDim2.fromOffset(200, 100)
			w:flush()
			t.eq(sizeN, 1)
			t.eq(posN, 1)
			f.Size = D.UDim2.fromOffset(200, 100)
			f.Name = "Renamed"
			w:flush()
			t.eq(sizeN, 1)
			w.input.setViewport(w.players[1], 800, 600)
			t.eq(sizeN, 1, "offset-only frame does not change with the viewport")
		end)

		t.test("click: Roblox event order, visibility, Enabled, Active", function()
			local w, p, sg = setup()
			local D = w.D
			local holder = new(w, "Frame", { Size = D.UDim2.fromOffset(300, 300) }, sg)
			local b = new(w, "TextButton", { Size = D.UDim2.fromOffset(100, 40) }, holder)
			local log = {}
			for _, ev in ipairs({ "InputBegan", "MouseButton1Down", "InputEnded", "MouseButton1Up", "MouseButton1Click", "Activated" }) do
				b[ev]:Connect(function()
					table.insert(log, ev)
				end)
			end
			t.eq(w:click(b), true)
			t.eq(log, { "InputBegan", "MouseButton1Down", "InputEnded", "MouseButton1Up", "MouseButton1Click", "Activated" })
			log = {}
			b.Active = false
			t.eq(w:click(b), false)
			t.ok(table.find(log, "MouseButton1Click") ~= nil and table.find(log, "Activated") == nil, "inactive: click without Activated")
			b.Active = true
			log = {}
			holder.Visible = false
			t.eq(w:click(b), false)
			t.eq(#log, 0)
			holder.Visible = true
			sg.Enabled = false
			t.eq(w:click(b), false)
			sg.Enabled = true
			local starter = w.game:GetService("StarterGui")
			local sg2 = new(w, "ScreenGui", {}, starter)
			local b2 = new(w, "TextButton", {}, sg2)
			t.eq(w:click(b2), false, "StarterGui is not rendered")
			t.eq(w:click(holder), false, "a Frame is not a GuiButton")
			t.eq(#w.report.errors, 0)
			local _ = p
		end)

		t.test("type: focus, Text, FocusLost(true), focus released", function()
			local w, _, sg = setup()
			local tb = new(w, "TextBox", { Text = "old" }, sg)
			local events = {}
			tb.Focused:Connect(function()
				table.insert(events, "Focused:" .. tb.Text)
			end)
			tb.FocusLost:Connect(function(enter)
				table.insert(events, "FocusLost:" .. tostring(enter) .. ":" .. tb.Text)
			end)
			t.eq(w:type(tb, "hello"), true)
			t.eq(tb.Text, "hello")
			t.eq(events, { "Focused:old", "FocusLost:true:hello" })
			local uis = w.game:GetService("UserInputService")
			t.eq(w:inRealm("client:101", function()
				return uis:GetFocusedTextBox()
			end), nil)
			tb.TextEditable = false
			t.eq(w:type(tb, "x"), false)
		end)

		t.test("gamepad: SelectedObject selection events and ButtonA activation", function()
			local w, p, sg = setup()
			local E = w.Enum
			local b = new(w, "TextButton", {}, sg)
			local gained, activated = 0, 0
			b.SelectionGained:Connect(function()
				gained = gained + 1
			end)
			b.Activated:Connect(function()
				activated = activated + 1
			end)
			local gs = w.game:GetService("GuiService")
			w:inRealm("client:101", function()
				gs.SelectedObject = b
			end)
			t.eq(gained, 1)
			t.eq(gs.SelectedObject, nil, "selection is per realm")
			w:key(p, E.KeyCode.ButtonA)
			t.eq(activated, 1)
			local top, bottom = gs:GetGuiInset()
			t.eq(top, w.D.Vector2.new(0, 58))
			t.eq(bottom, w.D.Vector2.new(0, 0))
		end)
	end
end
