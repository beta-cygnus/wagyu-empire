--!nonstrict
-- Balance harness (role BH). Creates a game exactly the way the server does (Sim.new with the Config
-- aggregator and the full Registry, production non-strict mode), advances it in 1 s steps of game time,
-- asks a policy for client commands, and records what happened.
--
--   local Harness = require("./Harness")
--   local run = Harness.run({ policy = <policy table>, seed = 1, hours = 30, overrides = { ["Balance.START_YEN"] = 5000 } })
--   -- run = { meta, series, firsts, progress, commands, rejected, rejectedBy, errors, offline, purchases, final }
--
-- Policy table (see policies/*.luau):
--   name: string
--   schedule: { online: number, offline: number }?   -- seconds per session / gap; nil = always online
--   thinkEvery: number?                               -- seconds between decide calls while online (default 1)
--   init: (mem, rngSeed) -> ()?
--   decide: (view, mem) -> { { name, args } }         -- client commands, executed in order this second
--   purchases: (view, mem) -> { { kind = "pass"|"product", id } }?   -- spender only; the harness acts as the server
--   onSession: (view, mem, starting: boolean) -> ()?
-- view = { state, derived, config, now, t (elapsed s), played (s), events (drained since last decide), lib }
-- mem.waiting: string the policy sets to say what it is saving / waiting for (used for stall analysis).
--
-- Join / leave are modelled like GameService: leaving = sim:touch(state, now); joining after a gap =
-- sim:catchUp(state, now) (the same call the server makes at join). Purchases follow MonetizationService:
-- Monetization.GrantPass / GrantProduct (server), each returned boost through Boosts.Grant (server), then the
-- time-skip pump: Monetization.ConsumeSkip { seconds = 30 } + sim:fastForward until pendingSkip is 0.
local Sim = require("../../src/shared/Core/Sim")
local ConfigAgg = require("../../src/shared/Config/Config")

local Harness = {}

Harness.START_NOW = 1_700_000_000
Harness.SAMPLE_EVERY = 60
Harness.BUCKET_CAPACITY = 30 -- RateLimiter (G8 ÃÂÃÂÃÂÃÂ§4.1)
Harness.BUCKET_REFILL = 12

-- config ------------------------------------------------------------------------------------------

-- Deep copy that keeps shared references shared (list[i] and byId[id] stay the same table).
local function copyShared(v: any, memo: { [any]: any }): any
	if type(v) ~= "table" then
		return v
	end
	local seen = memo[v]
	if seen ~= nil then
		return seen
	end
	local t = {}
	memo[v] = t
	for k, x in v do
		t[copyShared(k, memo)] = copyShared(x, memo)
	end
	return t
end

local function splitPath(path: string): { string }
	local parts = {}
	for seg in string.gmatch(path, "[^%.]+") do
		table.insert(parts, seg)
	end
	return parts
end

-- Applies { ["Module.key.sub"] = value } to a copy of the aggregator. Numeric segments index arrays.
-- Returns (config, applied: {string}, failed: {string}).
function Harness.buildConfig(overrides: { [string]: any }?): (any, { string }, { string })
	if overrides == nil or next(overrides) == nil then
		return ConfigAgg, {}, {}
	end
	local cfg = copyShared(ConfigAgg, {})
	local applied, failed = {}, {}
	local keys = {}
	for k in overrides do
		table.insert(keys, k)
	end
	table.sort(keys)
	for _, path in keys do
		local parts = splitPath(path)
		local cur = cfg
		local ok = #parts >= 2
		for i = 1, #parts - 1 do
			local seg: any = parts[i]
			local n = tonumber(seg)
			if n ~= nil and type(cur) == "table" and cur[n] ~= nil then
				seg = n
			end
			if type(cur) ~= "table" or type(cur[seg]) ~= "table" then
				ok = false
				break
			end
			cur = cur[seg]
		end
		if ok then
			local last: any = parts[#parts]
			local n = tonumber(last)
			if n ~= nil and cur[n] ~= nil then
				last = n
			end
			cur[last] = copyShared(overrides[path], {})
			table.insert(applied, path)
		else
			table.insert(failed, path)
		end
	end
	return cfg, applied, failed
end

-- helpers -----------------------------------------------------------------------------------------

local function bestLabelRank(label: string): number
	local y = string.sub(label, 1, 1)
	local q = tonumber(string.sub(label, 2)) or 0
	local yr = if y == "A" then 3 elseif y == "B" then 2 else 1
	return q * 10 + yr
end

local function countKeys(t: any): number
	local n = 0
	if type(t) == "table" then
		for _ in t do
			n += 1
		end
	end
	return n
end

local function round(x: number, d: number?): number
	local m = 10 ^ (d or 0)
	return math.floor(x * m + 0.5) / m
end

-- run ---------------------------------------------------------------------------------------------

export type RunOptions = {
	policy: any,
	seed: number?,
	hours: number,
	overrides: { [string]: any }?,
	now: number?,
	maxWallSeconds: number?, -- stop early (recorded) if the run takes longer than this
}

function Harness.run(opts: RunOptions): any
	local policy = opts.policy
	local seed = opts.seed or 1
	local config, applied, failed = Harness.buildConfig(opts.overrides)
	local sim = Sim.new({ config = config }) -- production: strict = false, hook errors isolated and logged
	local start = opts.now or Harness.START_NOW
	local now = start
	local state = sim:createState(now, seed)
	local endAt = start + math.floor(opts.hours * 3600)
	local wall0 = os.clock()

	local out = {
		meta = {
			policy = policy.name,
			seed = seed,
			hours = opts.hours,
			start = start,
			overridesApplied = applied,
			overridesFailed = failed,
			schedule = policy.schedule,
		},
		series = {},
		firsts = {},
		firstOrder = {},
		progress = {},
		commands = {},
		rejected = {},
		rejectedBy = {},
		rejectDetail = {},
		errors = {},
		errorCount = 0,
		offline = {},
		purchases = { robux = 0, list = {} },
		rateLimited = 0,
		rewards = { total = 0, count = 0, byKind = {}, top = {} },
		stoppedEarly = false,
	}

	local mem: any = { waiting = "" }
	if policy.init then
		policy.init(mem, seed)
	end

	local pendingEvents = {}
	local paid = {}
	out.valueByStars = {}
	local lastProgressPlayed = 0
	local bucket = Harness.BUCKET_CAPACITY
	local bestRank = 0
	local bestLabel = ""

	local function played(): number
		return state.stats.playtime or 0
	end

	local function first(key: string, extra: any?)
		if out.firsts[key] ~= nil then
			return
		end
		local rec = { t = now - start, played = round(played()), yen = state.wallet.yen }
		if extra then
			for k, v in extra do
				rec[k] = v
			end
		end
		out.firsts[key] = rec
		table.insert(out.firstOrder, key)
	end

	local function progress(kind: string)
		local p = played()
		table.insert(out.progress, { t = now - start, played = round(p), kind = kind, gapPlayed = round(p - lastProgressPlayed), waiting = mem.waiting })
		lastProgressPlayed = p
	end

	local function collectErrors(where: string)
		local errs = sim:takeErrors(state)
		for _, e in errs do
			out.errorCount += 1
			if #out.errors < 200 then
				table.insert(out.errors, { t = now - start, where = where, msg = e })
			end
		end
	end

	local function grade(payload: any, channel: string)
		local g = payload.grade
		if type(g) ~= "table" or type(g.label) ~= "string" then
			return
		end
		first("grade." .. g.label, { channel = channel })
		first("quality." .. tostring(g.quality), { label = g.label, channel = channel })
		local r = bestLabelRank(g.label)
		if r > bestRank then
			bestRank = r
			bestLabel = g.label
			progress("grade " .. g.label)
		end
	end

	local function handleEvents()
		local events = sim:drainEvents(state)
		for _, ev in events do
			local n, p = ev.name, ev.payload or {}
			if n == "Herd.CalfBought" then
				first("first_calf", { price = p.price, stars = p.stars })
				paid[p.cowId] = { price = p.price, stars = p.stars, at = played() }
			elseif n == "Market.CowSold" or n == "Processing.CowProcessed" then
				local id = p.cow and p.cow.id
				local rec = id and paid[id]
				if rec then
					paid[id] = nil
					local key = tostring(rec.stars)
					local e = out.valueByStars[key]
					if e == nil then
						e = { n = 0, paid = 0, value = 0, seconds = 0, auction = 0, butchery = 0, q = { 0, 0, 0, 0, 0 } }
						out.valueByStars[key] = e
					end
					e.n += 1
					e.paid += rec.price
					e.value += (if n == "Market.CowSold" then p.total else p.value) or 0
					e.seconds += played() - rec.at
					if n == "Market.CowSold" then e.auction += 1 else e.butchery += 1 end
					local q = p.grade and p.grade.quality
					if q and e.q[q] then e.q[q] += 1 end
				end
			end
			if n == "Market.CowSold" then
				first("first_sale", { total = p.total, label = p.grade and p.grade.label, stars = p.cow and p.cow.stars })
				grade(p, "auction")
			elseif n == "Processing.CowProcessed" then
				first("first_processed", { value = p.value, label = p.grade and p.grade.label })
				grade(p, "butchery")
			elseif n == "Reputation.TierUp" then
				first("rep.tier" .. tostring(p.tier))
				progress("rep tier " .. tostring(p.tier))
			elseif n == "Facilities.Upgraded" then
				first("first_upgrade", { facilityId = p.facilityId })
				if p.built then
					first("facility." .. tostring(p.facilityId), { cost = p.cost })
				end
				progress("facility " .. tostring(p.facilityId) .. " L" .. tostring(p.level))
			elseif n == "Unlocks.Granted" then
				local flag = tostring(p.flag)
				first("unlock:" .. flag)
				if string.sub(flag, 1, 4) == "sys." or string.sub(flag, 1, 5) == "feed." or string.sub(flag, 1, 6) == "breed." then
					progress("unlock " .. flag)
				end
			elseif n == "Staff.Hired" then
				first("first_staff", { roleId = p.roleId })
				progress("hire " .. tostring(p.roleId))
			elseif n == "Staff.Trained" then
				progress("train " .. tostring(p.roleId))
			elseif n == "Research.Completed" then
				first("first_research", { techId = p.techId })
				progress("research " .. tostring(p.techId))
			elseif n == "Contracts.Completed" then
				first("first_contract", { yen = p.yen })
			elseif n == "Breeding.Born" then
				first("first_born", { stars = p.stars, mutation = p.mutation })
			elseif n == "Breeding.Started" then
				first("first_breeding")
			elseif n == "Prestige.Completed" then
				first("prestige." .. tostring(p.n), { points = p.points, earnings = p.earnings, seconds = p.seconds })
				progress("legacy " .. tostring(p.n))
			elseif n == "Prestige.PerkBought" then
				progress("perk " .. tostring(p.perkId))
			elseif n == "Quests.Completed" then
				if type(p.questId) == "string" and string.sub(p.questId, 1, 4) == "tut." then
					first("quest:" .. p.questId)
				end
			elseif n == "Herd.CowFinished" then
				first("first_finished")
			elseif n == "Rewards.Granted" then
				local reason = tostring(p.reason)
				local cat = string.match(reason, "^([^:%.]+)") or reason
				local y = tonumber(p.yen) or 0
				out.rewards.byKind[cat] = (out.rewards.byKind[cat] or 0) + y
				out.rewards.total += y
				out.rewards.count += 1
				if y > 0 then
					table.insert(out.rewards.top, { t = now - start, played = round(played()), reason = reason, yen = y, ema = round(state.wallet.incomeEma or 0) })
					table.sort(out.rewards.top, function(a, b) return a.yen > b.yen end)
					if #out.rewards.top > 15 then
						table.remove(out.rewards.top)
					end
				end
			elseif n == "Market.CowSold" or n == "Processing.CowProcessed" then
				-- (handled above)
			end
			table.insert(pendingEvents, ev)
			if #pendingEvents > 400 then
				table.remove(pendingEvents, 1)
			end
		end
	end

	local function runCommand(name: string, args: any, server: boolean): (boolean, any, any)
		local ok, res, detail = sim:command(state, name, args, now, { server = server })
		if not server then
			out.commands[name] = (out.commands[name] or 0) + 1
			if not ok then
				local code = tostring(res)
				out.rejected[code] = (out.rejected[code] or 0) + 1
				local key = name .. ":" .. code
				out.rejectedBy[key] = (out.rejectedBy[key] or 0) + 1
				if out.rejectDetail[key] == nil and detail ~= nil then
					local d = detail
					if type(d) == "table" then
						local parts = {}
						for _, x in d do
							table.insert(parts, tostring(x))
						end
						d = table.concat(parts, ",")
					end
					out.rejectDetail[key] = tostring(d)
				end
			end
		elseif not ok then
			local key = "server:" .. name .. ":" .. tostring(res)
			out.rejectedBy[key] = (out.rejectedBy[key] or 0) + 1
		end
		collectErrors(name)
		handleEvents()
		return ok, res, detail
	end

	local sessionLeft = math.huge
	local function view(): any
		local evs = pendingEvents
		pendingEvents = {}
		return {
			state = state,
			derived = state.derived,
			config = config,
			now = now,
			t = now - start,
			played = played(),
			events = evs,
			sessionLeft = sessionLeft,
		}
	end

	-- server-side purchases (spender)
	local purchaseSeq = 0
	local function purchase(p: any)
		local Products = config.Products
		if p.kind == "pass" then
			local def = Products.passById[p.id]
			local ok = runCommand("Monetization.GrantPass", { passId = p.id, source = "grant" }, true)
			if ok then
				out.purchases.robux += def and def.robux or 0
				table.insert(out.purchases.list, { t = now - start, played = round(played()), kind = "pass", id = p.id })
			end
		elseif p.kind == "product" then
			local def = Products.byId[p.id]
			purchaseSeq += 1
			local ok, res = runCommand("Monetization.GrantProduct", {
				productId = p.id,
				purchaseId = "bh-" .. tostring(seed) .. "-" .. tostring(purchaseSeq),
				robux = def and def.robux or 0,
			}, true)
			if ok and type(res) == "table" then
				out.purchases.robux += def and def.robux or 0
				table.insert(out.purchases.list, { t = now - start, played = round(played()), kind = "product", id = p.id, yen = res.yen })
				for _, b in res.boosts or {} do
					runCommand("Boosts.Grant", { boostId = b.id, seconds = b.seconds }, true)
				end
				-- time-skip pump
				local guard = 0
				while (state.monetization and state.monetization.pendingSkip or 0) > 0 and guard < 100000 do
					guard += 1
					local ok2, r2 = runCommand("Monetization.ConsumeSkip", { seconds = 30 }, true)
					if not ok2 then
						break
					end
					sim:fastForward(state, r2.consumed, now)
					collectErrors("fastForward")
					handleEvents()
				end
			end
		end
	end

	local function sample()
		local st = state
		local stars = { 0, 0, 0, 0, 0 }
		local herdCount = 0
		for _, cow in (st.herd and st.herd.cows) or {} do
			herdCount += 1
			local s = math.clamp(cow.stars or 1, 1, 5)
			stars[s] += 1
		end
		local fac = {}
		for id, lv in (st.facilities and st.facilities.levels) or {} do
			fac[id] = lv
		end
		local staff = {}
		local staffTotal = 0
		for id, r in (st.staff and st.staff.roles) or {} do
			if r.count > 0 then
				staff[id] = r.count
				staffTotal += r.count
			end
		end
		local rs = st.runStats
		table.insert(out.series, {
			t = now - start,
			played = round(played()),
			yen = st.wallet.yen,
			ema = round(st.wallet.incomeEma or 0),
			earned = rs["yen.earned"] or 0,
			earnedLife = st.stats["yen.earned"] or 0,
			spent = rs["yen.spent"] or 0,
			feed = rs["feed.yen"] or 0,
			tier = st.reputation and st.reputation.tier or 1,
			rep = st.reputation and round(st.reputation.points) or 0,
			herd = herdCount,
			cap = st.derived.herd and st.derived.herd.capacity or 0,
			stars = stars,
			best = bestLabel,
			fac = fac,
			facLevels = rs["facilities.levels"] or 0,
			staff = staff,
			staffTotal = staffTotal,
			research = countKeys(st.research and st.research.done),
			prestige = st.prestige and st.prestige.count or 0,
			lp = st.prestige and st.prestige.points or 0,
			sold = rs["cows.sold"] or 0,
			processed = rs["cows.processed"] or 0,
			finished = rs["cows.finished"] or 0,
			retail = rs["sales.retail.yen"] or 0,
			contracts = rs["contracts.completed"] or 0,
			born = rs["cows.born"] or 0,
			waiting = mem.waiting,
			auction = rs["sales.auction.yen"] or 0,
			rewardYen = out.rewards.total,
			cuts = rs["sales.cuts.yen"] or 0,
			contractYen = rs["sales.contracts.yen"] or 0,
		})
		if (rs["sales.retail.yen"] or 0) > 0 then
			first("first_retail_sale")
		end
	end

	-- main loop ---------------------------------------------------------------------------------
	local schedule = policy.schedule
	local sessionOnline = if schedule then schedule.online else math.huge
	sessionLeft = sessionOnline
	local thinkEvery = policy.thinkEvery or 1
	local thinkIn = 0
	local nextSample = 0
	local prof = { step = 0, decide = 0, commands = 0 }
	out.profile = prof
	sample()
	if policy.onSession then
		policy.onSession(view(), mem, true)
	end

	while now < endAt do
		if opts.maxWallSeconds and os.clock() - wall0 > opts.maxWallSeconds then
			out.stoppedEarly = true
			break
		end
		-- one online second
		now += 1
		local c0 = os.clock()
		sim:step(state, 1, now)
		prof.step += os.clock() - c0
		collectErrors("step")
		handleEvents()
		bucket = math.min(Harness.BUCKET_CAPACITY, bucket + Harness.BUCKET_REFILL)

		thinkIn -= 1
		if thinkIn <= 0 then
			thinkIn = thinkEvery
			local v = view()
			if policy.purchases then
				for _, p in policy.purchases(v, mem) or {} do
					purchase(p)
				end
			end
			local c1 = os.clock()
			local cmds = policy.decide(v, mem) or {}
			prof.decide += os.clock() - c1
			local c2 = os.clock()
			for _, c in cmds do
				if bucket < 1 then
					out.rateLimited += 1
					out.rejected.RateLimited = (out.rejected.RateLimited or 0) + 1
				else
					bucket -= 1
					runCommand(c.name, c.args, false)
				end
			end
			prof.commands += os.clock() - c2
		end

		if now - start >= nextSample then
			sample()
			nextSample += Harness.SAMPLE_EVERY
		end

		sessionLeft -= 1
		if sessionLeft <= 0 and schedule then
			-- leave: final save stamps lastSeen; come back after the gap; join runs catchUp
			if policy.onSession then
				policy.onSession(view(), mem, false)
			end
			sim:touch(state, now)
			local gap = math.min(schedule.offline, endAt - now)
			if gap <= 0 then
				break
			end
			local earnedBefore = state.stats["yen.earned"] or 0
			now += gap
			local summary = sim:catchUp(state, now)
			collectErrors("catchUp")
			handleEvents()
			table.insert(out.offline, {
				t = now - start,
				away = gap,
				simulated = summary and round(summary.simulatedSeconds) or 0,
				yen = summary and summary.yenEarned or 0,
				earned = (state.stats["yen.earned"] or 0) - earnedBefore,
				capped = summary and summary.capped or false,
			})
			sample()
			nextSample = (now - start) + Harness.SAMPLE_EVERY
			sessionLeft = sessionOnline
			thinkIn = 0
			if now < endAt and policy.onSession then
				policy.onSession(view(), mem, true)
			end
		end
	end
	sample()

	local rs = state.runStats
	out.final = {
		t = now - start,
		played = round(played()),
		wall = round(os.clock() - wall0, 2),
		yen = state.wallet.yen,
		earnedLife = state.stats["yen.earned"] or 0,
		earnedRun = rs["yen.earned"] or 0,
		tier = state.reputation and state.reputation.tier or 1,
		best = bestLabel,
		prestige = state.prestige and state.prestige.count or 0,
		legacyEarned = state.prestige and state.prestige.earned or 0,
		facLevels = rs["facilities.levels"] or 0,
		research = countKeys(state.research and state.research.done),
		herd = countKeys(state.herd and state.herd.cows),
		cap = state.derived.herd and state.derived.herd.capacity or 0,
		sold = state.stats["cows.sold"] or 0,
		processed = state.stats["cows.processed"] or 0,
		born = state.stats["cows.born"] or 0,
		collectionOwned = state.collection and state.collection.ownedCount or 0,
		stateBytes = nil,
	}
	return out
end

return Harness
