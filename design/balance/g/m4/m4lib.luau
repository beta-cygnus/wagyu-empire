--!nonstrict
-- M4 (round H measurement): shared pieces for "what money buys".
--   Lib.optimizer(opts)   the BH optimizer (tools/balance/policies/optimizer.luau, written before round G) with ONE
--                         change: it acknowledges the current tutorial lesson step (derived entry ack = true) with
--                         Quests.Claim the moment it is current, as the overlay's "Got it" does. The stale bot only
--                         claimed a step once `ready`, i.e. after QuestDefs.ACK_FALLBACK_SECONDS. opts.noLegacy
--                         disables the Legacy reset (Part B branches compare wallets of one run).
--   Lib.spender(variant)  optimizer (as above) + all 5 passes + starter pack at minute 0, and
--                         "passes" nothing else | "boosts" Festival Feast (boost_l) kept running (re-bought when the
--                         marbling boost has < 30 s left) | "skips" a Two-Hour Leap every 30 played minutes while the
--                         server would sell it (Monetization.isSkipCapped = the server's prompt refusal), up to 7000 s.
--   Lib.monitor()         Part E instrumentation: wraps Monetization.step (online organic income per played second),
--                         Rewards.grant + Monetization.notePaid (every minute-priced reward payment) in this process.
--                         Must be installed before Sim.new (hooks are captured there).
--   Lib.Drive             a minimal copy of the BH harness loop that can branch a ranch (deepCopy of state + bot memory).
local Sim = require("../../../../src/shared/Core/Sim")
local ConfigAgg = require("../../../../src/shared/Config/Config")
local Util = require("../../../../src/shared/Core/Util")
local Monetization = require("../../../../src/shared/Core/Systems/Monetization")
local Rewards = require("../../../../src/shared/Core/Lib/Rewards")
local Optimizer = require("../../../../tools/balance/policies/optimizer")
local Breeding = require("../../../../src/shared/Core/Systems/Breeding")
local Mods = require("../../../../src/shared/Core/Mods")

local Lib = {}
Lib.START_NOW = 1_700_000_000

-- policies -----------------------------------------------------------------------------------------

local function ackCmd(v: any): any?
	local q = v.derived and v.derived.quests
	local tut = q and q.tutorial
	if tut and tut.ack and not tut.ready then
		return { name = "Quests.Claim", args = { questId = tut.questId } }
	end
	return nil
end

function Lib.optimizer(opts: any?): any
	opts = opts or {}
	local P = {}
	P.name = opts.name or "optimizerG"
	P.schedule = nil
	P.thinkEvery = 1
	P.init = Optimizer.init
	local saved = Optimizer.settings.minPoints
	P.decide = function(v, mem)
		if opts.noLegacy then
			Optimizer.settings.minPoints = 1e12
		end
		local cmds = Optimizer.decide(v, mem)
		Optimizer.settings.minPoints = saved
		local a = ackCmd(v)
		if a then
			mem.acks = (mem.acks or 0) + 1
			table.insert(cmds, 1, a)
		end
		return cmds
	end
	return P
end

function Lib.spender(variant: string, opts: any?): any
	local P = Lib.optimizer({ name = "spender-" .. variant, noLegacy = opts and opts.noLegacy })
	local baseInit = P.init
	P.init = function(mem, seed)
		baseInit(mem, seed)
		mem.bought = false
		mem.nextSkip = 1800
		mem.skipRefused = 0
	end
	P.purchases = function(v, mem)
		local out = {}
		if not mem.bought then
			mem.bought = true
			for _, pass in v.config.Products.passes do
				table.insert(out, { kind = "pass", id = pass.id })
			end
			table.insert(out, { kind = "product", id = "starter_pack" })
		end
		if variant == "boosts" then
			local active = v.state.boosts and v.state.boosts.active or {}
			local m = active.marbling
			if m == nil or (m.remaining or 0) < 30 then
				table.insert(out, { kind = "product", id = "boost_l" })
			end
		end
		if variant == "skips" and v.played >= mem.nextSkip and v.played < 7000 then
			mem.nextSkip += 1800
			if Monetization.isSkipCapped(v.state, "skip_2h", v.config, v.now) then
				mem.skipRefused += 1
			else
				table.insert(out, { kind = "product", id = "skip_2h" })
			end
		end
		return out
	end
	return P
end

-- Part E monitor ------------------------------------------------------------------------------------

local installed = nil
function Lib.monitor(): any
	if installed then
		return installed
	end
	local mon = { per = setmetatable({}, { __mode = "k" }), grants = 0, notes = 0 }
	installed = mon
	local function rec(state)
		local r = mon.per[state]
		if r == nil then
			r = { lastOrganic = nil, online = {}, pays = {}, offlineOrganic = 0 }
			mon.per[state] = r
		end
		return r
	end
	mon.rec = rec
	local origStep = Monetization.step
	Monetization.step = function(state, dt, ctx)
		local r = rec(state)
		local o = Monetization.organicEarned(state)
		if r.lastOrganic ~= nil and o > r.lastOrganic then
			local d = o - r.lastOrganic
			if ctx.offline then
				r.offlineOrganic += d
			else
				local p = math.floor(state.stats.playtime or 0)
				r.online[p] = (r.online[p] or 0) + d
			end
		end
		r.lastOrganic = o
		return origStep(state, dt, ctx)
	end
	local curMinutes = nil
	local origGrant = Rewards.grant
	Rewards.grant = function(state, reward, reason, ctx)
		mon.grants += 1
		local prev = curMinutes
		curMinutes = if type(reward) == "table" and type(reward.yenMinutes) == "number" then reward.yenMinutes else nil
		local res = origGrant(state, reward, reason, ctx)
		curMinutes = prev
		return res
	end
	local origNote = Monetization.notePaid
	Monetization.notePaid = function(state, yen, config)
		mon.notes += 1
		local r = rec(state)
		local inc = state.monetization and state.monetization.income
		local winSum, paidSum = 0, 0
		if inc then
			for _, x in inc.win do
				winSum += x
			end
			for _, x in inc.paid do
				paidSum += x
			end
		end
		local res = origNote(state, yen, config)
		table.insert(r.pays, {
			p = math.floor(state.stats.playtime or 0),
			yen = yen,
			minutes = curMinutes or 15, -- not inside Rewards.grant = the VIP gift (15 reward-minutes)
			vip = curMinutes == nil,
			winSum = winSum,
			paidBefore = paidSum,
		})
		return res
	end
	-- Evaluate the rule for one state: (a) ledger: at each payment, paid-before + paid <= organic in G8's ring, or the
	-- payment is within its own floor (minutes x 600); (b) independent sliding check over the last 1800 played seconds.
	mon.evaluate = function(state, floorPerMin)
		local r = mon.per[state]
		local out = { payments = 0, paidYen = 0, ledgerOver = 0, ledgerOverYen = 0, slideOver = 0, slideMaxExcess = 0,
			slideMaxRatio = 0, floorYen = 0, offlineOrganic = 0 }
		if r == nil then
			return out
		end
		out.offlineOrganic = r.offlineOrganic
		floorPerMin = floorPerMin or 600
		for i, pay in r.pays do
			if i <= (r.branchedAt or 0) then
				continue -- paid before the branch point (counted in the main line)
			end
			out.payments += 1
			out.paidYen += pay.yen
			local floorYen = pay.minutes * floorPerMin
			if pay.paidBefore + pay.yen > pay.winSum + 0.5 and pay.yen > floorYen + 0.5 then
				out.ledgerOver += 1
				out.ledgerOverYen += pay.paidBefore + pay.yen - pay.winSum
			end
			-- sliding window (p-1800, p]
			local org = 0
			for s = pay.p - 1799, pay.p do
				org += r.online[s] or 0
			end
			local paid, floorAllow = 0, 0
			for _, q in r.pays do
				if q.p > pay.p - 1800 and q.p <= pay.p then
					paid += q.yen
					floorAllow += q.minutes * floorPerMin
				end
			end
			local excess = paid - org - floorAllow
			if excess > 0.5 then
				out.slideOver += 1
				if excess > out.slideMaxExcess then
					out.slideMaxExcess = excess
				end
			end
			local ratio = if org > 0 then paid / org else (if paid > 0 then math.huge else 0)
			if paid > floorAllow and ratio > out.slideMaxRatio then
				out.slideMaxRatio = ratio
			end
		end
		if out.slideMaxRatio == math.huge then
			out.slideMaxRatio = -1
		end
		return out
	end
	return mon
end

-- Drive -----------------------------------------------------------------------------------------------

local Drive = {}
Drive.__index = Drive
Lib.Drive = Drive

local function newAcc()
	return { sold = 0, offlineSold = 0, grades = {}, restocks = 0, restockSpent = 0, rewards = 0, prestige = 0,
		finished = 0, boughtCalves = 0, errors = {}, errorCount = 0, cmds = 0, rejected = {} }
end

function Drive.new(seed: number, policy: any, config: any?): any
	local cfg = config or ConfigAgg
	local sim = Sim.new({ config = cfg })
	local now = Lib.START_NOW
	local state = sim:createState(now, seed)
	local g = setmetatable({ sim = sim, config = cfg, state = state, now = now, start = now, mem = { waiting = "" },
		policy = policy, bucket = 30, pending = {}, acc = newAcc(), seed = seed, seq = 0 }, Drive)
	if policy and policy.init then
		policy.init(g.mem, seed)
	end
	return g
end

function Drive.branch(self: any, policy: any?): any
	local b = setmetatable({ sim = self.sim, config = self.config, state = Util.deepCopy(self.state), now = self.now,
		start = self.start, mem = Util.deepCopy(self.mem), policy = policy or self.policy, bucket = self.bucket,
		pending = {}, acc = newAcc(), seed = self.seed, seq = self.seq }, Drive)
	if installed and installed.per[self.state] then
		-- the branch inherits the monitor history (the window spans the branch point)
		local r = installed.per[self.state]
		local pays = {}
		for _, p in r.pays do
			table.insert(pays, table.clone(p))
		end
		installed.per[b.state] = { lastOrganic = r.lastOrganic, online = table.clone(r.online), pays = pays,
			offlineOrganic = r.offlineOrganic, branchedAt = #pays }
	end
	return b
end

function Drive.drain(self: any, where: string)
	for _, e in self.sim:takeErrors(self.state) do
		self.acc.errorCount += 1
		if #self.acc.errors < 20 then
			table.insert(self.acc.errors, where .. ": " .. tostring(e))
		end
	end
	local a = self.acc
	for _, ev in self.sim:drainEvents(self.state) do
		local n, p = ev.name, ev.payload or {}
		if n == "Market.CowSold" then
			a.sold += 1
			if p.offline then
				a.offlineSold += 1
			end
			a.saleYen = (a.saleYen or 0) + (tonumber(p.total) or 0)
			a.satSum = (a.satSum or 0) + (tonumber(p.saturation) or 0)
			a.idxSum = (a.idxSum or 0) + (if type(p.index) == "number" then p.index else 0)
			local lab = p.grade and p.grade.label
			if lab then
				a.grades[lab] = (a.grades[lab] or 0) + 1
			end
		elseif n == "Processing.CowProcessed" then
			a.sold += 1
			local lab = p.grade and p.grade.label
			if lab then
				a.grades["cut:" .. lab] = (a.grades["cut:" .. lab] or 0) + 1
			end
		elseif n == "Herd.CalfBought" then
			if p.restock then
				a.restocks += 1
				a.restockSpent += p.price or 0
			else
				a.boughtCalves += 1
			end
		elseif n == "Rewards.Granted" then
			a.rewards += tonumber(p.yen) or 0
		elseif n == "Prestige.Completed" then
			a.prestige += 1
		elseif n == "Herd.CowFinished" then
			a.finished += 1
		end
		table.insert(self.pending, ev)
		if #self.pending > 400 then
			table.remove(self.pending, 1)
		end
	end
end

function Drive.cmd(self: any, name: string, args: any, server: boolean): (boolean, any)
	local ok, res = self.sim:command(self.state, name, args, self.now, { server = server })
	if not server then
		self.acc.cmds += 1
	end
	if not ok then
		local k = name .. ":" .. tostring(res)
		self.acc.rejected[k] = (self.acc.rejected[k] or 0) + 1
	end
	self:drain(name)
	return ok, res
end

function Drive.view(self: any): any
	local evs = self.pending
	self.pending = {}
	return { state = self.state, derived = self.state.derived, config = self.config, now = self.now,
		t = self.now - self.start, played = self.state.stats.playtime or 0, events = evs, sessionLeft = math.huge }
end

-- online seconds; act = the policy plays (decide every second), else the player stays online doing nothing
function Drive.online(self: any, seconds: number, act: boolean)
	for _ = 1, seconds do
		self.now += 1
		self.sim:step(self.state, 1, self.now)
		self:drain("step")
		self.bucket = math.min(30, self.bucket + 12)
		if act and self.policy then
			local v = self:view()
			if self.policy.purchases then
				for _, p in self.policy.purchases(v, self.mem) or {} do
					if p.kind == "pass" then
						self:buyPass(p.id)
					else
						self:buy(p.id)
					end
				end
			end
			for _, c in self.policy.decide(v, self.mem) or {} do
				if self.bucket >= 1 then
					self.bucket -= 1
					self:cmd(c.name, c.args, false)
				end
			end
		else
			self.pending = {}
		end
	end
end

-- really away: final save stamps lastSeen, the join runs catchUp (GameService)
function Drive.away(self: any, seconds: number): any
	self.sim:touch(self.state, self.now)
	self.now += seconds
	local summary = self.sim:catchUp(self.state, self.now)
	self:drain("catchUp")
	return summary
end

function Drive.buyPass(self: any, id: string): boolean
	return (self:cmd("Monetization.GrantPass", { passId = id, source = "grant" }, true))
end

-- the server path (MonetizationService): GrantProduct, each boost through Boosts.Grant, then the skip pump
-- (ConsumeSkip SKIP_SLICE + sim:fastForward until pendingSkip is 0)
function Drive.buy(self: any, productId: string): (boolean, any)
	local def = self.config.Products.byId[productId]
	if def and def.effects.timeSkip and Monetization.isSkipCapped(self.state, productId, self.config, self.now) then
		return false, "Limit"
	end
	self.seq += 1
	local ok, res = self:cmd("Monetization.GrantProduct", { productId = productId,
		purchaseId = "m4-" .. tostring(self.seed) .. "-" .. tostring(self.now) .. "-" .. tostring(self.seq),
		robux = def and def.robux or 0 }, true)
	if not ok then
		return false, res
	end
	for _, b in res.boosts or {} do
		self:cmd("Boosts.Grant", { boostId = b.id, seconds = b.seconds }, true)
	end
	local slice = self.config.Products.SKIP_SLICE or 30
	local guard = 0
	while (self.state.monetization.pendingSkip or 0) > 0 and guard < 100000 do
		guard += 1
		local ok2, r2 = self:cmd("Monetization.ConsumeSkip", { seconds = slice }, true)
		if not ok2 then
			break
		end
		self.sim:fastForward(self.state, r2.consumed, self.now)
		self:drain("fastForward")
	end
	return true, res
end

-- a snapshot of what we compare
function Drive.snap(self: any): any
	local st = self.state
	local rs = st.runStats or {}
	local stars = { 0, 0, 0, 0, 0 }
	local herd, finished = 0, 0
	for _, cow in (st.herd and st.herd.cows) or {} do
		herd += 1
		stars[math.clamp(cow.stars or 1, 1, 5)] += 1
		if cow.stage == "finished" then
			finished += 1
		end
	end
	local boosts = {}
	for id, b in (st.boosts and st.boosts.active) or {} do
		boosts[id] = math.floor(b.remaining or 0)
	end
	return {
		played = math.floor(st.stats.playtime or 0),
		t = self.now - self.start,
		yen = st.wallet.yen,
		herd = herd,
		finished = finished,
		cap = st.derived.herd and st.derived.herd.capacity or 0,
		stars = stars,
		earned = st.stats["yen.earned"] or 0,
		spent = st.stats["yen.spent"] or 0,
		organic = Monetization.organicEarned(st),
		feed = rs["feed.yen"] or 0,
		sold = st.stats["cows.sold"] or 0,
		processed = st.stats["cows.processed"] or 0,
		restockBought = st.stats["restock.bought"] or 0,
		restockSpent = st.stats["restock.spent"] or 0,
		restockDeclined = st.stats["restock.declined"] or 0,
		declUnprofitable = st.stats["restock.declined.unprofitable"] or 0,
		declWallet = st.stats["restock.declined.wallet"] or 0,
		declNoPen = st.stats["restock.declined.noPen"] or 0,
		declNoBreed = st.stats["restock.declined.noBreed"] or 0,
		tier = st.reputation and st.reputation.tier or 1,
		prestige = st.prestige and st.prestige.count or 0,
		facLevels = rs["facilities.levels"] or 0,
		research = (function()
			local n = 0
			for _ in (st.research and st.research.done) or {} do
				n += 1
			end
			return n
		end)(),
		yenPerMin = Monetization.yenPerMin(st, self.config),
		ema = st.wallet.incomeEma or 0,
		boosts = boosts,
		mutationChance = (function() local ok, o = pcall(Breeding.currentOpts, st, self.config); return if ok then o.mutationChance else -1 end)(),
		sellMult = Mods.get(st, "market.sellPrice", 1),
		offlineCap = Mods.get(st, "offline.capSeconds", 7200),
		offlineEff = Mods.get(st, "offline.efficiency", 0.5),
		autoCare = Mods.get(st, "auto.care", 0),
		organicPerMinWindow = Monetization.windowRate(st, self.config) or -1,
	}
end

return Lib
