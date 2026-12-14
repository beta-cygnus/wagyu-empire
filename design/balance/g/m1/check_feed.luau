--!nonstrict
-- M1 cross-check: run-stat feed.yen (whole herd incl. bred calves) against the per-animal feed tracked by
-- run_m1.luau (bought calves only), up to the last sample before the first Legacy reset; and organic sales.
--   node tools/luau-node/run.mjs --co design/balance/g/m1/check_feed.luau
local fs = require("@lune/fs")
local serde = require("@lune/serde")
for seed = 1, 3 do
	local r = serde.decode("json", fs.readFile("design/balance/g/m1/runs/opt-" .. seed .. ".json"))
	local pre = nil
	for _, s in r.series do
		if (s.prestige or 0) == 0 then pre = s end
	end
	local tracked, value = 0, 0
	for _, e in r.m1.all do
		tracked += e.feed
		value += e.value
	end
	local org = pre.auction + pre.cuts + pre.contractYen + pre.retail
	print(string.format("seed %d pre-legacy sample played %ds: runStat feed %.2fM, organic sales %.2fM (feed/organic %.1f%%), auction %.2fM cuts %.2fM contracts %.2fM retail %.2fM | tracked bought-calf feed (whole run) %.2fM, their sale value %.2fM",
		seed, pre.played, pre.feed / 1e6, org / 1e6, 100 * pre.feed / org, pre.auction / 1e6, pre.cuts / 1e6, pre.contractYen / 1e6, pre.retail / 1e6, tracked / 1e6, value / 1e6))
end
