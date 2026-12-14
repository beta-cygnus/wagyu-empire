--!strict
-- Systems/Research (G5 Investment) — the timed tech tree.
-- Slice: state.research = {
--   done = { [techId] = true },
--   queue = { { id: string, progress: number, paid: number, parked: boolean? } },   -- dense array, front first, <= QUEUE_MAX
-- }
-- Gate: sys.research (granted by the Research Institute). Price is paid when a tech is queued.
-- Spend accounting (round F, MAINT RTM D "Big Spender"): a queued price can be cancelled back, so it is
-- PARKED, not spent: Start takes the yen but leaves stat yen.spent alone (item.parked = true); the price joins
-- yen.spent when the tech finishes, when a cancel keeps part of it (only the kept part), or when a Legacy
-- reset forfeits it (lifetime). Items queued before round F carry no `parked` field: their price already
-- counted at Start, so they keep the old rule (Cancel's Wallet.refund takes the refund back off yen.spent).
-- Load repair: a finished tech whose prerequisites are not all finished is dropped (to a fixed point) and its
-- tech.<id> flag revoked: an impossible save entry never opens research for free.
-- The first `research.slots` queue entries whose prerequisites are all done progress together at
-- `research.speed` research-seconds per second. Finishing grants `tech.<id>`, bumps research.completed
-- and switches the tech's modifiers on. Cancel refund: 100% of the price if no progress yet, 50% once
-- started; queued techs that depend on a cancelled one are cancelled with it (same rule each).
-- See design/specs/G5_Investment.md.

local Types = require("../Types")
local Mods = require("../Mods")
local Unlocks = require("../Unlocks")
local Stats = require("../Stats")
local Wallet = require("../Wallet")
local Requirements = require("../Requirements")

type State = Types.State
type Ctx = Types.Ctx
type ModAdder = Types.ModAdder

export type QueueItem = { id: string, progress: number, paid: number, parked: boolean? }
export type ResearchState = { done: { [string]: boolean }, queue: { QueueItem } }

local GATE_FLAG = "sys.research"
local MAX_ID_LEN = 64
local DONE_EPS = 1e-6
local MAX_ITER = 32

local Research = {}
Research.name = "Research"

local function cfgOf(ctx: Ctx): any
	return (ctx.config :: any).ResearchTree
end

local function resolveConfig(config: any): any
	if type(config) == "table" and type(config.ResearchTree) == "table" then
		return config.ResearchTree
	end
	return config
end

local function isFinite(x: any): boolean
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

local function sortedKeys(dict: { [any]: any }): { string }
	local keys: { string } = {}
	for k in dict do
		if type(k) == "string" then
			table.insert(keys, k)
		end
	end
	table.sort(keys)
	return keys
end

local function describe(ctx: Ctx, mods: { any }): { string }
	local out: { string } = {}
	local fcfg = (ctx.config :: any).Facilities
	local fn = if type(fcfg) == "table" then fcfg.describeMod else nil
	for _, m in mods do
		if type(fn) == "function" then
			table.insert(out, fn(m))
		else
			table.insert(out, `{m.key} {m.kind} {m.value}`)
		end
	end
	return out
end

local function sliceOf(state: State): ResearchState
	return (state :: any).research :: ResearchState
end

local function queueIndex(state: State, techId: string): number?
	local slice = (state :: any).research
	if type(slice) ~= "table" or type(slice.queue) ~= "table" then
		return nil
	end
	for i, item in slice.queue do
		if item.id == techId then
			return i
		end
	end
	return nil
end

--------------------------------------------------------------------------------------------------
-- Exported queries
--------------------------------------------------------------------------------------------------

-- True once the technology has finished this run. GAME_FRAME §5.
function Research.isDone(state: State, techId: string): boolean
	local slice = (state :: any).research
	return type(slice) == "table" and type(slice.done) == "table" and slice.done[techId] == true
end

function Research.isQueued(state: State, techId: string): boolean
	return queueIndex(state, techId) ~= nil
end

-- Number of finished technologies this run.
function Research.completedCount(state: State): number
	local slice = (state :: any).research
	if type(slice) ~= "table" or type(slice.done) ~= "table" then
		return 0
	end
	local n = 0
	for _, v in slice.done do
		if v == true then
			n += 1
		end
	end
	return n
end

-- Parallel research slots (research.slots, floored, clamped 1..MAX_SLOTS). `config` = aggregator or ResearchTree.
function Research.slots(state: State, config: any): number
	local cfg = resolveConfig(config)
	local base = cfg.BASE_SLOTS or 1
	return math.clamp(math.floor(Mods.get(state, "research.slots", base) + 1e-9), 1, cfg.MAX_SLOTS or 4)
end

-- Research-seconds gained per second (research.speed, floored at MIN_SPEED).
function Research.speed(state: State, config: any): number
	local cfg = resolveConfig(config)
	return math.max(cfg.MIN_SPEED or 0.1, Mods.get(state, "research.speed", 1))
end

local function prereqsDone(state: State, tech: any): boolean
	for _, p in tech.prereqs do
		if not Research.isDone(state, p) then
			return false
		end
	end
	return true
end

-- Prerequisites that are neither done nor queued, as Requirements-style strings "tech:<id>".
local function missingPrereqs(state: State, tech: any): { string }
	local out: { string } = {}
	for _, p in tech.prereqs do
		if not Research.isDone(state, p) and not Research.isQueued(state, p) then
			table.insert(out, "tech:" .. p)
		end
	end
	return out
end

-- Refund for cancelling one queue entry.
-- Never more than the tech's price, whatever `paid` holds (defence in depth behind init's clamp).
local function refundFor(cfg: any, item: QueueItem): number
	local share = if item.progress > 0 then (cfg.CANCEL_REFUND_STARTED or 0.5) else (cfg.CANCEL_REFUND_UNSTARTED or 1)
	local tech = cfg.byId[item.id]
	local paid = if isFinite(item.paid) then item.paid else 0
	if tech then
		paid = math.min(paid, tech.cost)
	end
	return math.max(0, math.floor(paid * share + 0.5))
