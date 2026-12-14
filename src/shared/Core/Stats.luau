--!strict
-- Lifetime and per-run counters (TECH_FRAME §3.5). state.stats survive prestige; state.runStats are
-- cleared by the kernel on a Legacy reset. Keys are GAME_FRAME §8 stat keys.
local Stats = {}

local HUGE = math.huge

local function finite(x: any): boolean
	return type(x) == "number" and x == x and x ~= HUGE and x ~= -HUGE
end

local function num(v: any): number
	if type(v) == "number" and v == v and v ~= HUGE and v ~= -HUGE then
		return v
	end
	return 0
end

local function tables(state: any): ({ [string]: number }, { [string]: number })
	local life = state.stats
	if type(life) ~= "table" then
		life = {}
		state.stats = life
	end
	local run = state.runStats
	if type(run) ~= "table" then
		run = {}
		state.runStats = run
	end
	return life, run
end

-- Add amount (default 1) to both the lifetime and the run counter. Returns the new lifetime value.
-- A non-string key or non-finite amount changes nothing.
function Stats.inc(state: any, key: string, amount: number?): number
	local a = if amount == nil then 1 else amount
	local life, run = tables(state)
	if type(key) ~= "string" or key == "" or not finite(a) then
		return if type(key) == "string" then num(life[key]) else 0
	end
	local l = num(life[key]) + a
	life[key] = l
	run[key] = num(run[key]) + a
	return l
end

-- Raise both counters to at least value. Returns the lifetime value.
function Stats.max(state: any, key: string, value: number): number
	local life, run = tables(state)
	if type(key) ~= "string" or key == "" or not finite(value) then
		return if type(key) == "string" then num(life[key]) else 0
	end
	local l = num(life[key])
	if value > l or life[key] == nil then
		l = math.max(l, value)
		life[key] = l
	end
	local r = num(run[key])
	if value > r or run[key] == nil then
		run[key] = math.max(r, value)
	end
	return l
end

-- Lifetime value (0 if absent).
function Stats.get(state: any, key: string): number
	local life = state.stats
	if type(life) ~= "table" then
		return 0
	end
	return num(life[key])
end

-- This Legacy run's value (0 if absent).
function Stats.getRun(state: any, key: string): number
	local run = state.runStats
	if type(run) ~= "table" then
		return 0
	end
	return num(run[key])
end

-- Kernel: clear every run counter (Legacy reset). Lifetime stats are untouched.
function Stats.clearRun(state: any)
	local _, run = tables(state)
	table.clear(run)
end

return Stats
