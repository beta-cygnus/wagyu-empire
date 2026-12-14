--!nonstrict
-- BA: run one policy through the BH harness and print state the run JSON does not carry
-- (reputation by source, run stats), sampled at the given played minutes.
-- node tools/luau-node/run.mjs --co design/balance/scripts/peek.luau <policy> <hours> <seed> <overrides.json|-> <min,min,...>
local process = require("@lune/process")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local Harness = require("../../../tools/balance/Harness")

local name = process.args[1]
local hours = tonumber(process.args[2]) or 1
local seed = tonumber(process.args[3]) or 1
local ovPath = process.args[4]
local marks = {}
for m in string.gmatch(process.args[5] or "30,60,120", "[^,]+") do
	table.insert(marks, tonumber(m) * 60)
end
local overrides = nil
if ovPath and ovPath ~= "-" then
	overrides = serde.decode("json", fs.readFile(ovPath))
end
local base = require("../../../tools/balance/policies/" .. name)
local pol = {}
for k, v in base do
	pol[k] = v
end
local mi = 1
local function y(n)
	local a = math.abs(n)
	if a >= 1e6 then return string.format("%.2fM", n / 1e6) end
	if a >= 1e3 then return string.format("%.1fk", n / 1e3) end
	return tostring(math.floor(n + 0.5))
end
local function dump(v)
	local st = v.state
	local rs = st.runStats
	local src = st.reputation and st.reputation.sources or {}
	local parts = {}
	for k, x in src do
		table.insert(parts, { k = k, x = x })
	end
	table.sort(parts, function(a, b) return a.x > b.x end)
	local s = {}
	for _, p in parts do
		table.insert(s, p.k .. "=" .. y(p.x))
	end
	print(string.format("@%dm rep=%s tier=%d sources: %s", math.floor(v.played / 60), y(st.reputation.points), st.reputation.tier, table.concat(s, " ")))
	print(string.format("   feed.yen=%s spent=%s earned=%s organic=%s finished=%d sold=%d processed=%d contracts=%d",
		y(rs["feed.yen"] or 0), y(rs["yen.spent"] or 0), y(rs["yen.earned"] or 0), y(rs["yen.organic"] or 0),
		rs["cows.finished"] or 0, rs["cows.sold"] or 0, rs["cows.processed"] or 0, rs["contracts.completed"] or 0))
end
pol.decide = function(v, mem)
	if marks[mi] and v.played >= marks[mi] then
		dump(v)
		mi += 1
	end
	return base.decide(v, mem)
end
local run = Harness.run({ policy = pol, seed = seed, hours = hours, overrides = overrides })
print(string.format("final played=%dm earned=%s", run.final.played // 60, y(run.final.earnedLife)))
