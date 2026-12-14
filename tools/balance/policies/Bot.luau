--!nonstrict
-- Shared player skills for the balance bots. Every skill reads only what a client has: the replicated
-- state (incl. state.derived), the shared Config, events the server forwards, and pure shared helpers.
-- Skills append client commands to a Plan; the plan tracks a local yen budget so one tick never plans
-- more spending than the wallet holds.
local Requirements = require("../../../src/shared/Core/Requirements")
local Market = require("../../../src/shared/Core/Systems/Market")

local Bot = {}

-- Wholesale value of this animal's cuts, computed client-side from the replicated auction quote
-- (carcass kg = total / pricePerKg) and the shared pure Market.quoteCuts. The game shows no butchery quote.
function Bot.cutsValue(v: any, cowId: string): (number?, number?)
	local m = v.derived.market
	local q = m and m.quotes and m.quotes[cowId]
	if q == nil or not q.pricePerKg or q.pricePerKg <= 0 then
		return nil, nil
	end
	local carcass = q.total / q.pricePerKg
	local yieldMult = (v.derived.processing and v.derived.processing.yieldMult) or 1
	local ctx = { now = v.now, config = v.config }
	local total = 0
	for _, cut in v.config.Cuts.list do
		total += Market.quoteCuts(v.state, cut.id, q.quality or 1, carcass * cut.share * yieldMult, ctx)
	end
	return total, q.total
end

-- plan --------------------------------------------------------------------------------------------

local Plan = {}
Plan.__index = Plan

function Bot.plan(v: any, mem: any, maxCmds: number?): any
	return setmetatable({ v = v, mem = mem, cmds = {}, budget = v.state.wallet.yen, max = maxCmds or 10, gone = {}, pensUsed = 0 }, Plan)
end

function Plan.add(self: any, name: string, args: any): boolean
	if #self.cmds >= self.max then
		return false
	end
	table.insert(self.cmds, { name = name, args = args })
	return true
end

function Plan.full(self: any): boolean
	return #self.cmds >= self.max
end

-- helpers -----------------------------------------------------------------------------------------

local function sortedKeys(t: any): { string }
	local out = {}
	for k in t or {} do
		table.insert(out, k)
	end
	table.sort(out)
	return out
end
Bot.sortedKeys = sortedKeys

function Bot.income(v: any): number
	if v.incomeOverride then
		return math.max(v.incomeOverride, 50)
	end
	return math.max(v.state.wallet.incomeEma or 0, 300)
end

-- organic earnings this run (sales of every channel), from replicated run stats
function Bot.organic(st: any): number
	local rs = st.runStats or {}
	return (rs["sales.auction.yen"] or 0) + (rs["sales.cuts.yen"] or 0) + (rs["sales.contracts.yen"] or 0) + (rs["sales.retail.yen"] or 0)
end

function Bot.reserve(v: any): number
	local h = v.derived.herd
	local feed = if h then h.feedCostPerMin or 0 else 0
	return feed * 3 + 300
end

function Bot.fmt(n: number): string
	if n >= 1e9 then
		return string.format("%.2fB", n / 1e9)
	elseif n >= 1e6 then
		return string.format("%.2fM", n / 1e6)
	elseif n >= 1e3 then
		return string.format("%.1fk", n / 1e3)
	end
	return tostring(math.floor(n))
end

-- learn sale value / calf price ratio by stars from forwarded events
function Bot.learn(v: any, mem: any)
	mem.paid = mem.paid or {}
	mem.ratio = mem.ratio or {}
	for _, ev in v.events do
		local p = ev.payload or {}
		if ev.name == "Herd.CalfBought" then
			mem.paid[p.cowId] = { price = p.price, stars = p.stars }
		elseif ev.name == "Market.CowSold" or ev.name == "Processing.CowProcessed" then
			local id = p.cow and p.cow.id
			local rec = id and mem.paid[id]
			local value = if ev.name == "Market.CowSold" then p.total else p.value
			if rec and rec.price and rec.price > 0 and type(value) == "number" then
				local r = value / rec.price
				local old = mem.ratio[rec.stars]
				mem.ratio[rec.stars] = if old then old * 0.7 + r * 0.3 else r
			end
			if id then
				mem.paid[id] = nil
			end
		end
	end
