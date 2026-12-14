--!nonstrict
-- TEMPORARY exploration probe (E2). Deleted before the round ends.
return function(t)
	t.test("probe slow step after disabled tap", function(g)
		local p = g:join({ viewport = { 1920, 1080 } })
		t.ok(g:openScreen(p, "Herd"))
		local lib = g.world.lib
		local counts = {}
		local on = false
		table.insert(lib.propHooks, function(inst, key)
			if on then
				local k = tostring(inst.Name) .. "." .. tostring(key)
				counts[k] = (counts[k] or 0) + 1
			end
		end)
		local Host = require("../../tools/rbxmock/Host")
		local out = {}
		local function dump(label)
			local arr = {}
			for k, n in pairs(counts) do
				table.insert(arr, { k, n })
			end
			table.sort(arr, function(a, b)
				return a[2] > b[2]
			end)
			table.insert(out, label)
			for i = 1, math.min(15, #arr) do
				table.insert(out, "  " .. arr[i][1] .. " x" .. arr[i][2])
			end
			Host.writeFile("C:/Users/JHNgo/AppData/Local/Temp/claude/s/858390834560/scratchpad/trace.txt", table.concat(out, "\n"))
			counts = {}
		end
		on = true
		local c = os.clock()
		g.world:step(0.1)
		dump(string.format("baseline step %.2fs", os.clock() - c))
		c = os.clock()
		g:click(p, "Herd.CareAll")
		dump(string.format("click %.2fs", os.clock() - c))
		for i = 1, 3 do
			c = os.clock()
			g.world:step(0.1)
			local tip = g:findByName(p, "KitTooltip")
			local bub = tip and g:findByName(p, "Bubble")
			local ar = tip and g:findByName(p, "Arrow")
			dump(string.format("step %d %.2fs holder=%s bubble=%s arrowPos=%s", i, os.clock() - c, tostring(tip and tip.AbsoluteSize), tostring(bub and bub.AbsoluteSize), tostring(ar and ar.Position)))
		end
	end, { viewport = { 1920, 1080 } })
end
