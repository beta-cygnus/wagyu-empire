--!nonstrict
-- Probe: one well-raised animal per star tier (ideal manual care, best stage feed, no upgrades), then compare
-- what the auction would pay (Market.quoteCow) with the wholesale value of its cuts (Processing.yieldsFor +
-- Market.quoteCuts at its grade quality), its calf list price and the feed it ate.
-- node tools/luau-node/run.mjs tools/balance/probe_value.luau
local Sim = require("../../src/shared/Core/Sim")
local Unlocks = require("../../src/shared/Core/Unlocks")
local Mods = require("../../src/shared/Core/Mods")
local Herd = require("../../src/shared/Core/Systems/Herd")
local Market = require("../../src/shared/Core/Systems/Market")
local Processing = require("../../src/shared/Core/Systems/Processing")
local Grading = require("../../src/shared/Core/Lib/Grading")
local Genetics = require("../../src/shared/Core/Lib/Genetics")
local Rng = require("../../src/shared/Core/Rng")

local BREED_BY_STARS = { "mizuho_black", "kasumi_red", "akane_ridge", "ginrei_silver", "kinsei_imperial" }
print("| stars | breed | calf list price | feed eaten | finish s | grade | auction quote | cuts wholesale value | cuts/auction | auction/calf |")
print("|---|---|---|---|---|---|---|---|---|---|")
for stars = 1, 5 do
	local sim = Sim.new()
	local now = 1_700_000_000
	local st = sim:createState(now, 99)
	sim:mutate(st, now, function(s, ctx)
		for _, f in { "sys.facilities", "sys.processing" } do
			Unlocks.grant(s, f, ctx)
		end
		for _, feed in ctx.config.Feeds.list do
			Unlocks.grant(s, "feed." .. feed.id, ctx)
		end
		Mods.invalidate(s)
	end)
	st.wallet.yen = 1e12
	local breed = sim.config.Breeds.byId[BREED_BY_STARS[stars]]
	-- genes: search the breed's range for an animal with exactly this many stars
	local rng = Rng.new(stars * 31)
	local genes = nil
	for i = 1, 4000 do
		local q = (i % 100) / 100
		local g = Genetics.random(breed, q, rng)
		if Genetics.stars(g) == stars then
			genes = g
			break
		end
	end
	local cowId
	sim:mutate(st, now, function(s, ctx)
		local cow = Herd.createCalf(s, { breedId = breed.id, genes = genes, sex = "M" }, ctx)
		cowId = cow.id
	end)
	local price = Herd.calfPrice(st, breed, genes, stars, false, sim.config)
	local feed0 = st.runStats["feed.yen"] or 0
	local t0 = now
	local lastStage = nil
	for i = 1, 3600 do
		now += 1
		sim:step(st, 1, now)
		local cow = st.herd.cows[cowId]
		if cow.stage ~= lastStage then
			lastStage = cow.stage
			sim:command(st, "Herd.SetFeed", { feedId = "auto", cowId = cowId }, now)
		end
		for _, a in sim.config.CareActions.list do
			if now >= (cow.care[a.id] or 0) then
				sim:command(st, "Herd.Care", { cowId = cowId, actionId = a.id }, now)
			end
		end
		if cow.stage == "finished" then
			break
		end
	end
	local cow = st.herd.cows[cowId]
	local ctx = { now = now, dt = 0, offline = false, server = true, config = sim.config, emit = function() end }
	local q = Market.quoteCow(st, cow, ctx)
	local grade = q.estimate.grade
	local yields = Processing.yieldsFor(st, grade.carcassKg, ctx)
	local cuts = 0
	for cutId, kg in yields do
		cuts += Market.quoteCuts(st, cutId, grade.quality, kg, ctx)
	end
	local fed = (st.runStats["feed.yen"] or 0) - feed0
	print(string.format("| %d★ | %s | ¥%d | ¥%d | %d | %s | ¥%d | ¥%d | %.2f | %.2f |", stars, breed.id, price, fed, now - t0, grade.label,
		math.floor(q.total), math.floor(cuts), cuts / math.max(1, q.total), q.total / math.max(1, price)))
	-- feed cost per minute of the finished animal on its current feed
	print(string.format("|  | held finished: feed %s costs ¥%d/min | | | | | | | | |", cow.feedId, math.floor(st.derived.herd.feedCostPerMin)))
end
