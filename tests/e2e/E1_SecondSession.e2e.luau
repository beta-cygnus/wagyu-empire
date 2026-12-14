--!nonstrict
-- E1 first-session lane, part 2: the second session. A new player buys two calves, switches auto-sell on,
-- leaves; a second server (shared platform storage) starts eight virtual hours later and the same player joins
-- it. The "Welcome back" summary must open by itself and its numbers must match the server's.
--   node tools/luau-node/run.mjs --co tests/e2e/run.luau E1_SecondSession
local L = require("./E1_Lib")

local STORAGE = {} -- the platform (DataStores, Messaging, Marketplace) shared by both servers
local UID = 7101
local AWAY = 8 * 3600

local function statOf(state, key)
	return (state.stats and state.stats[key]) or 0
end

return function(t)
	t.test("second session: back after 8 hours, the offline summary matches the server", function(g)
		local fails = {}
		local function check(cond, msg)
			if not cond then
				table.insert(fails, msg)
				L.log("CHECK FAILED: " .. msg)
			end
			return cond
		end
		------------------------------------------------------------------ session 1 (short)
		local p = g:join({ userId = UID })
		t.ok(L.buyCalf(g, p), "first calf bought through the Calf Market")
		t.ok(L.buyCalf(g, p), "second calf bought through the Calf Market")
		-- auto-sell / offline selling is on by default (Market defaultPolicy): the Auto-sell tab shows it
		t.ok(g:openScreen(p, "Market"), "Market opens")
		g:tap(p, "Market.TabAuto")
		g.world:advance(0.5, 0.1)
		local toggle = g:findHint(p, "Market.AutoToggle")
		t.ok(toggle, "auto-sell toggle visible")
		local m = g:serverState(p, true).market
		t.ok(m and m.policy and m.policy.enabled == true and m.policy.offlineSell == true, "offline selling is on by default")
		g:closeScreen(p, "Market")
		L.wait(g, 5)
		local before = g:serverState(p)
		g:leave(p)
		L.waitFor(g, function()
			local r = g:saved(UID)
			return r ~= nil and r.data ~= nil and r.session == nil
		end, 15, 0.5)
		local rec = g:saved(UID)
		t.ok(rec and rec.data, "session 1 saved")
		local savedYen = rec.data.wallet.yen
		check(math.abs(savedYen - before.wallet.yen) < 50, "saved yen ~ server yen at leave: " .. tostring(savedYen) .. " vs " .. tostring(before.wallet.yen))
		local leftAt = g.world:now()
		g:shutdown()

		------------------------------------------------------------------ session 2, 8 hours later, another server
		local g2 = t.world({ storage = STORAGE, jobId = "e1-b", now = leftAt + AWAY })
		local p2 = g2:join({ userId = UID })
		local app = g2:app(p2)
		local opened = L.waitFor(g2, function()
			return g2:isOpen(p2, "OfflineSummary")
		end, 15, 0.25)
		check(opened, "the Welcome back summary opens by itself on the first join after 8 h")
		local s = g2:serverState(p2)
		local yenDelta = s.wallet.yen - savedYen
		local soldDelta = statOf(s, "cows.sold") - statOf(rec.data, "cows.sold")
		local finishedDelta = statOf(s, "cows.finished") - statOf(rec.data, "cows.finished")
		local auctionDelta = statOf(s, "sales.auction.yen") - statOf(rec.data, "sales.auction.yen")
		L.log(string.format("server after catch-up: yen %s (delta %s), sold +%d, finished +%d, auction +%s", app.Format.yen(s.wallet.yen), app.Format.yen(yenDelta), soldDelta, finishedDelta, app.Format.yen(auctionDelta)))
		check(soldDelta >= 1, "auto-sell sold cattle while the player was away (sold +" .. soldDelta .. ")")
		if opened then
			g2.world:advance(5, 0.1) -- the yen ticker counts up
			local panel = g2:findHint(p2, "OfflineSummary.Panel")
			check(panel ~= nil, "summary panel visible")
			local text = panel and L.texts(g2, p2, panel) or ""
			L.log("summary shows: " .. text)
			check(string.find(text, "8h", 1, true) ~= nil or string.find(text, "8 h", 1, true) ~= nil, "summary shows the time away (8h)")
			if finishedDelta > 0 then
				check(string.find(text, tostring(finishedDelta) .. " animals finished", 1, true) ~= nil or string.find(text, tostring(finishedDelta), 1, true) ~= nil, "finished count " .. finishedDelta .. " shown")
			end
			if soldDelta > 0 then
				check(string.find(text, tostring(soldDelta), 1, true) ~= nil, "sold count " .. soldDelta .. " shown")
			end
			if auctionDelta > 0 then
				check(string.find(text, app.Format.yen(auctionDelta), 1, true) ~= nil, "auction yen " .. app.Format.yen(auctionDelta) .. " shown")
			end
			-- the headline "yen earned" must equal what the wallet actually gained (net of running costs, or
			-- gross with the costs listed: either way the wallet delta must be explainable from the screen)
			local yenShown = {}
			for y in string.gmatch(text, "¥[%d%.,]+[KMBT]?") do
				table.insert(yenShown, y)
			end
			check(#yenShown > 0, "summary shows yen amounts")
			check(table.find(yenShown, app.Format.yen(yenDelta)) ~= nil or table.find(yenShown, app.Format.yen(auctionDelta)) ~= nil,
				"summary yen (" .. table.concat(yenShown, ", ") .. ") matches the server's wallet delta " .. app.Format.yen(yenDelta) .. " or auction income " .. app.Format.yen(auctionDelta))
			-- the cap note explains the 2 h cap (GAME_FRAME §10: offline_plus raises 2 h -> 12 h)
			local cap = g2:findHint(p2, "OfflineSummary.Cap")
			check(cap ~= nil and L.texts(g2, p2, cap) ~= "", "cap note visible")
			-- Continue closes it, the HUD shows the new balance
			g2:tap(p2, "OfflineSummary.Continue")
			check(L.waitFor(g2, function()
				return not g2:isOpen(p2, "OfflineSummary")
			end, 3), "Continue closes the summary")
			local chip = g2:findHint(p2, "Hud.Yen")
			check(chip ~= nil and L.waitFor(g2, function()
				return string.find(L.texts(g2, p2, chip), app.Format.yen(g2:serverState(p2, true).wallet.yen), 1, true) ~= nil
			end, 5), "HUD yen chip shows the server balance after the summary")
		end
		local diff
		check(L.waitFor(g2, function()
			diff = L.replicaDiff(g2, p2)
			return #diff == 0
		end, 3, 0.1), "replica == server after the summary: " .. table.concat(diff or {}, "; ", 1, math.min(#(diff or {}), 6)))
		t.ok(#fails == 0, #fails .. " check(s) failed:\n  " .. table.concat(fails, "\n  ", 1, math.min(#fails, 20)))
		g2:expectNoErrors()
	end, { storage = STORAGE, jobId = "e1-a" })
end
