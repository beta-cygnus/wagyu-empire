--!strict
-- Modifiers (TECH_FRAME §3.3). Sources contribute, consumers read:
--   Mods.get(state, key, base) = (base + Σflat) * (1 + Σpct) * Πmult
-- The aggregate lives in state.derived.mods[key] = { flat, pct, mult } (replicated, so the client can call
-- Mods.get too). The kernel rebuilds it with Mods.recompute whenever state.derived.dirty is set.
local Types = require("./Types")

type ModEntry = Types.ModEntry

local Mods = {}

local HUGE = math.huge
local MULT_LIMIT = 1e12

local function finite(x: any): boolean
	return type(x) == "number" and x == x and x ~= HUGE and x ~= -HUGE
end

local function derivedOf(state: any): any
	local d = state.derived
	if type(d) ~= "table" then
		d = { dirty = true, mods = {} }
		state.derived = d
	end
	return d
end

-- Apply one aggregated entry to a base value. A total pct below -100 % clamps the factor at 0.
function Mods.apply(entry: any, base: number): number
	local f = if finite(entry.flat) then entry.flat else 0
	local p = if finite(entry.pct) then entry.pct else 0
	local m = if finite(entry.mult) then entry.mult else 1
	local factor = 1 + p
	if factor < 0 then
		factor = 0
	end
	local v = (base + f) * factor * m
	if not finite(v) then
		return base
	end
	return v
end

-- (base + Σflat) * (1 + Σpct) * Πmult ; base when nothing contributes to key.
function Mods.get(state: any, key: string, base: number): number
	local d = state.derived
	if type(d) ~= "table" then
		return base
	end
	local mods = d.mods
	if type(mods) ~= "table" then
		return base
	end
	local e = mods[key]
	if type(e) ~= "table" then
		return base
	end
	return Mods.apply(e, base)
end

-- The aggregate behind a key (a copy; { flat = 0, pct = 0, mult = 1 } when nothing contributes).
function Mods.breakdown(state: any, key: string): ModEntry
	local d = state.derived
	local e = if type(d) == "table" and type(d.mods) == "table" then d.mods[key] else nil
	if type(e) ~= "table" then
		return { flat = 0, pct = 0, mult = 1 }
	end
	return {
		flat = if finite(e.flat) then e.flat else 0,
		pct = if finite(e.pct) then e.pct else 0,
		mult = if finite(e.mult) then e.mult else 1,
	}
end

-- Mark modifiers stale: recomputed before the next step / command and after the current command.
function Mods.invalidate(state: any)
	derivedOf(state).dirty = true
end

function Mods.isDirty(state: any): boolean
	local d = state.derived
	return type(d) ~= "table" or d.dirty ~= false or type(d.mods) ~= "table"
end

-- Kernel: rebuild state.derived.mods from every system's `contribute` (in list order) and clear the dirty
-- flag. `call(label, fn, ...)` lets the kernel isolate a failing contributor; nil calls directly.
-- Invalid contributions (non-string / empty / "/"-containing key, unknown kind, non-finite value) are ignored.
-- Returns the number of keys.
function Mods.recompute(state: any, systems: { any }, ctx: any, call: ((string, any, ...any) -> ())?): number
	local acc: { [string]: ModEntry } = {}
	local n = 0
	local function add(key: string, kind: string, value: number)
		if type(key) ~= "string" or key == "" or string.find(key, "/", 1, true) ~= nil then
			return
		end
		if not finite(value) then
			return
		end
		if kind ~= "flat" and kind ~= "pct" and kind ~= "mult" then
			return
		end
		local e = acc[key]
		if e == nil then
			e = { flat = 0, pct = 0, mult = 1 }
			acc[key] = e
			n += 1
		end
		if kind == "flat" then
			e.flat += value
		elseif kind == "pct" then
			e.pct += value
		else
			e.mult = math.clamp(e.mult * value, -MULT_LIMIT, MULT_LIMIT)
		end
	end
	for _, sys in systems do
		local fn = sys.contribute
		if fn ~= nil then
			if call ~= nil then
				call(tostring(sys.name) .. ".contribute", fn, state, add, ctx)
			else
				fn(state, add, ctx)
			end
		end
	end
	local d = derivedOf(state)
	d.mods = acc
	d.dirty = false
	return n
end

return Mods