end

local function ratioFor(mem: any, stars: number): number
	local r = mem.ratio and mem.ratio[stars]
	return r or 3.3
end

local function cycleFor(v: any, stars: number): number
	local row = v.config.CattleTuning.byStars[stars]
	return if row then row.cycleSeconds else 300
end

-- rewards -----------------------------------------------------------------------------------------

function Bot.claimRewards(P: any, opts: any?)
	local d = P.v.derived
	local seen = {}
	local function claim(qid: string?)
		if qid and not seen[qid] then
			seen[qid] = true
			P:add("Quests.Claim", { questId = qid })
		end
	end
	local q = d.quests
	if q then
		if q.tutorial and q.tutorial.ready then
			claim(q.tutorial.questId)
		end
		for _, id in sortedKeys(q.lines) do
			local e = q.lines[id]
			if e.ready then
				claim(e.questId)
			end
		end
		if q.daily and q.daily.slots then
			for _, n in sortedKeys(q.daily.slots) do
				local s = q.daily.slots[n]
				if s.ready and not s.claimed then
					claim(s.questId)
				end
			end
			if q.daily.bonusReady and not q.daily.bonusClaimed then
				claim("daily.bonus")
			end
		end
	end
	local a = d.achievements
	if a and a.list then
		for _, id in sortedKeys(a.list) do
			local e = a.list[id]
			if e.ready and not e.claimed and not P:full() then
				P:add("Achievements.Claim", { id = id })
			end
		end
	end
	local dl = d.daily
	if dl then
		if dl.canClaim then
			P:add("Daily.Claim", {})
		end
		for _, gid in sortedKeys(dl.gifts) do
			local g = dl.gifts[gid]
			if g.ready and not g.claimed then
				P:add("Daily.ClaimPlaytime", { giftId = gid })
			end
		end
	end
	local c = d.collection
	if c and c.milestones then
		for _, id in sortedKeys(c.milestones) do
			local m = c.milestones[id]
			if m.ready and not m.claimed then
				P:add("Collection.ClaimMilestone", { milestoneId = id })
			end
		end
	end
	local st = P.v.state
	if st.monetization and st.monetization.passes and st.monetization.passes.vip then
		local today = math.floor(P.v.now / 86400)
		if (st.monetization.vipDay or 0) < today then
			P:add("Monetization.ClaimVipDaily", {})
		end
	end
end

-- herd --------------------------------------------------------------------------------------------

local function actionReady(st: any, cow: any, action: any, now: number): boolean
	if action.unlock and not Requirements.met(st, action.unlock) then
		return false
	end
	return now >= ((cow.care and cow.care[action.id]) or 0)
end

-- attentiveness 0..1: chance to act on each ready action; actions: optional allow-list of action ids
function Bot.care(P: any, attentiveness: number, rng: any?, actions: { [string]: boolean }?)
	local v = P.v
	local st = v.state
	local d = v.derived
	local cows = st.herd.cows
	local list = v.config.CareActions.list
	if d.herd and d.herd.careAllUnlocked then
		local mem = P.mem
		if mem.careAllEvery and v.t - (mem.lastCareAll or -1e9) < mem.careAllEvery then
			return
		end
		for _, id in sortedKeys(cows) do
			local cow = cows[id]
			if cow.lock ~= "processing" then
				for _, action in list do
					if actionReady(st, cow, action, v.now) then
						if rng == nil or rng:next() < attentiveness then
							P:add("Herd.CareAll", {})
							mem.lastCareAll = v.t
						end
						return
					end
				end
			end
		end
		return
	end
	for _, id in sortedKeys(cows) do
		local cow = cows[id]
		if cow.lock ~= "processing" and not P.gone[id] then
			for _, action in list do
				if (actions == nil or actions[action.id]) and actionReady(st, cow, action, v.now) then
					if rng == nil or rng:next() < attentiveness then
						if not P:add("Herd.Care", { cowId = id, actionId = action.id }) then
							return
						end
					end
				end
			end
		end
	end
