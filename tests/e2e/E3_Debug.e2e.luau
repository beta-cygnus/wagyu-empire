--!nonstrict
-- temporary probe (E3), removed before the end of the round
local Signal = require("../../tools/rbxmock/Signal")
return function(t)
	t.test("dbg", function(g)
		local p = g:join({ userId = 4612 })
		local w = g.world
		local rs = w.lib.rec(w.services.RunService)
		local realm = w:realmOf(p)
		local function frameMs()
			local c = os.clock()
			for _ = 1, 30 do
				g:step()
			end
			return (os.clock() - c) * 1000 / 30
		end
		local function report(label)
			local sigs = rs.signals or {}
			local hb = sigs.Heartbeat and Signal.count(sigs.Heartbeat, realm) or 0
			local rsd = sigs.RenderStepped and Signal.count(sigs.RenderStepped, realm) or 0
			local nInst = #w.lib.descendants(g:gui(p))
			print(string.format("%-14s frame=%.1fms hb=%d rs=%d binds=%d tweens=%d gui=%d live=%d", label, frameMs(), hb, rsd,
				#(w.renderBinds[realm] or {}), #(w.tweens and w.tweens.active or {}), nInst, Signal.liveCount(w.scheduler, realm)))
		end
		report("start")
		g:openScreen(p, "Achievements")
		g:closeScreen(p, "Achievements")
		report("after Achievements")
		local RS = require("../../tools/rbxmock/RunService")
		local acc = { adv = 0, frame = 0, hooks = 0, deferred = 0 }
		for _ = 1, 30 do
			local c = os.clock()
			w.scheduler:advance(1 / 30)
			acc.adv += os.clock() - c
			c = os.clock()
			RS.frame(w, 1 / 30)
			acc.frame += os.clock() - c
			c = os.clock()
			for _, hook in ipairs(w.stepHooks) do
				hook(1 / 30)
			end
			acc.hooks += os.clock() - c
			c = os.clock()
			w.scheduler:runDeferred()
			acc.deferred += os.clock() - c
		end
		print(string.format("adv=%.1fms frame=%.1fms hooks=%.1fms deferred=%.1fms (per frame)", acc.adv * 1000 / 30, acc.frame * 1000 / 30, acc.hooks * 1000 / 30, acc.deferred * 1000 / 30))
	end)
end
