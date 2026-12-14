--!nonstrict
-- E4 world: every proximity prompt and world interactable the world client documents (G13b §3, §5; G13a §2.1)
-- opens the right screen for the right player only; distance and enabled rules hold; the cow models follow the
-- herd state.   node tools/luau-node/run.mjs --co tests/e2e/run.luau E4_World
local L = require("./E4_Lib")

local function anyScreenOpen(g, p, ids)
	for _, id in ipairs(ids) do
		if g:isOpen(p, id) then
			return id
		end
	end
	return nil
end

local SCREENS = { "Market", "Contracts", "Leaderboard", "Daily", "Quests", "CalfShop", "Social", "Herd", "CowDetail", "Facilities" }

return function(t)
	t.test("town interactables: each prompt opens its screen for its player only, within range, while enabled", function(g)
		local a = g:join({ userId = 4601, name = "Ranch4601" })
		local b = g:join({ userId = 4602, name = "Ranch4602" })
		local lib = g.world.lib
		local tagged = {}
		for _, d in ipairs(lib.descendants(g.world.workspace.World)) do
			if lib.rec(d).tags and table.find(lib.rec(d).tags, "WorldInteract") then
				table.insert(tagged, d)
			end
		end
		-- G13a §2.1: auction door, 3 restaurant doors, 3 boards, festival steps, request board, calf stall, 8 signs
		t.ok(#tagged >= 18, "world interactables found: " .. #tagged)
		local app = g:app(a)
		local checked = {}
		for _, part in ipairs(tagged) do
			local screen = part:GetAttribute("OpenScreen")
			local pa = L.promptsOf(g, a, "WorldPrompt", part)
			local pb = L.promptsOf(g, b, "WorldPrompt", part)
			t.eq(#pa, 1, "A has one prompt on " .. part:GetFullName())
			t.eq(#pb, 1, "B has one prompt on " .. part:GetFullName())
			local prompt = pa[1]
			t.eq(prompt.ActionText, part:GetAttribute("PromptText"), "prompt action text")
			t.eq(prompt.ObjectText, part:GetAttribute("PromptObject"), "prompt object text")
			t.eq(prompt.MaxActivationDistance, 14)
			t.eq(prompt.HoldDuration, 0)
			if checked[screen] == nil or screen == "Social" and checked.SocialSign == nil then
				if screen == "Social" then
					checked.SocialSign = true
				end
				checked[screen] = true
				-- out of range: refused
				L.moveNear(g, a, part, 40)
				t.eq(g.world:trigger(prompt, a), false, "too far from " .. part:GetFullName())
				-- in range: A's screen opens (or a locked toast), B's interface does not change
				L.moveNear(g, a, part, 6)
				g:advance(0.3)
				t.ok(prompt.Enabled, "prompt enabled while no screen is open")
				local unlocked = g:inClient(a, function()
					return app.Screens.isUnlocked(screen)
				end)
				t.ok(g.world:trigger(prompt, a), "trigger " .. part:GetFullName())
				if unlocked then
					g:expectWait(function()
						return g:isOpen(a, screen)
					end, 3, screen .. " opens for A from " .. part:GetFullName())
					t.ok(g:screenRoot(a, screen) ~= nil, screen .. " root visible for A")
					-- enabled rule: with a screen open the world input is gated, every prompt of A turns off
					g:advance(0.5)
					t.eq(prompt.Enabled, false, "A's prompts are disabled while " .. screen .. " is open")
					t.ok(pb[1].Enabled, "B's prompt unaffected")
					t.eq(g.world:trigger(prompt, a), false, "a disabled prompt cannot be triggered")
					g:closeScreen(a, screen)
					g:advance(0.5)
					t.ok(prompt.Enabled, "prompt enabled again after closing " .. screen)
				else
					g:advance(0.3)
					t.ok(not g:isOpen(a, screen), screen .. " stays closed while locked")
					t.ok(g:findByText(a, "not unlocked") or g:findByText(a, "🔒"), "A is told why " .. screen .. " is locked")
				end
				t.eq(anyScreenOpen(g, b, SCREENS), nil, "nothing opened for B")
			end
		end
		t.ok(checked.Market and checked.Leaderboard and checked.Social and checked.CalfShop, "core interactables covered")
		g:expectNoErrors()
	end)

	t.test("own cows: models follow the herd, cow prompts brush / open details / sell, only for the owner", function(g)
		local a = g:join({ userId = 4611, name = "Ranch4611" })
		local b = g:join({ userId = 4612, name = "Ranch4612" })
		local ia = a:GetAttribute("PlotIndex")
		t.ok(g:openScreen(a, "CalfShop"))
		g:tap(a, "CalfShop.Buy")
		g:expectWait(function()
			return next(g:serverState(a).herd.cows) ~= nil
		end, 5, "calf bought")
		g:closeScreen(a, "CalfShop")
		local cowId = next(g:serverState(a).herd.cows)
		g:expectWait(function()
			return #L.cowModels(g, a, ia) == 1 and #L.cowModels(g, b, ia) == 1
		end, 8, "the calf is rendered on both clients")
		local model = L.cowModels(g, a, ia)[1]
		t.eq(model:GetAttribute("CowId"), cowId)
		t.eq(model:GetAttribute("Stage"), "calf")
		t.ok(L.cowModels(g, b, ia)[1]:GetAttribute("CowId") == nil or L.cowModels(g, b, ia)[1]:GetAttribute("Own") ~= true, "B's copy is not interactive")

		-- walk A next to its calf: Brush and Details prompts attach to it (A only)
		local function walkToCow()
			local pos = model:GetPivot().Position
			g.world.input.moveCharacter(a, pos + g.world.envBase.Vector3.new(0, 3, 3))
			g:advance(0.5)
		end
		walkToCow()
		local brush = L.promptsOf(g, a, "BrushPrompt")[1]
		local detail = L.promptsOf(g, a, "DetailPrompt")[1]
		t.ok(brush and detail, "A's cow prompts exist in the world")
		t.eq(#L.promptsOf(g, b, "BrushPrompt"), 0, "B has no cow prompt in the world (no own cows)")
		t.ok(brush:IsDescendantOf(model), "BrushPrompt sits on A's calf")
		t.eq(brush.ObjectText, g:serverState(a).herd.cows[cowId].name, "prompt names the cow")
		-- brush: the care command reaches the server
		local care0 = (g:serverState(a).stats or {})["care.actions"] or 0
		walkToCow()
		t.ok(g.world:trigger(brush, a), "brush prompt triggered")
		g:expectWait(function()
			return ((g:serverState(a).stats or {})["care.actions"] or 0) > care0
		end, 3, "care action counted on the server")
		-- details: Cow Detail opens for A only
		walkToCow()
		t.ok(g.world:trigger(detail, a), "detail prompt triggered")
		g:expectWait(function()
			return g:isOpen(a, "CowDetail")
		end, 3, "Cow Detail opens for A")
		t.ok(not g:isOpen(b, "CowDetail"), "not for B")
		g:closeScreen(a, "CowDetail")
		-- distance rule: 10 studs
		local pos = model:GetPivot().Position
		g.world.input.moveCharacter(a, pos + g.world.envBase.Vector3.new(0, 3, 25))
		g:advance(0.4)
		t.ok(brush.Parent == nil or g.world:trigger(brush, a) == false, "no brushing from 25 studs")

		-- the cow finishes (setup) -> models follow, the prompt offers the sale
		local _, label = L.makeA5Cow(g, a, cowId)
		t.ok(label ~= nil)
		g:expectWait(function()
			return model:GetAttribute("Stage") == "finished" or model:GetAttribute("Finished") == true
		end, 6, "A's model shows the finished cow")
		g:expectWait(function()
			for _, m in ipairs(L.cowModels(g, b, ia)) do
				if m:GetAttribute("Finished") == true or m:GetAttribute("Stage") == "finished" then
					return true
				end
			end
			return false
		end, 8, "B's model shows the finished cow")
		walkToCow()
		g:advance(0.4)
		t.eq(brush.ActionText, "Sell…", "the prompt offers the sale")
		t.ok(g.world:trigger(brush, a))
		g:expectWait(function()
			return g:isOpen(a, "CowDetail")
		end, 3, "Cow Detail opens with the sale")
		g:closeScreen(a, "CowDetail")
		-- sold: the model disappears for both
		local ok = g:command(a, "Market.SellCow", { cowId = cowId })
		t.ok(ok, "sold")
		g:expectWait(function()
			return #L.cowModels(g, a, ia) == 0 and #L.cowModels(g, b, ia) == 0
		end, 8, "the sold cow leaves both clients' worlds")
		g:expectNoErrors()
	end)

	t.test("building prompts appear after the first sale and open the owner's screens only", function(g)
		local a = g:join({ userId = 4621, name = "Ranch4621" })
		local b = g:join({ userId = 4622, name = "Ranch4622" })
		t.eq(#L.promptsOf(g, a, "Prompt"), 0, "no building prompts while facilities are locked")
		t.ok(g:openScreen(a, "CalfShop"))
		g:tap(a, "CalfShop.Buy")
		g:expectWait(function()
			return next(g:serverState(a).herd.cows) ~= nil
		end, 5, "calf bought")
		g:closeScreen(a, "CalfShop")
		local cowId = next(g:serverState(a).herd.cows)
		L.makeA5Cow(g, a, cowId)
		t.ok(g:command(a, "Market.SellCow", { cowId = cowId }), "first sale")
		g:expectWait(function()
			return #L.promptsOf(g, a, "Prompt") >= 11
		end, 6, "a prompt per facility pad after the first sale")
		t.eq(#L.promptsOf(g, b, "Prompt"), 0, "B (no sale yet) has no building prompts")
		-- every building prompt is on A's plot and reads Build (nothing built yet)
		local geoPlot = L.plot(g, a:GetAttribute("PlotIndex"))
		local pads = geoPlot.Pads
		local prompts = L.promptsOf(g, a, "Prompt")
		for _, pr in ipairs(prompts) do
			t.eq(pr.ActionText, "Build", "unbuilt pad prompt")
			t.eq(pr.MaxActivationDistance, 16)
		end
		-- walk to the barn pad and use its prompt: the Facilities screen opens for A
		g:advance(1)
		local barnPad = pads:FindFirstChild("barn")
		t.ok(barnPad, "barn pad exists")
		local target = nil
		for _, pr in ipairs(prompts) do
			if pr.Parent and pr.Parent.Name == "PromptAnchor_barn" then
				target = pr
			end
		end
		t.ok(target, "barn prompt")
		L.moveNear(g, a, barnPad, 30)
		t.eq(g.world:trigger(target, a), false, "out of range from 30 studs")
		-- the sale opened the grade reveal ceremony (a blocking screen): the player closes it first
		local app = g:app(a)
		local blockers = {}
		g:waitFor(function()
			return g:isOpen(a, "GradeReveal")
		end, 3)
		for _, id in ipairs({ "GradeReveal", "Facilities", "Tutorial", "Herd", "Market" }) do
			if g:isOpen(a, id) then
				table.insert(blockers, id)
				g:closeScreen(a, id)
			end
		end
		t.eq(g:inClient(a, function()
			return app.Screens.isBlocking()
		end), false, "no blocking screen left (closed: " .. table.concat(blockers, ",") .. ")")
		L.moveNear(g, a, barnPad, 5)
		g:advance(0.4)
		t.ok(g.world:trigger(target, a), "barn prompt triggered" .. g:_lastWarning() .. " anchor at " .. tostring(target.Parent.Position) .. ", pad at " .. tostring(barnPad.Position))
		g:expectWait(function()
			return g:isOpen(a, "Facilities")
		end, 3, "Facilities opens for A")
		t.ok(not g:isOpen(b, "Facilities"), "not for B")
		g:expectNoErrors()
	end)
end
