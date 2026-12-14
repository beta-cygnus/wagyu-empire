--!nonstrict
-- M3 Parts B, C, D: controlled offline experiment.
-- node tools/luau-node/run.mjs --co design/balance/g/m3/partB.luau <seed> <out.json> [stageMinutes=20,60,210] [branchSeconds=7200]
--
-- One attentive run (m3_optimizer, 1 s steps, the BH harness rules: client commands, rate bucket 30 / +12 per s)
-- is played to each stage; the ranch is deep-copied there (state + bot memory) and the SAME ranch is then run
-- several ways. Sim instance, config and seed are the production ones (Sim.new + Config aggregator).
--   a        played attentively for branchSeconds (optimizer continues, Legacy disabled)
--   b        away branchSeconds, defaults (offlineSell on, offlineRestock on)       [sim:touch + sim:catchUp]
--   c        away, Market.SetPolicy { offlineRestock = false }
--   bNP      away, Processing.SetAuto { enabled = false } (butchery auto-queue off; matters once a Butcher is hired)
--   Part C   g8 (8 h away), plus2 / plus8 (offline_plus pass granted), rh0 / rh8 x 2 h / 8 h (Ranch House level set)
--            each also with NP (auto-queue off)
--   Part D   grN (all Groomers dismissed), grF (Groomers hired to the current cap and trained to max),
--            grF4 (Bunkhouse raised to 10 so 4 Groomers fit, all trained to max); each also NP.
-- The hire/train cost in grF / grF4 is given and the wallet is put back to its prior value (no free yen).
local process = require("@lune/process")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local Sim = require("../../../../src/shared/Core/Sim")
local ConfigAgg = require("../../../../src/shared/Config/Config")
local Mods = require("../../../../src/shared/Core/Mods")
local Opt = require("./m3_optimizer")

local seed = tonumber(process.args[1]) or 1
local outPath = process.args[2]
local stages = {}
for m in string.gmatch(process.args[3] or "20,60,210", "[^,]+") do
	table.insert(stages, tonumber(m))
end
local BRANCH = tonumber(process.args[4] or "7200") or 7200
local START = 1_700_000_000
local wall0 = os.clock()

local sim = Sim.new({ config = ConfigAgg })

local function deepCopy(v, memo)
	if type(v) ~= "table" then
		return v
	end
	if memo[v] then
		return memo[v]
	end
	local t = {}
	memo[v] = t
	for k, x in v do
		t[deepCopy(k, memo)] = deepCopy(x, memo)
	end
	return t
end

-- recorder ------------------------------------------------------------------------------------------
local function newRec()
	return { sales = {}, processed = 0, restockBought = 0, calfBought = 0, restockFlagged = 0, events = 0, rejected = {}, errors = 0, errSample = {} }
end

local function onEvents(R, evs)
	for _, ev in evs do
		R.rec.events += 1
		local n, p = ev.name, ev.payload or {}
		if n == "Market.CowSold" then
			local stars = p.cow and p.cow.stars or 0
			local label = p.grade and p.grade.label or "?"
			local key = tostring(stars) .. "|" .. label .. "|" .. (if p.offline then "off" else "on")
			local a = R.rec.sales[key]
			if a == nil then
				a = { n = 0, total = 0, sat = 0, idx = 0, kg = 0 }
				R.rec.sales[key] = a
			end
			a.n += 1
			a.total += p.total or 0
			a.sat += p.saturation or 1
			a.idx += p.index or 1
			a.kg += (p.grade and p.grade.carcassKg) or 0
			if p.restock then
				R.rec.restockFlagged += 1
			end
		elseif n == "Processing.CowProcessed" then
			R.rec.processed += 1
		elseif n == "Herd.CalfBought" then
			if p.restock then
				R.rec.restockBought += 1
			else
				R.rec.calfBought += 1
			end
		end
		if R.log then
			R.log(ev)
		end
		if R.pending then
			table.insert(R.pending, ev)
			if #R.pending > 400 then
				table.remove(R.pending, 1)
			end
		end
	end
