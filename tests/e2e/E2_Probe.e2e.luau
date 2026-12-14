--!nonstrict
-- TEMPORARY exploration probe (E2). Deleted before the round ends.
return function(t)
	local spec = require("./E2_EveryScreen.e2e")
	local fake = setmetatable({ test = function() end }, { __index = t })
	spec(fake)
	local H = fake.E2_helpers
	t.test("probe leaderboard header", function(g)
		local p = g:join({ viewport = { 390, 844 }, touch = true })
		H.guard = function() H.dismissTooltip(g, p) end
		H.richSave(g, p)
		H.closeAll(g, p)
		t.ok(g:openScreen(p, "Leaderboard"), "opens")
		H.settle(g, 1)
		local lib = g.world.lib
		local function dump(inst, depth)
			if depth > 4 then return end
			for _, k in ipairs(inst:GetChildren()) do
				if k:IsA("GuiObject") then
					print(string.rep("  ", depth) .. k.Name, k.ClassName, k.AbsoluteSize, k.Visible, k:IsA("TextLabel") and k.Text or "")
					dump(k, depth + 1)
				end
			end
		end
		local you = g:findByName(p, "You")
		for _, d in ipairs(lib.descendants(you)) do
			if d.Name == "Header" then
				print("Header", d.AbsoluteSize, d.Size)
				dump(d, 1)
				break
			end
		end
	end, { viewport = { 390, 844 }, touch = true })
end
