--!strict
-- ClientState (G9b): app.State — the replicated state of TECH_FRAME §2 (design/specs/G9b_App.md §5.1).
-- `full` replaces the replica, `patch` applies through Core/StateDiff in place. `changed` fires once per applied
-- message with the set of changed top-level slices. The table is READ-ONLY for everyone.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Core = Shared:WaitForChild("Core")
local StateDiff = require(Core:WaitForChild("StateDiff"))
local Rng = require(Core:WaitForChild("Rng"))

local AppLogic = require(script.Parent.AppLogic)
local SafeSignal = require(script.Parent.SafeSignal)

local ClientState = {}

export type Controller = {
	api: any,
	-- returns the changed slices (nil when nothing applied)
	applyFull: (state: any, serverNow: any) -> boolean,
	-- false = the patch could not be applied (caller should request a resync)
	applyPatch: (ops: any, serverNow: any) -> boolean,
}

local function deviceNow(): number
	return workspace:GetServerTimeNow()
end

function ClientState.new(config: any): Controller
	local state: any = nil
	local ready = false
	local lastStamp = 0
	local clock = AppLogic.newClock()
	local readyWaiters: { () -> () } = {}
	local changed = SafeSignal.new("State.changed")

	local api = {}
	api.changed = changed

	function api.get(): any
		return state
	end

	function api.isReady(): boolean
		return ready
	end

	function api.serverNow(): number
		return AppLogic.clockNow(clock, os.clock(), deviceNow())
	end

	function api.stamp(): number
		if lastStamp > 0 then
			return lastStamp
		end
		return api.serverNow()
	end

	function api.onReady(fn: () -> ())
		if ready then
			task.spawn(fn)
		else
			table.insert(readyWaiters, fn)
		end
	end

	function api.observe(slices: string | { string }, fn: (state: any, changedSlices: AppLogic.Slices?) -> ()): () -> ()
		local wanted = AppLogic.sliceSet(slices)
		local alive = true
		local conn = changed:connect(function(changedSlices: AppLogic.Slices, full: boolean)
			if not alive or state == nil then
				return
			end
			if full then
				fn(state, nil)
			elseif AppLogic.touches(wanted, changedSlices) then
				fn(state, changedSlices)
			end
		end)
		if ready and state ~= nil then
			local ok, err = xpcall(fn, debug.traceback, state, nil)
			if not ok then
				warn("[App] State.observe handler failed: " .. tostring(err))
			end
		end
		return function()
			alive = false
			conn.disconnect()
		end
	end

	function api.waitFor(predicate: (state: any) -> boolean, timeout: number?): boolean
		local function check(): boolean
			if state == nil then
				return false
			end
			local ok, result = pcall(predicate, state)
			return ok and result == true
		end
		if check() then
			return true
		end
		local limit = if type(timeout) == "number" and timeout > 0 then timeout else 5
		local thread = coroutine.running()
		local done = false
		local conn: any = nil
		local timer: thread? = nil
		local function finish(value: boolean, fromTimer: boolean)
			if done then
				return
			end
			done = true
			if conn then
				conn.disconnect()
			end
			if timer and not fromTimer then
				task.cancel(timer)
			end
			task.spawn(thread, value)
		end
		conn = changed:connect(function()
			if check() then
				finish(true, false)
			end
		end)
		timer = task.delay(limit, function()
			finish(false, true)
		end)
		return coroutine.yield()
	end

	function api.ctx(): any
		return {
			now = api.serverNow(),
			dt = 0,
			offline = false,
			server = false,
			rng = Rng.new(1),
			config = config,
			emit = function(_name: string, _payload: any?) end,
		}
	end

	local function fireReady()
		local waiters = readyWaiters
		readyWaiters = {}
		for _, fn in waiters do
			task.spawn(function()
				local ok, err = xpcall(fn, debug.traceback)
				if not ok then
					warn("[App] State.onReady handler failed: " .. tostring(err))
				end
			end)
		end
	end

	local function sample(serverNow: any)
		if type(serverNow) == "number" and serverNow == serverNow and serverNow > 0 and serverNow < math.huge then
			AppLogic.clockSample(clock, serverNow, os.clock())
			lastStamp = serverNow
		end
	end

	local function applyFull(newState: any, serverNow: any): boolean
		if type(newState) ~= "table" then
			warn("[App] ignored a full state that is not a table")
			return false
		end
		sample(serverNow)
		local slices = AppLogic.fullSlices(state, newState)
		state = newState
		local first = not ready
		ready = true
		if first then
			fireReady()
		end
		changed:fire(slices, true)
		return true
	end

	local function applyPatch(ops: any, serverNow: any): boolean
		if not ready or state == nil then
			return true -- a patch before the first full is ignored (not a failure)
		end
		if type(ops) ~= "table" then
			return false
		end
		sample(serverNow)
		if #ops == 0 then
			return true
		end
		local slices, root = AppLogic.slicesOfOps(ops)
		local before = if root then AppLogic.fullSlices(state, nil) else nil
		local ok, err = pcall(StateDiff.apply, state, ops)
		if not ok then
			warn("[App] could not apply a state patch: " .. tostring(err))
			return false
		end
		if root then
			slices = AppLogic.fullSlices(before, state)
			changed:fire(slices, true)
			return true
		end
		if next(slices) ~= nil then
			changed:fire(slices, false)
		end
		return true
	end

	return {
		api = api,
		applyFull = applyFull,
		applyPatch = applyPatch,
	}
end

return ClientState
