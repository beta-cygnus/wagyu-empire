--!nonstrict
-- M1 (round H measurement): the attentive player = tools/balance/policies/optimizer.luau, copied here with ONE
-- behaviour change and passive tracking. Runs seeds one after another in this single process.
--   node tools/luau-node/run.mjs --co design/balance/g/m1/run_m1.luau <minHours> <maxHours> <seeds "1,2,3"> [tag]
-- Stops a seed at minHours if the first Legacy is done, otherwise at the first Legacy, at most maxHours.
-- Writes design/balance/g/m1/runs/<tag>-<seed>.json (Harness run + field m1 with the tracking below).
--
-- Change against the stale optimizer (written before round G):
--   * lesson steps (QuestDefs ack = true: tut.inspect_calf, tut.market_prices, tut.grade_check) are acknowledged
--     with Quests.Claim the moment they are the current tutorial step ("Got it"), as a player reading the overlay
--     does. The stale bot only claimed "ready" steps, i.e. waited for the 20 s online fallback on each.
--   Everything else (pens gated on finished cattle: the bot reads derived requirementsMet; daily lock / held
--   claims: the bot claims only entries shown ready) is already followed by the shared Bot skills unchanged.
-- Tracking (read-only, from forwarded events and derived, nothing sent to the game): per bought calf its price,
-- stars, feed eaten (sum of derived.herd.cows[id].feedCostPerMin / 60 each second it is not on fallback),
-- buy -> finish -> sale times, sale value, grade, channel.
local process = require("@lune/process")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local Harness = require("../../../../tools/balance/Harness")
local Bot = require("../../../../tools/balance/policies/Bot")

local a = process.args
local minHours = tonumber(a[1] or "6") or 6
local maxHours = tonumber(a[2] or "8") or 8
local seedsArg = a[3] or "1,2,3"
local tag = a[4] or "opt"

local OUT = "design/balance/g/m1/runs"
if not fs.isDir(OUT) then
	fs.writeDir(OUT)
end

local function newAgg()
	return { n = 0, price = 0, feed = 0, value = 0, cycle = 0, nCycle = 0, hold = 0, q = { 0, 0, 0, 0, 0 }, auction = 0, butchery = 0, labels = {} }
end

local function makePolicy(opts, T)
	local P = {}
	P.name = "m1_optimizer"
	P.schedule = nil
	P.thinkEvery = 1
	local s = { calfMinutes = 8, maxPayback = 20, minPoints = 10, dams = 1 }
	function P.init(mem, seed)
		mem.waiting = ""
		mem.careAllEvery = 10
	end
	local function addTo(agg, rec)
		agg.n += 1
		agg.price += rec.price
		agg.feed += rec.feed
		agg.value += rec.value
		if rec.finished then
			agg.cycle += rec.finished - rec.bought
			agg.nCycle += 1
			agg.hold += rec.sold - rec.finished
		end
		if rec.q and agg.q[rec.q] then
			agg.q[rec.q] += 1
		end
		if rec.label then
			agg.labels[rec.label] = (agg.labels[rec.label] or 0) + 1
		end
		if rec.channel == "auction" then agg.auction += 1 else agg.butchery += 1 end
	end
	local function track(v)
		local cows = T.cows
		for _, ev in v.events do
			local p = ev.payload or {}
			local n = ev.name
			if n == "Herd.CalfBought" and p.cowId then
				cows[p.cowId] = { stars = p.stars or 1, price = p.price or 0, bought = v.t, feed = 0 }
			elseif n == "Herd.CowFinished" and p.cowId and cows[p.cowId] and cows[p.cowId].finished == nil then
				cows[p.cowId].finished = v.t
			elseif (n == "Market.CowSold" or n == "Processing.CowProcessed") and p.cow and p.cow.id then
				local rec = cows[p.cow.id]
				if rec then
					cows[p.cow.id] = nil
					rec.sold = v.t
					rec.value = (if n == "Market.CowSold" then p.total else p.value) or 0
					rec.channel = if n == "Market.CowSold" then "auction" else "butchery"
					rec.q = p.grade and p.grade.quality
					rec.label = p.grade and p.grade.label
					local key = tostring(rec.stars)
					T.all[key] = T.all[key] or newAgg()
					addTo(T.all[key], rec)
					if rec.sold <= 7200 then
						T.h2[key] = T.h2[key] or newAgg()
						addTo(T.h2[key], rec)
					end
				end
			elseif n == "Prestige.Completed" then
				T.cows = {}
				cows = T.cows
			end
		end
		local dh = v.derived.herd
		if dh and dh.cows then
			for id, rec in cows do
				local dc = dh.cows[id]
				if dc and not dc.fallback then
					rec.feed += (dc.feedCostPerMin or 0) / 60
				end
			end
		end
	end
	function P.decide(v, mem)
		track(v)
		local plan = Bot.plan(v, mem, 12)
		mem.waiting = ""
		Bot.learn(v, mem)
		-- M1 change: acknowledge the current lesson step at once ("Got it")
		local q = v.derived.quests
		local tut = q and q.tutorial
		if tut and tut.ack and not tut.ready and not tut.held then
			plan:add("Quests.Claim", { questId = tut.questId })
			T.acks[tut.questId] = v.t
		end
		Bot.claimRewards(plan)
		Bot.sell(plan, { hold = true, butchery = true, compare = true })
		Bot.buyCalves(plan, { calfMinutes = s.calfMinutes, mode = "best" })
		Bot.feed(plan)
		Bot.care(plan, 1)
		Bot.contracts(plan)
		Bot.retail(plan)
		Bot.cuts(plan)
		Bot.breeding(plan, { dams = s.dams, strawShare = 0.1, lots = 1 })
		Bot.invest(plan, { maxPayback = s.maxPayback })
		Bot.prestige(plan, { minPoints = s.minPoints })
		-- stop rule: past minHours with a Legacy done (the harness re-reads opts.maxWallSeconds every second)
		local pc = v.state.prestige and v.state.prestige.count or 0
		if v.t >= minHours * 3600 and pc >= 1 and T.stop == nil then
			T.stop = string.format("legacy done, stopped at %d s", v.t)
			opts.maxWallSeconds = 0
		end
		return plan.cmds
	end
	return P
end

for seedStr in string.gmatch(seedsArg, "[^,]+") do
	local seed = tonumber(seedStr) or 1
	local T = { cows = {}, all = {}, h2 = {}, acks = {}, stop = nil }
	local opts: any = { seed = seed, hours = maxHours }
	opts.policy = makePolicy(opts, T)
	local run = Harness.run(opts)
	run.m1 = { all = T.all, h2 = T.h2, acks = T.acks, stop = T.stop or ("max hours " .. tostring(maxHours)), minHours = minHours, maxHours = maxHours }
	local path = OUT .. "/" .. tag .. "-" .. tostring(seed) .. ".json"
	fs.writeFile(path, serde.encode("json", run, false))
	local f = run.final
	local rejected = 0
	for _, n in run.rejected do
		rejected += n
	end
	print(string.format("RUN m1 seed=%d simT=%dh%02dm wall=%.1fs earned=%.2fM best=%s tier=%d legacy=%d herd=%d/%d rejected=%d errors=%d stop=%s -> %s",
		seed, f.t // 3600, (f.t % 3600) // 60, f.wall, f.earnedLife / 1e6, f.best, f.tier, f.prestige, f.herd, f.cap, rejected, run.errorCount, run.m1.stop, path))
end
