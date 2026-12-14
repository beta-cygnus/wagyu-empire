--!nonstrict
-- M2 runner: the round-G newcomer (nc_g.luau) under tools/balance/Harness with per-second telemetry.
-- node tools/luau-node/run.mjs --co design/balance/g/m2/run_m2.luau <seed> <hours> <out.json> [ackDelay]
-- The policy is wrapped with thinkEvery = 1: every online second the wrapper records what the player could do
-- (telemetry), and every third second it calls nc_g.decide with the events of the last three seconds, so the
-- bot acts exactly as often as the original newcomer (thinkEvery = 3). Output = the Harness run + field m2:
--   tel: one record per online second; steps: tutorial step current / completed / claimed; ev: event log;
--   sess: snapshots at every leave / join (runStats, herd, wallet).
local process = require("@lune/process")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local Harness = require("../../../../tools/balance/Harness")
local base = require("./nc_g")

local a = process.args
local seed = tonumber(a[1]) or 1
local hours = tonumber(a[2]) or 1
local outPath = a[3] or ("design/balance/g/m2/runs/nc-" .. tostring(seed) .. ".json")
if a[4] then
	base.ACK_DELAY = tonumber(a[4]) or base.ACK_DELAY
end

local M = { tel = {}, steps = {}, stepOrder = {}, ev = {}, sess = {}, ackDelay = base.ACK_DELAY }

local function r1(x)
	return math.floor((x or 0) + 0.5)
end

local function finishedCows(st)
	local n = 0
	for _, c in st.herd.cows do
		if c.stage == "finished" and c.lock == nil then
			n += 1
		end
	end
	return n
end

local function calfAffordable(v)
	local d = v.derived
	local h = d.herd
	if h == nil or h.free <= 0 then
		return false
	end
	if h.starterFree and h.count == 0 then
		return true
	end
	for id, e in h.offers or {} do
		if (e.price or math.huge) <= v.state.wallet.yen then
			return true
		end
	end
	return false
end

local function facCan(d, id)
	local f = d.facilities
	local e = f and f.byId and f.byId[id]
	return f ~= nil and f.unlocked and e ~= nil and e.canUpgrade == true
end

local function sideReady(d)
	for id, e in (d.quests and d.quests.lines) or {} do
		if id ~= "tutorial" and e.ready then
			return true
		end
	end
	return false
end

local FAC_STEP = {
	["tut.first_upgrade"] = "pens", ["tut.more_pens"] = "pens", ["tut.butchery"] = "butchery",
	["tut.sales_office"] = "sales_office", ["tut.bunkhouse"] = "bunkhouse", ["tut.genetics_lab"] = "genetics_lab",
	["tut.research_institute"] = "research_institute", ["tut.farm_shop"] = "farm_shop",
}

-- Can a player action advance the current tutorial step right now?  (kind, possible)
local function stepAction(v, tut)
	local d, st = v.derived, v.state
	local q = tut.questId
	if tut.ready then
		return "claim", true
	end
	if tut.ack then
		return "ack", true
	end
	if q == "tut.first_calf" or q == "tut.second_calf" then
		return "buy calf", calfAffordable(v)
	elseif q == "tut.first_care" or q == "tut.care_effect" then
		return "care", (d.herd and (d.herd.careReady or 0) > 0) == true
	elseif q == "tut.better_feed" then
		return "set feed", (d.herd and d.herd.count > 0) == true
	elseif q == "tut.first_sale" or q == "tut.second_sale" or q == "tut.five_sold" then
		return "sell", finishedCows(st) > 0
	elseif FAC_STEP[q] then
		return "build " .. FAC_STEP[q], facCan(d, FAC_STEP[q])
	elseif q == "tut.quest_board" then
		return "claim side quest", sideReady(d)
	elseif q == "tut.daily_gift" then
		return "claim login gift", (d.daily and d.daily.canClaim) == true
	elseif q == "tut.first_process" then
		return "send to butchery", (d.processing and d.processing.unlocked and finishedCows(st) > 0) == true
	elseif q == "tut.sell_cuts" then
		return "sell cuts", (d.inventory and (d.inventory.lotsKg or 0) > 0) == true
	elseif q == "tut.first_hire" then
		for _, s in (d.staff and d.staff.byId) or {} do
			if s.canHire then
				return "hire", true
			end
		end
		return "hire", false
	end
	return "wait", false