end

local function errs(R)
	for _, e in sim:takeErrors(R.state) do
		R.rec.errors += 1
		if #R.rec.errSample < 5 then
			table.insert(R.rec.errSample, e)
		end
	end
end

local function newRun(state, now, mem)
	return { state = state, now = now, mem = mem, bucket = 30, pending = {}, rec = newRec() }
end

-- online play (same loop as tools/balance/Harness.luau)
local function play(R, seconds, policy, onTick)
	local endAt = R.now + seconds
	local thinkIn = 0
	while R.now < endAt do
		R.now += 1
		sim:step(R.state, 1, R.now)
		errs(R)
		onEvents(R, sim:drainEvents(R.state))
		R.bucket = math.min(30, R.bucket + 12)
		thinkIn -= 1
		if thinkIn <= 0 then
			thinkIn = policy.thinkEvery or 1
			local v = {
				state = R.state,
				derived = R.state.derived,
				config = ConfigAgg,
				now = R.now,
				t = R.now - START,
				played = R.state.stats.playtime or 0,
				events = R.pending,
				sessionLeft = math.huge,
			}
			R.pending = {}
			for _, c in policy.decide(v, R.mem) or {} do
				if R.bucket >= 1 then
					R.bucket -= 1
					local ok, res = sim:command(R.state, c.name, c.args, R.now, { server = false })
					if not ok then
						local k = c.name .. ":" .. tostring(res)
						R.rec.rejected[k] = (R.rec.rejected[k] or 0) + 1
					end
					errs(R)
					onEvents(R, sim:drainEvents(R.state))
				end
			end
		end
		if onTick then
			onTick(R)
		end
	end
end

-- measurement ---------------------------------------------------------------------------------------
local function herdInfo(st)
	local n, fin, stars = 0, 0, { 0, 0, 0, 0, 0 }
	for _, c in (st.herd and st.herd.cows) or {} do
		n += 1
		if c.stage == "finished" then
			fin += 1
		end
		local s = math.clamp(c.stars or 1, 1, 5)
		stars[s] += 1
	end
	return n, fin, stars
end

local function staffOf(st)
	local out = {}
	for id, r in (st.staff and st.staff.roles) or {} do
		if r.count > 0 then
			out[id] = string.format("x%dL%d", r.count, r.level)
		end
	end
	return out
end

local function capture(st)
	local n, fin, stars = herdInfo(st)
	local lv = (st.facilities and st.facilities.levels) or {}
	return {
		stats = table.clone(st.stats),
		wallet = st.wallet.yen,
		herd = n,
		finished = fin,
		stars = stars,
		cap = st.derived.herd and st.derived.herd.capacity or 0,
		tier = st.reputation and st.reputation.tier or 1,
		pens = lv.pens or 0,
		ranchHouse = lv.ranch_house or 0,
		bunkhouse = lv.bunkhouse or 0,
		butchery = lv.butchery or 0,
		staff = staffOf(st),
		staffIdle = st.staff and st.staff.idle or false,
		autoProcess = st.processing and st.processing.auto and st.processing.auto.enabled or false,
		modAutoProcess = Mods.get(st, "auto.process", 0),
		modAutoSell = Mods.get(st, "auto.sell", 0),
		modAutoCare = Mods.get(st, "auto.care", 0),
		offCap = Mods.get(st, "offline.capSeconds", 7200),
		offEff = Mods.get(st, "offline.efficiency", 0.5),
		wagePerMin = st.derived.staff and st.derived.staff.wagePerMin or 0,
		feedPerMin = st.derived.herd and st.derived.herd.feedCostPerMin or 0,
		played = st.stats.playtime or 0,
		invKg = st.derived.inventory and st.derived.inventory.lotsKg or 0,
	}
end

