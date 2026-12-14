--!nonstrict
-- E2: Signal.liveCount(sched, realm) counts connected connections per realm (leak checks in tests/e2e).
local Signal = require("../Signal")

return function(t)
	t.test("liveCount follows Connect / Disconnect / Once / Destroy per realm", function()
		local w = t.world()
		local sched = w.scheduler
		local base = Signal.liveCount(sched, "server")
		local part, c1, c2
		w:inRealm("server", function()
			part = w.envBase.Instance.new("Folder")
			part.Parent = w.game.ReplicatedStorage
			c1 = part.ChildAdded:Connect(function() end)
			c2 = part.AttributeChanged:Connect(function() end)
			part.ChildRemoved:Once(function() end)
		end)
		t.eq(Signal.liveCount(sched, "server") - base, 3, "three connections made")
		c1:Disconnect()
		c1:Disconnect() -- second disconnect is a no-op
		t.eq(Signal.liveCount(sched, "server") - base, 2, "one disconnected")
		w:inRealm("server", function()
			local child = w.envBase.Instance.new("Folder")
			child.Parent = part
			child.Parent = nil -- fires ChildRemoved: the Once connection disconnects itself
		end)
		w:flush()
		t.eq(Signal.liveCount(sched, "server") - base, 1, "Once disconnected after firing")
		t.ok(c2.Connected)
		w:inRealm("server", function()
			part:Destroy()
		end)
		t.eq(Signal.liveCount(sched, "server") - base, 0, "Destroy disconnects the rest")
		t.eq(Signal.liveCount(sched, "client:1"), 0, "other realms untouched")
	end)
end
