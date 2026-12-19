--!strict
-- The simulation kernel (TECH_FRAME §3.2). Pure: no Roblox API, no clock, no global randomness.
--
--   local sim = Sim.new({ config = cfg?, systems = list?, strict = bool? })
--   sim:createState(now, seed?) / sim:prepare(state, now) / sim:step(state, dt, now)
--   sim:catchUp(state, now) / sim:fastForward(state, seconds, now) / sim:command(state, name, args, now, {server})
--   sim:drainEvents(state) / sim:touch(state, now) / sim:prestigeReset(state, now)
--   extras: sim:mutate(state, now, fn), sim:takeErrors(state), sim:getSystem(name), sim:hasCommand(name)
--
-- Runtime data per state (event queue, outbox, error log) lives in a weak-keyed side table of the sim,
-- never inside the state, so the state stays plain persisted data.
--
-- Failure isolation: in the default mode every system hook (init, contribute, derive, step, onEvent,
-- onPrestige) runs in pcall; a failure is recorded (sim:takeErrors) and the other systems continue. With
-- strict = true (tests) hook errors propagate. Command handlers are always transactional (see command).
local Types = require("./Types")
local Util = require("./Util")
local Rng = require("./Rng")
local Mods = require("./Mods")
local Wallet = require("./Wallet")
local Unlocks = require("./Unlocks")
local Stats = require("./Stats")
local Ids = require("./Ids")
local Errors = require("./Errors")
local Validate = require("./Validate")
local Migrations = require("./Migrations")
local BalanceDefault = require("../Config/Balance")

type State = Types.State
type System = Types.System
type Ctx = Types.Ctx
type GameEvent = Types.GameEvent
type OfflineSummary = Types.OfflineSummary

export type SimOptions = { config: any?, systems: { System }?, strict: boolean? }

-- Optional third argument of sim:catchUp (additive extra). When `yield` is given it is called after every
-- `yieldEvery` offline sub-steps (default CATCHUP_YIELD_EVERY = 250, i.e. 1,250 simulated seconds) except
-- after the last one, so a Roblox caller can pass `function() task.wait() end` and spread a long catch-up
-- over several frames. The result is identical with or without yielding. While it is suspended the caller
-- must not step, command or save that state.
export type CatchUpOptions = { yield: (() -> ())?, yieldEvery: number? }

export type Sim = {
	config: any,
	systems: { System },
	strict: boolean,
	createState: (self: Sim, now: number, seed: number?) -> State,
	prepare: (self: Sim, state: State, now: number) -> State,
	step: (self: Sim, state: State, dt: number, now: number) -> (),
	catchUp: (self: Sim, state: State, now: number, opts: CatchUpOptions?) -> OfflineSummary?,
	fastForward: (self: Sim, state: State, seconds: number, now: number) -> (),
	command: (self: Sim, state: State, name: string, args: any, now: number, opts: { server: boolean? }?) -> (boolean, any, any),
	drainEvents: (self: Sim, state: State) -> { GameEvent },
	touch: (self: Sim, state: State, now: number) -> (),
	prestigeReset: (self: Sim, state: State, now: number) -> boolean,
	mutate: (self: Sim, state: State, now: number, fn: (State, Ctx) -> ()) -> (),
	takeErrors: (self: Sim, state: State) -> { string },
	getSystem: (self: Sim, name: string) -> System?,
	hasCommand: (self: Sim, name: string) -> boolean,
}

type Hook = { fn: any, label: string }

local Sim = {}
Sim.__index = Sim
Sim.CATCHUP_YIELD_EVERY = 250 -- default sub-steps between catchUp yields (CatchUpOptions.yieldEvery)

local PRESTIGE_RESET = "Kernel.PrestigeReset"
local PRESTIGE_DONE = "Kernel.PrestigeDone"
local OFFLINE_SUMMARY = "Offline.Summary"

Sim.EVENT_PRESTIGE_RESET = PRESTIGE_RESET
Sim.EVENT_PRESTIGE_DONE = PRESTIGE_DONE
Sim.EVENT_OFFLINE_SUMMARY = OFFLINE_SUMMARY
-- Error text thrown by sim:prepare for a save written by a newer build (the save is left untouched).
Sim.ERR_SCHEMA_TOO_NEW = "SchemaTooNew"

