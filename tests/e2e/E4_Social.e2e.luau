--!nonstrict
-- E4 multiplayer: social. Visiting through the Social screen, praise with its daily cooldown and caps (and an
-- attempt to farm it between two accounts), leaderboards filling and refreshing, and the server-wide A5 shout
-- reaching every client exactly once.   node tools/luau-node/run.mjs --co tests/e2e/run.luau E4_Social
local L = require("./E4_Lib")

local DAY = 86400

-- The button with `text` in the Social row of the player called `ownerName`.
local function rowButton(g, p, ownerName, text)
	local root = g:screenRoot(p, "Social")
	if root == nil then
		return nil
	end
	local label = g:findByText(p, ownerName, { root = root })
	local a = label
	while a and a ~= root do
		local b = g:findByText(p, text, { root = a })
		if b then
			return g:buttonOf(b), b
		end
		a = a.Parent
	end
	return nil
end

local function openSocialWith(g, p, other)
	assert(g:openScreen(p, "Social"), "Social opens from the HUD for " .. p.Name)
	g:expectWait(function()
		return rowButton(g, p, other.DisplayName, "Visit") ~= nil
	end, 5, "Social lists " .. other.DisplayName .. " for " .. p.Name)
end

-- Buys n calves through the Calf Shop screen; returns their ids in purchase order.
local function buyCalves(g, t, p, n)
	local ids = {}
	local have = {}
	for id in pairs(g:serverState(p).herd.cows) do
		have[id] = true
	end
	t.ok(g:openScreen(p, "CalfShop"), "CalfShop opens")
	for i = 1, n do
		g:tap(p, "CalfShop.Buy")
		g:expectWait(function()
			for id in pairs(g:serverState(p).herd.cows) do
				if not have[id] then
					have[id] = true
					table.insert(ids, id)
					return true
				end
			end
			return false
		end, 5, "calf " .. i .. " bought")
		g:advance(0.5)
	end
	g:closeScreen(p, "CalfShop")
	return table.unpack(ids)
end

local function boostSeconds(g, p, id)
	local s = g:serverState(p)
	local e = s.boosts and s.boosts.active and s.boosts.active[id]
	return type(e) == "table" and (e.remaining or 0) or 0
end

