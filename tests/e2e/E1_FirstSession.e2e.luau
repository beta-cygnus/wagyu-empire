--!nonstrict
-- E1 first-session lane: a brand-new player joins and follows the tutorial guide exactly as it points, through
-- the real interface (HUD buttons, screen buttons, world beacons + proximity prompts), on the virtual clock.
--   node tools/luau-node/run.mjs --co tests/e2e/run.luau E1_FirstSession
-- At every step: the guide bubble shows "Step n of N" with a title and an instruction, the ring sits on a
-- visible element with a HintId (or a 3-D beacon marks the world target), the HUD yen chip shows the formatted
-- server balance, and the client replica equals the server state. Virtual seconds per step are printed and
-- compared with the GAME_FRAME §9 session anchors.
local L = require("./E1_Lib")

-- GAME_FRAME §9 anchors (virtual seconds from join), with slack for an attentive-but-not-optimal player.
local FIRST_SALE_BY = 5 * 60 -- "3 min: first sale"
local FIRST_UPGRADE_BY = 12 * 60 -- "10 min: first facility upgrades, tutorial done"
local PART_A_CAP = 15 * 60 -- steps 1-8
local PART_B_CAP = 3 * 60 -- steps 9-10 (the first quests)
local CPU_BUDGET = 500 -- seconds of CPU for one session test (the runner shares the machine)
local IDLE_LIMIT = 90 -- a stretch longer than this with nothing to do is a design defect