end

-- re-pick the best affordable feed whenever an animal changes stage or falls back to pasture
function Bot.feed(P: any, force: boolean?)
	local v = P.v
	local mem = P.mem
	local d = v.derived
	if d.herd == nil or d.herd.autoFeed then
		return
	end
	mem.stage = mem.stage or {}
	local cows = v.state.herd.cows
	for _, id in sortedKeys(cows) do
		local cow = cows[id]
		local dc = d.herd.cows and d.herd.cows[id]
		local changed = mem.stage[id] ~= cow.stage
		local starving = dc and dc.fallback and (v.t % 30 == 0)
		if cow.lock ~= "processing" and not P.gone[id] and (changed or starving or force) then
			mem.stage[id] = cow.stage
			if not P:add("Herd.SetFeed", { feedId = "auto", cowId = id }) then
				return
			end
		end
	end
	for id in mem.stage do
		if cows[id] == nil then
			mem.stage[id] = nil
		end
	end
end

-- opts: { calfMinutes, mode = "best"|"random"|"collection", rng, femaleFirst }
function Bot.buyCalves(P: any, opts: any)
	local v = P.v
	local st = v.state
	local d = v.derived
	if d.herd == nil then
		return
	end
	local free = d.herd.free - P.pensUsed
	if free <= 0 then
		return
	end
	local income = Bot.income(v)
	local cap = (opts.calfMinutes or 6) * income + 1000
	local reserve = Bot.reserve(v) + (opts.extraReserve or 0)
	local count = d.herd.count
	local chosen = {}
	local breeds = v.config.Breeds.byId
	local coll = st.collection and st.collection.breeds or {}
	for slot = 1, free do
		local per = (P.budget - reserve) / (free - slot + 1)
		local limit = math.min(per, cap)
		local best, bestScore, bestPrice = nil, -math.huge, 0
		local pool = {}
		for _, oid in d.herd.offerOrder or sortedKeys(st.herd.offers) do
			local o = st.herd.offers[oid]
			if o and not chosen[oid] then
				local price = o.price
				if o.starter and count == 0 and P.budget < o.price then
					price = 0
				end
				if price <= math.max(limit, 0) or (price == 0) then
					table.insert(pool, { o = o, price = price })
				end
			end
		end
		if #pool == 0 and P.budget - reserve > 0 then
			-- cannot fill every pen: buy the cheapest calf the budget allows
			local cheapest, cp = nil, math.huge
			for _, oid in d.herd.offerOrder or sortedKeys(st.herd.offers) do
				local o = st.herd.offers[oid]
				if o and not chosen[oid] and o.price < cp and o.price <= P.budget - reserve then
					cheapest, cp = o, o.price
				end
			end
			if cheapest then
				table.insert(pool, { o = cheapest, price = cheapest.price })
			end
		end
		if #pool == 0 then
			if slot == 1 then
				P.mem.waiting = P.mem.waiting ~= "" and P.mem.waiting or "calf money"
			end
			break
		end
		if opts.mode == "random" and opts.rng then
			local pick = pool[opts.rng:int(1, #pool)]
			best, bestPrice = pick.o, pick.price
		else
			for _, e in pool do
				local o = e.o
				local listPrice = math.max(o.price, 1)
				local profit = listPrice * (ratioFor(P.mem, o.stars) - 1) + (o.price - e.price)
				local score = profit / cycleFor(v, o.stars)
				if opts.mode == "collection" then
					local entry = coll[o.breedId]
					if entry == nil or not entry.owned then
						score *= 3
					end
					if o.sex == "F" and opts.femaleFirst then
						score *= 1.3
					end
				end
				if score > bestScore then
					best, bestScore, bestPrice = o, score, e.price
				end
			end
		end
		if best == nil then
			break
		end
		chosen[best.id] = true
		if not P:add("Herd.BuyCalf", { offerId = best.id }) then
			break
		end
		P.budget -= bestPrice
		P.pensUsed += 1
		count += 1
	end
end

local function festivalSoon(v: any): boolean
	local m = v.derived.market
	if m == nil then
		return false
	end
	for _, e in m.upcoming or {} do
		if e.effect and e.effect.auction and e.effect.auction > 1.05 and e.startsAt - v.now <= 150 then
			return true
		end
	end
	return false
end

-- opts: { hold: boolean, butchery: boolean, all: boolean (one SellAllFinished) }
function Bot.sell(P: any, opts: any)
	local v = P.v
	local st = v.state
	local d = v.derived
	local mem = P.mem
	mem.finishedAt = mem.finishedAt or {}
	local cows = st.herd.cows
	local proc = d.processing
	local inv = d.inventory
	local queued = proc and proc.queued or 0
	local sendRoom = 0
	if opts.butchery and proc and proc.unlocked and inv and (proc.outputKg or 0) <= 0 then
		sendRoom = math.max(0, (proc.queueMax or 0) - queued)
		if (inv.freeKg or 0) < 150 then
			sendRoom = 0
		end
	end
	local hold = opts.hold and festivalSoon(v)
	local anyAuction = false
	for _, id in sortedKeys(cows) do
		local cow = cows[id]
		if cow.stage == "finished" and cow.lock == nil and cow.keep ~= true and not P.gone[id] then
			mem.finishedAt[id] = mem.finishedAt[id] or v.t
			local toButchery = sendRoom > 0
			if toButchery and opts.compare then
				local cutsV, auctionV = Bot.cutsValue(v, id)
				if cutsV and auctionV and cutsV * 1.1 < auctionV then
					toButchery = false
				end
			end
			if toButchery then
				sendRoom -= 1
				P.gone[id] = true
				P:add("Processing.Send", { cowId = id })
			elseif hold and v.t - mem.finishedAt[id] < 200 then
				mem.waiting = "holding finished cows for the auction festival"
			elseif opts.all then
				anyAuction = true
				P.gone[id] = true
			else
				P.gone[id] = true
				P:add("Market.SellCow", { cowId = id })
			end
		end
	end
	if anyAuction then
		P:add("Market.SellAllFinished", {})
	end
	for id in mem.finishedAt do
		if cows[id] == nil then
			mem.finishedAt[id] = nil
		end
	end
end

-- butchery output, wholesale, contracts, retail ---------------------------------------------------

function Bot.cuts(P: any, keepFill: number?)
	local d = P.v.derived
	local inv = d.inventory
	local proc = d.processing
	if proc == nil or not proc.unlocked or inv == nil then
		return
	end
	local threshold = keepFill
	if threshold == nil then
		threshold = 0
		if d.contracts and d.contracts.unlocked then
			threshold = 0.5
		end
		if d.retail and d.retail.unlocked then
			threshold = 0.8
		end
	end
	if (inv.lotsKg or 0) > 0.5 and (inv.fill or 0) > threshold then
		P:add("Processing.SellAll", { keepReserved = true })
	elseif (proc.outputKg or 0) > 0 and (inv.freeKg or 0) < 1 then
		P:add("Processing.SellOutput", {})
	end
end

function Bot.contracts(P: any)
	local d = P.v.derived
	local c = d.contracts
	if c == nil or not c.unlocked then
		return
	end
	local active = c.activeCount or 0
	for _, id in sortedKeys(c.offers) do
		local o = c.offers[id]
		if o.canFill and active < (c.slots or 0) then
			active += 1
			P:add("Contracts.Accept", { offerId = id })
		end
	end
	for _, id in sortedKeys(c.active) do
		local a = c.active[id]
		if (a.deliverableKg or 0) > 0 then
			P:add("Contracts.Deliver", { contractId = id })
		end
	end
end

function Bot.retail(P: any)
	local v = P.v
	local r = v.derived.retail
	if r == nil or not r.unlocked then
		return
	end
	local menu = v.state.retail and v.state.retail.menu or {}
	local n = 0
	for _ in menu do
		n += 1
	end
	if n >= (r.menuSlots or 0) then
		return
	end
	local cuts = table.clone(v.config.Cuts.list)
	table.sort(cuts, function(a, b)
		return a.priceMult * (a.demand or 1) > b.priceMult * (b.demand or 1)
	end)
	for _, cut in cuts do
		if n >= r.menuSlots then
			break
		end
		if menu[cut.id] == nil then
			P:add("Retail.SetItem", { cutId = cut.id, on = true, quality = 0 })
			n += 1
		end
	end
end

-- investment --------------------------------------------------------------------------------------

local GATE_GAIN = { butchery = 0.3, sales_office = 0.3, bunkhouse = 0.2, genetics_lab = 0.15, research_institute = 0.25, farm_shop = 0.3, cold_storage = 0.05 }
local LEVEL_GAIN = { butchery = 0.04, sales_office = 0.04, bunkhouse = 0.02, genetics_lab = 0.02, research_institute = 0.04, farm_shop = 0.06, cold_storage = 0.03, barn = 0.06, feed_mill = 0.05, ranch_house = 0.01 }
local STAFF_GAIN = { ranch_hand = 0.05, groomer = 0.02, vet = 0.04, butcher = 0.02, sales_agent = 0.03, delivery_driver = 0.02, ranch_manager = 0.03 }

-- Estimated yen/min an upgrade adds = fraction of current income (the bot's model; the game shows only
-- effect text, never the income impact). opts.facilityGain / opts.staffGain override per id.
local function facilityGain(v: any, id: string, f: any, opts: any): number
	local over = opts.facilityGain and opts.facilityGain[id]
	if type(over) == "function" then
		return over(v, f)
	elseif type(over) == "number" then
		return over
	end
	if id == "pens" then
		local h = v.derived.herd
		if h and h.free <= 0 then
			return 2 / math.max(h.count, 1) * 0.9
		end
		return 0.02
	end
	if f.level == 0 and GATE_GAIN[id] then
		return GATE_GAIN[id]
	end
	if id == "feed_mill" and f.level < 4 then
		return 0.1
	end
	return LEVEL_GAIN[id] or 0.02
end

-- opts: { maxPayback (min), facilityGain, staffGain, research = bool, idleMult, researchGain, skip = {id=true} }
function Bot.invest(P: any, opts: any)
	local v = P.v
	local d = v.derived
	local income = Bot.income(v)
	local reserve = Bot.reserve(v) + (opts.extraReserve or 0)
	local cands = {}
	local fac = d.facilities
	if fac and fac.unlocked and fac.byId then
		for _, id in sortedKeys(fac.byId) do
			local f = fac.byId[id]
			if not f.maxed and f.nextCost and f.requirementsMet and not (opts.skip and opts.skip[id]) then
				local g = facilityGain(v, id, f, opts) * income
				table.insert(cands, { kind = "facility", id = id, cost = f.nextCost, payback = f.nextCost / math.max(g, 1e-6) })
			end
		end
	end
	local staff = d.staff
	if staff and staff.unlocked and staff.byId then
		for _, id in sortedKeys(staff.byId) do
			local s = staff.byId[id]
			if s.requirementsMet ~= false and not s.full and s.hireCost then
				local frac = (opts.staffGain and opts.staffGain[id]) or STAFF_GAIN[id] or 0.02
				local g = frac * income - (s.wageEach or 0)
				if g > 0 then
					table.insert(cands, { kind = "staff", id = id, cost = s.hireCost, payback = s.hireCost / g })
				end
			end
		end
	end
	local res = d.research
	if opts.research ~= false and res and res.unlocked and not res.queueFull and res.techs then
		local active = 0
		for _, q in res.queue or {} do
			if not q.blocked then
				active += 1
			end
		end
		if active < (res.slots or 1) then
			for _, id in sortedKeys(res.techs) do
				local t = res.techs[id]
				if t.status == "available" and type(t.cost) == "number" then
					local g = (opts.researchGain or 0.06) * income
					table.insert(cands, { kind = "research", id = id, cost = t.cost, payback = t.cost / g })
				end
			end
		end
	end
	if #cands == 0 then
		return
	end
	table.sort(cands, function(a, b)
		if a.payback ~= b.payback then
			return a.payback < b.payback
		end
		return a.id < b.id
	end)
	local best = cands[1]
	local cheapest = best
	for _, c in cands do
		if c.cost < cheapest.cost then
			cheapest = c
		end
	end
	local pick = nil
	if best.payback / 60 <= (opts.maxPayback or 20) then
		pick = best
	elseif P.budget - reserve >= cheapest.cost * (opts.idleMult or 4) then
		pick = cheapest -- money is piling up: buy the cheapest thing on offer
	end
	if pick == nil then
		P.mem.waiting = string.format("nothing pays back in %d min (best %s %s %.0f min)", opts.maxPayback or 20, best.kind, best.id, best.payback / 60)
		return
	end
	if P.budget - reserve < pick.cost then
		P.mem.waiting = string.format("saving %s for %s %s", Bot.fmt(pick.cost), pick.kind, pick.id)
		return
	end
	P.mem.waiting = ""
	P.budget -= pick.cost
	if pick.kind == "facility" then
		P:add("Facilities.Upgrade", { facilityId = pick.id })
	elseif pick.kind == "staff" then
		P:add("Staff.Hire", { roleId = pick.id })
	else
		P:add("Research.Start", { techId = pick.id })
	end
end

-- breeding ----------------------------------------------------------------------------------------

local function geneScore(g: any): number
	if type(g) ~= "table" then
		return 0
	end
	return (g.marbling or 0) * 0.35 + (g.growth or 0) * 0.2 + ((g.frame or 0) + (g.temperament or 0) + (g.vitality or 0)) * 0.15
end
Bot.geneScore = geneScore

-- opts: { dams = n, strawShare = 0..1, registerSires = bool }
function Bot.breeding(P: any, opts: any)
	local v = P.v
	local st = v.state
	local d = v.derived
	local b = d.breeding
	if b == nil or not b.unlocked or st.breeding == nil then
		return
	end
	local mem = P.mem
	local cows = st.herd.cows
	-- claim calves waiting in the nursery
	local free = d.herd.free - P.pensUsed
	for _, nid in sortedKeys(st.breeding.nursery) do
		if free > 0 then
			free -= 1
			P.pensUsed += 1
			P:add("Breeding.ClaimCalf", { nurseryId = nid })
		end
	end
	-- choose dams: best females past the calf stage
	local females = {}
	for _, id in sortedKeys(cows) do
		local c = cows[id]
		if c.sex == "F" and c.lock ~= "processing" then
			table.insert(females, c)
		end
	end
	table.sort(females, function(a, b2)
		local sa, sb = a.stars * 1000 + geneScore(a.genes), b2.stars * 1000 + geneScore(b2.genes)
		if sa ~= sb then
			return sa > sb
		end
		return a.id < b2.id
	end)
	local wantDams = opts.dams or 1
	local isDam = {}
	for i = 1, math.min(wantDams, #females) do
		isDam[females[i].id] = true
	end
	for _, id in sortedKeys(cows) do
		local c = cows[id]
		if isDam[id] and c.keep ~= true then
			P:add("Herd.SetKeep", { cowId = id, keep = true })
		elseif not isDam[id] and c.keep == true and c.lock == nil and mem.keptByBot and mem.keptByBot[id] then
			P:add("Herd.SetKeep", { cowId = id, keep = false })
			mem.keptByBot[id] = nil
		end
	end
	mem.keptByBot = mem.keptByBot or {}
	for id in isDam do
		mem.keptByBot[id] = true
	end
	-- straws
	local lots = {}
	for _, lid in sortedKeys(st.breeding.straws) do
		local l = st.breeding.straws[lid]
		if (l.uses or 0) > 0 then
			table.insert(lots, l)
		end
	end
	table.sort(lots, function(a, b2)
		local sa, sb = (a.stars or 0) * 1000 + geneScore(a.genes), (b2.stars or 0) * 1000 + geneScore(b2.genes)
		if sa ~= sb then
			return sa > sb
		end
		return a.id < b2.id
	end)
	local wantLots = opts.lots or 2
	if #lots < wantLots and (b.lotCount or 0) < (b.lotCap or 12) then
		local bestOffer, bestS = nil, -1
		for _, o in st.breeding.catalogue or {} do
			if o.price <= (P.budget - Bot.reserve(v)) * (opts.strawShare or 0.25) then
				local s = (o.stars or 0) * 1000 + (o.score or geneScore(o.genes))
				local entry = st.collection and st.collection.breeds and st.collection.breeds[o.breedId]
				if opts.collection and (entry == nil or not entry.owned) then
					s += 500
				end
				if s > bestS then
					bestOffer, bestS = o, s
				end
			end
		end
		if bestOffer then
			P.budget -= bestOffer.price
			P:add("Breeding.BuyStraw", { offerId = bestOffer.id })
		elseif #lots == 0 then
			mem.waiting = "money for a sire straw"
		end
	end
	-- start pregnancies
	local slotsFree = (b.slots or 1) - (b.slotsUsed or 0)
	local li = 1
	for _, c in females do
		if slotsFree <= 0 or li > #lots then
			break
		end
		if isDam[c.id] and c.lock == nil and c.stage ~= "calf" then
			P:add("Breeding.Start", { damId = c.id, lotId = lots[li].id })
			slotsFree -= 1
			if (lots[li].uses or 1) <= 1 then
				li += 1
			end
		end
	end
	-- register outstanding finished bulls as sires
	if opts.registerSires and (b.lotCount or 0) < (b.lotCap or 12) then
		local bestLot = lots[1]
		for _, id in sortedKeys(cows) do
			local c = cows[id]
			if c.sex == "M" and c.stage == "finished" and c.lock == nil and c.keep ~= true then
				if c.stars >= 4 or (bestLot and c.stars > (bestLot.stars or 0)) then
					P.gone[id] = true
					P:add("Breeding.RegisterSire", { cowId = id })
					break
				end
			end
		end
	end
end

-- legacy ------------------------------------------------------------------------------------------

local PERK_ORDER = {
	"e_startyen", "h_growth", "c_sell", "h_feed", "c_rep", "h_marbling", "c_auction", "c_cuts", "e_pens",
	"e_butchery", "h_welfare", "h_calves", "e_office", "c_keeprep", "c_legacy", "e_offline", "e_offeff",
	"e_autofeed", "e_autocare", "e_festival", "e_research", "e_bunkhouse", "e_lab", "c_contracts", "c_retail",
	"h_care", "h_health", "h_genes", "h_grading", "e_wages", "x_founder",
}

function Bot.prestige(P: any, opts: any)
	local v = P.v
	local st = v.state
	local pv = v.derived.prestige
	if pv and pv.canReset and (pv.points or 0) >= (opts.minPoints or 10) then
		P:add("Prestige.Reset", { confirm = true })
		return
	end
	local pr = st.prestige
	if pr == nil or (pr.points or 0) <= 0 then
		return
	end
	local defs = v.config.PrestigePerks
	local order = table.clone(opts.perkOrder or PERK_ORDER)
	for _, def in defs.list do
		if not table.find(order, def.id) then
			table.insert(order, def.id)
		end
	end
	for _, id in order do
		local def = defs.byId[id]
		if def then
			local rank = pr.perks[id] or 0
			if rank < def.maxRank then
				local cost = def.baseCost + (def.costStep or 0) * rank
				local ok = cost <= pr.points
				for _, r in def.requires or {} do
					if (pr.perks[r.id] or 0) < (r.rank or 1) then
						ok = false
					end
				end
				if ok then
					P:add("Prestige.BuyPerk", { perkId = id })
					return
				end
			end
		end
	end
end

return Bot
