--!nonstrict
-- E4 load and stability: eight scripted players do the core loop (buy calves, care, sell finished animals) for
-- thirty virtual minutes. Measured per player per second in 5 s windows at full frame rate (every 5 minutes):
-- State patches, patch ops, Events batches, Command calls; instance counts in the world and the GUI over time;
-- errors and warnings. Then the shutdown sequence with all eight online.
--   node tools/luau-node/run.mjs --co tests/e2e/run.luau E4_Load
local L = require("./E4_Lib")

local WINDOW = 5 -- s at 1/30 s per frame
local COARSE_DT = 2 -- s per step between windows (the server steps at 1 Hz, so the sim is unaffected)

local function herdCount(state)
	local n = 0
	for _ in pairs(state.herd.cows) do
		n += 1
	end
	return n
end

-- One round of the core loop for a player, through the Command remote like the client sends it.
local function coreLoop(g, p, Herd)
	local s = g:serverState(p)
	if s == nil then
		return
	end
	for cowId, cow in pairs(s.herd.cows) do
		if cow.stage == "finished" and cow.lock == nil then
			g:command(p, "Market.SellCow", { cowId = cowId })
		elseif cow.lock == nil then
			g:command(p, "Herd.Care", { cowId = cowId, actionId = "brush" })
		end
	end
	s = g:serverState(p)
	if herdCount(s) < Herd.capacity(s) then
		local best, bestPrice = nil, math.huge
		for id, offer in pairs(s.herd.offers) do
			local price = offer.price or offer.cost or 0
			if price <= s.wallet.yen and price < bestPrice then
				best, bestPrice = id, price
			end
		end
		if best then
			g:command(p, "Herd.BuyCalf", { offerId = best })
		end
	end
end

-- Instances that are not cows / buildings / transient effects in a client's world (a leak shows here).
local function worldCounts(g, p)
	local lib = g.world.lib
	local cw = L.clientWorld(g, p)
	if cw == nil then
		return 0, 0, 0
	end
	local total, cows, fx = 0, 0, 0
	for _, d in ipairs(lib.descendants(cw)) do
		total += 1
		local a = lib.rec(d).parent
		while a and a ~= cw do
			local n = lib.rec(a).name
			if n == "Cows" or n == "Buildings" then
				cows += 1
				break
			elseif n == "Effects" then
				fx += 1
				break
			end
			a = lib.rec(a).parent
		end
	end
	return total, cows, fx
end

