--!nonstrict
-- TEMPORARY exploration probe (E2). Deleted before the round ends.
return function(t)
	local spec = require("./E2_EveryScreen.e2e")
	local fake = setmetatable({ test = function() end }, { __index = t })
	spec(fake)
	local H = fake.E2_helpers
	t.test("probe facilities actions", function(g)
		local p = g:join({ viewport = { 390, 844 }, touch = true })
		H.guard = function() H.dismissTooltip(g, p) end
		H.richSave(g, p)
		H.closeAll(g, p)
		t.ok(g:openScreen(p, "Facilities"), "opens")
		H.settle(g, 0.5)
		local card = g:findByName(p, "Facility_barn")
		local lib = g.world.lib
		for _, d in ipairs(lib.descendants(card)) do
			if d.Name == "Actions" then
				print("Actions", d.AbsoluteSize)
				for _, k in ipairs(d:GetChildren()) do
					if k:IsA("GuiObject") then
						print("  ", k.Name, k.ClassName, k.AbsoluteSize, k:IsA("TextLabel") and k.Text or "")
					end
				end
			end
		end
	end, { viewport = { 390, 844 }, touch = true })
end