end

-- Credit a refund without counting it as income (it must not feed yen.earned, the income EMA or Legacy).
local function creditRefund(state: State, amount: number, ctx: Ctx)
	if amount <= 0 then
		return
	end
	-- Kernel Wallet.refund: credits round(amount), no yen.earned / EMA, subtracts from yen.spent.
	Wallet.refund(state, amount, "research.refund", ctx)
end

-- Readable lines for a tech's extra unlock flags (tech.unlockText, else the config's phrase builder).
local function unlockLines(cfg: any, tech: any): { string }
	local out: { string } = {}
	for _, flag in tech.unlocks or {} do
		local text = (type(tech.unlockText) == "table" and tech.unlockText[flag])
			or (type(cfg.unlockTextFor) == "function" and cfg.unlockTextFor(flag))
			or flag
		table.insert(out, text)
	end
	return out
end

local function grantTechFlags(state: State, tech: any, ctx: Ctx)
	local flag = "tech." .. tech.id
	if not Unlocks.has(state, flag) then
		Unlocks.grant(state, flag, ctx)
	end
	for _, extra in tech.unlocks do
		if not Unlocks.has(state, extra) then
			Unlocks.grant(state, extra, ctx)
		end
	end
end

-- Yen of a queue item that is parked (not yet in stat yen.spent): its clamped price, 0 for pre-round-F items.
local function parkedOf(item: QueueItem): number
	if item.parked == true and isFinite(item.paid) and item.paid > 0 then
		return math.floor(item.paid)
	end
	return 0
end

local function complete(state: State, tech: any, item: QueueItem, ctx: Ctx)
	-- the price is now spent for good: it counts towards spend objectives from here on
	local parked = parkedOf(item)
	if parked > 0 then
		Stats.inc(state, "yen.spent", parked)
	end
	sliceOf(state).done[tech.id] = true
	grantTechFlags(state, tech, ctx)
	Stats.inc(state, "research.completed", 1)
	Mods.invalidate(state)
	ctx.emit("Research.Completed", { techId = tech.id, name = tech.name, branch = tech.branch, tier = tech.tier })
