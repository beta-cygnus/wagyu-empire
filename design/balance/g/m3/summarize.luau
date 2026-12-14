--!nonstrict
-- M3: tables from the run files in this folder.
-- node tools/luau-node/run.mjs --co design/balance/g/m3/summarize.luau
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local D = "design/balance/g/m3/"

local function y(n)
	if n == nil then return "-" end
	local a = math.abs(n)
	if a >= 1e9 then return string.format("%.2fB", n / 1e9) end
	if a >= 1e6 then return string.format("%.2fM", n / 1e6) end
	if a >= 1e3 then return string.format("%.1fk", n / 1e3) end
	return tostring(math.floor(n + 0.5))
end
local function load(p)
	if not fs.isFile(p) then return nil end
	return serde.decode("json", fs.readFile(p))
end
local function org(s) return (s.auction or 0) + (s.cuts or 0) + (s.contractYen or 0) + (s.retail or 0) end

local B = {}
for s = 1, 3 do
	B[s] = load(D .. "B_seed" .. s .. ".json")
end

-- Part A --------------------------------------------------------------------------------------------
print("## Part A: idler, 30 h (2 min on / 2 h off)")
print("| run | seed | earned (life) | offline earned | offline share | rewards | gaps paying 0 | herd/cap end | fac lv | tier | best | equals optimizer at played min (earned) |")
print("|---|---|---|---|---|---|---|---|---|---|---|---|")
for _, name in { "idler", "idlernp" } do
	for s = 1, 3 do
		local r = load(D .. "A_" .. name .. "-" .. s .. ".json")
		if r then
			local off, zero = 0, 0
			for _, o in r.offline do
				off += o.earned
				if o.earned <= 0 then zero += 1 end
			end
			local f = r.final
			local eq = "beyond prefix"
			if B[s] then
				eq = "> " .. tostring(B[s].prefix.series[#B[s].prefix.series].played // 60) .. " min"
				for _, p in B[s].prefix.series do
					if p.earned >= f.earnedLife then
						eq = string.format("%d min", p.played // 60)
						break
					end
				end
			end
			print(string.format("| %s | %d | %s | %s | %.0f%% | %s | %d of %d | %d/%d | %d | %d | %s | %s |", name, s, y(f.earnedLife), y(off), 100 * off / math.max(1, f.earnedLife),
				y(r.rewards.total), zero, #r.offline, f.herd, f.cap, f.facLevels, f.tier, f.best, eq))
		end
	end
end
print("")
print("Per-gap offline earnings (k yen):")
for _, name in { "idler", "idlernp" } do
	for s = 1, 3 do
		local r = load(D .. "A_" .. name .. "-" .. s .. ".json")
		if r then
			local g = {}
			for _, o in r.offline do table.insert(g, string.format("%.0f", o.earned / 1000)) end
			print(string.format("- %s seed %d: %s", name, s, table.concat(g, ", ")))
		end
	end
end

-- Part B --------------------------------------------------------------------------------------------
local function declined(m) return math.max(0, (m.sold or 0) - (m.bought or 0)) end
local function topGrades(g)
	local l = {}
	local tot = 0
	for k, n in g or {} do table.insert(l, { k = k, n = n }); tot += n end
	table.sort(l, function(a, b) return a.n > b.n end)
	local s = {}
	for i = 1, math.min(3, #l) do table.insert(s, string.format("%s %d", l[i].k, l[i].n)) end
	return table.concat(s, ", ") .. (if tot > 0 then string.format(" (of %d)", tot) else "none")
end
print("")
print("## Part B: same ranch, next 2 h three ways (organic = auction + cuts + contracts + retail)")
print("| stage | seed | ranch at stage | a org/h | a all/h | b org/h | b net | b pens | b refills bought / declined | c org/h | c net | c pens | b/a | c/a |")
print("|---|---|---|---|---|---|---|---|---|---|---|---|---|---|")
for si = 1, 3 do
	for s = 1, 3 do
		local r = B[s]
		local S = r and r.stages[si]
		if S and S.branches.a then
			local i, a, b, c = S.info, S.branches.a, S.branches.b, S.branches.c
			local staff = {}
			for k, v in i.staff do table.insert(staff, k .. v) end
			table.sort(staff)
			print(string.format("| %d min | %d | ¥%s life, herd %d/%d, tier %d, RH %d, staff %s | %s | %s | %s | %s | %d/%d | %d / %d | %s | %s | %d/%d | %.2f | %.2f |",
				S.minute, s, y(i.earnedLife), i.herd, i.cap, i.tier, i.ranchHouse, if #staff > 0 then table.concat(staff, " ") else "none",
				y(a.organicPerHour), y(a.earnedPerHour), y(b.organicPerHour), y(b.net), b.herdAfter, b.capAfter, b.bought, declined(b),
				y(c.organicPerHour), y(c.net), c.herdAfter, c.capAfter, b.organicPerHour / math.max(1, a.organicPerHour), c.organicPerHour / math.max(1, a.organicPerHour)))
		end
	end
end
print("")
print("Second yardstick: the ranch's attentive organic rate in the 10 played minutes BEFORE the stage (prefix series), per hour")
print("| stage | seed | attentive rate at stage /h | b org/h | b / rate | bNP org/h | bNP / rate |")
print("|---|---|---|---|---|---|---|")
for si = 1, 3 do
	for s = 1, 3 do
		local r = B[s]
		local S = r and r.stages[si]
		if S and S.branches.b then
			local at, before = nil, nil
			for _, p in r.prefix.series do
				if p.played <= S.minute * 60 then at = p end
				if p.played <= S.minute * 60 - 600 then before = p end
			end
			local rate = if at and before and at.played > before.played then (at.organic - before.organic) / ((at.played - before.played) / 3600) else 0
			local b, bn = S.branches.b, S.branches.bNP
			print(string.format("| %d min | %d | %s | %s | %.2f | %s | %.2f |", S.minute, s, y(rate), y(b.organicPerHour), b.organicPerHour / math.max(1, rate), y(bn.organicPerHour), bn.organicPerHour / math.max(1, rate)))
		end
	end
end
print("")
print("Butchery auto-queue off before leaving (NP):")
print("| stage | seed | bNP org/h | bNP net | bNP pens | refills bought / declined | cNP org/h | cNP net | cNP pens | bNP/a | b sold / processed | bNP sold / processed |")
print("|---|---|---|---|---|---|---|---|---|---|---|---|")
for si = 1, 3 do
	for s = 1, 3 do
		local S = B[s] and B[s].stages[si]
		if S and S.branches.a then
			local a, b, bn, cn = S.branches.a, S.branches.b, S.branches.bNP, S.branches.cNP
			print(string.format("| %d min | %d | %s | %s | %d/%d | %d / %d | %s | %s | %d/%d | %.2f | %d / %d | %d / %d |", S.minute, s, y(bn.organicPerHour), y(bn.net), bn.herdAfter, bn.capAfter,
				bn.bought, declined(bn), y(cn.organicPerHour), y(cn.net), cn.herdAfter, cn.capAfter, bn.organicPerHour / math.max(1, a.organicPerHour), b.sold, b.processed, bn.sold, bn.processed))
		end
	end
end
print("")
print("Grades sold or processed (top 3):")
for si = 1, 3 do
	for s = 1, 3 do
		local S = B[s] and B[s].stages[si]
		if S and S.branches.a then
			print(string.format("- %d min seed %d: a: %s | b: %s | bNP: %s | c: %s", S.minute, s, topGrades(S.branches.a.grades), topGrades(S.branches.b.grades), topGrades(S.branches.bNP.grades), topGrades(S.branches.c.grades)))
		end
	end
end

-- price per animal, same stars and grade, online (a) vs offline (b, bNP)
print("")
print("Auction price per animal, same stars and grade: online (branch a) vs offline (b + bNP, catch-up events)")
print("| stage | stars-grade | n on | avg on | sat on | index on | n off | avg off | sat off | index off | off/on |")
print("|---|---|---|---|---|---|---|---|---|---|---|")
for si = 1, 3 do
	local agg = {}
	local minute = nil
	for s = 1, 3 do
		local S = B[s] and B[s].stages[si]
		if S and S.branches.a then
			minute = S.minute
			for _, bn in { "a", "b", "bNP" } do
				for k, e in S.branches[bn].sales or {} do
					local stars, label, where = string.match(k, "^(%d+)|([^|]+)|(%a+)$")
					local key = stars .. "-" .. label
					agg[key] = agg[key] or { on = { n = 0, total = 0, sat = 0, idx = 0 }, off = { n = 0, total = 0, sat = 0, idx = 0 } }
					local t = if where == "off" then agg[key].off else agg[key].on
					if (bn == "a") == (where == "on") then
						t.n += e.n; t.total += e.total; t.sat += e.sat; t.idx += e.idx
					end
				end
			end
		end
	end
	local keys = {}
	for k, e in agg do
		if e.on.n >= 3 and e.off.n >= 3 then table.insert(keys, k) end
	end
	table.sort(keys)
	for _, k in keys do
		local on, off = agg[k].on, agg[k].off
		print(string.format("| %s min | %s | %d | %s | %.3f | %.3f | %d | %s | %.3f | %.3f | %.2f |", tostring(minute), k, on.n, y(on.total / on.n), on.sat / on.n, on.idx / on.n,
			off.n, y(off.total / off.n), off.sat / off.n, off.idx / off.n, (off.total / off.n) / (on.total / on.n)))
	end
end

-- Part C --------------------------------------------------------------------------------------------
print("")
print("## Part C: what a gap pays (organic yen of the whole gap; simulated minutes in brackets)")
local cols = { "b", "g8", "plus2", "plus8", "rh0_2", "rh8_2", "rh0_8", "rh8_8" }
for _, sfx in { "", "NP" } do
	print("")
	print("Variant " .. (if sfx == "" then "default (butchery auto-queue as the bot left it)" else "NP (butchery auto-queue off)"))
	local hdr = "| stage | seed | RH lv | " .. table.concat(cols, " | ") .. " |"
	print(hdr)
	print("|---|---|---|" .. string.rep("---|", #cols))
	for si = 1, 3 do
		for s = 1, 3 do
			local S = B[s] and B[s].stages[si]
			if S then
				local cells = {}
				for _, c in cols do
					local name = if c == "b" then "b" .. sfx else c .. sfx
					local m = S.branches[name]
					table.insert(cells, if m then string.format("%s (%dm)", y(m.organic), (m.simulated or 0) // 60) else "-")
				end
				print(string.format("| %d min | %d | %d | %s |", S.minute, s, S.info.ranchHouse, table.concat(cells, " | ")))
			end
		end
	end
end

-- Part D --------------------------------------------------------------------------------------------
print("")
print("## Part D: care staff and pens occupied after a 2 h gap")
print("| stage | seed | variant | groomers before gap | auto.care | pens after | finished waiting | sold | refills bought / declined | org | net | grades |")
print("|---|---|---|---|---|---|---|---|---|---|---|---|")
for si = 1, 3 do
	for s = 1, 3 do
		local S = B[s] and B[s].stages[si]
		if S then
			for _, v in { "grN", "grF", "grF4", "grNNP", "grFNP", "grF4NP" } do
				local m = S.branches[v]
				if m then
					print(string.format("| %d min | %d | %s | %s | %.2f | %d/%d | %d | %d | %d / %d | %s | %s | %s |", S.minute, s, v, tostring(m.groomersBefore), m.autoCareBefore or 0,
						m.herdAfter, m.capAfter, m.finishedAfter or 0, m.sold, m.bought, declined(m), y(m.organic), y(m.net), topGrades(m.grades)))
				end
			end
		end
	end
end

-- sanity: prefix event log ---------------------------------------------------------------------------
print("")
print("## Attentive prefix sanity (m3_optimizer)")
for s = 1, 3 do
	local r = B[s]
	if r then
		local p = r.prefix
		local tut = {}
		for i, t in p.tut do
			if i <= 12 then table.insert(tut, string.format("%s@%ds", string.sub(t.id, 5), t.played)) end
		end
		local pens = {}
		for _, e in p.pensAt do table.insert(pens, string.format("L%d@%dm", e.level, e.played // 60)) end
		local rej = {}
		for k, n in p.rejected or {} do table.insert(rej, k .. " x" .. n) end
		print(string.format("- seed %d: first sale %s at %ds (%s); calves bought %d; facility upgrades %d; errors %s", s, p.firstSale and y(p.firstSale.total) or "-",
			p.firstSale and p.firstSale.played or -1, p.firstSale and p.firstSale.label or "-", p.calvesBought, p.facUps, tostring(p.errors)))
		print("  tutorial: " .. table.concat(tut, " "))
		print("  pens: " .. table.concat(pens, " "))
		print("  rejected: " .. table.concat(rej, "; "))
	end
end