end

local function stepDetail(v, tut)
	local d = v.derived
	local kind, ok = stepAction(v, tut)
	local rec = { t = v.t, p = r1(v.played), yen = r1(v.state.wallet.yen), kind = kind, possible = ok,
		finished = v.state.runStats["cows.finished"] or 0, sold = v.state.runStats["cows.sold"] or 0 }
	local fid = FAC_STEP[tut.questId]
	if fid and d.facilities and d.facilities.byId and d.facilities.byId[fid] then
		local f = d.facilities.byId[fid]
		rec.fac = { unlocked = d.facilities.unlocked, level = f.level, nextCost = f.nextCost, reqMet = f.requirementsMet,
			afford = f.canAfford, missing = f.missing }
	end
	return rec
end

local tracked = { ["Rewards.Granted"] = true, ["Unlocks.Granted"] = true, ["Market.CowSold"] = true,
	["Herd.CalfBought"] = true, ["Facilities.Upgraded"] = true, ["Quests.Completed"] = true, ["Quests.Claimed"] = true,
	["Herd.CowFinished"] = true, ["Processing.CowProcessed"] = true, ["Staff.Hired"] = true }

local W = {}
W.name = "newcomer_g"
W.schedule = base.schedule
W.thinkEvery = 1

function W.init(mem, s)
	base.init(mem, s)
	mem.k = 0
	mem.evbuf = {}
	mem.session = 1
	mem.offTag = false
end

function W.onSession(v, mem, starting)
	local st = v.state
	local rs = {}
	for k, x in st.runStats do
		if type(x) == "number" then
			rs[k] = x
		end
	end
	local stages = {}
	local stars = { 0, 0, 0, 0, 0 }
	for _, c in st.herd.cows do
		stages[c.stage] = (stages[c.stage] or 0) + 1
		local sIdx = math.clamp(c.stars or 1, 1, 5)
		stars[sIdx] += 1
	end
	stages.stars = stars
	local staffN = 0
	for _, role in (st.staff and st.staff.roles) or {} do
		staffN += role.count or 0
	end
	stages.staff = staffN
	local d = v.derived
	local pol = st.market and st.market.policy
	table.insert(M.sess, {
		starting = starting, t = v.t, p = r1(v.played), yen = r1(st.wallet.yen), earnedLife = st.stats["yen.earned"] or 0,
		herd = d.herd and d.herd.count, cap = d.herd and d.herd.capacity, finishedNow = finishedCows(st), stages = stages,
		runStats = rs, policy = pol and { offlineSell = pol.offlineSell, offlineRestock = pol.offlineRestock, enabled = pol.enabled } or nil,
		tutorial = d.quests and d.quests.tutorial and d.quests.tutorial.questId,
	})
	if starting and v.t > 0 then
		mem.session += 1
		mem.offTag = true
	end
	mem.k = 0
	base.onSession(v, mem, starting)
end

