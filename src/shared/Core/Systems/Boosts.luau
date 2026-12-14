--!strict
-- Boosts (G6a, layer L1): timed multipliers. Slice: state.boosts. No randomness, no wall clock:
-- timers are sim-seconds decremented by dt in step (online, offline catch-up and fast-forward alike).
-- Stacking rule: granting an active boost extends its remaining time (capped at BoostDefs[id].maxSeconds).
-- Granted durations are scaled by the modifier "boosts.duration" (base 1; Legacy perk "Festival Planner").

local Types = require("../Types")
local Util = require("../Util")
local Mods = require("../Mods")
local Stats = require("../Stats")

type State = Types.State
type Ctx = Types.Ctx

export type ActiveBoost = {
	remaining: number, -- sim-seconds left, > 0 (0 only for a spent record left by init until the next step)
	total: number, -- remaining right after the most recent grant (progress-bar denominator), >= remaining
}
export type BoostsState = {
	active: { [string]: ActiveBoost },
}
export type BoostView = {
	id: string,
	name: string,
	icon: string,
	remaining: number,
	total: number,
	frac: number, -- remaining / total, 0..1
}

local Boosts = {}
Boosts.name = "Boosts"

local function slice(state: State): BoostsState?
	local s = state.boosts
	if type(s) ~= "table" or type(s.active) ~= "table" then
		return nil
	end
	return s :: BoostsState
end

-- Pure: seconds left on a boost (0 when inactive). GAME_FRAME §5.
function Boosts.remaining(state: State, boostId: string): number
	local s = slice(state)
	if s == nil or type(boostId) ~= "string" then
		return 0
	end
	local b = s.active[boostId]
	if b == nil then
		return 0
	end
	return b.remaining
end

-- Pure.
function Boosts.isActive(state: State, boostId: string): boolean
	return Boosts.remaining(state, boostId) > 0
end

-- Pure: active boosts sorted by remaining time (ascending), then id. For HUD chips.
function Boosts.list(state: State, config: any): { BoostView }
	local out: { BoostView } = {}
	local s = slice(state)
	if s == nil then
		return out
	end
	local defs = config.BoostDefs.byId
	for _, id in Util.sortedKeys(s.active) do
		local b = s.active[id]
		local def = defs[id]
		if def ~= nil and b ~= nil and b.remaining > 0 then
			table.insert(out, {
				id = id,
				name = def.name,
				icon = def.icon,
				remaining = b.remaining,
				total = b.total,
				frac = if b.total > 0 then Util.clamp(b.remaining / b.total, 0, 1) else 0,
			})
		end
	end
	table.sort(out, function(a: BoostView, b: BoostView): boolean
		if a.remaining ~= b.remaining then
			return a.remaining < b.remaining
		end
		return a.id < b.id
	end)
	return out
end

-- GAME_FRAME §5. Starts or extends a boost. Returns false (no change) for an unknown id or a bad duration.
-- Emits "Boosts.Started" { boostId, seconds (added), remaining }, bumps stat "boosts.used".
function Boosts.add(state: State, boostId: string, seconds: number, ctx: Ctx): boolean
	local s = slice(state)
	if s == nil then
		return false
	end
	if type(boostId) ~= "string" or not Util.isFiniteNumber(seconds) or seconds <= 0 then
		return false
	end
	local cfg = ctx.config.BoostDefs
	local def = cfg.byId[boostId]
	if def == nil then
		return false
	end
	local mult = Mods.get(state, "boosts.duration", 1)
	if not Util.isFiniteNumber(mult) or mult <= 0 then
		mult = 1
	end
	local grant = math.floor(seconds * mult + 0.5)
	if grant < 1 then
		return false
	end
	local existing = s.active[boostId]
	if existing ~= nil and existing.remaining <= 0 then
		-- a spent record (rejected save timer, see init) is not a running boost: this grant starts it fresh
		s.active[boostId] = nil
		existing = nil
	end
	local before = if existing ~= nil then existing.remaining else 0
	local after = math.min(before + grant, def.maxSeconds)
	local added = after - before
	if existing ~= nil then
		existing.remaining = after
		existing.total = math.max(existing.total, after)
	else
		s.active[boostId] = { remaining = after, total = after }
		Mods.invalidate(state)
	end
	Stats.inc(state, "boosts.used", 1)
	ctx.emit("Boosts.Started", { boostId = boostId, seconds = added, remaining = after })
	return true
