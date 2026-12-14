--!nonstrict
-- M4 Part B (+ Part D pass/boost branches): controlled branches from one ranch state.
-- node tools/luau-node/run.mjs --co design/balance/g/m4/partB.luau <seed> <set: core|passes> [stagesCsv]
-- Main line: Lib.optimizer{noLegacy} plays from a new ranch; at each stage (played seconds, default 1200,3600,12600)
-- the ranch is deep-copied and every branch starts from that same state (same RNG state too).
-- Writes design/balance/g/m4/runs/partB-<set>-<seed>.json
local process = require("@lune/process")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local Lib = require("./m4lib")
local Monetization = require("../../../../src/shared/Core/Systems/Monetization")

local mon = Lib.monitor()
local seed = tonumber(process.args[1]) or 1
local set = process.args[2] or "core"
local stages = {}
for s in string.gmatch(process.args[3] or "1200,3600,12600", "[^,]+") do
	table.insert(stages, tonumber(s))
end

local pol = Lib.optimizer({ noLegacy = true, name = "optimizerG-noLegacy" })
local main = Lib.Drive.new(seed, pol)
local out = { seed = seed, set = set, stages = {}, mainErrors = 0 }

local BR = {}
if set == "core" then
	BR = {
		{ "skip_30m", function(b) return b:buy("skip_30m") end },
		{ "skip_2h", function(b) return b:buy("skip_2h") end },
		{ "away_30m", function(b) return b:away(1800) end },
		{ "away_60m", function(b) return b:away(3600) end },
		{ "away_2h", function(b) return b:away(7200) end },
		{ "idle_30m", function(b) b:online(1800, false) end },
		{ "idle_2h", function(b) b:online(7200, false) end },
		{ "play_30m", function(b) b:online(1800, true) end },
		{ "play_2h", function(b) b:online(7200, true) end },
		{ "boost_s+play_30m", function(b) b:buy("boost_s"); b:online(1800, true) end },
		{ "boost_l+play_2h", function(b) b:buy("boost_l"); b:online(7200, true) end },
	}
else
	BR = { { "play_30m", function(b) b:online(1800, true) end } }
	for _, pass in Lib.Drive.new(1, nil).config.Products.passes do
		local id = pass.id
		table.insert(BR, { "pass_" .. id .. "+play_30m", function(b) b:buyPass(id); b:online(1800, true) end })
	end
	table.insert(BR, { "starter+play_30m", function(b) b:buy("starter_pack"); b:online(1800, true) end })
	-- pass promises that play does not show: offline cap / efficiency, care with nobody playing
	table.insert(BR, { "away_2h", function(b) return b:away(7200) end })
	table.insert(BR, { "pass_offline_plus+away_2h", function(b) b:buyPass("offline_plus"); return b:away(7200) end })
	table.insert(BR, { "away_8h", function(b) return b:away(28800) end })
	table.insert(BR, { "pass_offline_plus+away_8h", function(b) b:buyPass("offline_plus"); return b:away(28800) end })
	table.insert(BR, { "idle_30m", function(b) b:online(1800, false) end })
	table.insert(BR, { "pass_auto_care+idle_30m", function(b) b:buyPass("auto_care"); b:online(1800, false) end })
	table.insert(BR, { "skip_30m_x4", function(b) for _ = 1, 4 do b:buy("skip_30m") end end })
end

local function errs(g)
	return g.acc.errorCount
end

for _, stage in stages do
	local w0 = os.clock()
	local need = stage - math.floor(main.state.stats.playtime or 0)
	if need > 0 then
		main:online(need, true)
	end
	local before = main:snap()
	local quotes = {}
	for _, id in { "starter_pack", "yen_s", "yen_m", "yen_l", "yen_xl" } do
		quotes[id] = Monetization.quoteYen(main.state, id, main.config)
	end
	local st = { stage = stage, before = before, quotes = quotes, branches = {}, mainAcks = main.mem.acks or 0,
		skipLeft = Monetization.skipLeftToday(main.state, main.config, main.now) }
	print(string.format("STAGE seed=%d played=%dm yen=%.0f herd=%d/%d ema=%.0f yenPerMin=%d wall=%.1fs", seed, before.played // 60,
		before.yen, before.herd, before.cap, before.ema, before.yenPerMin, os.clock() - w0))
	for _, br in BR do
		local w1 = os.clock()
		local b = main:branch()
		local ok, res = br[2](b)
		local after = b:snap()
		local e = mon.evaluate(b.state, 600)
		local rec = {
			name = br[1],
			ok = ok,
			res = if type(res) == "table" then { simulated = res.simulatedSeconds, yenEarned = res.yenEarned, capped = res.capped,
				skipSeconds = res.skipSeconds, yen = res.yen } else res,
			after = after,
			dYen = after.yen - before.yen,
			dOrganic = after.organic - before.organic,
			dFeed = after.feed - before.feed,
			dSold = after.sold - before.sold,
			dRestock = after.restockBought - before.restockBought,
			dRestockSpent = after.restockSpent - before.restockSpent,
			dDeclined = after.restockDeclined - before.restockDeclined,
			dDeclUnprofitable = after.declUnprofitable - before.declUnprofitable,
			dDeclWallet = after.declWallet - before.declWallet,
			dDeclNoPen = after.declNoPen - before.declNoPen,
			dDeclNoBreed = after.declNoBreed - before.declNoBreed,
			acc = b.acc,
			rule = e,
			wall = os.clock() - w1,
		}
		table.insert(st.branches, rec)
		print(string.format("  %-22s dYen=%+.0f herd %d->%d/%d sold=%d restock=%d declined=%d(unprof %d wallet %d) feed=%.0f errors=%d wall=%.1fs",
			br[1], rec.dYen, before.herd, after.herd, after.cap, rec.dSold, rec.dRestock, rec.dDeclined, rec.dDeclUnprofitable,
			rec.dDeclWallet, rec.dFeed, errs(b), rec.wall))
	end
	table.insert(out.stages, st)
	fs.writeFile("design/balance/g/m4/runs/partB-" .. set .. "-" .. seed .. ".json", serde.encode("json", out, false))
end
out.mainErrors = main.acc.errorCount
out.mainRule = mon.evaluate(main.state, 600)
out.monitorCalls = { grants = mon.grants, notes = mon.notes }
fs.writeFile("design/balance/g/m4/runs/partB-" .. set .. "-" .. seed .. ".json", serde.encode("json", out, false))
print(string.format("DONE seed=%d set=%s mainErrors=%d notes=%d grants=%d", seed, set, out.mainErrors, mon.notes, mon.grants))