local function runSession(t, g, p, cap, stopAfter)
	local fails = {}
	local function check(cond, msg)
		if not cond then
			table.insert(fails, msg)
			L.log("CHECK FAILED: " .. msg)
		end
		return cond
	end
	local app = g:app(p)
	local defs = app.Config.QuestDefs
	local t0 = L.now(g)
	local records = {}
	local cur = nil
	local clicks = {}
	local lastCareAt = -1e9
	local events = {} -- { [name] = seconds since join }
	local reveals = {}

	local function mark(name)
		if events[name] == nil then
			events[name] = L.now(g) - t0
		end
	end

	local function closeAll()
		for _ = 1, 4 do
			local top = app.Screens.top()
			if top == nil or top == "Tutorial" then
				top = app.Screens.current()
			end
			if top == nil or top == "Tutorial" then
				return
			end
			if top == "GradeReveal" then
				table.insert(reveals, L.watchReveal(g, p, 1))
			else
				g:closeScreen(p, top)
			end
		end
	end

	local function stepIndex(qid)
		local q = defs.quests[qid]
		return q and q.index or 0
	end

	-- act on what the guide points at; returns true when something happened
	local function act(id, inst, tut)
		if id == "CowDetail.Feed" then
			-- choose a feed plan yourself: the first feed row whose button offers "Use" (not the current plan)
			local root = g:screenRoot(p, "CowDetail")
			if root == nil then
				return false
			end
			-- "richer feed builds marbling": prefer the richest plan offered, never the free pasture
			local lib = g.world.lib
			local rows = {}
			for _, d in ipairs(lib.descendants(root)) do
				if string.sub(d.Name, 1, 5) == "Feed_" and g:visible(d) then
					rows[string.sub(d.Name, 6)] = d
				end
			end
			for _, feedId in ipairs({ "grain", "calf_starter", "hay" }) do
				local row = rows[feedId]
				local button = row and g:buttonOf(row)
				if button and string.find(L.texts(g, p, button), "Use", 1, true) and button.Active ~= false then
					L.log("step 4: choosing " .. row.Name)
					return g:click(p, button)
				end
			end
			return false
		end
		return g:click(p, inst)
	end

	-- what an attentive player does while the guide has nothing to click
	local function playUseful(tut)
		local q = defs.quests[tut.questId]
		local idx = stepIndex(tut.questId)
		local s = g:serverState(p, true)
		-- the step's screen is open and its target exists, but the ring is not on it: the target sits outside the
		-- visible part of a scrolling list. The guide does not say so; a player would have to scroll and look.
		if q and q.hint and not tut.ready and app.Screens.isOpen(q.hint.screen) and not cur.scrolled then
			local target = g:findHint(p, q.hint.hintId)
			if target and L.pointed(g, p) == nil then
				-- give the guide its own time to bring the target into view (G12b scroll assist) before judging
				L.waitFor(g, function()
					return L.pointed(g, p) ~= nil
				end, 3, 0.25)
			end
			if target and L.pointed(g, p) == nil then
				local okRect = pcall(app.Hints.rect, target) and app.Hints.rect(target)
				if not okRect then
					cur.scrolled = true
					check(false, string.format("step %s: the guide's target %s is off-screen inside a scrolling list (top at y=%d, viewport height %d): no ring, no bubble, nothing tells the player to scroll",
						q.id, q.hint.hintId, math.floor(target.AbsolutePosition.Y), math.floor(g.world.workspace.CurrentCamera.ViewportSize.Y)))
					if L.scrollIntoView(g, p, target) then
						return true
					end
				end
			end
		end
		closeAll()
		-- the step's world target (3-D beacon)
		if q and q.hint and q.hint.world and not tut.ready then
			local carrier = L.worldCarrier(g, q.hint.world)
			local beacon, label = L.beacon(g, carrier)
			if beacon and cur.beacon == nil then
				cur.beacon = q.hint.world .. " '" .. tostring(label) .. "'"
			end
			if carrier and beacon and q.hint.world == "World.Cow" and q.hint.hintId ~= "CowDetail.Care" and not app.Screens.isOpen("CowDetail") and (clicks["detail"] or 0) < 2 then
				clicks["detail"] = (clicks["detail"] or 0) + 1
				local prompt = L.walkTo(g, p, carrier, "DetailPrompt")
				if prompt then
					g.world.input.trigger(prompt, p)
					g:advance(0.8)
					return app.Screens.isOpen("CowDetail")
				end
			end
		end
		local did = false
		-- sell finished cattle once the guide has taught selling
		if idx >= stepIndex("tut.first_sale") and L.finishedCow(s) then
			local seen = L.sellOne(g, p)
			if seen then
				table.insert(reveals, seen)
				did = true
			end
		end
		-- keep the pens full once the guide has asked for the second calf
		s = g:serverState(p, true)
		local dh = s.derived and s.derived.herd
		local cheapest = L.cheapestOffer(s)
		local savingForStep = q ~= nil and q.hint ~= nil and q.hint.screen == "Facilities" and not tut.ready -- keep the yen the guide is about to ask for
		if not savingForStep and idx > stepIndex("tut.second_calf") and dh and (dh.free or 0) > 0 and cheapest and s.wallet.yen >= cheapest + 300 then
			if L.buyCalf(g, p) then
				did = true
			end
		end
		-- hands-on care, once the guide has taught it
		if idx >= stepIndex("tut.first_care") and L.now(g) - lastCareAt >= 20 then
			lastCareAt = L.now(g)
			if L.careRound(g, p, 3) > 0 then
				did = true
			end
		end
		return did
	end

	local function finishRecord(now)
		if cur then
			cur.secs = now - cur.t0
			cur.at = now - t0
		end
	end

	local cpu0 = os.clock()
	local outOfBudget = false
	while L.now(g) - t0 < cap do
		if os.clock() - cpu0 > CPU_BUDGET then
			outOfBudget = true
			L.log("CPU budget used up at " .. tostring(L.now(g) - t0) .. "s virtual")
			break
		end
		local tut = L.tut(g, p)
		if tut == nil or tut.questId == nil then
			mark("tutorial.done")
			break
		end
		local now = L.now(g)
		if cur == nil or cur.id ~= tut.questId then
			finishRecord(now)
			if stopAfter and cur and cur.id == stopAfter then
				break
			end
			cur = { id = tut.questId, index = tut.index, t0 = now, pointed = {}, beacon = nil, idle = 0, maxIdle = 0, idleRun = 0 }
			table.insert(records, cur)
			clicks = {}
			-- what the player sees at the start of a step (once the window that finished the last step is closed)
			closeAll()
			local q = defs.quests[tut.questId]
			local okBubble = L.waitFor(g, function()
				local b = L.bubble(g, p)
				return b ~= nil and string.find(b, "Step " .. tostring(tut.index) .. " of " .. tostring(tut.count), 1, true) ~= nil
			end, 3)
			cur.bubble = L.bubble(g, p)
			check(okBubble, "guide bubble shows step " .. tostring(tut.index) .. " (" .. tut.questId .. "): " .. tostring(cur.bubble))
			if okBubble and q and tut.ready then
				-- the step was already complete the moment it became current: the player never did what it says
				check(false, "step " .. q.id .. " completes by itself (objective already met when it starts; bubble: " .. tostring(cur.bubble) .. ")")
			elseif okBubble and q then
				check(string.find(cur.bubble, q.title, 1, true) ~= nil and string.find(cur.bubble, q.desc, 1, true) ~= nil, "bubble has title + instruction of " .. q.id)
			end
			local yenChip = g:findHint(p, "Hud.Yen")
			check(yenChip ~= nil, "HUD yen chip visible")
			local okYen = L.waitFor(g, function()
				local txt = L.texts(g, p, yenChip)
				return string.find(txt, app.Format.yen(g:serverState(p, true).wallet.yen), 1, true) ~= nil
			end, 3)
			check(okYen, "HUD yen chip shows the server balance formatted: '" .. L.texts(g, p, yenChip) .. "' vs " .. app.Format.yen(g:serverState(p).wallet.yen))
			local diff
			check(L.waitFor(g, function()
				diff = L.replicaDiff(g, p)
				return #diff == 0
			end, 3, 0.1), "replica == server at " .. tut.questId .. ": " .. table.concat(diff or {}, "; ", 1, math.min(#(diff or {}), 6)))
			L.log(string.format("step %2d %-22s starts at %6.1fs  yen=%s  cpu=%.1f", tut.index, tut.questId, now - t0, app.Format.yen(g:serverState(p).wallet.yen), os.clock()))
		end

		if g:isOpen(p, "GradeReveal") then
			table.insert(reveals, L.watchReveal(g, p, 1))
		end
		local id, inst = L.pointed(g, p)
		if tut.questId == "tut.first_sale" and cur.marketTab == nil and g:isOpen(p, "Market") then
			cur.marketTab = if g:findHint(p, "Market.List") or g:findHint(p, "Market.Sell") then "Sell" else "not Sell (Prices / Auto-sell)"
			L.log("first-sale step: the Market opened on the " .. cur.marketTab .. " tab; the guide points at " .. tostring(id))
		end
		local acted = false
		if cur.progress ~= tut.progress then
			cur.progress = tut.progress
			clicks = {} -- progress moved: the guide may point at the same element again (e.g. a second level)
		end
		if tut.ack and not tut.ready and (clicks["ack"] or 0) < 1 and L.now(g) - cur.t0 >= 4 then
			-- lesson step: the player has looked at the ringed element for 4 s; acknowledge it with the bubble's
			-- "Got it" button when there is one, otherwise with Quests.Claim (what that button sends, G6b round G)
			clicks["ack"] = 1
			local gotIt
			local tutRoot = g:screenRoot(p, "Tutorial")
			for _, d in ipairs(tutRoot and g.world.lib.descendants(tutRoot) or {}) do
				if d:IsA("GuiButton") and g:visible(d) and string.find(string.lower(L.texts(g, p, d)), "got it", 1, true) then
					gotIt = d
					break
				end
			end
			if gotIt then
				g:click(p, gotIt)
			else
				cur.noAckButton = true
				L.log("lesson step " .. tut.questId .. ": no 'Got it' button in the bubble, acknowledged with Quests.Claim")
				g:command(p, "Quests.Claim", { questId = tut.questId })
			end
			g.world:advance(0.6, 0.1)
			acted = true
			id = nil
		end
		if id and (clicks[id] or 0) < 3 then
			clicks[id] = (clicks[id] or 0) + 1
			if cur.pointed[#cur.pointed] ~= id then
				table.insert(cur.pointed, id)
			end
			acted = act(id, inst, tut)
			g.world:advance(0.6, 0.1)
		end
		if not acted then
			acted = playUseful(tut)
		end
		local live = g:serverState(p, true)
		if live.stats["cows.sold"] then
			mark("first.sale")
		end
		if (live.stats["facilities.levels"] or 0) >= 1 then
			mark("first.upgrade")
		end
		if (live.unlocks or {})["sys.processing"] then
			mark("unlock.processing")
		end
		if acted then
			cur.idleRun = 0
		else
			L.wait(g, 2)
			cur.idle += 2
			cur.idleRun += 2
			cur.maxIdle = math.max(cur.maxIdle, cur.idleRun)
		end
	end
	finishRecord(L.now(g))
	return records, events, reveals, fails, outOfBudget
end

-- checks shared by both parts: idle stretches, pointers, no purchase prompts, replica == server
function L.finalChecks(g, p, records, fails, check)
	for _, r in ipairs(records) do
		check(r.maxIdle <= IDLE_LIMIT, string.format("step %s: longest stretch with nothing to do %ds <= %ds", r.id, r.maxIdle, IDLE_LIMIT))
		check(#r.pointed > 0 or r.beacon ~= nil, "step " .. r.id .. ": the guide pointed at something (ring or beacon)")
	end
	check(#(g.world.market.prompts or {}) == 0, "no purchase prompt during the tutorial (GAME_FRAME §10)")
	local diff
	check(L.waitFor(g, function()
		diff = L.replicaDiff(g, p)
		return #diff == 0
	end, 3, 0.1), "replica == server at the end: " .. table.concat(diff or {}, "; ", 1, math.min(#(diff or {}), 6)))
end

local function report(records, events)
	print("    [E1] step timings (virtual seconds):")
	for _, r in ipairs(records) do
		print(string.format("    [E1]   %2d %-24s %6.1fs (ends at %6.1fs) idle %4ds, longest idle %3ds  points: %s%s", r.index, r.id, r.secs or -1, r.at or -1, r.idle, r.maxIdle,
			table.concat(r.pointed, " > "), r.beacon and ("  beacon " .. r.beacon) or ""))
	end
	local names = {}
	for k in pairs(events) do
		table.insert(names, k)
	end
	table.sort(names)
	for _, k in ipairs(names) do
		print(string.format("    [E1]   milestone %-18s at %6.1fs", k, events[k]))
	end
end

local scenarioJoin = L.scenarioJoin

return function(t)
	t.test("first session: join, loading screen, HUD and the guide on step 1", function(g)
		local p = g:join({ wait = false })
		-- the loading screen is up before the client is ready
		local lib = g.world.lib
		local sawLoading = g:waitFor(function()
			local pg = g:gui(p)
			local loading = pg and lib.findChild(pg, "WE_Loading")
			return loading ~= nil and loading.Enabled ~= false
		end, 5)
		t.ok(sawLoading, "loading screen WE_Loading shown while the client boots")
		g:waitReady(p)
		local app = g:app(p)
		-- HUD: yen chip formatted, reputation, quest tracker with the first step
		local yen = g:serverState(p).wallet.yen
		t.eq(yen, 3000, "a new ranch starts with ¥3,000 (GAME_FRAME §9)")
		g:expectWait(function()
			return string.find(L.texts(g, p, g:findHint(p, "Hud.Yen")), app.Format.yen(yen), 1, true) ~= nil
		end, 3, "HUD yen chip shows ¥3,000")
		t.ok(g:findHint(p, "Hud.Reputation"), "HUD reputation chip")
		local tracker = g:findHint(p, "Hud.QuestTracker")
		t.ok(tracker, "HUD quest tracker visible")
		local trackerText = tracker and L.texts(g, p, tracker) or ""
		t.ok(string.find(trackerText, "A Calf of Your Own", 1, true) ~= nil, "quest tracker names step 1: " .. trackerText)
		-- the guide: step 1 bubble and ring on the Calf Market HUD button
		local tut = L.tut(g, p)
		t.eq(tut.questId, "tut.first_calf")
		local id = L.waitPointed(g, p, 3)
		t.eq(id, "Hud.CalfShop", "guide points at the Calf Market button")
		local bubble = L.bubble(g, p) or ""
		t.ok(string.find(bubble, "Step 1 of", 1, true) and string.find(bubble, "Calf Market", 1, true), "bubble: " .. bubble)
		-- no purchase prompt in the tutorial (GAME_FRAME §10)
		t.eq(#(g.world.market.prompts or {}), 0, "no purchase prompt during the tutorial")
		L.expectReplica(t, g, p, "join")
		g:expectNoErrors()
	end)

	t.test("first session A: follow the guide from the first calf to the first sale and its grade reveal", function(g)
		local p = g:join()
		local records, events, reveals, fails, outOfBudget = runSession(t, g, p, PART_A_CAP, "tut.first_sale")
		report(records, events)
		local function check(cond, msg)
			if not cond then
				table.insert(fails, msg)
			end
		end
		check(not outOfBudget, "the steps up to the first sale finished inside the CPU budget")
		check(records[#records] ~= nil and records[#records].id == "tut.first_sale", "the guide led to the first sale (reached " .. tostring(records[#records] and records[#records].id) .. ")")
		-- the grade reveal: the player saw a stamp and a formatted total
		check(#reveals >= 1, "at least one grade reveal ceremony was shown")
		local first = reveals[1]
		if first then
			L.log("first reveal: stamp='" .. tostring(first.stamp) .. "' total='" .. tostring(first.total) .. "'")
			check(first.stamp ~= nil and string.find(first.stamp, "[ABC][1-5]") ~= nil, "reveal stamp shows a grade label: " .. tostring(first.stamp))
			check(first.total ~= nil and L.isYenText(first.total), "reveal total is formatted yen: " .. tostring(first.total))
			check(first.closed, "reveal closes with Continue")
		end
		-- milestones against GAME_FRAME §9
		check(events["first.sale"] ~= nil and events["first.sale"] <= FIRST_SALE_BY, "first sale by " .. FIRST_SALE_BY .. "s (at " .. tostring(events["first.sale"]) .. ")")
		for _, r in ipairs(records) do
			if r.id == "tut.first_sale" then
				local inside = false
				for _, pid in ipairs(r.pointed) do
					inside = inside or string.sub(pid, 1, 7) == "Market."
				end
				check(inside, "after the Market opens, the first-sale step points at something inside it (pointed: " .. table.concat(r.pointed, " > ") .. "; Market tab shown: " .. tostring(r.marketTab) .. ")")
			end
		end
		L.finalChecks(g, p, records, fails, check)
		t.ok(#fails == 0, #fails .. " check(s) failed:\n  " .. table.concat(fails, "\n  ", 1, math.min(#fails, 20)))
		g:expectNoErrors()
	end)

	t.test("first session F: after the first sale the guide opens Facilities and the first upgrade is built", function(g)
		-- save: every step before tut.first_upgrade done, one animal finished and sold, ¥4,000, Pens not built
		local p = scenarioJoin(t, g, 4000, "tut.first_upgrade", { ["facility.pens"] = 0, ["facilities.levels"] = 0, ["facilities.built"] = 0, ["cows.finished"] = 1, ["cows.sold"] = 1 })
		local tut = L.tut(g, p)
		t.eq(tut and tut.questId, "tut.first_upgrade", "the save resumes the guide at the first upgrade")
		local records, events, reveals, fails = runSession(t, g, p, 3 * 60, "tut.first_upgrade")
		report(records, events)
		local function check(cond, msg)
			if not cond then
				table.insert(fails, msg)
			end
		end
		local s = g:serverState(p, true)
		check((s.facilities.levels or {}).pens == 1, "the Pens were built through the guide (level " .. tostring((s.facilities.levels or {}).pens) .. ")")
		check(records[1] ~= nil and records[1].secs ~= nil and records[1].secs <= 60, "building the first upgrade takes under a minute once the guide asks (" .. tostring(records[1] and records[1].secs) .. "s)")
		L.finalChecks(g, p, records, fails, check)
		t.ok(#fails == 0, #fails .. " check(s) failed:\n  " .. table.concat(fails, "\n  ", 1, math.min(#fails, 20)))
		g:expectNoErrors()
	end)

	t.test("first session B: the first quests - the quest board and the daily gift", function(g)
		-- scenario: the save of a player who has just finished steps 1-8 (¥16,000, pens level 2, 3 cattle sold)
		local p = scenarioJoin(t, g, 16000, "tut.quest_board", { ["cows.sold"] = 3, ["cows.finished"] = 3 })
		local tut = L.tut(g, p)
		t.eq(tut and tut.questId, "tut.quest_board", "the save resumes the guide at the Quest Board step")
		local records, events, reveals, fails, outOfBudget = runSession(t, g, p, PART_B_CAP, "tut.daily_gift")
		report(records, events)
		local function check(cond, msg)
			if not cond then
				table.insert(fails, msg)
			end
		end
		check(not outOfBudget, "the quest board and daily steps finished inside the CPU budget")
		check(#records >= 2 and records[#records].id == "tut.daily_gift", "the guide led through the quest board and the daily gift")
		check((g:serverState(p, true).stats["quests.side"] or 0) >= 1, "a side quest was claimed on the quest board")
		check((g:serverState(p, true).stats["daily.streak"] or 0) >= 1, "the daily gift was claimed")
		L.finalChecks(g, p, records, fails, check)
		t.ok(#fails == 0, #fails .. " check(s) failed:\n  " .. table.concat(fails, "\n  ", 1, math.min(#fails, 20)))
		g:expectNoErrors()
	end)

	t.test("first session C: the guide builds the Butchery and the first new system opens", function(g)
		-- scenario: steps 1-12 done, ¥32,000 in the bank (the Butchery costs ¥30,000)
		local p = scenarioJoin(t, g, 32000, "tut.butchery", { ["cows.sold"] = 6, ["cows.finished"] = 6, ["cows.graded.B3"] = 1, ["quests.side"] = 1, ["daily.streak"] = 1 })
		local app = g:app(p)
		local tut = L.tut(g, p)
		t.eq(tut and tut.questId, "tut.butchery", "the save resumes the guide at the Butchery step")
		t.ok(g:findHint(p, "Hud.Processing") == nil, "no Processing button before the Butchery exists")
		local records, events, reveals, fails = runSession(t, g, p, 5 * 60, "tut.butchery")
		report(records, events)
		local function check(cond, msg)
			if not cond then
				table.insert(fails, msg)
			end
		end
		check(events["unlock.processing"] ~= nil, "building the Butchery unlocked sys.processing")
		check((g:serverState(p, true).facilities.levels or {}).butchery == 1, "the Butchery stands at level 1")
		-- the new toy: a HUD button for Processing appears (maybe in the More drawer) and its screen opens
		local okBtn = L.waitFor(g, function()
			return app.Screens.isUnlocked("Processing")
		end, 3)
		check(okBtn, "the Processing screen is unlocked on the client")
		check(g:openScreen(p, "Processing"), "the Processing screen opens from the HUD")
		local root = g:screenRoot(p, "Processing")
		check(root ~= nil and L.texts(g, p, root) ~= "", "the Processing screen shows content")
		g:closeScreen(p, "Processing")
		local nextTut = L.tut(g, p)
		check(nextTut and nextTut.questId ~= "tut.butchery", "the guide moves on after the Butchery (" .. tostring(nextTut and nextTut.questId) .. ")")
		L.finalChecks(g, p, records, fails, check)
		t.ok(#fails == 0, #fails .. " check(s) failed:\n  " .. table.concat(fails, "\n  ", 1, math.min(#fails, 20)))
		g:expectNoErrors()
	end)

	t.test("first session D: step 4 'Better Feed' needs the player to choose a richer feed", function(g)
		-- The step says "Put a calf on a richer feed plan and spend ¥100 on feed". A player who never opens a feed
		-- plan (calves stay on the default plan) must not complete it, or the feed lesson is skipped.
		local p = g:join()
		t.ok(L.buyCalf(g, p), "calf 1")
		t.ok(L.buyCalf(g, p), "calf 2")
		local feeds = {}
		for _, c in ipairs(L.cows(g:serverState(p, true))) do
			feeds[c.feedId] = true
		end
		L.wait(g, 90) -- the player looks around for a minute and a half, touching nothing
		local s = g:serverState(p, true)
		local spent = (s.runStats and s.runStats["feed.yen"]) or (s.stats and s.stats["feed.yen"]) or 0
		local changed = false
		for _, c in ipairs(L.cows(s)) do
			changed = changed or not feeds[c.feedId]
		end
		-- the step's own objective, evaluated on the server state (QuestDefs: stats summed, run or life scope)
		local q = g:app(p).Config.QuestDefs.quests["tut.better_feed"]
		local value = 0
		for _, k in ipairs(q.objective.stats) do
			local bag = if q.objective.scope == "life" then s.stats else s.runStats
			value += (bag and bag[k]) or 0
		end
		L.log(string.format("after 90 s untouched: feed.yen=%.0f, feed plans changed=%s, objective %s = %s / %s", spent, tostring(changed), table.concat(q.objective.stats, "+"), tostring(value), tostring(q.objective.target)))
		t.ok(not changed, "the player did not change any feed plan")
		t.ok(value < q.objective.target, "step 4's objective is not met by the default feed plan alone (" .. tostring(value) .. " / " .. tostring(q.objective.target) .. ")")
		g:expectNoErrors()
	end)


	t.test("first session E: 'Room to Grow' (expand the Pens) can be done when it starts", function(g)
		-- Regression guard (E1 round F): Pens level 2 needs 2 finished animals; the guide now asks for a second sale
		-- first. Save: every step before tut.more_pens done, Pens level 1, 2 animals finished and sold, ¥6,000.
		local p = scenarioJoin(t, g, 6000, "tut.more_pens", { ["facility.pens"] = 1, ["facilities.levels"] = 1, ["cows.finished"] = 2, ["cows.sold"] = 2 })
		local app = g:app(p)
		local tut = L.tut(g, p)
		t.eq(tut and tut.questId, "tut.more_pens", "the save resumes the guide at Room to Grow")
		for _ = 1, 3 do
			local top = app.Screens.top()
			if top == nil or top == "Tutorial" then
				break
			end
			g:closeScreen(p, top)
		end
		local hudId = L.waitPointed(g, p, 4)
		t.eq(hudId, "Hud.Facilities", "step 8 points at the Facilities button")
		g:tap(p, hudId)
		g.world:advance(1, 0.1)
		local cardId, card = L.waitPointed(g, p, 3)
		t.eq(cardId, "Facilities.pens", "step 8 rings the Pens card")
		local cardText = L.texts(g, p, card)
		L.log("step 8 target: " .. cardText)
		t.ok(string.find(cardText, "Needs:", 1, true) == nil, "step 8's target can be done when the step starts (Pens card says: " .. cardText .. ")")
		g:expectNoErrors()
	end)

end
