--!nonstrict
-- BA analysis helper. node tools/luau-node/run.mjs --co design/balance/scripts/ana.luau <file.json> [minutes=15] [mode]
-- mode: "min" (minute by minute), "firsts", "sum" (compact per-10-min table)
local process = require("@lune/process")
local fs = require("@lune/fs")
local serde = require("@lune/serde")

local path = process.args[1]
local N = tonumber(process.args[2] or "15") or 15
local mode = process.args[3] or "min"
local run = serde.decode("json", fs.readFile(path))

local function y(n)
	if n == nil then return "-" end
	local a = math.abs(n)
	if a >= 1e9 then return string.format("%.2fB", n / 1e9) end
	if a >= 1e6 then return string.format("%.2fM", n / 1e6) end
	if a >= 1e3 then return string.format("%.1fk", n / 1e3) end
	return tostring(math.floor(n + 0.5))
end
local function org(s) return (s.auction or 0) + (s.cuts or 0) + (s.contractYen or 0) + (s.retail or 0) end
local function ts(s) return string.format("%dm%02ds", s // 60, s % 60) end

if mode == "min" then
	print("| min | yen | earned | rewards | organic | org/min | herd | stars 1-5 | facLv | tier | best | sold | proc | contracts | waiting |")
	local prev = nil
	for _, s in run.series do
		if s.played > N * 60 + 1 then break end
		local om = if prev then org(s) - org(prev) else 0
		print(string.format("| %d | %s | %s | %s | %s | %s | %d/%d | %s | %d | %d | %s | %d | %d | %d | %s |",
			math.floor(s.played / 60 + 0.5), y(s.yen), y(s.earned), y(s.rewardYen), y(org(s)), y(om), s.herd, s.cap,
			table.concat(s.stars, ","), s.facLevels, s.tier, s.best, s.sold, s.processed, s.contracts, tostring(s.waiting)))
		prev = s
	end
	print("")
	print("progress:")
	for _, p in run.progress do
		if p.played > N * 60 then break end
		print(string.format("  %s %s (gap %ds) [%s]", ts(p.played), p.kind, p.gapPlayed, tostring(p.waiting)))
	end
	print("rewards top:")
	for _, r in run.rewards.top do
		print(string.format("  %s %s %s ema=%s", ts(r.played), r.reason, y(r.yen), y(r.ema)))
	end
	print("byKind:")
	for k, v in run.rewards.byKind do print("  " .. k .. " " .. y(v)) end
elseif mode == "off" then
	print("| elapsed | played | yen | earned | organic | herd | stars | facLv | staff | best | waiting |")
	for _, s in run.series do
		print(string.format("| %s | %s | %s | %s | %s | %d/%d | %s | %d | %d | %s | %s |", ts(s.t), ts(s.played), y(s.yen), y(s.earnedLife), y(org(s)),
			s.herd, s.cap, table.concat(s.stars, ","), s.facLevels, s.staffTotal, s.best, tostring(s.waiting)))
	end
	for _, o in run.offline do
		print(string.format("offline at %s away=%ds simulated=%ds yen=%s earned=%s capped=%s", ts(o.t), o.away, o.simulated, y(o.yen), y(o.earned), tostring(o.capped)))
	end
	print("rejected:")
	for k, v in run.rejectedBy do print("  " .. k .. " " .. v) end
elseif mode == "buy" then
	local count = {}
	for _, p in run.purchases.list do
		count[p.id] = (count[p.id] or 0) + 1
		if p.id == "skip_2h" or p.id == "skip_30m" or p.id == "starter_pack" then
			-- series row just before and just after this purchase (by played time)
			local before, after = nil, nil
			for _, s in run.series do
				if s.played < p.played then before = s elseif after == nil and s.played >= p.played and s.t > (before and before.t or 0) then after = s end
			end
			if before and after then
				print(string.format("%s at %s: yen %s -> %s, organic %s -> %s (+%s), feed +%s, herd %d -> %d, sold +%d proc +%d",
					p.id, ts(p.played), y(before.yen), y(after.yen), y(org(before)), y(org(after)), y(org(after) - org(before)),
					y(after.feed - before.feed), before.herd, after.herd, after.sold - before.sold, after.processed - before.processed))
			end
		end
	end
	for id, n in count do print("  bought " .. id .. " x" .. n) end
	print("robux " .. run.purchases.robux)
elseif mode == "firsts" then
	for _, k in run.firstOrder do
		local f = run.firsts[k]
		local extra = {}
		for kk, vv in f do
			if kk ~= "t" and kk ~= "played" and kk ~= "yen" then table.insert(extra, kk .. "=" .. tostring(vv)) end
		end
		table.sort(extra)
		print(string.format("%s [el %s] %s yen=%s %s", ts(f.played), ts(f.t), k, y(f.yen), table.concat(extra, " ")))
	end
elseif mode == "sum" then
	print("| played | elapsed | yen | earned | rewards | organic | org/min(10m) | herd | stars | facLv | tier | research | staff | best | LP | prestige |")
	local hist = {}
	for _, s in run.series do table.insert(hist, s) end
	local nextAt = 0
	for i, s in hist do
		if s.played >= nextAt then
			-- organic per played minute over the previous 10 played minutes
			local j = i
			while j > 1 and s.played - hist[j - 1].played <= 600 do j -= 1 end
			local d = s.played - hist[j].played
			local om = if d > 0 then (org(s) - org(hist[j])) / (d / 60) else 0
			print(string.format("| %s | %s | %s | %s | %s | %s | %s | %d/%d | %s | %d | %d | %d | %d | %s | %d | %d |",
				ts(s.played), ts(s.t), y(s.yen), y(s.earnedLife), y(s.rewardYen), y(org(s)), y(om), s.herd, s.cap,
				table.concat(s.stars, ","), s.facLevels, s.tier, s.research, s.staffTotal, s.best, s.lp or 0, s.prestige))
			nextAt += N * 60
		end
	end
	local f = run.final
	print(string.format("final played=%s earnedLife=%s prestige=%d robux=%d", ts(f.played), y(f.earnedLife), f.prestige, run.purchases.robux))
	local last = hist[#hist]
	print(string.format("channels: auction=%s cuts=%s contracts=%s retail=%s feed=%s contractsDone=%d sold=%d processed=%d",
		y(last.auction or 0), y(last.cuts or 0), y(last.contractYen or 0), y(last.retail or 0), y(last.feed or 0), last.contracts or 0, last.sold or 0, last.processed or 0))
	print("valueByStars:")
	for k, e in run.valueByStars do
		print(string.format("  %s★ n=%d paid=%s value=%s ratio=%.2f secs=%.0f q=%s a/b=%d/%d", k, e.n, y(e.paid / e.n), y(e.value / e.n), e.value / math.max(e.paid, 1), e.seconds / e.n, table.concat(e.q, ","), e.auction, e.butchery))
	end
	print("byKind:")
	for k, v in run.rewards.byKind do print("  " .. k .. " " .. y(v)) end
	if #run.offline > 0 then
		local tot, n = 0, 0
		for _, o in run.offline do tot += o.earned; n += 1 end
		print(string.format("offline gaps=%d earned=%s", n, y(tot)))
	end
end