local function organic(stats)
	return (stats["sales.auction.yen"] or 0) + (stats["sales.cuts.yen"] or 0) + (stats["sales.contracts.yen"] or 0) + (stats["sales.retail.yen"] or 0)
end

local function measure(before, after, rec, seconds, extra)
	local hours = seconds / 3600
	local d = {}
	for k, v in after.stats do
		local dv = v - (before.stats[k] or 0)
		if dv ~= 0 then
			d[k] = dv
		end
	end
	local grades = {}
	for k, v in d do
		if string.sub(k, 1, 12) == "cows.graded." then
			grades[string.sub(k, 13)] = v
		end
	end
	local org = organic(after.stats) - organic(before.stats)
	local m = {
		hours = hours,
		earned = d["yen.earned"] or 0,
		earnedPerHour = (d["yen.earned"] or 0) / hours,
		organic = org,
		organicPerHour = org / hours,
		walletBefore = before.wallet,
		walletAfter = after.wallet,
		net = after.wallet - before.wallet,
		spent = d["yen.spent"] or 0,
		feed = d["feed.yen"] or 0,
		sold = d["cows.sold"] or 0,
		processed = d["cows.processed"] or 0,
		bought = d["cows.bought"] or 0,
		finished = d["cows.finished"] or 0,
		auctionYen = d["sales.auction.yen"] or 0,
		cutsYen = d["sales.cuts.yen"] or 0,
		herdBefore = before.herd,
		capBefore = before.cap,
		herdAfter = after.herd,
		capAfter = after.cap,
		finishedAfter = after.finished,
		starsAfter = after.stars,
		grades = grades,
		refillsBought = rec.restockBought,
		refillsFlagged = rec.restockFlagged,
		sales = rec.sales,
		eventsSeen = rec.events,
		errors = rec.errors,
		errSample = rec.errSample,
		rejected = rec.rejected,
		staffAfter = after.staff,
		staffIdleAfter = after.staffIdle,
		invKgAfter = after.invKg,
	}
	for k, v in extra or {} do
		m[k] = v
	end
	return m
end

-- branches ------------------------------------------------------------------------------------------
local function attentive(snap)
	local st = deepCopy(snap.state, {})
	local mem = deepCopy(snap.mem, {})
	mem.noPrestige = true
	local R = newRun(st, snap.now, mem)
	local before = capture(st)
	local w = os.clock()
	play(R, BRANCH, Opt)
	local after = capture(st)
	return measure(before, after, R.rec, BRANCH, { wall = os.clock() - w })
end

local function giveAndRestore(st, now, fn)
	local w = st.wallet.yen
	sim:mutate(st, now, function(s)
		s.wallet.yen += 1e13
	end)
	fn()
	sim:mutate(st, now, function(s)
		s.wallet.yen = w
	end)
end