local HUGE = math.huge
local SEED_MOD = 2147483646

local function finite(x: any): boolean
	return type(x) == "number" and x == x and x ~= HUGE and x ~= -HUGE
end

-- meta.seenMax only ever moves forward (catchUp end, touch). Round F, RT2 server hopping.
local function raiseSeen(meta: any, t: number)
	if not finite(meta.seenMax) or meta.seenMax < t then
		meta.seenMax = t
	end
end

-- ---------------------------------------------------------------- construction

local function mergeBalance(cfg: any): { [string]: any }
	local out: { [string]: any } = {}
	local src = if type(cfg) == "table" and type(cfg.Balance) == "table" then cfg.Balance else nil
	for k, v in BalanceDefault :: any do
		if src ~= nil and type(v) == "number" and finite(src[k]) then
			out[k] = src[k]
		else
			out[k] = v
		end
	end
	return out
end

function Sim.new(opts: SimOptions?): Sim
	local o: any = opts or {}
	local config = o.config
	if config == nil then
		config = require("../Config/Config")
	end
	local systems = o.systems
	if systems == nil then
		systems = require("./Registry")
	end

	local self: any = setmetatable({}, Sim)
	self.config = config
	self.strict = o.strict == true
	self._b = mergeBalance(config)
	self._runtimes = setmetatable({}, { __mode = "k" })
	self._commands = {}
	self._byName = {}
	self.systems = {}

	local hooks: { [string]: { Hook } } = {
		init = {},
		contribute = {},
		derive = {},
		step = {},
		onEvent = {},
		onPrestige = {},
	}
	for i, sys in ipairs(systems) do
		if type(sys) ~= "table" or type(sys.name) ~= "string" or sys.name == "" then
			error(string.format("Sim.new: system #%d has no name", i), 2)
		end
		if self._byName[sys.name] ~= nil then
			error("Sim.new: duplicate system " .. sys.name, 2)
		end
		self._byName[sys.name] = sys
		table.insert(self.systems, sys)
		for hookName, list in hooks do
			local fn = (sys :: any)[hookName]
			if type(fn) == "function" then
				table.insert(list, { fn = fn, label = sys.name .. "." .. hookName })
			end
		end
		if type(sys.commands) == "table" then
			for cmd, fn in sys.commands do
				if type(cmd) == "string" and type(fn) == "function" then
					self._commands[sys.name .. "." .. cmd] = { fn = fn, server = false }
				end
			end
		end
		if type(sys.serverCommands) == "table" then
			for cmd, fn in sys.serverCommands do
				if type(cmd) == "string" and type(fn) == "function" then
					self._commands[sys.name .. "." .. cmd] = { fn = fn, server = true }
				end
			end
		end
	end
	-- hook lists must follow Registry order; `hooks` was filled in system order per hook, so they do.
	self._hooks = hooks
	-- systems with contribute, in order, for Mods.recompute
	local contributors = {}
	for _, sys in ipairs(self.systems) do
		if type(sys.contribute) == "function" then
			table.insert(contributors, sys)
		end
	end
	self._contributors = contributors
	return self :: Sim
end

-- ---------------------------------------------------------------- runtime side table

local function runtime(self: any, state: any): any
	local rt = self._runtimes[state]
	if rt == nil then
		rt = { queue = {}, outbox = {}, errors = {}, prestigePending = false, inCommand = false }
		self._runtimes[state] = rt
	end
	return rt
end

local function recordError(self: any, rt: any, label: string, err: any)
	table.insert(rt.errors, label .. ": " .. tostring(err))
	local cap = self._b.MAX_ERRORS_KEPT
	while #rt.errors > cap do
		table.remove(rt.errors, 1)
	end
end

local function guard(self: any, rt: any, label: string, fn: any, ...: any)
	if self.strict then
		fn(...)
		return
	end
	local ok, err = pcall(fn, ...)
	if not ok then
		recordError(self, rt, label, err)
	end