return function(t)
	t.test("visit a neighbour from the Social screen, both sides are told, go home", function(g)
		local a = g:join({ userId = 4301, name = "Ranch4301" })
		local b = g:join({ userId = 4302, name = "Ranch4302" })
		local plotB = b:GetAttribute("PlotIndex")
		local plotA = a:GetAttribute("PlotIndex")
		openSocialWith(g, a, b)
		-- the row shows the neighbour's ranch plot
		t.ok(g:findByText(a, "Ranch plot " .. plotB, { root = g:screenRoot(a, "Social") }), "row shows B's plot")
		g:tap(a, (rowButton(g, a, b.DisplayName, "Visit")))
		g:expectWait(function()
			local pos = L.rootPos(a)
			return pos and (pos - L.plot(g, plotB).Anchors.Visitor.Position).Magnitude < 10
		end, 5, "A arrives at B's visitor point")
		g:expectWait(function()
			return not g:isOpen(a, "Social")
		end, 3, "Social closes after the visit")
		t.ok(g:findByText(a, "Off to " .. b.DisplayName, {}), "A is told where it goes")
		g:expectWait(function()
			return g:findByText(b, a.DisplayName .. " is visiting your ranch") ~= nil
		end, 3, "B is told about the visitor")
		-- an immediate second trip is refused by the 3 s cooldown
		local ok, code = g:command(a, "Server.Visit", { userId = b.UserId })
		t.eq(ok, false)
		t.eq(code, "Cooldown")
		g:advance(3.5)
		-- home again through the screen's Go home button
		t.ok(g:openScreen(a, "Social"))
		g:tap(a, "Social.Home")
		g:expectWait(function()
			local pos = L.rootPos(a)
			return pos and (pos - L.plot(g, plotA).Anchors.Spawn.Position).Magnitude < 10
		end, 5, "A is back on its own ranch")
		g:expectNoErrors()
	end)

	-- starts 10 minutes before a UTC midnight so the daily reset can be crossed
	t.test("praise once per neighbour per day, both boosted; farming between two accounts is refused", function(g)
		local a = g:join({ userId = 4311, name = "Ranch4311" })
		local b = g:join({ userId = 4312, name = "Ranch4312" })
		openSocialWith(g, a, b)
		t.ok(g:findByText(a, "Praises today: 0 / 20", { root = g:screenRoot(a, "Social") }), "footer shows 0 / 20")
		g:tap(a, (rowButton(g, a, b.DisplayName, "Praise")))
		g:expectWait(function()
			return g:findByText(a, "you both received a boost") ~= nil
		end, 3, "A's toast: both boosted")
		g:expectWait(function()
			return g:findByText(b, a.DisplayName .. " praised your ranch") ~= nil
		end, 3, "B's toast")
		g:expectWait(function()
			return rowButton(g, a, b.DisplayName, "Praised today") ~= nil
		end, 3, "A's row button reads Praised today")
		t.ok(boostSeconds(g, a, "praise") > 0, "giver boosted")
		t.ok(boostSeconds(g, b, "praise") > 0, "target boosted")
		t.ok(g:findByText(a, "Praises today: 1 / 20", { root = g:screenRoot(a, "Social") }), "footer counts the praise")

		-- the same pair again: refused, through the button and the remote
		local ok, code = g:command(a, "Server.Praise", { userId = b.UserId })
		t.eq(ok, false, "second praise of the same ranch")
		t.eq(code, "Cooldown")
		-- reciprocal praise once is fine
		ok = g:command(b, "Server.Praise", { userId = a.UserId })
		t.eq(ok, true, "B may praise A once")
		ok, code = g:command(b, "Server.Praise", { userId = a.UserId })
		t.eq(code, "Cooldown", "B again")
		local receivedA = g:serverState(a).monetization.praise.receivedCount

		-- farming attempt: leave and rejoin both accounts, try again
		local a2 = g:rejoin(a)
		local b2 = g:rejoin(b)
		ok, code = g:command(a2, "Server.Praise", { userId = b2.UserId })
		t.eq(code, "Cooldown", "rejoining does not reset the praise (A)")
		ok, code = g:command(b2, "Server.Praise", { userId = a2.UserId })
		t.eq(code, "Cooldown", "rejoining does not reset the praise (B)")
		t.eq(g:serverState(a2).monetization.praise.receivedCount, receivedA, "no extra boosted praise received")
		-- self-praise and bogus targets
		ok, code = g:command(a2, "Server.Praise", { userId = a2.UserId })
		t.eq(code, "Invalid", "self praise")
		ok, code = g:command(a2, "Server.Praise", { userId = 999999 })
		t.eq(code, "NotFound", "praise of someone not here")

		-- the next UTC day: one more praise each
		local now = g.world:now()
		local toMidnight = (math.floor(now / DAY) + 1) * DAY - now
		g.world:advance(toMidnight + 2, 0.5)
		ok = g:command(a2, "Server.Praise", { userId = b2.UserId })
		t.eq(ok, true, "a new day allows a new praise")
		ok, code = g:command(a2, "Server.Praise", { userId = b2.UserId })
		t.eq(code, "Cooldown", "and only one")
		g:expectNoErrors()
	end, { now = 20500 * DAY - 600 })

	t.test("praise caps: 10 boosted praises received and 20 given per day", function(g)
		local giver = g:join({ userId = 4320, name = "Ranch4320" })
		local target = g:join({ userId = 4321, name = "Ranch4321" })
		local boostedTarget = 0
		for i = 1, 21 do
			local y = g:join({ userId = 4330 + i, name = "Ranch" .. (4330 + i) })
			local ok, r = g:command(giver, "Server.Praise", { userId = y.UserId })
			if i <= 19 then
				t.eq(ok, true, "giver praise #" .. (i + 0))
			elseif i == 20 then
				t.eq(ok, true, "giver praise #20")
			else
				t.eq(ok, false, "giver praise #21")
				t.eq(r, "Limit", "21st praise of the day")
			end
			local ok2, r2 = g:command(y, "Server.Praise", { userId = target.UserId })
			t.eq(ok2, true, "praise of the target by " .. y.Name)
			if type(r2) == "table" and r2.targetBoosted then
				boostedTarget += 1
			end
			g:leave(y)
			g:advance(0.5)
		end
		-- giver praised the target as well? (no: 20 used) -> Limit
		local ok, code = g:command(giver, "Server.Praise", { userId = target.UserId })
		t.eq(code, "Limit")
		t.eq(boostedTarget, 10, "only 10 praises a day boost the receiver")
		t.eq(g:serverState(target).monetization.praise.receivedCount, 10)
		t.eq(g:serverState(giver).monetization.praise.givenCount, 20)
		t.ok(ok == false)
		g:expectNoErrors()
	end)

	t.test("an A5 sale is shouted to all eight clients exactly once and shows in every ticker", function(g)
		local ps = L.joinMany(g, 8, 4400)
		local seller = ps[1]
		local counts = {}
		for i, p in ipairs(ps) do
			counts[i] = L.countGlobals(g, p)
		end
		local cowA, cowB = buyCalves(g, t, seller, 2)
		-- setup: the first cow becomes a perfect finished animal
		local _, label = L.makeA5Cow(g, seller, cowA)
		t.eq(label, "A5", "setup cow grades A5")
		local ok, r = g:command(seller, "Market.SellCow", { cowId = cowA })
		t.ok(ok, "sold: " .. tostring(r))
		t.eq(type(r) == "table" and r.grade and r.grade.label, "A5", "graded A5 at sale")
		-- every player sees the shout in the HUD ticker (before the next shout may replace it)
		local line = seller.DisplayName .. " landed their first A5"
		g:expectWait(function()
			for _, p in ipairs(ps) do
				if g:findByText(p, line) == nil then
					return false
				end
			end
			return true
		end, 2, "ticker line on every client")
		g:advance(4)
		for i, p in ipairs(ps) do
			t.eq(counts[i]["Global.A5Landed"] or 0, 1, "A5 shout reached " .. p.Name .. " once")
		end
		-- a second A5 by the same rancher within a minute is not shouted again
		local _, label2 = L.makeA5Cow(g, seller, cowB)
		t.eq(label2, "A5")
		ok = g:command(seller, "Market.SellCow", { cowId = cowB })
		t.ok(ok, "second sale")
		g:advance(4)
		for i, p in ipairs(ps) do
			t.eq(counts[i]["Global.A5Landed"] or 0, 1, "still one shout on " .. p.Name)
		end
		-- the seller's plot summary dropped both cows
		g:expectWait(function()
			local s = L.summary(g, seller:GetAttribute("PlotIndex"))
			return s and s.cowCount == 0
		end, 5, "summary empty after the sales")
		g:expectNoErrors()
	end)

	t.test("leaderboards fill and refresh; a shout stays readable when another follows", function(g)
		local seller = g:join({ userId = 4451, name = "Ranch4451" })
		local viewer = g:join({ userId = 4452, name = "Ranch4452" })
		local third = g:join({ userId = 4453, name = "Ranch4453" })
		local cow = buyCalves(g, t, seller, 1)
		local _, label = L.makeA5Cow(g, seller, cow)
		t.eq(label, "A5", "setup cow grades A5")
		local ok = g:command(seller, "Market.SellCow", { cowId = cow })
		t.ok(ok, "sold")
		-- the first A5 is followed by the BMS 12 milestone 2 s later: measure how long the A5 line stays readable
		local line = seller.DisplayName .. " landed their first A5"
		local shownFor, step = 0, 0.25
		for _ = 1, 40 do
			g.world:advance(step, 1 / 30)
			local tk = g:findHint(viewer, "Hud.Ticker")
			if tk and string.find(L.texts(g, tk), line, 1, true) then
				shownFor += step
			end
		end

		-- leaderboards: the in-game screen of another player lists the seller
		t.ok(g:openScreen(viewer, "Leaderboard"), "Leaderboard opens")
		g:expectWait(function()
			return g:findByText(viewer, seller.DisplayName, { root = g:screenRoot(viewer, "Leaderboard") }) ~= nil
		end, 5, "Leaderboard screen lists the seller")
		-- the town boards (earnings, A5 champions) follow within their 15 s refresh
		local boards = g.world.workspace.World.Town.Leaderboards
		g.world:advance(20, 0.25)
		t.ok(string.find(L.texts(g, boards.Board_earnings), seller.DisplayName, 1, true), "earnings board: " .. L.texts(g, boards.Board_earnings))
		t.ok(string.find(L.texts(g, boards.Board_grades), seller.DisplayName, 1, true), "grades board: " .. L.texts(g, boards.Board_grades))

		-- the seller leaves: its score is submitted and the global list keeps it after the next fetch (120 s)
		g:leave(seller)
		g.world:advance(130, 0.5)
		local okLb, lb = g:command(viewer, "Server.GetLeaderboard", { board = "earnings" })
		t.ok(okLb, "GetLeaderboard")
		local found = nil
		for _, e in ipairs(lb.entries or {}) do
			if e.userId == seller.UserId then
				found = e
			end
		end
		t.ok(found ~= nil and found.value > 0 and not found.here, "the departed seller stays on the global list")
		t.ok((lb.updatedAt or 0) > 0, "global fetch happened")
		-- the open screen refreshes by itself (every 30 s) and still shows the departed seller
		t.ok(g:findByText(viewer, seller.DisplayName, { root = g:screenRoot(viewer, "Leaderboard") }), "screen keeps the seller")
		g:expectNoErrors()
		-- HudTicker: a pushed shout is shown for its own duration (6 s) before the next pushed one
		t.ok(shownFor >= 5, string.format("A5 shout readable %.2f s before the milestone shout replaced it (expected >= 5 s)", shownFor))
		local _ = third
	end)
end