-- opts: { seconds, restockOff, np, pass, rh, groomers = "none"|"full"|"full4" }
local function away(snap, opts)
	local st = deepCopy(snap.state, {})
	local now = snap.now
	local R = newRun(st, now, nil)
	local setup = {}
	if opts.restockOff then
		local ok, res = sim:command(st, "Market.SetPolicy", { offlineRestock = false }, now)
		setup.restockOff = ok or tostring(res)
	end
	if opts.np then
		local ok, res = sim:command(st, "Processing.SetAuto", { enabled = false }, now)
		setup.np = ok or tostring(res)
	end
	if opts.pass then
		local ok, res = sim:command(st, "Monetization.GrantPass", { passId = opts.pass, source = "grant" }, now, { server = true })
		setup.pass = ok or tostring(res)
	end
	if opts.rh then
		sim:mutate(st, now, function(s)
			s.facilities.levels.ranch_house = opts.rh
			Mods.invalidate(s)
		end)
	end
	if opts.groomers == "none" then
		local n = (st.staff.roles.groomer and st.staff.roles.groomer.count) or 0
		for _ = 1, n do
			sim:command(st, "Staff.Dismiss", { roleId = "groomer" }, now)
		end
	elseif opts.groomers == "full" or opts.groomers == "full4" then
		giveAndRestore(st, now, function()
			if opts.groomers == "full4" then
				sim:mutate(st, now, function(s)
					if (s.facilities.levels.bunkhouse or 0) < 10 then
						s.facilities.levels.bunkhouse = 10
					end
					Mods.invalidate(s)
				end)
			end
			for _ = 1, 8 do
				if not sim:command(st, "Staff.Hire", { roleId = "groomer" }, now) then
					break
				end
			end
			for _ = 1, 8 do
				if not sim:command(st, "Staff.Train", { roleId = "groomer" }, now) then
					break
				end
			end
		end)
	end
	sim:drainEvents(st)
	sim:takeErrors(st)
	local before = capture(st)
	sim:touch(st, now)
	local summary = sim:catchUp(st, now + opts.seconds)
	errs(R)
	local evs = sim:drainEvents(st)
	onEvents(R, evs)
	local after = capture(st)
	return measure(before, after, R.rec, opts.seconds, {
		setup = setup,
		simulated = summary and summary.simulatedSeconds or 0,
		capSeconds = summary and summary.capSeconds or 0,
		efficiency = summary and summary.efficiency or 0,
		capped = summary and summary.capped or false,
		eventsDrained = #evs,
		eventsTruncated = #evs >= 512,
		groomersBefore = before.staff.groomer or "none",
		autoCareBefore = before.modAutoCare,
		ranchHouse = before.ranchHouse,
		offCapBefore = before.offCap,
		offEffBefore = before.offEff,
	})
end

-- prefix (attentive run to each stage) ---------------------------------------------------------------
local state = sim:createState(START, seed)
local mem = { waiting = "" }
Opt.init(mem, seed)
mem.noPrestige = true
local R0 = newRun(state, START, mem)
local prefix = { series = {}, tut = {}, pensAt = {}, facUps = 0, calvesBought = 0, firstSale = nil, rejected = nil }
R0.log = function(ev)
	local n, p = ev.name, ev.payload or {}
	local played = state.stats.playtime or 0
	if n == "Quests.Completed" and type(p.questId) == "string" and string.sub(p.questId, 1, 4) == "tut." then
		table.insert(prefix.tut, { id = p.questId, played = math.floor(played) })
	elseif n == "Facilities.Upgraded" then
		prefix.facUps += 1
		if p.facilityId == "pens" then
			table.insert(prefix.pensAt, { level = p.level, played = math.floor(played) })
		end
	elseif n == "Herd.CalfBought" then
		prefix.calvesBought += 1
	elseif n == "Market.CowSold" and prefix.firstSale == nil then
		prefix.firstSale = { played = math.floor(played), total = p.total, label = p.grade and p.grade.label }
	end
end
local nextSample = 0
local function sampler(R)
	local played = R.state.stats.playtime or 0
	if played >= nextSample then
		nextSample += 60
		local n = herdInfo(R.state)
		table.insert(prefix.series, {
			played = math.floor(played),
			earned = R.state.stats["yen.earned"] or 0,
			organic = organic(R.state.stats),
			herd = n,
			cap = R.state.derived.herd and R.state.derived.herd.capacity or 0,
			fac = R.state.runStats["facilities.levels"] or 0,
			tier = R.state.reputation and R.state.reputation.tier or 1,
		})
	end
end

local result = { seed = seed, branchSeconds = BRANCH, stages = {}, prefix = prefix }
local function save()
	result.wall = os.clock() - wall0
	fs.writeFile(outPath, serde.encode("json", result, false))
end

local function y(n)
	local a = math.abs(n)
	if a >= 1e9 then return string.format("%.2fB", n / 1e9) end
	if a >= 1e6 then return string.format("%.2fM", n / 1e6) end
	if a >= 1e3 then return string.format("%.1fk", n / 1e3) end
	return tostring(math.floor(n + 0.5))
end

