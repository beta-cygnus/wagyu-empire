--!strict
-- Kernel spec. Uses only stub systems defined here, so it passes regardless of other groups' progress.
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Sim = require("../../src/shared/Core/Sim")
local Util = require("../../src/shared/Core/Util")
local Rng = require("../../src/shared/Core/Rng")
local Mods = require("../../src/shared/Core/Mods")
local Wallet = require("../../src/shared/Core/Wallet")
local Unlocks = require("../../src/shared/Core/Unlocks")
local Stats = require("../../src/shared/Core/Stats")
local Ids = require("../../src/shared/Core/Ids")
local Errors = require("../../src/shared/Core/Errors")
local Validate = require("../../src/shared/Core/Validate")
local Balance = require("../../src/shared/Config/Balance")

local NOW = 1_700_000_000

type Probe = { steps: { any }, events: { string }, prestiges: number }

local function newProbe(): Probe
	return { steps = {}, events = {}, prestiges = 0 }
end

-- Counter owns state.counter: value grows 2 / s (analytic), optional rng noise and 10 yen / s income.
local function counterSystem(probe: Probe): any
	local sys: any = { name = "Counter" }
	function sys.init(state: any, _ctx: any)
		Util.defaults(state, {
			counter = { value = 0, level = 0, rolls = {}, inits = 0, noisy = false, earning = false, noise = 0 },
		})
		state.counter.inits += 1
	end
	function sys.contribute(state: any, add: any)
		add("counter.bonus", "flat", state.counter.level)
	end
	function sys.step(state: any, dt: number, ctx: any)
		local c = state.counter
		c.value += 2 * dt
		if c.noisy then
			c.noise += ctx.rng:next() * dt
		end
		if c.earning then
			Wallet.earn(state, 10 * dt, "test", ctx)
		end
		table.insert(probe.steps, { dt = dt, now = ctx.now, offline = ctx.offline })
	end
	function sys.onPrestige(state: any, _ctx: any)
		probe.prestiges += 1
		state.counter.value = 0
		state.counter.level = 0
	end
	sys.commands = {
		Roll = function(state: any, _args: any, ctx: any)
			table.insert(state.counter.rolls, ctx.rng:int(1, 1000))
			return true, #state.counter.rolls
		end,
		LevelUp = function(state: any)
			state.counter.level += 1
			Mods.invalidate(state)
			return true
		end,
		FailAfterMutate = function(state: any, _args: any, ctx: any)
			state.counter.value = 999
			ctx.emit("Counter.Bad", {})
			return false, Errors.Invalid, "detail-x"
		end,
		Throw = function(state: any, _args: any, ctx: any): (boolean, any)
			state.counter.value = -1
			state.extra = {}
			ctx.emit("Counter.Bad", {})
			error("boom")
		end,
		NoBool = function(): (boolean, any)
			return nil :: any, nil
		end,
		Ping = function(_state: any, _args: any, ctx: any)
			ctx.emit("Counter.Pinged", { n = 1 })
			return true
		end,
		Loop = function(_state: any, _args: any, ctx: any)
			ctx.emit("Loop.A", {})
			return true
		end,
		Earn = function(state: any, _args: any, ctx: any)
			return true, Wallet.earn(state, 1000, "test", ctx)
		end,
		EmitSlice = function(state: any, _args: any, ctx: any)
			ctx.emit("Counter.Snapshot", state.counter)
			state.counter.value = 12345
			return true
		end,
		Id = function(state: any, args: any)
			local prefix = if type(args) == "table" and type(args.prefix) == "string" then args.prefix else "c"
			return true, Ids.next(state, prefix)
		end,
	}
	sys.serverCommands = {
		Admin = function(state: any)
			state.counter.value = 42
			return true, "ok"
		end,
	}
	return sys
end

local function listenerSystem(probe: Probe): any
	local sys: any = { name = "Listener" }
	function sys.onEvent(_state: any, name: string, payload: any, ctx: any)
		table.insert(probe.events, name)
		if name == "Counter.Pinged" then
			ctx.emit("Listener.Ponged", { from = payload.n })
		elseif name == "Loop.A" then
			ctx.emit("Loop.A", {})
		elseif name == "Trigger.Prestige" then
			ctx.emit("Kernel.PrestigeReset", {})
		end
	end
	return sys
end

local function prestigeSystem(): any
	local sys: any = { name = "Prestige" }
	function sys.init(state: any, ctx: any)
		Unlocks.grant(state, "sys.test", ctx)
		Unlocks.grant(state, "perm.kept", ctx)
	end
	function sys.contribute(_state: any, add: any)
		add("prestige.startYen", "flat", 500)
	end
	sys.commands = {
		Reset = function(_state: any, _args: any, ctx: any)
			ctx.emit("Kernel.PrestigeReset", {})
			return true
		end,
		ResetThenFail = function(_state: any, _args: any, ctx: any)
			ctx.emit("Kernel.PrestigeReset", {})
			return false, Errors.Invalid
		end,
	}
	return sys
end

local function offlineBoost(): any
	return {
		name = "OfflineBoost",
		contribute = function(_state: any, add: any)
			add("offline.capSeconds", "flat", 3600)
			add("offline.efficiency", "flat", 0.25)
		end,
	}
end

local function newGame(probe: Probe?, extra: { any }?, opts: any?): any
	local p = probe or newProbe()
	local systems: { any } = { counterSystem(p), listenerSystem(p), prestigeSystem() }
	for _, s in extra or {} do
		table.insert(systems, s)
	end
	local o = opts or {}
	return Helpers.newGame({ systems = systems, config = {}, seed = o.seed, now = o.now or NOW, strict = o.strict })
