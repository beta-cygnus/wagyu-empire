--!nonstrict
-- TEMPORARY exploration probe (E2). Deleted before the round ends.
return function(t)
	local spec = require("./E2_EveryScreen.e2e")
	local fake = setmetatable({ test = function() end }, { __index = t })
	spec(fake)
	local H = fake.E2_helpers
	t.test("probe tablet hud", function(g)
		local p = g:join({ viewport = { 1024, 768 }, touch = true })
		H.guard = function() H.dismissTooltip(g, p) end
		H.richSave(g, p)
		H.closeAll(g, p)
		H.settle(g, 0.5)
		local lib = g.world.lib
		local function info(x)
			if x == nil then return "nil" end
			return lib.fullName(x) .. " vis=" .. tostring(g:visible(x)) .. " pos=" .. tostring(x.AbsolutePosition) .. " size=" .. tostring(x.AbsoluteSize)
		end
		for _, id in ipairs({ "Social", "Store", "Settings" }) do
			local h = g:findHint(p, "Hud." .. id)
			print(id, "hint ->", info(h))
			print("  buttonOf", info(g:buttonOf(h)))
			print("  Tile", info(g:findByName(p, "Tile_" .. id)), "Button", info(g:findByName(p, "Button_" .. id)))
			local ok = g:click(p, h)
			print("  click", ok)
			H.settle(g, 0.6)
			print("  open", g:isOpen(p, id), "drawerTile", info(g:findByName(p, "Tile_" .. id)))
			local h2 = g:findHint(p, "Hud." .. id)
			print("  hint2 ->", info(h2))
			if h2 and h2 ~= h then
				print("  click2", g:click(p, h2))
				H.settle(g, 0.6)
				print("  open2", g:isOpen(p, id), "top", tostring(g:app(p).Screens.top()))
			end
			H.closeAll(g, p)
			H.settle(g, 0.4)
		end
	end, { viewport = { 1024, 768 }, touch = true })
end
