--!nonstrict
-- E2: world.m3b.Gui.loopFrames counts frames whose layout notifications hit the 50-pass feedback guard.
return function(t)
	local function setup(feedback)
		local w = t.world({ classes = true, visual = true, platform = true })
		w:startServer()
		local p = w:addPlayer({ userId = 7, name = "P7", viewport = { 1280, 720 } })
		w:startClient(p)
		w:advance(0.2)
		w:inRealm("client:7", function()
			local I, U2, Enum = w.envBase.Instance, w.envBase.UDim2, w.envBase.Enum
			local sg = I.new("ScreenGui")
			sg.Parent = p.PlayerGui
			local holder = I.new("Frame")
			holder.Size = U2.fromOffset(0, 0)
			holder.AutomaticSize = Enum.AutomaticSize.XY
			local body = I.new("Frame")
			body.Size = U2.fromOffset(100, 40)
			body.Parent = holder
			local arrow = I.new("Frame")
			arrow.Size = U2.fromOffset(10, 10)
			arrow.Parent = holder
			holder.Parent = sg
			local function relayout()
				local s = holder.AbsoluteSize
				-- feedback: the arrow sits on the holder's bottom edge, so the auto size grows every time
				arrow.Position = U2.fromOffset(0, if feedback then s.Y else 40)
			end
			holder:GetPropertyChangedSignal("AbsoluteSize"):Connect(relayout)
			local _ = holder.AbsoluteSize -- watched from here on
			relayout()
		end)
		return w
	end

	t.test("a layout that settles does not count", function()
		local w = setup(false)
		local before = w.m3b.Gui.loopFrames or 0
		w:advance(0.2)
		t.eq((w.m3b.Gui.loopFrames or 0) - before, 0)
	end)

	t.test("more than 50 layout passes in one frame count as one loop frame", function()
		local w = setup(false)
		local gui = w.m3b.Gui
		local before = gui.loopFrames or 0
		for _ = 1, 60 do -- 60 notification passes inside the same frame (no step in between)
			gui.bump()
			w:flush()
		end
		t.eq((gui.loopFrames or 0) - before, 1, "one frame hit the guard")
		w:step(1 / 30)
		t.eq((gui.loopFrames or 0) - before, 1, "the next quiet frame does not count")
	end)
end
