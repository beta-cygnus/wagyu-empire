--!nonstrict
-- M3 diagnostic: the Part A idler with a print at every session start / end (wallet, staff, wages, herd by
-- stage, inventory, offline stat deltas). Same seed => same run as partA.luau.
-- node tools/luau-node/run.mjs --co design/balance/g/m3/peekA.luau <seed> <hours>
local process = require("@lune/process")
local Harness = require("../../../../tools/balance/Harness")
local Mods = require("../../../../src/shared/Core/Mods")
local Base = require("./m3_idler")

local seed = tonumber(process.args[1]) or 1
local hours = tonumber(process.args[2]) or 12
local pol = {}
for k, v in Base do
	pol[k] = v
end
local KEYS = { "yen.earned", "yen.spent", "feed.yen", "cows.sold", "cows.processed", "cows.bought", "cows.finished", "sales.auction.yen", "sales.cuts.yen" }
local saved = nil
local function y(n)
	local a = math.abs(n)
	if a >= 1e6 then return string.format("%.2fM", n / 1e6) end
	if a >= 1e3 then return string.format("%.1fk", n / 1e3) end
	return tostring(math.floor(n + 0.5))
end
local function line(v, tag)
	local st = v.state
	local d = v.derived
	local staff = {}
	for id, r in (st.staff and st.staff.roles) or {} do
		if r.count > 0 then
			table.insert(staff, id .. "x" .. r.count .. "L" .. r.level)
		end
	end
	table.sort(staff)
	local stages = {}
	for _, c in st.herd.cows do
		stages[c.stage] = (stages[c.stage] or 0) + 1
	end
	local sst = {}
	for k, n in stages do
		table.insert(sst, k .. "=" .. n)
	end
	table.sort(sst)
	local inv = d.inventory and d.inventory.lotsKg or 0
	print(string.format("%s t=%dm wallet=%s wage/min=%s feed/min=%s staff=[%s] idle=%s herd=%d/%d [%s] invKg=%.0f auto.sell=%.2f auto.process=%.2f auto.care=%.2f cap=%d eff=%.2f",
		tag, v.t // 60, y(st.wallet.yen), y(d.staff and d.staff.wagePerMin or 0), y(d.herd and d.herd.feedCostPerMin or 0), table.concat(staff, ","),
		tostring(d.staff and d.staff.idle), d.herd and d.herd.count or 0, d.herd and d.herd.capacity or 0, table.concat(sst, ","), inv,
		Mods.get(st, "auto.sell", 0), Mods.get(st, "auto.process", 0), Mods.get(st, "auto.care", 0), Mods.get(st, "offline.capSeconds", 7200), Mods.get(st, "offline.efficiency", 0.5)))
end
pol.onSession = function(v, mem, starting)
	Base.onSession(v, mem, starting)
	if starting and saved then
		local parts = {}
		for _, k in KEYS do
			table.insert(parts, k .. "=" .. y((v.state.stats[k] or 0) - (saved[k] or 0)))
		end
		print("  GAP " .. table.concat(parts, " "))
	end
	line(v, if starting then "START" else "END  ")
	if not starting then
		saved = table.clone(v.state.stats)
	end
end
Harness.run({ policy = pol, seed = seed, hours = hours })