end

--------------------------------------------------------------------------------------------------
-- System hooks
--------------------------------------------------------------------------------------------------

function Research.init(state: State, ctx: Ctx)
	local s = state :: any
	if type(s.research) ~= "table" then
		s.research = {}
	end
	local slice = s.research
	local cfg = cfgOf(ctx)
	if type(slice.done) ~= "table" then
		slice.done = {}
	end
	for k in slice.done do
		if type(k) ~= "string" then
			slice.done[k] = nil
		end
	end
	for _, id in sortedKeys(slice.done) do
		if slice.done[id] ~= true or cfg.byId[id] == nil then
			slice.done[id] = nil
		end
	end
	-- A finished tech needs every prerequisite finished (Start enforces it): a save that says otherwise is
	-- forged or corrupt, so the entry falls back to "not researched". Repeat until nothing changes, so a
	-- dropped tech also drops everything built on it (MAINT RTM D, RT_Gates).
	local pruned = true
	while pruned do
		pruned = false
		for _, id in sortedKeys(slice.done) do
			for _, p in cfg.byId[id].prereqs do
				if slice.done[p] ~= true then
					slice.done[id] = nil
					pruned = true
					break
				end
			end
		end
	end
	-- tech.<id> is granted only by finishing the tech: a stale flag for a tech that is not done is revoked
	-- (the tech's extra unlock flags are left alone: other sources may grant them too).
	for _, tech in cfg.list do
		if slice.done[tech.id] ~= true then
			Unlocks.revoke(state, "tech." .. tech.id)
		end
	end
	local clean: { QueueItem } = {}
	if type(slice.queue) == "table" then
		local seen: { [string]: boolean } = {}
		local i = 1
		while slice.queue[i] ~= nil and #clean < (cfg.QUEUE_MAX or 5) do
			local item = slice.queue[i]
			i += 1
			if type(item) == "table" and type(item.id) == "string" then
				local tech = cfg.byId[item.id]
				if tech and not slice.done[item.id] and not seen[item.id] then
					seen[item.id] = true
					local progress = if isFinite(item.progress) then math.clamp(item.progress, 0, tech.duration) else 0
					-- `paid` can never exceed the tech's price (the only amount Start ever charges): a loaded
					-- value above it is corrupt or forged and must not become a refund (RT4).
					local paid = if isFinite(item.paid) then math.clamp(math.floor(item.paid), 0, tech.cost) else 0
					-- `parked` survives only as a literal true (absent = pre-round-F item, price already in yen.spent)
					table.insert(clean, { id = item.id, progress = progress, paid = paid, parked = if item.parked == true then true else nil })
				end
			end
		end
	end
	slice.queue = clean
	for _, id in sortedKeys(slice.done) do
		grantTechFlags(state, cfg.byId[id], ctx)
	end
end

function Research.contribute(state: State, add: ModAdder, ctx: Ctx)
	local slice = (state :: any).research
	if type(slice) ~= "table" or type(slice.done) ~= "table" then
		return
	end
	local cfg = cfgOf(ctx)
	for _, tech in cfg.list do
		if slice.done[tech.id] == true then
			for _, m in tech.mods do
				add(m.key, m.kind, m.value)
			end
		end
	end
end

-- Advance the queue analytically: repeatedly jump to the next completion inside dt, so the result is
-- the same for any dt split (leftover time flows into the next eligible tech).
function Research.step(state: State, dt: number, ctx: Ctx)
	local slice = sliceOf(state)
	if slice == nil or #slice.queue == 0 or not (dt > 0) then
		return
	end
	local cfg = cfgOf(ctx)
	local speed = Research.speed(state, cfg)
	local slots = Research.slots(state, cfg)
	local remaining = dt
	local active: { number } = {}
	for _ = 1, MAX_ITER do
		if remaining <= 0 or #slice.queue == 0 then
			break
		end
		table.clear(active)
		for i, item in slice.queue do
			if #active >= slots then
				break
			end
			local tech = cfg.byId[item.id]
			if tech and prereqsDone(state, tech) then
				table.insert(active, i)
			end
		end
		if #active == 0 then
			break
		end
		local jump = remaining
		for _, i in active do
			local item = slice.queue[i]
			local tech = cfg.byId[item.id]
			local need = math.max(0, (tech.duration - item.progress) / speed)
			if need < jump then
				jump = need
			end
		end
		for _, i in active do
			local item = slice.queue[i]
			local tech = cfg.byId[item.id]
			item.progress = math.min(tech.duration, item.progress + jump * speed)
		end
		remaining -= jump
		local finished = false
		for k = #active, 1, -1 do
			local i = active[k]
			local item = slice.queue[i]
			local tech = cfg.byId[item.id]
			if item.progress >= tech.duration - DONE_EPS then
				table.remove(slice.queue, i)
				complete(state, tech, item, ctx)
				finished = true
			end
		end
		if not finished then
			break
		end
	end
end

function Research.onPrestige(state: State, _ctx: Ctx)
	local s = state :: any
	-- a Legacy reset forfeits the queue without refund: its parked prices are spent now (the kernel clears
	-- the run counters right after this hook, so in effect only the lifetime yen.spent keeps them)
	if type(s.research) == "table" and type(s.research.queue) == "table" then
		local forfeited = 0
		for _, item in s.research.queue do
			if type(item) == "table" then
				forfeited += parkedOf(item)
			end
		end
		if forfeited > 0 then
			Stats.inc(state, "yen.spent", forfeited)
		end
	end
	s.research = { done = {}, queue = {} }
	Mods.invalidate(state)
end

-- Inputs of the shared income estimate (Config/Facilities.estimateGain). The wage bill is read from the
-- Staff display slice (same layer: no require); it only weighs staff.wageMult / staff.efficiency.
local function econInfo(state: State, ctx: Ctx): { income: number, herdCap: number, wageBill: number }
	local bal = (ctx.config :: any).Balance
	local base = if type(bal) == "table" and type(bal.BASE_PEN_CAPACITY) == "number" then bal.BASE_PEN_CAPACITY else 2
	local income = Wallet.incomePerMin(state)
	local d = (state :: any).derived
	local staffD = if type(d) == "table" then d.staff else nil
	local wages = if type(staffD) == "table" and type(staffD.wagePerMin) == "number" then staffD.wagePerMin else 0
	return {
		income = if isFinite(income) then math.max(0, income) else 0,
		herdCap = Mods.get(state, "herd.capacity", base),
		wageBill = wages,
	}
end

function Research.derive(state: State, ctx: Ctx)
	local s = state :: any
	if type(s.derived) ~= "table" or type(s.research) ~= "table" then
		return
	end
	local cfg = cfgOf(ctx)
	local slice = sliceOf(state)
	local unlocked = Unlocks.has(state, GATE_FLAG)
	local speed = Research.speed(state, cfg)
	local slots = Research.slots(state, cfg)
	local queueFull = #slice.queue >= (cfg.QUEUE_MAX or 5)

	-- which queue entries are progressing right now
	local activeById: { [string]: boolean } = {}
	local nActive = 0
	for _, item in slice.queue do
		if nActive >= slots then
			break
		end
		local tech = cfg.byId[item.id]
		if tech and prereqsDone(state, tech) then
			activeById[item.id] = true
			nActive += 1
		end
	end

	local queue: { any } = {}
	for i, item in slice.queue do
		local tech = cfg.byId[item.id]
		if tech then
			local active = activeById[item.id] == true
			local entry: { [string]: any } = {
				id = item.id,
				name = tech.name,
				icon = tech.icon,
				position = i,
				progress = math.round(item.progress * 100) / 100,
				duration = tech.duration,
				pct = math.clamp(item.progress / math.max(1, tech.duration), 0, 1),
				active = active,
				blocked = not prereqsDone(state, tech),
				refund = refundFor(cfg, item),
			}
			if active then
				entry.eta = math.ceil((tech.duration - item.progress) / speed)
			end
			table.insert(queue, entry)
		end
	end

	-- estimated yen/min each tech adds at the current income, and its payback (BH round C)
	local fcfg = (ctx.config :: any).Facilities
	local estimate = if type(fcfg) == "table" and type(fcfg.estimateGain) == "function" then fcfg.estimateGain else nil
	local payback = if type(fcfg) == "table" and type(fcfg.paybackMinutes) == "function" then fcfg.paybackMinutes else nil
	local econ = econInfo(state, ctx)

	local techs: { [string]: any } = {}
	local doneMods: { any } = {}
	local doneIndex: { [string]: any } = {}
	local completed = 0
	for _, tech in cfg.list do
		local status
		local entry: { [string]: any } = {
			id = tech.id,
			cost = tech.cost,
			duration = tech.duration,
			effDuration = math.ceil(tech.duration / speed),
			effects = describe(ctx, tech.mods),
			unlockEffects = unlockLines(cfg, tech),
		}
		local gain = if estimate then estimate(tech.mods, econ) else 0
		entry.gainPerMin = gain
		entry.paybackMin = if payback then payback(tech.cost, gain) else nil
		if slice.done[tech.id] then
			status = "done"
			completed += 1
			for _, m in tech.mods do
				local k = m.key .. "|" .. m.kind
				local t = doneIndex[k]
				if t == nil then
					t = { key = m.key, kind = m.kind, value = 0 }
					doneIndex[k] = t
					table.insert(doneMods, t)
				end
				t.value += m.value
			end
			entry.canStart = false
			entry.missing = {}
		elseif activeById[tech.id] or Research.isQueued(state, tech.id) then
			status = "queued"
			entry.canStart = false
			entry.missing = {}
		else
			local missing = missingPrereqs(state, tech)
			if not Requirements.met(state, tech.requirement) then
				for _, m in Requirements.missing(state, tech.requirement) do
					table.insert(missing, m)
				end
			end
			status = if #missing == 0 then "available" else "locked"
			entry.missing = missing
			entry.canAfford = Wallet.canAfford(state, tech.cost)
			entry.canStart = unlocked and #missing == 0 and not queueFull and entry.canAfford
		end
		entry.status = status
		techs[tech.id] = entry
	end
	for _, t in doneMods do
		t.value = math.round(t.value * 10000) / 10000
	end

	local branchOrder: { string } = {}
	for _, b in cfg.branches do
		table.insert(branchOrder, b.id)
	end

	s.derived.research = {
		unlocked = unlocked,
		speed = math.round(speed * 1000) / 1000,
		slots = slots,
		queueMax = cfg.QUEUE_MAX or 5,
		queueFull = queueFull,
		queue = queue,
		techs = techs,
		branches = branchOrder,
		completed = completed,
		total = #cfg.list,
		activeEffects = describe(ctx, doneMods),
		incomePerMin = math.round(econ.income),
	}
end

--------------------------------------------------------------------------------------------------
-- Commands
--------------------------------------------------------------------------------------------------

local function readTech(args: any, ctx: Ctx): (any, string?)
	if type(args) ~= "table" then
		return nil, "BadArgs"
	end
	local id = args.techId
	if type(id) ~= "string" or #id == 0 or #id > MAX_ID_LEN then
		return nil, "BadArgs"
	end
	local tech = cfgOf(ctx).byId[id]
	if tech == nil then
		return nil, "NotFound"
	end
	return tech, nil
end

local function start(state: State, args: any, ctx: Ctx): (boolean, any, any)
	local tech, err = readTech(args, ctx)
	if err then
		return false, err
	end
	local cfg = cfgOf(ctx)
	if not Unlocks.has(state, GATE_FLAG) then
		return false, "Locked", { "unlock:" .. GATE_FLAG }
	end
	if Research.isDone(state, tech.id) then
		return false, "Invalid", "done"
	end
	if Research.isQueued(state, tech.id) then
		return false, "Busy", "queued"
	end
	local slice = sliceOf(state)
	if #slice.queue >= (cfg.QUEUE_MAX or 5) then
		return false, "Full", cfg.QUEUE_MAX or 5
	end
	local missing = missingPrereqs(state, tech)
	if not Requirements.met(state, tech.requirement) then
		for _, m in Requirements.missing(state, tech.requirement) do
			table.insert(missing, m)
		end
	end
	if #missing > 0 then
		return false, "Requirements", missing
	end
	local cost = tech.cost
	if not Wallet.canAfford(state, cost) then
		return false, "InsufficientFunds", cost
	end
	if not Wallet.spend(state, cost, "research." .. tech.id, ctx) then
		return false, "InsufficientFunds", cost
	end
	-- parked, not spent: Wallet.spend counted the price in yen.spent; take it back out until the tech
	-- finishes (complete) or a cancel keeps part of it (cancel). Queue-and-cancel cannot farm spend objectives.
	Stats.inc(state, "yen.spent", -math.round(cost))
	table.insert(slice.queue, { id = tech.id, progress = 0, paid = cost, parked = true })
	local position = #slice.queue
	ctx.emit("Research.Queued", { techId = tech.id, name = tech.name, position = position, cost = cost })
	return true, { techId = tech.id, position = position, cost = cost }
end

local function cancel(state: State, args: any, ctx: Ctx): (boolean, any, any)
	local tech, err = readTech(args, ctx)
	if err then
		return false, err
	end
	local index = queueIndex(state, tech.id)
	if index == nil then
		return false, "NotFound", "notQueued"
	end
	local cfg = cfgOf(ctx)
	local slice = sliceOf(state)
	-- collect the cancelled tech plus every queued tech that (transitively) depends on it
	local removed: { [string]: boolean } = { [tech.id] = true }
	local changed = true
	while changed do
		changed = false
		for _, item in slice.queue do
			if not removed[item.id] then
				local t = cfg.byId[item.id]
				if t then
					for _, p in t.prereqs do
						if removed[p] and not Research.isDone(state, p) then
							removed[item.id] = true
							changed = true
							break
						end
					end
				end
			end
		end
	end
	local keep: { QueueItem } = {}
	local refund = 0
	local parked = 0
	local cancelled: { string } = {}
	for _, item in slice.queue do
		if removed[item.id] then
			refund += refundFor(cfg, item)
			parked += math.min(parkedOf(item), if cfg.byId[item.id] then cfg.byId[item.id].cost else 0)
			table.insert(cancelled, item.id)
		else
			table.insert(keep, item)
		end
	end
	slice.queue = keep
	-- Parked prices enter yen.spent first; Wallet.refund then takes the refunded part back off, so only the
	-- yen the cancel keeps (half of a started tech) stays counted. Pre-round-F items were counted at Start.
	if parked > 0 then
		Stats.inc(state, "yen.spent", parked)
	end
	creditRefund(state, refund, ctx)
	ctx.emit("Research.Cancelled", { techId = tech.id, name = tech.name, cancelled = cancelled, refund = refund })
	return true, { techId = tech.id, cancelled = cancelled, refund = refund }
end

local function prioritize(state: State, args: any, ctx: Ctx): (boolean, any, any)
	local tech, err = readTech(args, ctx)
	if err then
		return false, err
	end
	local index = queueIndex(state, tech.id)
	if index == nil then
		return false, "NotFound", "notQueued"
	end
	local slice = sliceOf(state)
	if index > 1 then
		local item = table.remove(slice.queue, index)
		table.insert(slice.queue, 1, item :: QueueItem)
	end
	return true, { techId = tech.id, position = 1 }
end

Research.commands = {
	Start = start,
	Cancel = cancel,
	Prioritize = prioritize,
}

return Research