return function(t)
	t.test("eight players, thirty virtual minutes of the core loop: traffic, instances, errors", function(g)
		local net = L.instrumentNet(g)
		local ps = L.joinMany(g, 8, 4700)
		local Herd = g:_module("src/shared/Core/Systems/Herd.luau", "server")
		local samples = {}
		local function sample(minute)
			local before = L.snapshot(net)
			g.world:advance(WINDOW, 1 / 30)
			local row = { minute = minute, perPlayer = {} }
			local guiMax, worldOther, herdTotal = 0, 0, 0
			for _, p in ipairs(ps) do
				local a, b = net.byUser[p.UserId], before.byUser[p.UserId] or {}
				local function d(k)
					return ((a and a[k]) or 0) - (b[k] or 0)
				end
				local herd = herdCount(g:serverState(p))
				herdTotal += herd
				local total, cows, fx = worldCounts(g, p)
				local gui = #g.world.lib.descendants(g:gui(p))
				guiMax = math.max(guiMax, gui)
				worldOther = math.max(worldOther, total - cows - fx)
				table.insert(row.perPlayer, {
					patches = d("patch") / WINDOW,
					ops = d("ops") / WINDOW,
					events = d("events") / WINDOW,
					invokes = d("invoke") / WINDOW,
					full = d("full"),
					herd = herd,
					gui = gui,
				})
			end
			row.guiMax, row.worldOther, row.herd = guiMax, worldOther, herdTotal
			row.ws = #g.world.lib.descendants(g.world.workspace)
			row.globals = net.global - before.global
			table.insert(samples, row)
			local maxP, maxOps, maxEv, maxInv = 0, 0, 0, 0
			for _, r in ipairs(row.perPlayer) do
				maxP, maxOps = math.max(maxP, r.patches), math.max(maxOps, r.ops)
				maxEv, maxInv = math.max(maxEv, r.events), math.max(maxInv, r.invokes)
			end
			row.maxP, row.maxOps, row.maxEv, row.maxInv = maxP, maxOps, maxEv, maxInv
			print(string.format(
				"E4 load m=%02d herd=%d patches/s<=%.2f ops/s<=%.1f events/s<=%.2f invokes/s<=%.2f ws=%d worldOther<=%d gui<=%d errors=%d warnings=%d",
				minute, herdTotal, maxP, maxOps, maxEv, maxInv, row.ws, worldOther, guiMax,
				#g.world.report.errors, #g.world.report.warnings
			))
		end

		sample(0)
		for minute = 1, 30 do
			for _, p in ipairs(ps) do
				coreLoop(g, p, Herd)
			end
			if minute % 5 == 0 then
				g.world:advance(60 - WINDOW, COARSE_DT)
				sample(minute)
			else
				g.world:advance(60, COARSE_DT)
			end
		end

		local first, last = samples[2], samples[#samples] -- sample 1 is before any cow exists
		-- design: <= 4 patches per player per second, never a resync (full) after joining
		for _, row in ipairs(samples) do
			t.ok(row.maxP <= 4.01, string.format("m=%d patches/s %.2f <= 4", row.minute, row.maxP))
			for _, r in ipairs(row.perPlayer) do
				t.eq(r.full, 0, "no full resync during play")
			end
		end
		-- traffic grows at most linearly with the herd and not with time
		local opsPerCowFirst = first.maxOps / math.max(1, first.herd / 8)
		local opsPerCowLast = last.maxOps / math.max(1, last.herd / 8)
		t.ok(opsPerCowLast <= opsPerCowFirst * 2 + 5, string.format("patch ops per cow: first %.2f, last %.2f", opsPerCowFirst, opsPerCowLast))
		t.ok(last.maxEv <= first.maxEv * 2 + 1, string.format("event batches/s: first %.2f, last %.2f", first.maxEv, last.maxEv))
		t.ok(last.maxInv <= first.maxInv + 0.5, string.format("background commands/s: first %.2f, last %.2f", first.maxInv, last.maxInv))
		-- instances: the GUI and the non-cow part of each client world stay flat
		t.ok(last.guiMax <= samples[1].guiMax * 1.25 + 100, string.format("GUI instances: start %d, end %d", samples[1].guiMax, last.guiMax))
		t.ok(last.worldOther <= first.worldOther * 1.25 + 100, string.format("client world (non-cow) instances: %d -> %d", first.worldOther, last.worldOther))
		t.ok(last.herd > 0, "the herds exist at the end")
		g:expectNoErrors()
		t.eq(#g.world.report.warnings, 0, "warnings: " .. tostring(g.world.report.warnings[1]))
	end)

	t.test("shutdown with all eight online saves every ranch and tells every client", function(g)
		local ps = L.joinMany(g, 8, 4800)
		local counts = {}
		for i, p in ipairs(ps) do
			counts[i] = L.countGlobals(g, p)
			local s = g:serverState(p)
			local offerId = next(s.herd.offers)
			local ok = g:command(p, "Herd.BuyCalf", { offerId = offerId })
			t.ok(ok, "calf for " .. p.Name)
		end
		g:advance(2)
		-- Roblox order: BindToClose runs while the eight are still connected; they are dropped afterwards.
		-- Watch every client's screen while the server closes.
		local noticeSeen = {}
		local stop = false
		g.world:addStepHook(function()
			if stop then
				return
			end
			for i, p in ipairs(ps) do
				if not noticeSeen[i] and g:gui(p) and g:findByText(p, "Server restarting") ~= nil then
					noticeSeen[i] = true
				end
			end
		end)
		t.ok(g.world:shutdown({ keepPlayers = true }), "BindToClose finished within 30 s")
		stop = true
		for i, p in ipairs(ps) do
			local rec = g:saved(p)
			t.ok(rec ~= nil and rec.data ~= nil, "save of " .. p.Name)
			t.ok(rec and next(rec.data.herd.cows) ~= nil, "the calf is in the save of " .. p.Name)
			t.eq(counts[i]["Global.Shutdown"] or 0, 1, "shutdown notice reached " .. p.Name .. " once")
			t.ok(noticeSeen[i], "the notice was on " .. p.Name .. "'s screen")
		end
		g:expectNoErrors()
	end)
end