end

local function names(events: { any }): { string }
	local out = {}
	for _, ev in events do
		table.insert(out, ev.name)
	end
	return out
end

local function countOf(list: { string }, name: string): number
	local n = 0
	for _, v in list do
		if v == name then
			n += 1
		end
	end
	return n
end

return function(T: TestKit.T)
	local expect = T.expect

	T.describe("Sim.createState", function()
		T.it("builds the kernel slices, runs every init and computes modifiers", function()
			local sim = Sim.new({ systems = { counterSystem(newProbe()), prestigeSystem() }, config = {}, strict = true })
			local state: any = sim:createState(NOW, 7)
			expect(state.v).toBe(1)
			expect(state.meta.createdAt).toBe(NOW)
			expect(state.meta.lastSeen).toBe(NOW)
			expect(state.meta.seed).toBe(7)
			expect(state.meta.nextId).toBe(1)
			expect(state.meta.playTime).toBe(0)
			expect(Rng.isValidState(state.meta.rng.s)).toBe(true)
			expect(state.wallet.yen).toBe(Balance.START_YEN)
			expect(state.wallet.incomeEma).toBe(0)
			expect(Stats.get(state, "logins")).toBe(1)
			expect(Stats.getRun(state, "logins")).toBe(1)
			expect(state.counter.inits).toBe(1)
			expect(state.derived.dirty).toBe(false)
			expect(Mods.get(state, "prestige.startYen", 0)).toBe(500)
			expect(Validate.check(state)).toBe(true)
		end)

		T.it("derives a valid seed from now when none is given", function()
			local sim = Sim.new({ systems = {}, config = {} })
			local state: any = sim:createState(NOW)
			expect(type(state.meta.seed)).toBe("number")
			expect(Rng.isValidState(state.meta.rng.s)).toBe(true)
		end)

		T.it("keeps init events for the first drain", function()
			local sim = Sim.new({ systems = { prestigeSystem() }, config = {} })
			local state = sim:createState(NOW, 1)
			local granted = Helpers.eventsNamed(sim:drainEvents(state), "Unlocks.Granted")
			expect(granted).toContain({ flag = "sys.test" })
			expect(#sim:drainEvents(state)).toBe(0)
		end)

		T.it("different seeds give different generator states", function()
			local a, b = newGame(nil, nil, { seed = 1 }), newGame(nil, nil, { seed = 2 })
			expect(a.state.meta.rng.s).never.toBe(b.state.meta.rng.s)
		end)
	end)

	T.describe("Sim.command", function()
		T.it("rejects unknown and malformed names", function()
			local game = newGame()
			local ok, code = game:cmd("Nope.Nothing", {})
			expect(ok).toBe(false)
			expect(code).toBe(Errors.UnknownCommand)
			local ok2, code2 = game.sim:command(game.state, 5 :: any, {}, game.now)
			expect(ok2).toBe(false)
			expect(code2).toBe("UnknownCommand")
			local _, code3 = game:cmd(string.rep("x", 200), {})
			expect(code3).toBe("UnknownCommand")
			expect((game:cmd("Counter", {}))).toBe(false)
		end)

		T.it("serverCommands need the server flag", function()
			local game = newGame()
			local ok, code = game:cmd("Counter.Admin", {})
			expect(ok).toBe(false)
			expect(code).toBe("Forbidden")
			expect(game.state.counter.value).toBe(0)
			local ok2, res = game:cmd("Counter.Admin", {}, true)
			expect(ok2).toBe(true)
			expect(res).toBe("ok")
			expect(game.state.counter.value).toBe(42)
		end)

		T.it("returns the handler result and refreshes modifiers right after", function()
			local game = newGame()
			local ok, n = game:cmd("Counter.Roll", {})
			expect(ok).toBe(true)
			expect(n).toBe(1)
			game:cmd("Counter.LevelUp", {})
			expect(game:mod("counter.bonus", 0)).toBe(1)
		end)

		T.it("a false return rolls back any mutation, keeps the code and detail, drops events", function()
			local game = newGame()
			game:events()
			local before = game:copy()
			local ok, code, detail = game:cmd("Counter.FailAfterMutate", {})
			expect(ok).toBe(false)
			expect(code).toBe("Invalid")
			expect(detail).toBe("detail-x")
			expect(game.state).toEqual(before)
			expect(#game:events()).toBe(0)
		end)

		T.it("a throw restores the snapshot into the same table and returns Internal", function()
			local game = newGame()
			game:cmd("Counter.Roll", {})
			game:events()
			local ref = game.state
			local before = game:copy()
			local ok, code, detail = game:cmd("Counter.Throw", {})
			expect(ok).toBe(false)
			expect(code).toBe("Internal")
			expect(detail).toContain("boom")
			expect(game.state == ref).toBe(true)
			expect(game.state).toEqual(before)
			expect(game.state.extra).toBeNil()
			expect(#game:events()).toBe(0)
		end)

		T.it("a handler that does not return true counts as Internal", function()
			local game = newGame()
			local ok, code = game:cmd("Counter.NoBool", {})
			expect(ok).toBe(false)
			expect(code).toBe("Internal")
		end)

		T.it("dispatches events to onEvent, including cascades, and queues them for draining", function()
			local probe = newProbe()
			local game = newGame(probe)
			game:events()
			expect((game:cmd("Counter.Ping", {}))).toBe(true)
			local events = game:events()
			expect(names(events)).toEqual({ "Counter.Pinged", "Listener.Ponged" })
			expect(events[2].payload).toEqual({ from = 1 })
			expect(countOf(probe.events, "Counter.Pinged")).toBe(1)
			expect(countOf(probe.events, "Listener.Ponged")).toBe(1)
		end)

		T.it("caps event cascades at MAX_EVENT_ROUNDS and reports it", function()
			local probe = newProbe()
			local game = newGame(probe)
			game:events()
			expect((game:cmd("Counter.Loop", {}))).toBe(true)
			expect(countOf(probe.events, "Loop.A")).toBe(Balance.MAX_EVENT_ROUNDS)
			expect(countOf(names(game:events()), "Loop.A")).toBe(Balance.MAX_EVENT_ROUNDS + 1)
			expect(table.concat(game:errors(), "\n")).toContain("cascade")
		end)

		T.it("event payloads are copies taken at emit time", function()
			local game = newGame()
			game:events()
			game:cmd("Counter.EmitSlice", {})
			local snap = Helpers.eventsNamed(game:events(), "Counter.Snapshot")[1]
			expect(snap.value).toBe(0)
			expect(game.state.counter.value).toBe(12345)
		end)

		T.it("re-entrant commands are refused with Busy", function()
			local holder: any = {}
			local reenter: any = {
				name = "Reenter",
				commands = {
					Go = function(state: any, _args: any, ctx: any)
						local ok, code = holder.sim:command(state, "Counter.Roll", {}, ctx.now)
						return true, { ok = ok, code = code }
					end,
				},
			}
			local game = newGame(nil, { reenter })
			holder.sim = game.sim
			local ok, res = game:cmd("Reenter.Go", {})
			expect(ok).toBe(true)
			expect(res.ok).toBe(false)
			expect(res.code).toBe("Busy")
		end)

		T.it("Ids come from one counter shared by every prefix", function()
			local game = newGame()
			expect(select(2, game:cmd("Counter.Id", {}))).toBe("c1")
			expect(select(2, game:cmd("Counter.Id", {}))).toBe("c2")
			expect(select(2, game:cmd("Counter.Id", { prefix = "x" }))).toBe("x3")
			expect(Ids.peek(game.state)).toBe(4)
		end)
	end)

	T.describe("Sim.step", function()
		T.it("splits into sub-steps of at most 1 s ending at now and counts playtime", function()
			local probe = newProbe()
			local game = newGame(probe)
			game.sim:step(game.state, 2.5, NOW + 2.5)
			local dts, nows = {}, {}
			for _, s in probe.steps do
				table.insert(dts, s.dt)
				table.insert(nows, s.now)
				expect(s.offline).toBe(false)
			end
			expect(dts).toEqual({ 1, 1, 0.5 })
			expect(nows).toEqual({ NOW + 1, NOW + 2, NOW + 2.5 })
			expect(game.state.counter.value).toBeCloseTo(5, 1e-9)
			expect(Stats.get(game.state, "playtime")).toBeCloseTo(2.5, 1e-9)
			expect(game.state.meta.playTime).toBeCloseTo(2.5, 1e-9)
			expect(game.state.meta.lastSeen).toBe(NOW + 2.5)
		end)

		T.it("ignores non-positive and non-finite dt", function()
			local probe = newProbe()
			local game = newGame(probe)
			game.sim:step(game.state, 0, NOW)
			game.sim:step(game.state, -3, NOW)
			game.sim:step(game.state, 0 / 0, NOW)
			game.sim:step(game.state, math.huge, NOW)
			expect(#probe.steps).toBe(0)
			expect(game.state.counter.value).toBe(0)
		end)

		T.it("truncates a single call at MAX_STEP_CALL", function()
			local game = newGame()
			game.sim:step(game.state, 5000, NOW + 5000)
			expect(game.state.counter.value).toBeCloseTo(2 * Balance.MAX_STEP_CALL, 1e-6)
		end)

		T.it("is dt-robust: advance(600, 1) equals advance(600, 10)", function()
			local a, b = newGame(), newGame()
			a:advance(600, 1)
			b:advance(600, 10)
			expect(a.state.counter.value).toBeCloseTo(b.state.counter.value, 1e-6)
			expect(a.state.counter.value).toBeCloseTo(1200, 1e-6)
			expect(Stats.get(a.state, "playtime")).toBeCloseTo(600, 1e-6)
		end)

		T.it("is deterministic: same seed and inputs give deep-equal states", function()
			local function script(game: any)
				game.state.counter.noisy = true
				game.state.counter.earning = true
				game:advance(30, 1)
				for _ = 1, 5 do
					game:cmd("Counter.Roll", {})
				end
				game:cmd("Counter.LevelUp", {})
				game:advance(45, 3)
				game:cmd("Counter.Earn", {})
				game:offline(500)
			end
			local a = newGame(nil, nil, { seed = 99 })
			local b = newGame(nil, nil, { seed = 99 })
			local c = newGame(nil, nil, { seed = 100 })
			script(a)
			script(b)
			script(c)
			expect(a.state).toEqual(b.state)
			expect(c.state.counter.rolls).never.toEqual(a.state.counter.rolls)
		end)

		T.it("feeds earnings into the income average with simulated time and decays it", function()
			local game = newGame()
			game:cmd("Counter.Earn", {})
			expect(Wallet.incomePerMin(game.state)).toBe(0)
			expect(game.state.wallet.incomePending).toBe(1000)
			game:advance(600, 1)
			local e = Wallet.incomePerMin(game.state)
			expect(e).toBeGreaterThan(0)
			expect(e).toBeLessThan(1000 / 29)
			game:fastForward(86400)
			expect(game.state.wallet.incomePending).toBe(0)
			expect(Wallet.incomePerMin(game.state)).toBe(0)
		end)

		T.it("strict mode propagates hook errors", function()
			local broken: any = { name = "Broken", step = function()
				error("kaput")
			end }
			local game = newGame(nil, { broken })
			expect(function()
				game:advance(1)
			end).toThrow("kaput")
		end)

		T.it("default mode isolates a failing system and records the error", function()
			local broken: any = { name = "Broken", step = function()
				error("kaput")
			end }
			local game = newGame(nil, { broken }, { strict = false })
			game:advance(3)
			expect(game.state.counter.value).toBeCloseTo(6, 1e-9)
			local errs = table.concat(game:errors(), "\n")
			expect(errs).toContain("Broken.step")
			expect(errs).toContain("kaput")
			game:advance(100)
			expect(#game:errors()).toBeLessThanOrEqual(Balance.MAX_ERRORS_KEPT)
			expect(#game:errors()).toBe(0)
		end)
	end)

	T.describe("Sim.catchUp", function()
		T.it("simulates away time at offline efficiency in offline sub-steps and reports it", function()
			local probe = newProbe()
			local game = newGame(probe)
			game.state.counter.earning = true
			game:events()
			local summary: any = game:offline(1000)
			expect(summary).never.toBeNil()
			expect(summary.awaySeconds).toBe(1000)
			expect(summary.simulatedSeconds).toBe(500)
			expect(summary.efficiency).toBe(Balance.OFFLINE_EFFICIENCY_BASE)
			expect(summary.capSeconds).toBe(Balance.OFFLINE_CAP_BASE)
			expect(summary.capped).toBe(false)
			expect(summary.yenEarned).toBe(5000)
			expect(summary.stats["yen.earned"]).toBe(5000)
			expect(game.state.counter.value).toBeCloseTo(1000, 1e-6)
			local monotonic, allOffline, maxDt = true, true, 0
			local prev = NOW
			for _, s in probe.steps do
				if s.now < prev then
					monotonic = false
				end
				prev = s.now
				if not s.offline then
					allOffline = false
				end
				maxDt = math.max(maxDt, s.dt)
			end
			expect(monotonic).toBe(true)
			expect(allOffline).toBe(true)
			expect(maxDt).toBeLessThanOrEqual(Balance.OFFLINE_MAX_STEP)
			expect(probe.steps[#probe.steps].now).toBe(game.now)
			expect(Stats.get(game.state, "playtime")).toBe(0)
			expect(game.state.meta.lastSeen).toBe(game.now)
			local evs = Helpers.eventsNamed(game:events(), "Offline.Summary")
			expect(#evs).toBe(1)
			expect(evs[1].awaySeconds).toBe(1000)
		end)

		T.it("caps the simulated window", function()
			local game = newGame()
			local summary: any = game:offline(100000)
			expect(summary.simulatedSeconds).toBe(Balance.OFFLINE_CAP_BASE * Balance.OFFLINE_EFFICIENCY_BASE)
			expect(summary.capped).toBe(true)
			expect(game.state.counter.value).toBeCloseTo(2 * 3600, 1e-6)
		end)

		T.it("reads offline.capSeconds and offline.efficiency modifiers", function()
			local game = newGame(nil, { offlineBoost() })
			local summary: any = game:offline(100000)
			expect(summary.capSeconds).toBe(10800)
			expect(summary.efficiency).toBeCloseTo(0.75, 1e-9)
			expect(summary.simulatedSeconds).toBe(8100)
		end)

		T.it("short absences are simulated silently", function()
			local game = newGame()
			game:events()
			local summary = game:offline(30)
			expect(summary).toBeNil()
			expect(game.state.counter.value).toBeCloseTo(30, 1e-6)
			expect(#Helpers.eventsNamed(game:events(), "Offline.Summary")).toBe(0)
		end)

		T.it("a lastSeen in the future or a bad now simulates nothing", function()
			local game = newGame()
			game.state.meta.lastSeen = game.now + 100
			expect(game.sim:catchUp(game.state, game.now)).toBeNil()
			expect(game.state.meta.lastSeen).toBe(game.now)
			expect(game.sim:catchUp(game.state, 0 / 0)).toBeNil()
			expect(game.state.counter.value).toBe(0)
		end)

		T.it("a cooperative yield spreads a long catch-up without changing the result", function()
			local a = newGame(nil, nil, { seed = 7 })
			local b = newGame(nil, nil, { seed = 7 })
			for _, g in { a, b } do
				g.state.counter.earning = true
				g.state.counter.noisy = true
			end
			local plain: any = a:offline(5000)
			b.state.meta.lastSeen = b.now
			b.now += 5000
			local calls = 0
			local co = coroutine.create(function()
				return b.sim:catchUp(b.state, b.now, {
					yieldEvery = 50,
					yield = function()
						calls += 1
						coroutine.yield()
					end,
				})
			end)
			local resumes = 0
			local ok, result = coroutine.resume(co)
			while coroutine.status(co) ~= "dead" do
				resumes += 1
				ok, result = coroutine.resume(co)
			end
			expect(ok).toBe(true)
			-- 2,500 simulated s in 5 s sub-steps = 500 sub-steps: a yield after every 50th except the last
			expect(calls).toBe(9)
			expect(resumes).toBe(9)
			expect(Util.deepEqual(result, plain)).toBe(true)
			expect(Util.deepEqual(b.state, a.state)).toBe(true)
		end)

		T.it("ignores malformed catch-up options", function()
			local game = newGame()
			game.state.meta.lastSeen = game.now
			game.now += 1000
			local summary: any = game.sim:catchUp(game.state, game.now, { yield = 5 :: any, yieldEvery = 0 / 0 })
			expect(summary.simulatedSeconds).toBe(500)
			expect(game.state.counter.value).toBeCloseTo(1000, 1e-6)
		end)
	end)

	T.describe("Sim.fastForward", function()
		T.it("simulates at full efficiency without moving the clock", function()
			local probe = newProbe()
			local game = newGame(probe)
			game:fastForward(60)
			expect(game.state.counter.value).toBeCloseTo(120, 1e-6)
			expect(#probe.steps).toBe(12)
			for _, s in probe.steps do
				expect(s.offline).toBe(true)
				expect(s.dt).toBe(5)
				expect(s.now).toBe(game.now)
			end
			expect(game.state.meta.lastSeen).toBe(NOW)
			expect(Stats.get(game.state, "playtime")).toBe(0)
		end)

		T.it("two 30 s slices equal one 60 s call", function()
			local a = newGame(nil, nil, { seed = 5 })
			local b = newGame(nil, nil, { seed = 5 })
			a.state.counter.noisy = true
			b.state.counter.noisy = true
			a:fastForward(30)
			a:fastForward(30)
			b:fastForward(60)
			expect(a.state).toEqual(b.state)
		end)

		T.it("caps a call at MAX_FAST_FORWARD and ignores bad input", function()
			local game = newGame()
			game:fastForward(0 / 0)
			game:fastForward(-10)
			expect(game.state.counter.value).toBe(0)
			game:fastForward(1e9)
			expect(game.state.counter.value).toBeCloseTo(2 * Balance.MAX_FAST_FORWARD, 1e-3)
		end)
	end)

	T.describe("Legacy reset", function()
		T.it("Kernel.PrestigeReset from a command resets the run after the command", function()
			local probe = newProbe()
			local game = newGame(probe)
			game:unlock("feed.x")
			game:give(10000)
			game:cmd("Counter.LevelUp", {})
			game:cmd("Counter.Earn", {})
			Stats.inc(game.state, "cows.sold", 3)
			game:events()
			local ok = game:cmd("Prestige.Reset", {})
			expect(ok).toBe(true)
			local s = game.state
			expect(probe.prestiges).toBe(1)
			expect(s.counter.level).toBe(0)
			expect(s.counter.inits).toBe(2)
			expect(game:mod("counter.bonus", 0)).toBe(0)
			expect(Stats.get(s, "cows.sold")).toBe(3)
			expect(Stats.getRun(s, "cows.sold")).toBe(0)
			expect(Stats.get(s, "logins")).toBe(1)
			expect(Unlocks.has(s, "feed.x")).toBe(false)
			expect(Unlocks.has(s, "sys.test")).toBe(true)
			expect(Unlocks.has(s, "perm.kept")).toBe(true)
			expect(Wallet.balance(s)).toBe(Balance.START_YEN + 500)
			expect(Wallet.incomePerMin(s)).toBe(0)
			local evNames = names(game:events())
			local resetAt = table.find(evNames, "Kernel.PrestigeReset")
			local doneAt = table.find(evNames, "Kernel.PrestigeDone")
			expect(resetAt ~= nil and doneAt ~= nil and (resetAt :: number) < (doneAt :: number)).toBe(true)
		end)

		T.it("PrestigeDone carries the starting yen", function()
			local game = newGame()
			game:events()
			game:cmd("Prestige.Reset", {})
			local done = Helpers.eventsNamed(game:events(), "Kernel.PrestigeDone")
			expect(done).toEqual({ { startYen = Balance.START_YEN + 500 } })
		end)

		T.it("a failing command that requested a reset resets nothing", function()
			local probe = newProbe()
			local game = newGame(probe)
			game:cmd("Counter.LevelUp", {})
			local before = game:copy()
			local ok, code = game:cmd("Prestige.ResetThenFail", {})
			expect(ok).toBe(false)
			expect(code).toBe("Invalid")
			expect(probe.prestiges).toBe(0)
			expect(game.state).toEqual(before)
		end)

		T.it("sim:prestigeReset and event-triggered resets work outside commands", function()
			local probe = newProbe()
			local game = newGame(probe)
			expect(game:prestige()).toBe(true)
			expect(probe.prestiges).toBe(1)
			game.sim:mutate(game.state, game.now, function(_s, ctx)
				ctx.emit("Trigger.Prestige", {})
			end)
			expect(probe.prestiges).toBe(2)
		end)

		T.it("a reset that throws (strict) is rolled back completely", function()
			local bad: any = { name = "BadPrestige", onPrestige = function()
				error("nope")
			end }
			local game = newGame(nil, { bad })
			game:cmd("Counter.LevelUp", {})
			local before = game:copy()
			expect(function()
				game:prestige()
			end).toThrow("nope")
			expect(game.state).toEqual(before)
		end)
	end)

	T.describe("Sim.prepare", function()
		T.it("replaces unusable data in place with a fresh state", function()
			local game = newGame()
			local garbage: any = { hello = "world" }
			local out: any = game.sim:prepare(garbage, NOW)
			expect(out == garbage).toBe(true)
			expect(out.v).toBe(1)
			expect(out.hello).toBeNil()
			expect(out.counter.inits).toBe(1)
			expect(Stats.get(out, "logins")).toBe(1)
			local fromString: any = game.sim:prepare("x" :: any, NOW)
			expect(fromString.v).toBe(1)
		end)

		T.it("round-trips a saved state, counting a login and re-running init", function()
			local game = newGame()
			game:advance(10)
			game:cmd("Counter.Roll", {})
			local saved: any = game:copy()
			local out: any = game.sim:prepare(saved, game.now)
			expect(out == saved).toBe(true)
			expect(out.counter.value).toBe(game.state.counter.value)
			expect(out.counter.rolls).toEqual(game.state.counter.rolls)
			expect(out.counter.inits).toBe(2)
			expect(Stats.get(out, "logins")).toBe(2)
			expect(out.derived.dirty).toBe(false)
		end)

		T.it("sanitizes and repairs kernel fields of a damaged save", function()
			local game = newGame()
			local saved: any = game:copy()
			saved.wallet.yen = 0 / 0
			saved.meta.rng.s = -1
			saved.meta.nextId = "x"
			saved.junk = function() end
			saved.stats.bad = "str"
			saved.unlocks.weird = 1
			saved["a/b"] = 1
			saved.derived = { dirty = false, mods = { evil = { flat = 1e9, pct = 0, mult = 1 } } }
			game.sim:prepare(saved, game.now)
			expect(saved.wallet.yen).toBe(0)
			expect(Rng.isValidState(saved.meta.rng.s)).toBe(true)
			expect(saved.meta.nextId).toBe(Ids.CORRUPT_RESTART)
			expect(saved.junk).toBeNil()
			expect(saved.stats.bad).toBeNil()
			expect(saved.unlocks.weird).toBeNil()
			expect(saved["a/b"]).toBeNil()
			expect(Mods.get(saved, "evil", 1)).toBe(1)
			expect(Validate.check(saved)).toBe(true)
		end)

		T.it("lifts a stale id counter above every id the save still holds (RT3)", function()
			local game = newGame()
			local saved: any = game:copy()
			saved.zoo = { animals = { c5 = { id = "c5" }, c12 = { id = "c12", parent = "c40" } }, list = { { id = "lot9" } } }
			saved.meta.nextId = 5
			expect(Ids.highestInUse(saved)).toBe(40)
			game.sim:prepare(saved, game.now)
			expect(saved.meta.nextId).toBe(41)
			expect(Ids.next(saved, "c")).toBe("c41")
			-- a counter already ahead is kept; absurd digit runs and non-id strings are ignored
			local ahead: any = game:copy()
			ahead.meta.nextId = 500
			ahead.zoo = { c7 = true, name = "x123456789012345678", grade = "A5", tech = "hus_gentle_handling" }
			expect(Ids.highestInUse(ahead)).toBe(7)
			game.sim:prepare(ahead, game.now)
			expect(ahead.meta.nextId).toBe(500)
		end)

		T.it("content ids that only look like ids never move the counter, so rejoins keep the future (RT2)", function()
			local game = newGame()
			local saved: any = game:copy()
			saved.meta.nextId = 45
			saved.gifts = { claimed = { play60 = true }, last = "play60", stars = { "star5", "day7", "q5", "lot900" } }
			expect(Ids.highestInUse(saved)).toBe(0)
			for _ = 1, 3 do
				game.sim:prepare(saved, game.now)
				expect(saved.meta.nextId).toBe(45)
			end
			-- a prefix issued through Ids.next is recorded and then counts
			local s: any = { meta = { nextId = 1 } }
			expect(Ids.next(s, "lot")).toBe("lot1")
			expect(s.meta.idPrefixes.lot).toBe(true)
			s.stock = { "lot900" }
			expect(Ids.highestInUse(s)).toBe(900)
			expect(Ids.ISSUED_PREFIXES[1]).toBe("c")
		end)

		T.it("upgrades an unversioned save", function()
			local game = newGame()
			local old: any = game:copy()
			old.v = nil
			game.sim:prepare(old, game.now)
			expect(old.v).toBe(1)
		end)

		T.it("refuses a save written by a newer build without changing it (RT4)", function()
			local game = newGame()
			local newer: any = game:copy()
			newer.v = 5
			newer.counter.value = 77
			newer.counter.futureField = { kept = true }
			newer.wallet.yen = 0 / 0 -- would be "repaired" if prepare touched it
			local original = Util.deepCopy(newer)
			local ok, err = pcall(game.sim.prepare, game.sim, newer, game.now + 60)
			expect(ok).toBe(false)
			expect(tostring(err)).toBe(Sim.ERR_SCHEMA_TOO_NEW)
			expect(Sim.ERR_SCHEMA_TOO_NEW).toBe("SchemaTooNew")
			expect(Util.deepEqual(newer, original)).toBe(true)
		end)

		T.it("repairs a ranch whose version field is corrupted instead of replacing it (RT4)", function()
			for _, bad in { "1" :: any, 1.5, -1, 0 / 0, true, "abc", math.huge, 1e301, "7" } do
				local game = newGame()
				game:advance(10)
				local saved: any = game:copy()
				saved.v = bad
				saved.counter.value = 1234
				saved.wallet.yen = 98765
				local ok, perr = pcall(game.sim.prepare, game.sim, saved, game.now)
				expect(if ok then nil else tostring(bad) .. ": " .. tostring(perr)).toBeNil()
				expect(saved.v).toBe(1)
				expect(saved.counter.value).toBe(1234)
				expect(saved.counter.inits).toBe(2)
				expect(saved.wallet.yen).toBe(98765)
			end
			-- data with no `meta` table and no non-empty slice is not a ranch: fresh state
			local game = newGame()
			local junk: any = { v = "1", counter = {}, note = "x" }
			game.sim:prepare(junk, NOW)
			expect(junk.meta ~= nil).toBe(true)
			expect(junk.note).toBeNil()
			expect(junk.counter.value).toBe(0)
			expect(junk.counter.inits).toBe(1)
		end)

		T.it("repairs a ranch that lost its meta table and version instead of starting fresh (STUDIO dataNoMeta)", function()
			-- "missing" stands for a save with no `v` at all
			for _, bad in { "missing" :: any, "1", 0 / 0 } do
				local game = newGame()
				game:advance(10)
				game:cmd("Counter.Roll", {})
				local saved: any = game:copy()
				local logins = Stats.get(saved, "logins")
				saved.meta = nil
				saved.v = if bad == "missing" then nil else bad
				saved.counter.value = 4321
				saved.wallet.yen = 55555
				local ok, perr = pcall(game.sim.prepare, game.sim, saved, game.now + 30)
				expect(if ok then nil else tostring(perr)).toBeNil()
				expect(saved.v).toBe(1)
				expect(saved.counter.value).toBe(4321)
				expect(saved.counter.inits).toBe(2)
				expect(saved.wallet.yen).toBe(55555)
				expect(Stats.get(saved, "logins")).toBe(logins + 1)
				-- meta rebuilt by the kernel repair: valid clock, counters and rng
				expect(type(saved.meta)).toBe("table")
				expect(saved.meta.createdAt).toBe(game.now + 30)
				expect(saved.meta.lastSeen).toBe(game.now + 30)
				expect(Util.isInt(saved.meta.nextId, 1)).toBe(true)
				expect(Rng.isValidState(saved.meta.rng.s)).toBe(true)
				expect(Validate.check(saved)).toBe(true)
				-- and it keeps working
				local okCmd = game.sim:command(saved, "Counter.Roll", {}, game.now + 31)
				expect(okCmd).toBe(true)
				game.sim:step(saved, 5, game.now + 36)
				expect(#game.sim:takeErrors(saved)).toBe(0)
			end
		end)

		T.it("bounds a loaded income average and pool by lifetime earnings (RT4)", function()
			local game = newGame()
			local saved: any = game:copy()
			saved.stats["yen.earned"] = 10000
			saved.wallet.incomeEma = 1e12
			saved.wallet.incomePending = 2 ^ 53
			game.sim:prepare(saved, game.now)
			local cap = 10000 * math.log(2) / Balance.INCOME_EMA_HALFLIFE * 60
			expect(saved.wallet.incomeEma).toBeCloseTo(cap, 1e-6)
			expect(saved.wallet.incomePending).toBe(10000)
			expect(Wallet.incomePerMin(saved)).toBeLessThanOrEqual(10000)
			-- an honest average is kept as is
			local honest: any = game:copy()
			honest.stats["yen.earned"] = 10000
			honest.wallet.incomeEma = 50
			honest.wallet.incomePending = 300
			game.sim:prepare(honest, game.now)
			expect(honest.wallet.incomeEma).toBe(50)
			expect(honest.wallet.incomePending).toBe(300)
			-- no lifetime earnings: nothing to average
			local none: any = game:copy()
			none.stats["yen.earned"] = nil
			none.wallet.incomeEma = 99
			game.sim:prepare(none, game.now)
			expect(none.wallet.incomeEma).toBe(0)
		end)

		T.it("bounds a loaded slow income average by lifetime earnings and keeps an honest one", function()
			local game = newGame()
			expect(game.state.wallet.incomeAvg).toBe(0)
			local saved: any = game:copy()
			saved.stats["yen.earned"] = 10000
			saved.wallet.incomeAvg = 1e12
			game.sim:prepare(saved, game.now)
			local cap = 10000 * math.log(2) / Balance.INCOME_AVG_HALFLIFE * 60
			expect(saved.wallet.incomeAvg).toBeCloseTo(cap, 1e-6)
			local honest: any = game:copy()
			honest.stats["yen.earned"] = 10000
			honest.wallet.incomeAvg = 50
			game.sim:prepare(honest, game.now)
			expect(honest.wallet.incomeAvg).toBe(50)
			local bad: any = game:copy()
			bad.wallet.incomeAvg = "lots"
			game.sim:prepare(bad, game.now)
			expect(bad.wallet.incomeAvg).toBe(0)
			-- a real lump sale followed by an hour of play stays inside the clamp
			game.sim:mutate(game.state, game.now, function(state: any, ctx: any)
				Wallet.earn(state, 1e6, "sale", ctx)
			end)
			game:advance(3600)
			local avg = game.state.wallet.incomeAvg
			expect(avg).toBeGreaterThan(0)
			local again: any = game:copy()
			game.sim:prepare(again, game.now)
			expect(again.wallet.incomeAvg).toBe(avg)
		end)

		T.it("the income average reached by real earnings never exceeds the load clamp", function()
			local game = newGame()
			game.sim:mutate(game.state, game.now, function(state: any, ctx: any)
				Wallet.earn(state, 1e6, "sale", ctx)
			end)
			game:advance(600)
			local ema = game.state.wallet.incomeEma
			expect(ema).toBeGreaterThan(0)
			local saved: any = game:copy()
			game.sim:prepare(saved, game.now)
			expect(saved.wallet.incomeEma).toBe(ema)
		end)

		T.it("a save without lastSeen gets no offline progress", function()
			local game = newGame()
			local saved: any = game:copy()
			saved.meta.lastSeen = nil
			game.sim:prepare(saved, NOW + 5000)
			expect(saved.meta.lastSeen).toBe(NOW + 5000)
			expect(game.sim:catchUp(saved, NOW + 5000)).toBeNil()
		end)
	end)

	T.describe("Sim misc", function()
		T.it("touch sets lastSeen and ignores bad clocks", function()
			local game = newGame()
			game.sim:touch(game.state, NOW + 50)
			expect(game.state.meta.lastSeen).toBe(NOW + 50)
			game.sim:touch(game.state, 0 / 0)
			expect(game.state.meta.lastSeen).toBe(NOW + 50)
		end)

		T.it("drainEvents empties the outbox; unknown states drain nothing", function()
			local game = newGame()
			game:cmd("Counter.Ping", {})
			expect(#game:events()).toBe(2)
			expect(#game:events()).toBe(0)
			expect(#game.sim:drainEvents({} :: any)).toBe(0)
		end)

		T.it("Sim.new validates systems", function()
			expect(function()
				Sim.new({ systems = { { name = "A" } :: any, { name = "A" } :: any }, config = {} })
			end).toThrow("duplicate")
			expect(function()
				Sim.new({ systems = { {} :: any }, config = {} })
			end).toThrow("no name")
		end)

		T.it("exposes systems, commands and kernel event names", function()
			local game = newGame()
			expect(game.sim:getSystem("Counter") ~= nil).toBe(true)
			expect(game.sim:getSystem("Nope")).toBeNil()
			expect(game.sim:hasCommand("Counter.Roll")).toBe(true)
			expect(game.sim:hasCommand("Counter.Admin")).toBe(true)
			expect(game.sim:hasCommand("Counter.roll")).toBe(false)
			expect(Sim.EVENT_PRESTIGE_RESET).toBe("Kernel.PrestigeReset")
			expect(Sim.EVENT_PRESTIGE_DONE).toBe("Kernel.PrestigeDone")
			expect(Sim.EVENT_OFFLINE_SUMMARY).toBe("Offline.Summary")
		end)

		T.it("Errors lists every shared code", function()
			expect(#Errors.list).toBe(15)
			expect(Errors.isCode("Busy")).toBe(true)
			expect(Errors.isCode("Nope")).toBe(false)
			expect(Errors.RateLimited).toBe("RateLimited")
		end)

		T.it("states stay JSON-safe after play", function()
			local game = newGame()
			game.state.counter.noisy = true
			game:advance(20)
			game:cmd("Counter.Roll", {})
			game:offline(300)
			local ok, problem = Validate.check(game.state)
			expect(problem).toBeNil()
			expect(ok).toBe(true)
		end)
	end)

	-- Round F (RT2 server hopping): meta.seenMax is an offline clock that never runs backwards.
	T.describe("Sim offline clock across servers with different clocks", function()
		T.it("hopping between a server one hour fast and a correct one counts the real absence once", function()
			local game = newGame()
			local state = game.state
			local simulated, correctGrants = 0, 0
			for i = 1, 6 do
				local fast = i % 2 == 1
				local t = if fast then NOW + 3600 + i * 90 else NOW + i * 90
				game.sim:prepare(state, t)
				local s: any = game.sim:catchUp(state, t)
				if s ~= nil then
					simulated += s.simulatedSeconds
					if not fast then
						correctGrants += 1
					end
				end
				for k = 1, 30 do
					game.sim:step(state, 1, t + k)
				end
			end
			-- first hop: 3,690 s away; hops 3 and 5: 180 s of real time minus the 30 s played on the correct server
			expect(simulated).toBe((3690 + 120 + 120) * Balance.OFFLINE_EFFICIENCY_BASE)
			expect(correctGrants).toBe(0)
		end)

		T.it("a fast server's lead is paid back from the next absence on a correct server", function()
			local game = newGame()
			local state = game.state
			local first: any = game.sim:catchUp(state, NOW + 3600)
			expect(first.awaySeconds).toBe(3600)
			-- the correct server: no grant, lastSeen re-anchored, 30 s of play, saved
			expect(game.sim:catchUp(state, NOW + 60)).toBeNil()
			expect(state.meta.lastSeen).toBe(NOW + 60)
			for k = 1, 30 do
				game.sim:step(state, 1, NOW + 60 + k)
			end
			game.sim:touch(state, NOW + 90)
			expect(state.meta.seenMax).toBe(NOW + 3630)
			-- an absence that ends before the lead is used up grants nothing
			expect(game.sim:catchUp(state, NOW + 3000)).toBeNil()
			-- after it, only the time past the lead counts
			local later: any = game.sim:catchUp(state, NOW + 4200)
			expect(later.awaySeconds).toBe(570)
			expect(state.meta.seenMax).toBe(NOW + 4200)
		end)

		T.it("a save written before round F (no seenMax) loads and catches up as before", function()
			local game = newGame()
			local saved: any = game:copy()
			saved.meta.seenMax = nil
			game.sim:prepare(saved, NOW + 1000)
			expect(saved.meta.seenMax).toBe(NOW)
			local s: any = game.sim:catchUp(saved, NOW + 1000)
			expect(s.awaySeconds).toBe(1000)
			expect(s.simulatedSeconds).toBe(500)
			expect(saved.meta.seenMax).toBe(NOW + 1000)
			expect((Validate.check(saved))).toBe(true)
		end)

		T.it("a corrupt seenMax falls back to the saved lastSeen, never to a frozen or a far-past clock", function()
			for _, v in { 0 / 0, math.huge, -math.huge, 1e15, -1e308, "yesterday", true, {} } do
				local game = newGame()
				local saved: any = game:copy()
				saved.meta.seenMax = v
				game.sim:prepare(saved, NOW + 1000)
				expect(saved.meta.seenMax).toBe(NOW)
				local s: any = game.sim:catchUp(saved, NOW + 1000)
				expect(s.simulatedSeconds).toBe(500)
			end
		end)

		T.it("step keeps following the server clock when nothing is ahead", function()
			local game = newGame()
			game:advance(10)
			expect(game.state.meta.seenMax).toBe(game.now)
			expect(game.state.meta.lastSeen).toBe(game.now)
		end)
	end)
end
