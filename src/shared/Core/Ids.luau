--!strict
-- Unique ids per state (TECH_FRAME §3.6): "c1", "c2", ... from one persisted counter meta.nextId,
-- shared by every prefix, so an id is never reused (not even across prestige).
local Ids = {}

-- Counter value used when meta.nextId is present but corrupt: far above any id a real save issued,
-- so a repaired save can never collide with existing entities.
local CORRUPT_RESTART = 1000000

function Ids.next(state: any, prefix: string): string
	local meta = state.meta
	if type(meta) ~= "table" then
		meta = {}
		state.meta = meta
	end
	local n = meta.nextId
	if n == nil then
		n = 1
	elseif type(n) ~= "number" or n ~= n or n < 1 or n % 1 ~= 0 or n >= 9e15 then
		n = CORRUPT_RESTART
	end
	meta.nextId = n + 1
	return prefix .. string.format("%d", n)
end

-- Peek at the number the next id will carry.
function Ids.peek(state: any): number
	local meta = state.meta
	local n = if type(meta) == "table" then meta.nextId else nil
	if type(n) ~= "number" then
		return 1
	end
	return n
end

-- Largest id number a save already holds: every string key or string value anywhere in the state that looks
-- like an issued id (letters followed by digits, e.g. "c12", "lot7") counts. Used by sim:prepare to lift a
-- stale meta.nextId (restored / migrated / hand-repaired save) above every live id, so Ids.next can never
-- re-issue one. Over-matching (a grade "A5", a key "day7") only makes the counter skip numbers, which is
-- harmless. Numbers of 15+ digits are ignored (they could not have come from the counter). Returns 0 when
-- nothing matches.
local MAX_ID_DIGITS = 14

local function idNumber(s: string): number?
	local digits = string.match(s, "^%a+(%d+)$")
	if digits == nil or #digits > MAX_ID_DIGITS then
		return nil
	end
	return tonumber(digits)
end

function Ids.highestInUse(state: any): number
	local best = 0
	local seen: { [any]: boolean } = {}
	local function visit(t: any)
		if seen[t] then
			return
		end
		seen[t] = true
		for k, v in t do
			if type(k) == "string" then
				local n = idNumber(k)
				if n ~= nil and n > best then
					best = n
				end
			end
			if type(v) == "string" then
				local n = idNumber(v)
				if n ~= nil and n > best then
					best = n
				end
			elseif type(v) == "table" then
				visit(v)
			end
		end
	end
	if type(state) == "table" then
		visit(state)
	end
	return best
end

Ids.CORRUPT_RESTART = CORRUPT_RESTART

return Ids