for _, stageMin in stages do
	local need = stageMin * 60 - (state.stats.playtime or 0)
	if need > 0 then
		play(R0, need, Opt, sampler)
	end
	prefix.rejected = R0.rec.rejected
	prefix.errors = R0.rec.errors
	local snap = { state = deepCopy(state, {}), mem = deepCopy(mem, {}), now = R0.now }
	local info = capture(snap.state)
	info.stats = nil
	info.earnedLife = snap.state.stats["yen.earned"] or 0
	info.organicLife = organic(snap.state.stats)
	info.facLevels = snap.state.runStats["facilities.levels"] or 0
	info.levels = table.clone(snap.state.facilities.levels)
	local S = { minute = stageMin, info = info, branches = {} }
	table.insert(result.stages, S)
	print(string.format("STAGE seed=%d min=%d wallet=%s earned=%s herd=%d/%d tier=%d pens=%d rh=%d bunk=%d butchery=%d staff=%s autoProc=%.0f wall=%.0fs",
		seed, stageMin, y(info.wallet), y(info.earnedLife), info.herd, info.cap, info.tier, info.pens, info.ranchHouse, info.bunkhouse, info.butchery,
		serde.encode("json", info.staff, false), info.modAutoProcess, os.clock() - wall0))
	local B = S.branches
	local H2, H8 = 7200, 28800
	B.b = away(snap, { seconds = BRANCH })
	B.c = away(snap, { seconds = BRANCH, restockOff = true })
	B.bNP = away(snap, { seconds = BRANCH, np = true })
	B.cNP = away(snap, { seconds = BRANCH, np = true, restockOff = true })
	for _, np in { false, true } do
		local sfx = if np then "NP" else ""
		B["g8" .. sfx] = away(snap, { seconds = H8, np = np })
		B["plus2" .. sfx] = away(snap, { seconds = H2, np = np, pass = "offline_plus" })
		B["plus8" .. sfx] = away(snap, { seconds = H8, np = np, pass = "offline_plus" })
		B["rh0_2" .. sfx] = away(snap, { seconds = H2, np = np, rh = 0 })
		B["rh8_2" .. sfx] = away(snap, { seconds = H2, np = np, rh = 8 })
		B["rh0_8" .. sfx] = away(snap, { seconds = H8, np = np, rh = 0 })
		B["rh8_8" .. sfx] = away(snap, { seconds = H8, np = np, rh = 8 })
		B["grN" .. sfx] = away(snap, { seconds = H2, np = np, groomers = "none" })
		B["grF" .. sfx] = away(snap, { seconds = H2, np = np, groomers = "full" })
		B["grF4" .. sfx] = away(snap, { seconds = H2, np = np, groomers = "full4" })
	end
	save()
	B.a = attentive(snap)
	save()
	local a, b, c, bn = B.a, B.b, B.c, B.bNP
	print(string.format("  a org/h=%s earned/h=%s | b org/h=%s net=%s pens=%d/%d refills=%d flagged=%d sold=%d proc=%d | c org/h=%s net=%s pens=%d/%d | bNP org/h=%s net=%s pens=%d/%d refills=%d sold=%d | b/a=%.2f bNP/a=%.2f",
		y(a.organicPerHour), y(a.earnedPerHour), y(b.organicPerHour), y(b.net), b.herdAfter, b.capAfter, b.refillsBought, b.refillsFlagged, b.sold, b.processed,
		y(c.organicPerHour), y(c.net), c.herdAfter, c.capAfter, y(bn.organicPerHour), y(bn.net), bn.herdAfter, bn.capAfter, bn.refillsBought, bn.sold,
		b.organicPerHour / math.max(1, a.organicPerHour), bn.organicPerHour / math.max(1, a.organicPerHour)))
end
-- also keep the attentive curve going to the last stage for Part A's "first N minutes" mapping
save()
print(string.format("DONE seed=%d wall=%.0fs errors=%d", seed, os.clock() - wall0, R0.rec.errors))
