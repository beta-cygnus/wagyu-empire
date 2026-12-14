--!nonstrict
-- node tools/luau-node/run.mjs tools/balance/report.luau <policies comma list|all> <seeds comma list> [suffix]
-- Reads tools/balance/out/<policy>-<seed><suffix>.json and prints Markdown tables (medians over seeds) used by
-- design/balance/RUNS.md: anchors, income, herd, stalls, rejections, errors, reward share, value by stars.
local process = require("@lune/process")
local fs = require("@lune/fs")
local serde = require("@lune/serde")

local ALL = { "newcomer", "optimizer", "idler", "breeder", "spender" }
local args = process.args
local names = if (args[1] or "all") == "all" then ALL else string.split(args[1], ",")
local seeds = string.split(args[2] or "1,2,3", ",")
local suffix = args[3] or ""

local function fmtYen(n: number?): string
	if n == nil then
		return "-"
	end
	local a = math.abs(n)
	if a >= 1e9 then
		return string.format("¥%.2fB", n / 1e9)
	elseif a >= 1e6 then
		return string.format("¥%.2fM", n / 1e6)
	elseif a >= 1e3 then
		return string.format("¥%.1fk", n / 1e3)
	end
	return string.format("¥%d", math.floor(n + 0.5))
end

local function fmtT(s: number?): string
	if s == nil then
		return "never"
	end
	if s >= 3600 then
		return string.format("%dh%02dm", s // 3600, (s % 3600) // 60)
	end
	return string.format("%dm%02ds", s // 60, s % 60)
end

local function median(list: { number }): number?
	if #list == 0 then
		return nil
	end
	table.sort(list)
	local n = #list
	if n % 2 == 1 then
		return list[(n + 1) // 2]
	end
	return (list[n // 2] + list[n // 2 + 1]) / 2
end

local runs = {}
for _, name in names do
	runs[name] = {}
	for _, seed in seeds do
		local path = "tools/balance/out/" .. name .. "-" .. seed .. suffix .. ".json"
		if fs.isFile(path) then
			table.insert(runs[name], serde.decode("json", fs.readFile(path)))
		end
	end
end

-- value of cumulative series field at time t (by key "t" or "played"), linear between samples
local function at(series, key: string, t: number, field: string): number?
	local prev = nil
	for _, s in series do
		if s[key] >= t then
			if prev == nil or s[key] == prev[key] then
				return s[field]
			end
			local f = (t - prev[key]) / (s[key] - prev[key])
			return prev[field] + (s[field] - prev[field]) * f
		end
		prev = s
	end
	return nil
end

local function organic(s): number
	return (s.auction or 0) + (s.cuts or 0) + (s.contractYen or 0) + (s.retail or 0)
end

local function withOrganic(run)
	for _, s in run.series do
		s.org = organic(s)
	end
end

for _, name in names do
	for _, r in runs[name] do
		withOrganic(r)
	end
end

-- 1. anchors ---------------------------------------------------------------------------------------
local ANCHORS = {
	{ "first_calf", "first calf bought", "0 (≈¥600)", "price" },
	{ "first_sale", "first sale", "3 min (¥2.5–4k, B2–B3)", "total" },
	{ "first_upgrade", "first facility upgrade", "10 min" },
	{ "quest:tut.first_upgrade", "tutorial: first upgrade claimed-ready", "10 min" },
	{ "facility.butchery", "Butchery built", "30 min" },
	{ "first_contract", "first contract completed", "30 min" },
	{ "quality.4", "first quality 4 (A4/B4/C4)", "30 min" },
	{ "grade.A4", "first A4 exactly", "30 min" },
	{ "facility.genetics_lab", "Genetics Lab built", "60 min" },
	{ "first_staff", "first staff hired", "60 min" },
	{ "quality.5", "first quality 5", "60–90 min" },
	{ "grade.A5", "first A5 exactly", "60–90 min" },
	{ "first_research", "first research completed", "≤ 2 h" },
	{ "rep.tier4", "reputation tier 4 (National)", "2 h" },
	{ "facility.farm_shop", "Farm Shop built (retail)", "4 h" },
	{ "first_retail_sale", "first retail sale", "4 h" },
	{ "prestige.1", "first Legacy", "5–6 h (≈¥1B)", "earnings" },
}

print("### Time to each anchor (played time, median over seeds; elapsed in brackets when sessions are used)\n")
local header = "| Anchor | Target |"
local sep = "|---|---|"
for _, name in names do
	header ..= " " .. name .. " |"
	sep ..= "---|"
end
print(header)
print(sep)
for _, a in ANCHORS do
	local row = "| " .. a[2] .. " | " .. a[3] .. " |"
	for _, name in names do
		local ps, ts, xs, got = {}, {}, {}, 0
		for _, r in runs[name] do
			local f = r.firsts[a[1]]
			if f then
				got += 1
				table.insert(ps, f.played)
				table.insert(ts, f.t)
				if a[4] and f[a[4]] then
					table.insert(xs, f[a[4]])
				end
			end
		end
		local cell
		if got == 0 then
			cell = "never"
		else
			cell = fmtT(median(ps))
			local sched = runs[name][1] and runs[name][1].meta.schedule
			if sched and next(sched) ~= nil then
				cell ..= " [" .. fmtT(median(ts)) .. "]"
			end
			if #xs > 0 then
				cell ..= " " .. fmtYen(median(xs))
			end
			if got < #runs[name] then
				cell ..= string.format(" (%d/%d seeds)", got, #runs[name])
			end
		end
		row ..= " " .. cell .. " |"
	end
	print(row)
end

-- first sale label
local labels = {}
for _, name in names do
	local l = {}
	for _, r in runs[name] do
		local f = r.firsts.first_sale
		table.insert(l, f and f.label or "-")
	end
	table.insert(labels, name .. ": " .. table.concat(l, "/"))
end
print("\nFirst-sale grades by seed: " .. table.concat(labels, "; "))

-- 2. income by elapsed time --------------------------------------------------------------------------
print("\n### Income per minute at elapsed game time (median over seeds)\n")
print("organic = auction + cuts + contracts + retail over the previous 10 min (60 min for 10 h / 30 h); all = every yen earned incl. quest / daily / collection rewards; ema = Wallet.incomePerMin at that instant.\n")
local POINTS = { { 600, "10 min", 600 }, { 3600, "1 h", 600 }, { 10800, "3 h", 600 }, { 36000, "10 h", 3600 }, { 108000, "30 h", 3600 } }
print("| Policy | " .. table.concat((function()
	local o = {}
	for _, p in POINTS do
		table.insert(o, p[2] .. " organic / all / ema")
	end
	return o
end)(), " | ") .. " |")
print("|---|" .. string.rep("---|", #POINTS))
for _, name in names do
	local row = "| " .. name .. " |"
	for _, p in POINTS do
		local os_, as_, es = {}, {}, {}
		for _, r in runs[name] do
			local last = r.series[#r.series]
			if last.t >= p[1] then
				local o1, o0 = at(r.series, "t", p[1], "org"), at(r.series, "t", p[1] - p[3], "org")
				local a1, a0 = at(r.series, "t", p[1], "earned"), at(r.series, "t", p[1] - p[3], "earned")
				local e = at(r.series, "t", p[1], "ema")
				if o1 and o0 then
					table.insert(os_, math.max(0, o1 - o0) / (p[3] / 60))
				end
				if a1 and a0 then
					table.insert(as_, math.max(0, a1 - a0) / (p[3] / 60))
				end
				if e then
					table.insert(es, e)
				end
			end
		end
		if #os_ == 0 then
			row ..= " (not run) |"
		else
			row ..= string.format(" %s / %s / %s |", fmtYen(median(os_)), fmtYen(median(as_)), fmtYen(median(es)))
		end
	end
	print(row)
end

-- income anchors by played time
print("\n### Income and herd at played-time anchors (median; organic yen/min over the previous 10 played minutes)\n")
local PA = { { 600, "10 min", "≈¥2,000", "4–5" }, { 1800, "30 min", "≈¥12,000", "6–8" }, { 3600, "60 min", "≈¥60,000", "8–12" }, { 7200, "2 h", "≈¥400,000", "12–18" }, { 14400, "4 h", "≈¥5,000,000", "18–30" } }
print("| Played | Target income | Target herd | " .. table.concat(names, " | ") .. " |")
print("|---|---|---|" .. string.rep("---|", #names))
for _, p in PA do
	local row = "| " .. p[2] .. " | " .. p[3] .. " | " .. p[4] .. " |"
	for _, name in names do
		local inc, herd, cap = {}, {}, {}
		for _, r in runs[name] do
			local last = r.series[#r.series]
			if last.played >= p[1] then
				local o1, o0 = at(r.series, "played", p[1], "org"), at(r.series, "played", math.max(0, p[1] - 600), "org")
				if o1 and o0 then
					table.insert(inc, math.max(0, o1 - o0) / 10)
				end
				table.insert(herd, at(r.series, "played", p[1], "herd") or 0)
				table.insert(cap, at(r.series, "played", p[1], "cap") or 0)
			end
		end
		if #inc == 0 then
			row ..= " - |"
		else
			row ..= string.format(" %s, herd %d/%d |", fmtYen(median(inc)), math.floor(median(herd) or 0), math.floor(median(cap) or 0))
		end
	end
	print(row)
end

-- 3. stalls ----------------------------------------------------------------------------------------
print("\n### Longest stretch without a new unlock / upgrade / hire / research / tier / better grade (played time)\n")
print("| Policy | seed | longest gap | from → to (played) | ended by | what the bot was waiting for (most frequent note in the gap) |")
print("|---|---|---|---|---|---|")
for _, name in names do
	for i, r in runs[name] do
		local best, bestEnd = 0, nil
		for _, p in r.progress do
			if p.gapPlayed > best then
				best, bestEnd = p.gapPlayed, p
			end
		end
		-- open gap at the end of the run
		local lastPlayed = r.final.played
		local lastProg = if #r.progress > 0 then r.progress[#r.progress].played else 0
		local openEnd = false
		if lastPlayed - lastProg > best then
			best = lastPlayed - lastProg
			bestEnd = { played = lastPlayed, kind = "(run ended)" }
			openEnd = true
		end
		if bestEnd then
			local from = bestEnd.played - best
			local counts = {}
			for _, s in r.series do
				if s.played > from and s.played <= bestEnd.played and s.waiting and s.waiting ~= "" then
					local key = string.gsub(s.waiting, "%d+%.?%d*[kMB]?", "#")
					counts[key] = (counts[key] or 0) + 1
				end
			end
			local top, topN = "-", 0
			for k, n in counts do
				if n > topN then
					top, topN = k, n
				end
			end
			print(string.format("| %s | %s | %s | %s → %s | %s | %s |", name, seeds[i] or "?", fmtT(best), fmtT(from), fmtT(bestEnd.played),
				bestEnd.kind, top))
		end
	end
end

-- 4. rejections ------------------------------------------------------------------------------------
print("\n### Commands rejected (sum over seeds)\n")
print("| Policy | issued | rejected | by command:code (first detail) |")
print("|---|---|---|---|")
for _, name in names do
	local issued, rej, by, det = 0, 0, {}, {}
	for _, r in runs[name] do
		for _, n in r.commands do
			issued += n
		end
		for _, n in r.rejected do
			rej += n
		end
		for k, n in r.rejectedBy do
			by[k] = (by[k] or 0) + n
		end
		for k, d in r.rejectDetail do
			det[k] = det[k] or d
		end
	end
	local parts = {}
	local keys = {}
	for k in by do
		table.insert(keys, k)
	end
	table.sort(keys, function(a, b)
		return by[a] > by[b]
	end)
	for _, k in keys do
		table.insert(parts, k .. " ×" .. by[k] .. (if det[k] then " (" .. det[k] .. ")" else ""))
	end
	print(string.format("| %s | %d | %d | %s |", name, issued, rej, table.concat(parts, "; ")))
end

-- 5. errors ----------------------------------------------------------------------------------------
print("\n### Simulation errors (sim:takeErrors)\n")
local anyErr = false
for _, name in names do
	for i, r in runs[name] do
		if r.errorCount > 0 then
			anyErr = true
			print(string.format("* %s seed %s: %d errors", name, seeds[i] or "?", r.errorCount))
			local seen = {}
			for _, e in r.errors do
				if not seen[e.msg] then
					seen[e.msg] = true
					print(string.format("  * t=%s in %s: `%s`", fmtT(e.t), e.where, e.msg))
				end
			end
		end
	end
end
if not anyErr then
	print("None in any run.")
end

-- 6. rewards & value by stars ------------------------------------------------------------------------
print("\n### Where the yen came from (run totals, median over seeds)\n")
print("| Policy | earned (lifetime) | rewards | reward share | quest | daily | collection | biggest single reward |")
print("|---|---|---|---|---|---|---|---|")
for _, name in names do
	local e, rw, q, dl, c, share = {}, {}, {}, {}, {}, {}
	local top = nil
	for _, r in runs[name] do
		table.insert(e, r.final.earnedLife)
		table.insert(rw, r.rewards.total)
		table.insert(share, r.rewards.total / math.max(1, r.final.earnedLife))
		table.insert(q, r.rewards.byKind.quest or 0)
		table.insert(dl, r.rewards.byKind.daily or 0)
		table.insert(c, r.rewards.byKind.collection or 0)
		local t1 = r.rewards.top[1]
		if t1 and (top == nil or t1.yen > top.yen) then
			top = t1
		end
	end
	print(string.format("| %s | %s | %s | %.0f%% | %s | %s | %s | %s |", name, fmtYen(median(e)), fmtYen(median(rw)), (median(share) or 0) * 100,
		fmtYen(median(q)), fmtYen(median(dl)), fmtYen(median(c)),
		if top then string.format("%s %s at %s (EMA %s/min)", top.reason, fmtYen(top.yen), fmtT(top.played), fmtYen(top.ema)) else "-"))
end

print("\n### Calf price vs. what the animal brought (all runs of each policy pooled)\n")
print("| Policy | stars | animals | avg calf price | avg sale / cut value | value ÷ price | avg seconds held | quality 1..5 | auction / butchery |")
print("|---|---|---|---|---|---|---|---|---|")
for _, name in names do
	local agg = {}
	for _, r in runs[name] do
		for k, e in r.valueByStars or {} do
			local a = agg[k]
			if a == nil then
				a = { n = 0, paid = 0, value = 0, seconds = 0, auction = 0, butchery = 0, q = { 0, 0, 0, 0, 0 } }
				agg[k] = a
			end
			a.n += e.n
			a.paid += e.paid
			a.value += e.value
			a.seconds += e.seconds
			a.auction += e.auction
			a.butchery += e.butchery
			for i = 1, 5 do
				a.q[i] += e.q[i]
			end
		end
	end
	for s = 1, 5 do
		local a = agg[tostring(s)]
		if a and a.n > 0 then
			print(string.format("| %s | %d★ | %d | %s | %s | %.2f | %d | %s | %d / %d |", name, s, a.n, fmtYen(a.paid / a.n), fmtYen(a.value / a.n),
				a.value / math.max(1, a.paid), math.floor(a.seconds / a.n), table.concat(a.q, ","), a.auction, a.butchery))
		end
	end
end

-- 7. run summary -----------------------------------------------------------------------------------
print("\n### Run summary\n")
print("| Policy | seed | sim time | played | wall s | earned | best | tier | legacy | fac lvls | research | herd | robux | offline earned |")
print("|---|---|---|---|---|---|---|---|---|---|---|---|---|---|")
for _, name in names do
	for i, r in runs[name] do
		local f = r.final
		local off = 0
		for _, o in r.offline do
			off += o.earned
		end
		print(string.format("| %s | %s | %s | %s | %.1f | %s | %s | %d | %d | %d | %d | %d/%d | %d | %s |", name, seeds[i] or "?", fmtT(f.t), fmtT(f.played), f.wall,
			fmtYen(f.earnedLife), f.best ~= "" and f.best or "-", f.tier, f.prestige, f.facLevels, f.research, f.herd, f.cap, r.purchases.robux, fmtYen(off)))
	end
end
