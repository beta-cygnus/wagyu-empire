--!strict
-- Deterministic random numbers (TECH_FRAME §3.1 Rng).
-- Generator: Park-Miller MINSTD (s = s * 48271 mod 2^31-1). Every intermediate is an integer below 2^47,
-- so the arithmetic is exact in doubles on every platform. The ENTIRE generator state is one number:
--   * Rng.forState(state): reads and writes state.meta.rng.s (this is ctx.rng) -> persisted, no save-scumming
--   * Rng.new(seed): standalone generator owning its own number.
-- Seeds are scrambled with a 32-bit murmur finaliser (bit32 + split multiplication, also exact).
local Types = require("./Types")

type Rng = Types.Rng

local Rng = {}

local MOD = 2147483647 -- 2^31 - 1
local MUL = 48271
local TWO32 = 4294967296
local MAX_SAFE = 9007199254740991

local function mul32(a: number, b: number): number
	local bh = b // 65536
	local bl = b % 65536
	return ((a * bh) % TWO32 * 65536 + a * bl) % TWO32
end

local function fmix32(h: number): number
	h = bit32.bxor(h, bit32.rshift(h, 16))
	h = mul32(h, 0x85EBCA6B)
	h = bit32.bxor(h, bit32.rshift(h, 13))
	h = mul32(h, 0xC2B2AE35)
	h = bit32.bxor(h, bit32.rshift(h, 16))
	return h
end

-- Valid generator state (integer in 1 .. 2^31-2) derived from any seed value. Deterministic.
function Rng.seedState(seed: any): number
	local s = 0
	if type(seed) == "number" and seed == seed and seed ~= math.huge and seed ~= -math.huge then
		s = math.min(math.floor(math.abs(seed)), MAX_SAFE)
	end
	local lo = s % TWO32
	local hi = (s // TWO32) % TWO32
	local h = fmix32(bit32.bxor(lo, fmix32(bit32.bxor(hi, 0x9E3779B9))))
	return h % (MOD - 1) + 1
end

-- True when s is a usable generator state.
function Rng.isValidState(s: any): boolean
	return type(s) == "number" and s >= 1 and s < MOD and s % 1 == 0
end

local function advance(s: any): number
	if not Rng.isValidState(s) then
		s = Rng.seedState(s)
	end
	return (s * MUL) % MOD
end

local Methods = {}
local MT = { __index = Methods }

local function box(self: any): any
	local b = self._box
	if b ~= nil then
		return b
	end
	local st = self._state
	local meta = st.meta
	if type(meta) ~= "table" then
		meta = {}
		st.meta = meta
	end
	local r = meta.rng
	if type(r) ~= "table" then
		r = { s = Rng.seedState(meta.seed) }
		meta.rng = r
	end
	return r
end

-- uniform [0, 1)
function Methods.next(self: any): number
	local b = box(self)
	local s = advance(b.s)
	b.s = s
	return (s - 1) / (MOD - 1)
end

-- uniform float [min, max)
function Methods.range(self: any, min: number, max: number): number
	return min + Methods.next(self) * (max - min)
end

-- uniform integer in [min, max] (bounds floored; swapped bounds tolerated)
function Methods.int(self: any, min: number, max: number): number
	local lo, hi = math.floor(min), math.floor(max)
	if lo ~= lo or hi ~= hi or lo == math.huge or lo == -math.huge or hi == math.huge or hi == -math.huge then
		error("Rng.int: bounds must be finite", 2)
	end
	if hi < lo then
		lo, hi = hi, lo
	end
	local v = lo + math.floor(Methods.next(self) * (hi - lo + 1))
	if v > hi then
		v = hi
	end
	return v
end

-- true with probability p (always consumes exactly one draw)
function Methods.chance(self: any, p: number): boolean
	return Methods.next(self) < p
end

-- normal distribution (Box-Muller, consumes exactly two draws, no cached spare)
function Methods.normal(self: any, mean: number, sd: number): number
	local u1 = 1 - Methods.next(self) -- (0, 1]
	local u2 = Methods.next(self)
	return mean + sd * math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2)
end

-- uniform element of a dense array; nil for an empty list
function Methods.pick(self: any, list: { any }): any
	local n = #list
	if n == 0 then
		return nil
	end
	return list[Methods.int(self, 1, n)]
end

-- element chosen with probability weightOf(item) / total. Non-finite / negative weights count as 0.
-- Returns nil when the list is empty or every weight is 0 (no draw is consumed then).
function Methods.weighted(self: any, list: { any }, weightOf: (any) -> number): any
	local total = 0
	local weights = table.create(#list, 0)
	for i, item in ipairs(list) do
		local w = weightOf(item)
		if type(w) ~= "number" or w ~= w or w == math.huge or w <= 0 then
			w = 0
		end
		weights[i] = w
		total += w
	end
	if total <= 0 then
		return nil
	end
	local r = Methods.next(self) * total
	local last = nil
	for i, item in ipairs(list) do
		local w = weights[i]
		if w > 0 then
			last = item
			if r < w then
				return item
			end
			r -= w
		end
	end
	return last
end

-- In-place Fisher-Yates shuffle; returns the list.
function Methods.shuffle(self: any, list: { any }): { any }
	for i = #list, 2, -1 do
		local j = Methods.int(self, 1, i)
		list[i], list[j] = list[j], list[i]
	end
	return list
end

-- Current generator state (standalone or state-backed).
function Methods.getState(self: any): number
	return box(self).s
end

function Methods.setState(self: any, s: number)
	box(self).s = if Rng.isValidState(s) then s else Rng.seedState(s)
end

-- Standalone generator with its own state number.
function Rng.new(seed: number?): Rng
	return setmetatable({ _box = { s = Rng.seedState(seed) } }, MT) :: any
end

-- Thin wrapper over state.meta.rng.s (what the kernel hands out as ctx.rng). Every draw reads and writes
-- that field, so two sims fed the same state and inputs produce deep-equal states.
function Rng.forState(state: any): Rng
	return setmetatable({ _state = state }, MT) :: any
end

return Rng