end

local function grantCommand(state: State, args: any, ctx: Ctx): (boolean, ...any)
	if type(args) ~= "table" then
		return false, "BadArgs"
	end
	local boostId = args.boostId
	if boostId == nil then
		boostId = args.id
	end
	if not Util.isString(boostId) then
		return false, "BadArgs", "boostId"
	end
	local seconds = args.seconds
	local cfg = ctx.config.BoostDefs
	if not Util.isFiniteNumber(seconds) or seconds < cfg.MIN_GRANT_SECONDS or seconds > cfg.MAX_GRANT_SECONDS then
		return false, "BadArgs", "seconds"
	end
	if cfg.byId[boostId] == nil then
		return false, "NotFound", boostId
	end
	if slice(state) == nil then
		return false, "NotReady"
	end
	if not Boosts.add(state, boostId, seconds, ctx) then
		return false, "Invalid"
	end
	return true, { boostId = boostId, remaining = Boosts.remaining(state, boostId) }
end

Boosts.commands = {}
Boosts.serverCommands = {
	Grant = grantCommand,
}

function Boosts.init(state: State, ctx: Ctx)
	if type(state.boosts) ~= "table" then
		state.boosts = { active = {} }
	end
	local s = state.boosts
	if type(s.active) ~= "table" then
		s.active = {}
	end
	local defs = ctx.config.BoostDefs.byId
	local clean: { [string]: ActiveBoost } = {}
	for _, id in Util.sortedKeys(s.active) do
		local b = s.active[id]
		local def = defs[id]
		if def ~= nil and type(b) == "table" and Util.isFiniteNumber(b.remaining) and b.remaining > 0 then
			if b.remaining > def.maxSeconds + 1e-6 then
				-- Round F (RT_Saves "... boost timers (1e12 s) do not become ... a full boost"): no grant can
				-- leave more than maxSeconds on a timer, so a longer one is corrupt. It is NOT clamped to the
				-- maximum (that laundered garbage into a full boost): it loads as a spent record (0 s) that
				-- contributes nothing, is hidden from lists and is dropped silently by the next step.
				clean[id] = { remaining = 0, total = 0 }
			else
				local remaining = b.remaining
				local total = if Util.isFiniteNumber(b.total) then b.total else remaining
				total = Util.clamp(total, remaining, def.maxSeconds)
				clean[id] = { remaining = remaining, total = total }
			end
		end
	end
	s.active = clean
end

function Boosts.step(state: State, dt: number, ctx: Ctx)
	local s = slice(state)
	if s == nil or not Util.isFiniteNumber(dt) or dt <= 0 then
		return
	end
	if next(s.active) == nil then
		return
	end
	for _, id in Util.sortedKeys(s.active) do
		local b = s.active[id]
		local left = b.remaining - dt
		if b.remaining <= 0 then
			-- spent record from a rejected save timer (init): never ran, so no "Boosts.Ended" and no mod change
			s.active[id] = nil
		elseif left <= 1e-6 then
			s.active[id] = nil
			Mods.invalidate(state)
			ctx.emit("Boosts.Ended", { boostId = id })
		else
			b.remaining = left
		end
	end
end

function Boosts.contribute(state: State, add: Types.ModAdder, ctx: Ctx)
	local s = slice(state)
	if s == nil then
		return
	end
	local defs = ctx.config.BoostDefs.byId
	for _, id in Util.sortedKeys(s.active) do
		local def = defs[id]
		if def ~= nil and s.active[id].remaining > 0 then
			for _, m in def.mods do
				add(m.key, m.kind, m.value)
			end
		end
	end
end

function Boosts.derive(state: State, ctx: Ctx)
	if type(state.derived) ~= "table" then
		return
	end
	state.derived.boosts = Boosts.list(state, ctx.config)
end

function Boosts.onPrestige(state: State, ctx: Ctx)
	local s = slice(state)
	if s == nil then
		state.boosts = { active = {} }
		return
	end
	for _, id in Util.sortedKeys(s.active) do
		ctx.emit("Boosts.Ended", { boostId = id, reason = "prestige" })
	end
	s.active = {}
	Mods.invalidate(state)
end

return Boosts
