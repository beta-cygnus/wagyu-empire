--!nonstrict
-- M3 Part A: the corrected idler (m3_idler = ba_idler + lesson acks) through the BH harness.
-- node tools/luau-node/run.mjs --co design/balance/g/m3/partA.luau <seed> <hours> <out.json> [m3_idler|m3_idler_np]
local process = require("@lune/process")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local Harness = require("../../../../tools/balance/Harness")

local seed = tonumber(process.args[1]) or 1
local hours = tonumber(process.args[2]) or 30
local out = process.args[3]
local Pol = if process.args[4] == "m3_idler_np" then require("./m3_idler_np") else require("./m3_idler")

local run = Harness.run({ policy = Pol, seed = seed, hours = hours })
fs.writeFile(out, serde.encode("json", run, false))

local f = run.final
local offEarned, offAway, offSim = 0, 0, 0
for _, o in run.offline do
	offEarned += o.earned
	offAway += o.away
	offSim += o.simulated
end
local last = run.series[#run.series]
local organic = (last.auction or 0) + (last.cuts or 0) + (last.contractYen or 0) + (last.retail or 0)
print(string.format("PARTA seed=%d earnedLife=%.0f offlineEarned=%.0f offlineShare=%.3f organicRun=%.0f rewards=%.0f gaps=%d awayH=%.1f simulatedH=%.1f played=%ds herd=%d/%d fac=%d tier=%d best=%s errors=%d wall=%.1f",
	seed, f.earnedLife, offEarned, offEarned / math.max(1, f.earnedLife), organic, run.rewards.total, #run.offline, offAway / 3600, offSim / 3600,
	f.played, f.herd, f.cap, f.facLevels, f.tier, f.best, run.errorCount, f.wall))
-- event-log sanity: lesson steps, pens, calves
local tut = {}
for _, k in run.firstOrder do
	if string.sub(k, 1, 9) == "quest:tut" then
		local r = run.firsts[k]
		table.insert(tut, string.format("%s@%dp/%de", string.sub(k, 11), r.played, r.t))
	end
end
print("TUT " .. table.concat(tut, " "))
local pens = {}
for _, p in run.progress do
	if string.find(p.kind, "facility pens", 1, true) then
		table.insert(pens, string.format("%s@%dp", string.sub(p.kind, 15), p.played))
	end
end
print("PENS " .. table.concat(pens, " "))
local gaps = {}
for i, o in run.offline do
	if i <= 16 then
		table.insert(gaps, string.format("%.0fk", o.earned / 1000))
	end
end
print("GAPS(first16) " .. table.concat(gaps, " "))
local rej = {}
for k, n in run.rejectedBy do
	table.insert(rej, k .. "x" .. n)
end
print("REJECTED " .. table.concat(rej, " "))
