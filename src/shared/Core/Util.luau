--!strict
-- Pure helpers shared by every layer (TECH_FRAME §3.6). No Roblox API, no randomness, no clock.
local Util = {}

local HUGE = math.huge
local MAX_COPY_DEPTH = 100

-- Clamp x into [lo, hi]. Swapped bounds are tolerated; NaN becomes lo.
function Util.clamp(x: number, lo: number, hi: number): number
	if lo > hi then
		lo, hi = hi, lo
	end
	if x ~= x then
		return lo
	end
	if x < lo then
		return lo
	end
	if x > hi then
		return hi
	end
	return x
end

function Util.lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

-- Round half away from zero; `decimals` (default 0) digits after the point.
function Util.round(x: number, decimals: number?): number
	if x ~= x or x == HUGE or x == -HUGE then
		return x
	end
	local d = decimals or 0
	if d <= 0 then
		return math.round(x)
	end
	local m = 10 ^ d
	return math.round(x * m) / m
end

function Util.isFiniteNumber(x: any): boolean
	return type(x) == "number" and x == x and x ~= HUGE and x ~= -HUGE
end

-- Finite whole number, optionally inside [min, max].
function Util.isInt(x: any, min: number?, max: number?): boolean
	if not Util.isFiniteNumber(x) or x % 1 ~= 0 then
		return false
	end
	if min ~= nil and x < min then
		return false
	end
	if max ~= nil and x > max then
		return false
	end
	return true
end

-- String, optionally no longer than maxLen bytes.
function Util.isString(x: any, maxLen: number?): boolean
	if type(x) ~= "string" then
		return false
	end
	if maxLen ~= nil and #x > maxLen then
		return false
	end
	return true
end

-- Entity id / key: 1..64 chars of [%w_%-:%.] (TECH_FRAME §2).
function Util.isId(x: any): boolean
	return type(x) == "string" and #x >= 1 and #x <= 64 and string.match(x, "^[%w_%-:%.]+$") ~= nil
end

function Util.isTable(x: any): boolean
	return type(x) == "table"
end

-- Dense 1..n array. An empty table counts as an array.
function Util.isArray(x: any): boolean
	if type(x) ~= "table" then
		return false
	end
	local n = #x
	local count = 0
	for k in x do
		if type(k) ~= "number" or k < 1 or k > n or k % 1 ~= 0 then
			return false
		end
		count += 1
	end
	return count == n
end

local function copy(v: any, depth: number): any
	if type(v) ~= "table" then
		return v
	end
	if depth > MAX_COPY_DEPTH then
		error("Util.deepCopy: nesting deeper than " .. MAX_COPY_DEPTH .. " (cycle?)", 0)
	end
	local out = {}
	for k, x in v do
		out[k] = copy(x, depth + 1)
	end
	return out
end

-- Deep copy of plain data (metatables are not copied).
function Util.deepCopy<T>(v: T): T
	return copy(v, 0)
end

local function equal(a: any, b: any, depth: number): boolean
	if a == b then
		return true
	end
	local ta = type(a)
	if ta ~= type(b) then
		return false
	end
	if ta == "number" then
		return a ~= a and b ~= b -- NaN equals NaN for comparison purposes
	end
	if ta ~= "table" then
		return false
	end
	if depth > MAX_COPY_DEPTH then
		return false
	end
	for k, v in a do
		local w = b[k]
		if w == nil or not equal(v, w, depth + 1) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

-- Structural equality of plain data.
function Util.deepEqual(a: any, b: any): boolean
	return equal(a, b, 0)
end

-- Fill missing fields of target from defs (deep-copied). Nested non-empty dictionaries recurse;
-- a table default replaces a non-table value. Existing scalar values are never changed.
function Util.defaults(target: any, defs: any): any
	for k, d in defs do
		local cur = target[k]
		if cur == nil then
			target[k] = copy(d, 0)
		elseif type(d) == "table" then
			if type(cur) ~= "table" then
				target[k] = copy(d, 0)
			elseif next(d) ~= nil and not Util.isArray(d) then
				Util.defaults(cur, d)
			end
		end
	end
	return target
end

-- Number of keys in any table.
function Util.count(dict: { [any]: any }): number
	local n = 0
	for _ in dict do
		n += 1
	end
	return n
end

local function keyLess(a: any, b: any): boolean
	local ta, tb = type(a), type(b)
	if ta == tb and (ta == "number" or ta == "string") then
		return a < b
	end
	if ta ~= tb then
		return ta < tb -- numbers before strings
	end
	return tostring(a) < tostring(b)
end

-- Keys sorted ascending (numbers first, then strings). Use whenever order affects the simulation.
function Util.sortedKeys(dict: { [any]: any }): { any }
	local keys = {}
	for k in dict do
		table.insert(keys, k)
	end
	table.sort(keys, keyLess)
	return keys
end

-- Sum of an array of numbers, or of fn(item) over an array.
function Util.sum(list: { any }, fn: ((any) -> number)?): number
	local total = 0
	for _, v in ipairs(list) do
		if fn then
			total += fn(v)
		else
			total += v
		end
	end
	return total
end

-- New dictionary with the same keys and fn(value, key) values.
function Util.mapValues(dict: { [any]: any }, fn: (any, any) -> any): { [any]: any }
	local out = {}
	for k, v in dict do
		out[k] = fn(v, k)
	end
	return out
end

function Util.shallowCopy<T>(t: T): T
	return table.clone(t :: any) :: any
end

-- UTC day number: floor(now / 86400).
function Util.dayIndex(now: number): number
	return math.floor(now / 86400)
end

-- Move current toward target by at most |maxDelta|.
function Util.approach(current: number, target: number, maxDelta: number): number
	local d = math.abs(maxDelta)
	if current < target then
		return math.min(current + d, target)
	end
	return math.max(current - d, target)
end

return Util