end

local function emit(self: any, rt: any, name: any, payload: any)
	if type(name) ~= "string" or name == "" then
		return
	end
	if #rt.queue >= self._b.MAX_QUEUED_EVENTS then
		recordError(self, rt, "emit", "event queue full, dropped " .. name)
		return
	end
	local p = nil
	if type(payload) == "table" then
		p = Util.deepCopy(payload)
	end
	table.insert(rt.queue, { name = name, payload = p })
end

local function pushOutbox(self: any, rt: any, ev: any)
	local out = rt.outbox
	if #out >= self._b.MAX_QUEUED_EVENTS then
		table.remove(out, 1)
	end
	table.insert(out, ev)
end

local function makeCtx(self: any, state: any, rt: any, now: number, dt: number, offline: boolean, server: boolean): Ctx
	local ctx: any = {
		now = now,
		dt = dt,
		offline = offline,
		server = server,
		rng = Rng.forState(state),
		config = self.config,
	}
	ctx.emit = function(name: string, payload: { [string]: any }?)
		emit(self, rt, name, payload)
	end
	return ctx :: Ctx
end

local function restoreInto(target: any, source: any)
	table.clear(target)
	for k, v in source do
		target[k] = v
	end
end

-- ---------------------------------------------------------------- core passes

local function recompute(self: any, state: any, rt: any, ctx: Ctx)
	if self.strict then
		Mods.recompute(state, self._contributors, ctx, nil)
	else
		Mods.recompute(state, self._contributors, ctx, function(label: string, fn: any, ...: any)
			guard(self, rt, label, fn, ...)
		end)
	end
end

local function runHooks(self: any, rt: any, hookName: string, ...: any)
	for _, h in self._hooks[hookName] do
		guard(self, rt, h.label, h.fn, ...)
	end
end

