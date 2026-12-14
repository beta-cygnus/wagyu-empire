--!nonstrict
-- M1 care swing probe (herd team question: GAME_FRAME §9 says care swings value by about +-30 %).
-- The same calf (same state seed, same genes, male, same stage feed "auto" on every stage change, every feed
-- unlocked, no facilities / staff / research) raised three ways until finished, then sold at auction:
--   full    : every care action the moment it is ready (manual Herd.Care; = strength 1, "ideal care").
--             The Vet Check-up needs Barn L2 and is therefore not available here (no facilities).
--   offline : the whole life inside sim:fastForward in 1 s slices (ctx.offline = true: the round G care floor
--             CareActions.OFFLINE_STRENGTH 0.4 and offline stage feeding apply). Auto-sell / offline sell /
--             restock switched off so the animal is sold by the same Market.SellCow as the others.
--   none    : online steps, no care at all.
-- Seeds 1, 2, 3 = state seed and gene draw. Star rows 1..5 (breeds as tools/balance/probe_value.luau).
--   node tools/luau-node/run.mjs --co design/balance/g/m1/care_probe.luau
-- Writes design/balance/g/m1/runs/care_probe.json and prints a Markdown table.
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local Sim = require("../../../../src/shared/Core/Sim")
local Unlocks = require("../../../../src/shared/Core/Unlocks")
local Mods = require("../../../../src/shared/Core/Mods")
local Herd = require("../../../../src/shared/Core/Systems/Herd")
local Market = require("../../../../src/shared/Core/Systems/Market")
local Genetics = require("../../../../src/shared/Core/Lib/Genetics")
local Rng = require("../../../../src/shared/Core/Rng")

local BREED_BY_STARS = { "mizuho_black", "kasumi_red", "akane_ridge", "ginrei_silver", "kinsei_imperial" }
local CONDITIONS = { "full", "offline", "none" }

local function raise(seed: number, stars: number, cond: string): any
	local sim = Sim.new()
	local now = 1_700_000_000
	local st = sim:createState(now, seed)
	sim:mutate(st, now, function(s, ctx)
		Unlocks.grant(s, "sys.facilities", ctx)
		for _, feed in ctx.config.Feeds.list do
			Unlocks.grant(s, "feed." .. feed.id, ctx)
		end
		Mods.invalidate(s)
	end)
	st.wallet.yen = 1e12
	local breed = sim.config.Breeds.byId[BREED_BY_STARS[stars]]
	assert(breed, "breed missing " .. BREED_BY_STARS[stars])
	local rng = Rng.new(stars * 31 + seed * 7919)
	local genes = nil
	for i = 1, 20000 do
		local g = Genetics.random(breed, (i % 100) / 100, rng)
		if Genetics.stars(g) == stars then
			genes = g
			break
		end
	end
	assert(genes, "no genes for stars " .. stars)
	local cowId
	sim:mutate(st, now, function(s, ctx)
		local cow = Herd.createCalf(s, { breedId = breed.id, genes = genes, sex = "M" }, ctx)
		cowId = cow.id
	end)
	if cond == "offline" then
		local ok, err = sim:command(st, "Market.SetPolicy", { enabled = false, offlineSell = false, offlineRestock = false }, now)
		assert(ok, "SetPolicy " .. tostring(err))
	end
	local price = Herd.calfPrice(st, breed, genes, stars, false, sim.config)
	local feed0 = st.runStats["feed.yen"] or 0
	local t0 = now
	local lastStage = nil
	local cares = 0
	local finished = false
	sim:drainEvents(st)
	for _ = 1, 7200 do
		now += 1
		if cond == "offline" then
			sim:fastForward(st, 1, now)
		else
			sim:step(st, 1, now)
		end
		local cow = st.herd.cows[cowId]
		assert(cow, "cow vanished (auto-sold?)")
		if cow.stage ~= lastStage then
			lastStage = cow.stage
			sim:command(st, "Herd.SetFeed", { feedId = "auto", cowId = cowId }, now)
		end
		if cond == "full" then
			for _, a in sim.config.CareActions.list do
				if now >= (cow.care[a.id] or 0) then
					local ok = sim:command(st, "Herd.Care", { cowId = cowId, actionId = a.id }, now)
					if ok then
						cares += 1
					end
				end
			end
		end
		if cow.stage == "finished" then
			finished = true
			break
		end
	end
	local cow = st.herd.cows[cowId]
	local ctx = { now = now, dt = 0, offline = false, server = true, config = sim.config, emit = function() end }
	local q = Market.quoteCow(st, cow, ctx)
	local fed = (st.runStats["feed.yen"] or 0) - feed0
	local comfort, stress, health = cow.comfort, cow.stress, cow.health
	sim:drainEvents(st)
	local ok, err = sim:command(st, "Market.SellCow", { cowId = cowId }, now)
	local sale, label, bms = nil, nil, nil
	for _, ev in sim:drainEvents(st) do
		if ev.name == "Market.CowSold" then
			sale = ev.payload.total
			label = ev.payload.grade and ev.payload.grade.label
			bms = ev.payload.grade and ev.payload.grade.bms
		end
	end
	return {
		seed = seed, stars = stars, cond = cond, breed = breed.id, calfPrice = price, feed = fed, seconds = now - t0, finished = finished,
		cares = cares, quote = q.total, quoteLabel = q.estimate and q.estimate.grade and q.estimate.grade.label,
		sale = sale, label = label, bms = bms, sold = ok, sellErr = if ok then nil else tostring(err),
		comfort = comfort, stress = stress, health = health,
	}
end

local rows = {}
print("| seed | stars | condition | calf | feed | finish s | care taps | grade | BMS | sale | sale/(calf+feed) | vs full |")
print("|---|---|---|---|---|---|---|---|---|---|---|---|")
for seed = 1, 3 do
	for stars = 1, 5 do
		local full = nil
		for _, cond in CONDITIONS do
			local r = raise(seed, stars, cond)
			table.insert(rows, r)
			if cond == "full" then
				full = r
			end
			local s = r.sale or r.quote
			print(string.format("| %d | %d | %s | %d | %d | %d | %d | %s | %s | %d | %.2f | %s |", seed, stars, cond, r.calfPrice, math.floor(r.feed), r.seconds,
				r.cares, tostring(r.label or r.quoteLabel), tostring(r.bms), math.floor(s), s / math.max(1, r.calfPrice + r.feed),
				if full and full.sale then string.format("%+.0f%%", (s / full.sale - 1) * 100) else "-"))
		end
	end
end
fs.writeFile("design/balance/g/m1/runs/care_probe.json", serde.encode("json", rows, true))
print("wrote design/balance/g/m1/runs/care_probe.json")