function W.decide(v, mem)
	local d, st = v.derived, v.state
	local off = mem.offTag
	mem.offTag = false
	for _, ev in v.events do
		table.insert(mem.evbuf, ev)
		if tracked[ev.name] then
			local p = ev.payload or {}
			local e = { t = v.t, p = r1(v.played), n = ev.name, s = mem.session, off = off or nil }
			if ev.name == "Rewards.Granted" then
				e.reason = tostring(p.reason)
				e.yen = tonumber(p.yen) or 0
				e.rep = tonumber(p.rep) or 0
			elseif ev.name == "Unlocks.Granted" then
				e.flag = tostring(p.flag)
			elseif ev.name == "Market.CowSold" then
				e.total = p.total
				e.label = p.grade and p.grade.label
				e.stars = p.cow and p.cow.stars
			elseif ev.name == "Processing.CowProcessed" then
				e.total = p.value
				e.label = p.grade and p.grade.label
			elseif ev.name == "Herd.CalfBought" then
				e.price = p.price
				e.stars = p.stars
			elseif ev.name == "Facilities.Upgraded" then
				e.id = p.facilityId
				e.level = p.level
				e.cost = p.cost
			elseif ev.name == "Quests.Completed" or ev.name == "Quests.Claimed" then
				e.q = p.questId
				e.yen = p.yen
				if type(p.questId) == "string" and string.sub(p.questId, 1, 4) == "tut." then
					local rec = M.steps[p.questId]
					if rec then
						if ev.name == "Quests.Completed" and rec.done == nil then
							rec.done = { t = v.t, p = r1(v.played) }
						elseif ev.name == "Quests.Claimed" and rec.claimed == nil then
							rec.claimed = { t = v.t, p = r1(v.played) }
							if rec.done == nil then
								rec.done = { t = v.t, p = r1(v.played), byClaim = true }
							end
						end
					end
				end
			elseif ev.name == "Staff.Hired" then
				e.id = p.roleId
			end
			-- offline-tagged events are kept only as counts (the Harness keeps at most 400 of them)
			if not off or ev.name ~= "Herd.CowFinished" then
				table.insert(M.ev, e)
			end
		end
	end

	-- telemetry -------------------------------------------------------------------------------------
	local q = d.quests
	local tut = q and q.tutorial
	if tut and M.steps[tut.questId] == nil then
		M.steps[tut.questId] = { current = stepDetail(v, tut) }
		table.insert(M.stepOrder, tut.questId)
	end
	local offered = (q and q.offers and q.offers.offered) or {}
	local heldN = (q and q.offers and q.offers.held and #q.offers.held) or 0
	local coll = 0
	for _, m in (d.collection and d.collection.milestones) or {} do
		if m.ready and not m.claimed then
			coll += 1
		end
	end
	local fu = {}
	if d.facilities and d.facilities.unlocked then
		for _, id in d.facilities.order or {} do
			if d.facilities.byId[id].canUpgrade then
				table.insert(fu, id)
			end
		end
	end
	local kind, A = "none", false
	if tut then
		kind, A = stepAction(v, tut)
	end
	local fin = finishedCows(st)
	local calfAff = calfAffordable(v)
	local B = A or #offered > 0 or coll > 0 or calfAff or #fu > 0 or fin > 0
	local care = (d.herd and d.herd.careReady) or 0
	local C = B or care > 0
	table.insert(M.tel, {
		t = v.t, p = r1(v.played), s = mem.session, yen = r1(st.wallet.yen), ema = r1(st.wallet.incomeEma),
		tq = tut and tut.questId or "", tr = tut and tut.ready or false, th = tut and tut.held or false,
		k = kind, A = A, B = B, C = C,
		off = #offered, offk = table.concat(offered, ","), held = heldN, coll = coll,
		dl = q and q.daily and q.daily.locked or false,
		herd = d.herd and d.herd.count or 0, cap = d.herd and d.herd.capacity or 0, fin = fin, care = care, calf = calfAff,
		fu = table.concat(fu, ","), funl = d.facilities and d.facilities.unlocked or false,
	})

	-- act every third second, like the original newcomer ----------------------------------------
	mem.k += 1
	if (mem.k - 1) % 3 ~= 0 then
		return {}
	end
	local v2 = table.clone(v)
	v2.events = mem.evbuf
	mem.evbuf = {}
	return base.decide(v2, mem)
end

local run = Harness.run({ policy = W, seed = seed, hours = hours })
run.m2 = M
local dir = string.match(outPath, "^(.*)/[^/]+$")
if dir and not fs.isDir(dir) then
	fs.writeDir(dir)
end
fs.writeFile(outPath, serde.encode("json", run, false))
local f = run.final
local rej = 0
for _, n in run.rejected do
	rej += n
end
print(string.format("RUN m2 seed=%d hours=%.2f played=%dm wall=%.1fs earned=%.0f herd=%d/%d errors=%d rejected=%d ack=%s",
	seed, hours, f.played // 60, f.wall, f.earnedLife, f.herd, f.cap, run.errorCount, rej, tostring(base.ACK_DELAY)))
