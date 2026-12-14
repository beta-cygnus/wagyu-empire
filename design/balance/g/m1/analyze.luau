--!nonstrict
-- M1 analysis of design/balance/g/m1/runs/<tag>-<seed>.json (written by run_m1.luau).
--   node tools/luau-node/run.mjs --co design/balance/g/m1/analyze.luau [tag=opt] [seeds=1,2,3]
local process = require("@lune/process")
local fs = require("@lune/fs")
local serde = require("@lune/serde")

local tag = process.args[1] or "opt"
local seeds = {}
for s in string.gmatch(process.args[2] or "1,2,3", "[^,]+") do
	table.insert(seeds, tonumber(s))
end

local function y(n)
	if n == nil then return "-" end
	local a = math.abs(n)
	if a >= 1e9 then return string.format("¥%.2fB", n / 1e9) end
	if a >= 1e6 then return string.format("¥%.2fM", n / 1e6) end
	if a >= 1e3 then return string.format("¥%.1fk", n / 1e3) end
	return "¥" .. tostring(math.floor(n + 0.5))
end
local function ts(s)
	if s == nil then return "never" end
	s = math.floor(s + 0.5)
	if s >= 3600 then return string.format("%dh%02dm", s // 3600, (s % 3600) // 60) end
	return string.format("%dm%02ds", s // 60, s % 60)
end
local function org(s) return (s.auction or 0) + (s.cuts or 0) + (s.contractYen or 0) + (s.retail or 0) end

local runs = {}
for _, seed in seeds do
	local path = "design/balance/g/m1/runs/" .. tag .. "-" .. seed .. ".json"
	runs[seed] = serde.decode("json", fs.readFile(path))
end

local function row(name, target, first, fn)
	local cells = {}
	for _, seed in seeds do
		table.insert(cells, fn(runs[seed]))
	end
	print(string.format("| %s | %s | %s | %s |", name, target, table.concat(cells, " | "), first))
end
local function sampleAt(run, played)
	local best = nil
	for _, s in run.series do
		if s.played <= played + 1 then best = s else break end
	end
	return best
end
local function sampleIdx(run, played)
	local bi = 1
	for i, s in run.series do
		if s.played <= played + 1 then bi = i else break end
	end
	return bi
end
-- organic and all-yen income per minute over the 10 played minutes before `played`
local function income(run, played)
	local i = sampleIdx(run, played)
	local s = run.series[i]
	local j = i
	while j > 1 and s.played - run.series[j - 1].played <= 600 do j -= 1 end
	local p = run.series[j]
	local d = (s.played - p.played) / 60
	if d <= 0 then return nil, nil, s end
	if (s.prestige or 0) ~= (p.prestige or 0) then return nil, nil, s end
	return (org(s) - org(p)) / d, (s.earnedLife - p.earnedLife) / d, s
end
local function F(run, key) return run.firsts[key] end
local function ft(run, key, extra)
	local f = F(run, key)
	if f == nil then return "never" end
	local x = extra and extra(f) or ""
	return ts(f.played) .. x
end

print("## Anchors (played time; seeds " .. table.concat(seeds, "/") .. ")")
print("| Anchor | Target | " .. (function() local t = {} for _, s in seeds do table.insert(t, "seed " .. s) end return table.concat(t, " | ") end)() .. " | First report |")
print("|---|---|" .. string.rep("---|", #seeds) .. "---|")
row("Start", "2 pens, ¥3k, calf ≈ ¥600", "¥593", function(r)
	local s = r.series[1]
	local f = F(r, "first_calf")
	return string.format("%d pens, %s, calf %s (%d★)", s.cap, y(s.yen), y(f and f.price), f and f.stars or 0)
end)
row("First sale", "3 min, ¥2.5-4k, B2-B3", "3m06s-3m22s, ¥2,467, C3", function(r)
	local f = F(r, "first_sale")
	return f and string.format("%s, %s, %s", ts(f.played), y(f.total), tostring(f.label)) or "never"
end)
local FIRST = {
	[10] = { "4-5", "¥2k/min", "base 12/11/9; G 6/7/6", "base ¥5.3-6.1k; G ¥4.0k" },
	[30] = { "6-8", "¥12k/min", "base 19-20; G and J 12", "base ¥25-39k; G ¥12-24k; J ¥21k" },
	[60] = { "8-12", "¥60k/min", "base 24-26; G and J 16", "base ¥109-124k; G ¥44-99k; J ¥96k" },
	[120] = { "12-18", "¥400k/min", "base 30-32; G 20-21; J 22", "base ¥468k-1.24M; G ¥192-505k; J ¥410k" },
	[240] = { "18-30", "¥5M/min", "30-31", "base ¥2.4M; G ¥3.6M; J ¥5.3M" },
}
for _, m in { 10, 30, 60, 120, 240 } do
	local lbl = if m >= 60 then (m // 60) .. "h" else m .. " min"
	row("Herd at " .. lbl, FIRST[m][1], FIRST[m][3], function(r)
		local s = sampleAt(r, m * 60)
		return string.format("%d/%d (★ %s)", s.herd, s.cap, table.concat(s.stars, ","))
	end)
	row("Income at " .. lbl, FIRST[m][2], FIRST[m][4], function(r)
		local o, a, s = income(r, m * 60)
		return string.format("%s organic (all %s, ema %s)", y(o), y(a), y(s.ema))
	end)
end
row("Butchery", "30 min", "base 12-14 min; G 16-18 min", function(r) return ft(r, "facility.butchery") end)
row("First contract", "30 min", "-", function(r) return ft(r, "first_contract") end)
row("First quality 4", "30 min", "base 11-13 min; G 15-30 min", function(r) return ft(r, "quality.4", function(f) return " " .. tostring(f.label) end) end)
row("First A4 exactly", "30 min", "-", function(r) return ft(r, "grade.A4") end)
row("Genetics Lab", "60 min", "base 35-47 min; G 47-55 min", function(r) return ft(r, "facility.genetics_lab") end)
row("First staff", "60 min", "base 27-34 min; G 34-36 min", function(r) return ft(r, "first_staff", function(f) return " " .. tostring(f.roleId) end) end)
row("Reputation tier 4", "2h", "base 43-55 min; G 73-89 min; J 70 min", function(r) return ft(r, "rep.tier4") end)
row("Research (institute built / first done)", "by 2h", "47-65 min", function(r) return ft(r, "facility.research_institute") .. " / " .. ft(r, "first_research") end)
row("Retail (Farm Shop / first sale)", "4h", "1h47m-2h06m", function(r) return ft(r, "facility.farm_shop") .. " / " .. ft(r, "first_retail_sale") end)
row("First Legacy", "5-6h at ≈ ¥1B", "base 5h43m, ¥1.008B, 10 LP; G ≈6h05m; J 5h36m", function(r)
	local f = F(r, "prestige.1")
	return f and string.format("%s, %s, %s LP", ts(f.played), y(f.earnings), tostring(f.points)) or ("never in " .. ts(r.final.played))
end)
row("First quality 5", "60-90 min", "62-107 min", function(r) return ft(r, "quality.5", function(f) return " " .. tostring(f.label) end) end)
row("Exact A5", "60-90 min", "3h52m-4h15m", function(r) return ft(r, "grade.A5") end)

print("")
print("## Reward share of all yen earned (rewards = quests, dailies incl. login / playtime gifts, achievements, collection)")
print("| seed | first 2h: rewards / earned / share | whole run: rewards / earned / share | run length | by kind (whole run) |")
print("|---|---|---|---|---|")
for _, seed in seeds do
	local r = runs[seed]
	local s2 = sampleAt(r, 7200)
	local last = r.series[#r.series]
	local kinds = {}
	for k, v in r.rewards.byKind do table.insert(kinds, k .. " " .. y(v)) end
	table.sort(kinds)
	print(string.format("| %d | %s / %s / %.0f%% | %s / %s / %.0f%% | %s | %s |", seed, y(s2.rewardYen), y(s2.earnedLife), 100 * s2.rewardYen / math.max(1, s2.earnedLife),
		y(last.rewardYen), y(last.earnedLife), 100 * last.rewardYen / math.max(1, last.earnedLife), ts(last.played), table.concat(kinds, ", ")))
end
print("")
print("Largest single rewards (top 5 per seed):")
for _, seed in seeds do
	local r = runs[seed]
	local t = {}
	for i = 1, math.min(5, #r.rewards.top) do
		local e = r.rewards.top[i]
		table.insert(t, string.format("%s %s at %s (ema %s)", e.reason, y(e.yen), ts(e.played), y(e.ema)))
	end
	print("- seed " .. seed .. ": " .. table.concat(t, "; "))
end

local CYCLE_T = { 180, 300, 480, 720, 900 }
local REF = { 3e3, 15e3, 100e3, 700e3, 6e6 }
for _, bucket in { "h2", "all" } do
	print("")
	print("## Bought calves by star row, " .. (if bucket == "h2" then "sold in the first 2h" else "whole run") .. " (buy -> finish = cycle with this bot's upgrades; feed = derived per-cow feed cost summed)")
	print("| seed | ★ | n | cycle (target, before mods) | finish->sale | calf price | feed | sale value (ref) | calf share | feed share | value/(calf+feed) | grades (top) | auction/butchery |")
	print("|---|---|---|---|---|---|---|---|---|---|---|---|---|")
	for _, seed in seeds do
		local r = runs[seed]
		for st = 1, 5 do
			local e = r.m1[bucket][tostring(st)]
			if e and e.n > 0 then
				local labels = {}
				for k, v in e.labels do table.insert(labels, { k, v }) end
				table.sort(labels, function(a, b) return a[2] > b[2] end)
				local lt = {}
				for i = 1, math.min(3, #labels) do table.insert(lt, labels[i][1] .. " " .. labels[i][2]) end
				local v = e.value / e.n
				print(string.format("| %d | %d★ | %d | %s (%s) | %s | %s | %s | %s (%s) | %.0f%% | %.0f%% | %.2f | %s | %d/%d |", seed, st, e.n,
					ts(e.nCycle > 0 and e.cycle / e.nCycle or nil), ts(CYCLE_T[st]), ts(e.nCycle > 0 and e.hold / e.nCycle or nil),
					y(e.price / e.n), y(e.feed / e.n), y(v), y(REF[st]), 100 * e.price / math.max(1, e.value), 100 * e.feed / math.max(1, e.value),
					e.value / math.max(1, e.price + e.feed), table.concat(lt, ", "), e.auction, e.butchery))
			end
		end
	end
end

print("")
print("## Longest stretches without a new unlock / upgrade / hire / research / tier / better grade (top 3 per seed)")
print("| seed | gap | from -> to (played) | ended by | most frequent waiting note in the gap |")
print("|---|---|---|---|---|")
for _, seed in seeds do
	local r = runs[seed]
	local gaps = {}
	for _, p in r.progress do table.insert(gaps, p) end
	local lastPlayed = r.final.played
	local tail = { played = lastPlayed, gapPlayed = lastPlayed - (r.progress[#r.progress] and r.progress[#r.progress].played or 0), kind = "(run ended)" }
	table.insert(gaps, tail)
	table.sort(gaps, function(a, b) return a.gapPlayed > b.gapPlayed end)
	for i = 1, math.min(3, #gaps) do
		local g = gaps[i]
		local from = g.played - g.gapPlayed
		local cnt = {}
		for _, s in r.series do
			if s.played > from and s.played <= g.played then
				local w = string.gsub(tostring(s.waiting or ""), "[%d%.]+[kMB]?", "#")
				cnt[w] = (cnt[w] or 0) + 1
			end
		end
		local bw, bn = "", 0
		for w, n in cnt do if n > bn then bw, bn = w, n end end
		local raw = ""
		for _, s in r.series do
			if s.played > from and s.played <= g.played and string.gsub(tostring(s.waiting or ""), "[%d%.]+[kMB]?", "#") == bw then raw = tostring(s.waiting) end
		end
		print(string.format("| %d | %s | %s -> %s | %s | %s (e.g. \"%s\") |", seed, ts(g.gapPlayed), ts(from), ts(g.played), g.kind, bw, raw))
	end
end

print("")
print("## Commands")
print("| seed | issued | rejected | by command:code (detail) | rate limited | sim errors | stop |")
print("|---|---|---|---|---|---|---|")
for _, seed in seeds do
	local r = runs[seed]
	local issued, rej = 0, 0
	for _, n in r.commands do issued += n end
	for _, n in r.rejected do rej += n end
	local by = {}
	for k, n in r.rejectedBy do table.insert(by, string.format("%s x%d (%s)", k, n, tostring(r.rejectDetail[k] or ""))) end
	table.sort(by)
	print(string.format("| %d | %d | %d | %s | %d | %d | %s |", seed, issued, rej, table.concat(by, "; "), r.rateLimited or 0, r.errorCount, tostring(r.m1.stop)))
	for i = 1, math.min(3, #r.errors) do
		print(string.format("  error at %s in %s: %s", ts(r.errors[i].t), tostring(r.errors[i].where), tostring(r.errors[i].msg)))
	end
end

print("")
print("## Bot sanity (event log)")
for _, seed in seeds do
	local r = runs[seed]
	local tut = {}
	for _, k in r.firstOrder do
		if string.sub(k, 1, 9) == "quest:tut" then table.insert(tut, string.sub(k, 11) .. " " .. ts(r.firsts[k].played)) end
	end
	print("- seed " .. seed .. " tutorial: " .. table.concat(tut, ", "))
	local acks = {}
	for k, t in r.m1.acks do table.insert(acks, k .. "@" .. ts(t)) end
	table.sort(acks)
	print("  lesson acks sent: " .. table.concat(acks, ", "))
	local pens = {}
	for _, p in r.progress do
		local lv = string.match(p.kind, "^facility pens L(%d+)")
		if lv then table.insert(pens, "L" .. lv .. " " .. ts(p.played)) end
	end
	print("  pens: " .. table.concat(pens, ", "))
	-- calves bought when affordable: share of samples (first 2h / whole run) with free pens and a "calf money" note
	local free2, money2, n2, freeA, nA = 0, 0, 0, 0, 0
	for _, s in r.series do
		nA += 1
		if s.herd < s.cap then freeA += 1 end
		if s.played <= 7200 then
			n2 += 1
			if s.herd < s.cap then free2 += 1 end
			if s.waiting == "calf money" then money2 += 1 end
		end
	end
	print(string.format("  samples with a free pen: first 2h %d/%d (of which waiting 'calf money' %d), whole run %d/%d", free2, n2, money2, freeA, nA))
	local last = r.series[#r.series]
	print(string.format("  final: played %s, earned %s, LP %s, prestige %d, best %s, tier %d, research %d, facLevels %d, staff %d, born %d",
		ts(last.played), y(last.earnedLife), tostring(last.lp), last.prestige, last.best, last.tier, last.research, last.facLevels, last.staffTotal, last.born or 0))
end