local function dispatch(self: any, state: any, rt: any, ctx: Ctx)
	local rounds = 0
	local maxRounds = self._b.MAX_EVENT_ROUNDS
	local handlers = self._hooks.onEvent
	while #rt.queue > 0 do
		if rounds >= maxRounds then
			local left = rt.queue
			rt.queue = {}
			for _, ev in left do
				pushOutbox(self, rt, ev)
				if ev.name == PRESTIGE_RESET then
					rt.prestigePending = true
				end
			end
			recordError(self, rt, "events", string.format("cascade deeper than %d rounds; %d events not dispatched", maxRounds, #left))
			break
		end
		rounds += 1
		local batch = rt.queue
		rt.queue = {}
		for _, ev in batch do
			pushOutbox(self, rt, ev)
			if ev.name == PRESTIGE_RESET then
				rt.prestigePending = true
			end
			for _, h in handlers do
				guard(self, rt, h.label, h.fn, state, ev.name, ev.payload, ctx)
			end
		end
	end
end

local function prestigeCore(self: any, state: any, rt: any, ctx: Ctx)
	runHooks(self, rt, "onPrestige", state, ctx)
	Stats.clearRun(state)
	Unlocks.clearRun(state)
	runHooks(self, rt, "init", state, ctx)
	recompute(self, state, rt, ctx)
	local startYen = self._b.START_YEN + Mods.get(state, "prestige.startYen", 0)
	Wallet.reset(state, math.min(startYen, self._b.YEN_MAX))
	ctx.emit(PRESTIGE_DONE, { startYen = Wallet.balance(state) })
end

-- Runs the Legacy reset. Inside a command the command's own transaction protects it; elsewhere it is
-- protected here (snapshot, pcall, restore on failure).
local function doPrestige(self: any, state: any, rt: any, ctx: Ctx): boolean
	if rt.inCommand then
		prestigeCore(self, state, rt, ctx)
		return true
	end
	local snapshot = Util.deepCopy(state)
	local queueBefore = table.clone(rt.queue)
	local outboxBefore = table.clone(rt.outbox)
	local ok, err = pcall(prestigeCore, self, state, rt, ctx)
	if ok then
		return true
	end
	restoreInto(state, snapshot)
	rt.queue = queueBefore
	rt.outbox = outboxBefore
	recordError(self, rt, "prestige", err)
	if self.strict then
		error(err, 0)
	end
	return false
end

-- Dispatch queued events, run a requested Legacy reset, recompute modifiers if dirty.
local function settle(self: any, state: any, rt: any, ctx: Ctx)
	dispatch(self, state, rt, ctx)
	local resets = 0
	while rt.prestigePending and resets < 2 do
		resets += 1
		rt.prestigePending = false
		doPrestige(self, state, rt, ctx)
		dispatch(self, state, rt, ctx)
	end
	rt.prestigePending = false
	if Mods.isDirty(state) then
		recompute(self, state, rt, ctx)
	end
end

local function subStep(self: any, state: any, rt: any, ctx: Ctx, dt: number, offline: boolean)
	if Mods.isDirty(state) then
		recompute(self, state, rt, ctx)
	end
	Wallet.tick(state, dt, ctx)
	for _, h in self._hooks.step do
		guard(self, rt, h.label, h.fn, state, dt, ctx)
	end
	if not offline then
		Stats.inc(state, "playtime", dt)
	end
	if #rt.queue > 0 or rt.prestigePending then
		settle(self, state, rt, ctx)
	elseif Mods.isDirty(state) then
		recompute(self, state, rt, ctx)
	end
end

-- Simulate `total` seconds in sub-steps of at most maxStep. ctx.now of a sub-step = its end instant:
-- startNow + elapsed * nowScale, and exactly endNow for the last one. When `pause` is a function it is called
-- after every `pauseEvery` sub-steps except the last (catchUp's cooperative yield; it may yield the coroutine).
local function runSubSteps(self: any, state: any, rt: any, ctx: any, total: number, maxStep: number, offline: boolean, startNow: number, nowScale: number, endNow: number, pause: any?, pauseEvery: number?)
	ctx.offline = offline
	local elapsed = 0
	local count = 0
	local every = pauseEvery or 0
	while elapsed < total - 1e-9 do
		local sub = math.min(maxStep, total - elapsed)
		elapsed += sub
		local last = elapsed >= total - 1e-9
		ctx.dt = sub
		ctx.now = if last then endNow else startNow + elapsed * nowScale
		subStep(self, state, rt, ctx, sub, offline)
		if pause ~= nil and not last and every > 0 then
			count += 1
			if count >= every then
				count = 0
				pause()
			end
		end
	end
	ctx.dt = 0
end

local function finish(self: any, state: any, rt: any, ctx: Ctx)
	if Mods.isDirty(state) then
		recompute(self, state, rt, ctx)
	end
	runHooks(self, rt, "derive", state, ctx)
	local meta = state.meta
	if type(meta) == "table" then
		meta.playTime = Stats.get(state, "playtime")
	end
end

local function seedFrom(now: number): number
	return math.floor(math.abs(now) * 1000) % SEED_MOD + 1
end

-- Kernel slices of a loaded save: create missing ones and repair invalid kernel fields.
local function ensureKernel(self: any, state: any, now: number)
	Util.defaults(state, { meta = {}, wallet = {}, stats = {}, runStats = {}, unlocks = {}, settings = {} })
	if not finite(state.v) then
		state.v = Migrations.CURRENT
	end
	local meta = state.meta
	if not finite(meta.createdAt) then
		meta.createdAt = now
	end
	if not finite(meta.lastSeen) then
		meta.lastSeen = now
	end
	-- meta.seenMax (round F): the offline clock that never runs backwards (see catchUp). Saves from before round F
	-- lack it and start from lastSeen. A mark more than MAX_CLOCK_AHEAD past the server clock is impossible (corrupt)
	-- and is ignored; with no usable mark the server clock is used, which grants no offline time.
	local limit = now + self._b.MAX_CLOCK_AHEAD
	local high = -HUGE
	if finite(meta.seenMax) and meta.seenMax <= limit then
		high = meta.seenMax
	end
	if meta.lastSeen <= limit and meta.lastSeen > high then
		high = meta.lastSeen
	end
	meta.seenMax = if high > -HUGE then high else now
	if not finite(meta.playTime) or meta.playTime < 0 then
		meta.playTime = 0
	end
	if not finite(meta.seed) then
		meta.seed = seedFrom(meta.createdAt)
	end
	if meta.nextId == nil then
		meta.nextId = 1
	elseif not Util.isInt(meta.nextId, 1) then
		meta.nextId = Ids.CORRUPT_RESTART
	end
	-- a valid but stale counter must never re-issue an id the save still holds
	local highest = Ids.highestInUse(state)
	if highest >= meta.nextId then
		meta.nextId = highest + 1
	end
	if type(meta.rng) ~= "table" then
		meta.rng = {}
	end
	if not Rng.isValidState(meta.rng.s) then
		meta.rng.s = Rng.seedState(meta.seed + meta.nextId)
	end
	for _, key in { "stats", "runStats" } do
		local t = state[key]
		for k, v in t do
			if type(k) ~= "string" or not finite(v) then
				t[k] = nil
			end
		end
	end
	local w = state.wallet
	w.yen = if finite(w.yen) and w.yen > 0 then math.min(math.round(w.yen), self._b.YEN_MAX) else 0
	-- The income average can never exceed what lifetime earnings could have produced (RT4): every yen reaches it
	-- through the pool and adds at most ln2 / INCOME_EMA_HALFLIFE * 60 per yen (0.35 at 120 s), and the pool never
	-- holds more than was earned. Clamp both against lifetime "yen.earned" (and YEN_MAX) so a forged or corrupted
	-- average cannot turn "minutes of income" rewards into wealth.
	local earned = Stats.get(state, "yen.earned")
	if not finite(earned) or earned < 0 then
		earned = 0
	end
	earned = math.min(earned, self._b.YEN_MAX)
	local emaCap = earned * math.log(2) / self._b.INCOME_EMA_HALFLIFE * 60
	w.incomeEma = if finite(w.incomeEma) and w.incomeEma > 0 then math.min(w.incomeEma, emaCap) else 0
	w.incomePending = if finite(w.incomePending) and w.incomePending > 0 then math.min(w.incomePending, earned) else 0
	-- the slow companion average is fed by the same drained rate, so its exact bound is earned x ln2 / INCOME_AVG_HALFLIFE x 60
	local avgCap = earned * math.log(2) / self._b.INCOME_AVG_HALFLIFE * 60
	w.incomeAvg = if finite(w.incomeAvg) and w.incomeAvg > 0 then math.min(w.incomeAvg, avgCap) else 0
	for flag, v in state.unlocks do
		if type(flag) ~= "string" or v ~= true then
			state.unlocks[flag] = nil
		end
	end
end

-- ---------------------------------------------------------------- public API

-- New player: kernel slices, every system init, modifiers computed, derive run. Counts a login.
function Sim.createState(self: any, now: number, seed: number?): State
	local t = if finite(now) then now else 0
	local s = if finite(seed) then seed :: number else seedFrom(t)
	local b = self._b
	local state: any = {
		v = Migrations.CURRENT,
		meta = { createdAt = t, lastSeen = t, seenMax = t, playTime = 0, seed = s, nextId = 1, rng = { s = Rng.seedState(s) } },
		wallet = { yen = b.START_YEN, incomeEma = 0, incomePending = 0, incomeAvg = 0 },
		stats = {},
		runStats = {},
		unlocks = {},
		derived = { dirty = true, mods = {} },
		settings = {},
	}
	local rt = runtime(self, state)
	local ctx = makeCtx(self, state, rt, t, 0, false, true)
	Stats.inc(state, "logins", 1)
	runHooks(self, rt, "init", state, ctx)
	settle(self, state, rt, ctx)
	finish(self, state, rt, ctx)
	return state
end

-- After load: migrate -> sanitize -> repair kernel slices -> init all -> modifiers -> derive. Counts a login.
-- Mutates and returns the same table. Unusable data (not a ranch: no `meta` table and no non-empty table slice,
-- see Migrations.isRanch) is replaced in place by a fresh state; a ranch with a corrupted version field or a lost
-- meta table is repaired (meta rebuilt by ensureKernel and init), never replaced (see Migrations).
-- A save written by a newer build (integral v > Migrations.CURRENT) is refused BEFORE anything is changed:
-- prepare throws the message Sim.ERR_SCHEMA_TOO_NEW ("SchemaTooNew", raised with level 0 so it is the exact
-- error text) and the caller must abandon the session without saving.
function Sim.prepare(self: any, state: any, now: number): State
	local t = if finite(now) then now else 0
	if type(state) ~= "table" then
		return Sim.createState(self, t, nil)
	end
	if Migrations.isTooNew(state) then
		error(Sim.ERR_SCHEMA_TOO_NEW, 0)
	end
	local migrated = Migrations.migrate(state)
	if migrated == nil then
		local fresh = Sim.createState(self, t, nil)
		restoreInto(state, fresh)
		self._runtimes[state] = self._runtimes[fresh]
		self._runtimes[fresh] = nil
		return state
	end
	if migrated ~= state then
		restoreInto(state, migrated)
	end
	-- Sanitizing non-finite numbers to zero would make a corrupt reward ledger look unspent.
	local mon = state.monetization
	local income = type(mon) == "table" and mon.income
	if type(income) == "table" and type(income.paid) == "table" then
		for _, amount in income.paid do
			if not finite(amount) then
				income.paid = {} -- let Monetization.init repair the invalid ring conservatively
				break
			end
		end
	end
	Validate.sanitize(state)
	ensureKernel(self, state, t)
	state.derived = { dirty = true, mods = {} }
	local rt = runtime(self, state)
	local ctx = makeCtx(self, state, rt, t, 0, false, true)
	Stats.inc(state, "logins", 1)
	runHooks(self, rt, "init", state, ctx)
	settle(self, state, rt, ctx)
	finish(self, state, rt, ctx)
	return state
end

-- Online progress: dt seconds ending at `now`, in sub-steps <= Balance.ONLINE_MAX_STEP. Counts playtime,
-- sets meta.lastSeen = now. dt above Balance.MAX_STEP_CALL is truncated; dt <= 0 or non-finite is ignored.
function Sim.step(self: any, state: any, dt: number, now: number)
	if not finite(dt) or dt <= 0 then
		return
	end
	local b = self._b
	local d = math.min(dt, b.MAX_STEP_CALL)
	local t = if finite(now) then now else (if finite(state.meta.lastSeen) then state.meta.lastSeen else 0) + d
	local rt = runtime(self, state)
	local ctx = makeCtx(self, state, rt, t - d, 0, false, false)
	runSubSteps(self, state, rt, ctx, d, b.ONLINE_MAX_STEP, false, t - d, 1, t)
	local meta = state.meta
	meta.lastSeen = t
	-- The offline clock advances with online play. When it is ahead of this server (the previous session ran on a
	-- server whose clock is fast), it keeps its lead and moves on by the seconds played here, so returning to the
	-- fast server later counts only the real absence since; otherwise it follows this server's clock.
	local sm = meta.seenMax
	if finite(sm) and sm > t - d + 1e-3 and sm <= t + b.MAX_CLOCK_AHEAD then
		meta.seenMax = sm + d
	else
		meta.seenMax = t
	end
	finish(self, state, rt, ctx)
end

-- Offline progress since meta.lastSeen: simulates min(away, cap) * efficiency seconds in offline sub-steps,
-- spreading ctx.now from lastSeen to now. Emits and returns the summary when away >= OFFLINE_MIN_AWAY.
-- opts (CatchUpOptions, optional): cooperative yield for long catch-ups; see the type above.
function Sim.catchUp(self: any, state: any, now: number, opts: CatchUpOptions?): OfflineSummary?
	local pause: any = nil
	local pauseEvery = Sim.CATCHUP_YIELD_EVERY
	if type(opts) == "table" then
		if type(opts.yield) == "function" then
			pause = opts.yield
		end
		if Util.isInt(opts.yieldEvery, 1) then
			pauseEvery = opts.yieldEvery :: number
		end
	end
	if not finite(now) then
		return nil
	end
	local meta = state.meta
	local b = self._b
	local last = meta.lastSeen
	if not finite(last) or last > now then
		meta.lastSeen = now
		return nil
	end
	-- Away time counts from the offline clock meta.seenMax when it is later than lastSeen (round F, RT2): a session
	-- on a server whose clock runs fast leaves seenMax ahead, and a session on a correct server re-anchors only
	-- lastSeen, so hopping back to the fast server counts the real absence once instead of a fresh "hour away" on
	-- every hop. A mark beyond MAX_CLOCK_AHEAD is corrupt and ignored.
	local sm = meta.seenMax
	if finite(sm) and sm > last and sm <= now + b.MAX_CLOCK_AHEAD then
		if sm > now then
			meta.lastSeen = now
			return nil
		end
		last = sm
	end
	local away = now - last
	if away <= 0 then
		return nil
	end
	local rt = runtime(self, state)
	local ctx = makeCtx(self, state, rt, last, 0, true, true)
	if Mods.isDirty(state) then
		recompute(self, state, rt, ctx)
	end
	local cap = Mods.get(state, "offline.capSeconds", b.OFFLINE_CAP_BASE)
	if not finite(cap) or cap < 0 then
		cap = 0
	end
	local eff = Util.clamp(Mods.get(state, "offline.efficiency", b.OFFLINE_EFFICIENCY_BASE), 0, b.OFFLINE_MAX_EFFICIENCY)
	local simulated = math.min(away, cap) * eff
	local before = table.clone(state.stats)
	if simulated > 0 then
		-- Market events follow wall time. Care timers advance only over the credited absence.
		(ctx :: any).careClockRate = math.min(away, cap) / simulated
		runSubSteps(self, state, rt, ctx, simulated, b.OFFLINE_MAX_STEP, true, last, away / simulated, now, pause, pauseEvery)
	end
	ctx.now = now
	meta.lastSeen = now
	raiseSeen(meta, now)
	local summary: OfflineSummary? = nil
	if away >= b.OFFLINE_MIN_AWAY then
		local deltas: { [string]: number } = {}
		for k, v in state.stats do
			local prev = before[k]
			local dv = v - (if finite(prev) then prev else 0)
			if dv ~= 0 then
				deltas[k] = dv
			end
		end
		local s: OfflineSummary = {
			awaySeconds = math.floor(away),
			simulatedSeconds = math.floor(simulated + 0.5),
			yenEarned = deltas["yen.earned"] or 0,
			stats = deltas,
			capSeconds = cap,
			efficiency = eff,
			capped = away > cap,
		}
		summary = s
		ctx.emit(OFFLINE_SUMMARY, s :: any)
	end
	settle(self, state, rt, ctx)
	finish(self, state, rt, ctx)
	return summary
end

-- Time skip at full efficiency (server-only products). ctx.now stays `now` (the wall clock does not move);
-- systems advance on dt. Consecutive calls equal one call with the summed seconds when slices are multiples
-- of Balance.OFFLINE_MAX_STEP. seconds is capped at Balance.MAX_FAST_FORWARD; lastSeen is not touched.
function Sim.fastForward(self: any, state: any, seconds: number, now: number)
	if not finite(seconds) or seconds <= 0 then
		return
	end
	local b = self._b
	local total = math.min(seconds, b.MAX_FAST_FORWARD)
	local t = if finite(now) then now else (if finite(state.meta.lastSeen) then state.meta.lastSeen else 0)
	local rt = runtime(self, state)
	local ctx = makeCtx(self, state, rt, t, 0, true, true)
	runSubSteps(self, state, rt, ctx, total, b.OFFLINE_MAX_STEP, true, t, 0, t)
	finish(self, state, rt, ctx)
end

-- Transactional command. (true, result) | (false, errCode, detail?).
-- UnknownCommand for unknown / non-string names; Forbidden for a serverCommand without opts.server;
-- Busy when called re-entrantly from inside another command. The state is snapshotted first; when the handler
-- returns false or throws (or a strict-mode hook throws while settling), the snapshot is restored INTO the same
-- table (identity survives) and events emitted by the command are discarded. A throw returns (false, "Internal").
function Sim.command(self: any, state: any, name: string, args: any, now: number, opts: { server: boolean? }?): (boolean, any, any)
	if type(name) ~= "string" or #name > 96 then
		return false, Errors.UnknownCommand, nil
	end
	local entry = self._commands[name]
	if entry == nil then
		return false, Errors.UnknownCommand, nil
	end
	local server = type(opts) == "table" and opts.server == true
	if entry.server and not server then
		return false, Errors.Forbidden, nil
	end
	local rt = runtime(self, state)
	if rt.inCommand then
		return false, Errors.Busy, nil
	end
	local t = if finite(now) then now else (if finite(state.meta.lastSeen) then state.meta.lastSeen else 0)
	local ctx = makeCtx(self, state, rt, t, 0, false, server)
	if Mods.isDirty(state) then
		recompute(self, state, rt, ctx)
	end
	local snapshot = Util.deepCopy(state)
	local queueBefore = table.clone(rt.queue)
	local outboxBefore = table.clone(rt.outbox)
	rt.inCommand = true
	local okCall, r1, r2, r3 = pcall(function()
		local a, b, c = entry.fn(state, args, ctx)
		if a == true then
			settle(self, state, rt, ctx)
			runHooks(self, rt, "derive", state, ctx)
		end
		return a, b, c
	end)
	rt.inCommand = false
	if okCall and r1 == true then
		return true, r2, nil
	end
	restoreInto(state, snapshot)
	rt.queue = queueBefore
	rt.outbox = outboxBefore
	rt.prestigePending = false
	if not okCall then
		recordError(self, rt, name, r1)
		return false, Errors.Internal, nil
	end
	local code = if type(r2) == "string" then r2 else Errors.Internal
	return false, code, r3
end

-- Events since the last drain, oldest first (runtime only, never persisted).
function Sim.drainEvents(self: any, state: any): { GameEvent }
	local rt = self._runtimes[state]
	if rt == nil then
		return {}
	end
	local out = rt.outbox
	rt.outbox = {}
	return out
end

-- meta.lastSeen = now (call right before every save); meta.seenMax never moves backwards.
function Sim.touch(self: any, state: any, now: number)
	if finite(now) and type(state.meta) == "table" then
		state.meta.lastSeen = now
		raiseSeen(state.meta, now)
	end
end

-- Legacy reset outside a command (also triggered by the event Kernel.PrestigeReset). Returns success.
function Sim.prestigeReset(self: any, state: any, now: number): boolean
	local t = if finite(now) then now else (if finite(state.meta.lastSeen) then state.meta.lastSeen else 0)
	local rt = runtime(self, state)
	local ctx = makeCtx(self, state, rt, t, 0, false, true)
	if Mods.isDirty(state) then
		recompute(self, state, rt, ctx)
	end
	rt.prestigePending = false
	local ok = doPrestige(self, state, rt, ctx)
	settle(self, state, rt, ctx)
	finish(self, state, rt, ctx)
	return ok
end

-- Trusted, non-transactional kernel access for server code and tests: fn(state, ctx) with ctx.server = true,
-- then events are dispatched, modifiers recomputed and derive run.
function Sim.mutate(self: any, state: any, now: number, fn: (State, Ctx) -> ())
	local t = if finite(now) then now else (if finite(state.meta.lastSeen) then state.meta.lastSeen else 0)
	local rt = runtime(self, state)
	local ctx = makeCtx(self, state, rt, t, 0, false, true)
	if Mods.isDirty(state) then
		recompute(self, state, rt, ctx)
	end
	fn(state, ctx)
	settle(self, state, rt, ctx)
	finish(self, state, rt, ctx)
end

-- Isolated hook / command errors recorded since the last call ("Herd.step: <message>"), oldest first.
function Sim.takeErrors(self: any, state: any): { string }
	local rt = self._runtimes[state]
	if rt == nil then
		return {}
	end
	local out = rt.errors
	rt.errors = {}
	return out
end

function Sim.getSystem(self: any, name: string): System?
	return self._byName[name]
end

function Sim.hasCommand(self: any, name: string): boolean
	return self._commands[name] ~= nil
end

return Sim
