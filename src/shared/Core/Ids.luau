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
	-- remember every letter prefix this save has issued, so highestInUse only counts real ids
	if type(prefix) == "string" and #prefix <= 16 and string.match(prefix, "^%a+$") ~= nil then
		local known = meta.idPrefixes
		if type(known) ~= "table" then
			known = {}
			meta.idPrefixes = known
		end
		if known[prefix] ~= true then
			known[prefix] = true
		end
	end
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

-- Largest id number a save already holds: every string key or string value anywhere in the state shaped like an
-- id issued by Ids.next (letters + digits, e.g. "c12", "ct48") WHOSE LETTER PREFIX is an id prefix: one listed in
-- Ids.ISSUED_PREFIXES (the prefixes the systems issue today, for saves older than the record) or recorded in
-- meta.idPrefixes by Ids.next. Used by sim:prepare to lift a stale meta.nextId (restored / migrated /
-- hand-repaired save) above every live id, so Ids.next can never re-issue one. Content ids that merely look like
-- ids ("play60", "day7", "star5", "A5") are NOT counted: counting them moved the counter on every rejoin and so
-- changed the future of a reloaded save (RT2 determinism). Numbers of 15+ digits are ignored (they could not have
-- come from the counter). Returns 0 when nothing matches.
Ids.ISSUED_PREFIXES = { "c", "o", "ct", "sire", "straw", "nursery", "breed", "rk", "pj" }

local MAX_ID_DIGITS = 14

local function idNumber(s: string, prefixes: { [string]: boolean }): number?
	local letters, digits = string.match(s, "^(%a+)(%d+)$")
	if digits == nil or #digits > MAX_ID_DIGITS or not prefixes[letters :: string] then
		return nil
	end
	return tonumber(digits)
end

function Ids.highestInUse(state: any): number
	local best = 0
	local prefixes: { [string]: boolean } = {}
	for _, p in Ids.ISSUED_PREFIXES do
		prefixes[p] = true
	end
	local meta = if type(state) == "table" then state.meta else nil
	if type(meta) == "table" and type(meta.idPrefixes) == "table" then
		for p, v in meta.idPrefixes do
			if v == true and type(p) == "string" and #p <= 16 and string.match(p, "^%a+$") ~= nil then
				prefixes[p] = true
			end
		end
	end
	local seen: { [any]: boolean } = {}
	local function visit(t: any)
		if seen[t] then
			return
		end
		seen[t] = true
		for k, v in t do
			if type(k) == "string" then
				local n = idNumber(k, prefixes)
				if n ~= nil and n > best then
					best = n
				end
			end
			if type(v) == "string" then
				local n = idNumber(v, prefixes)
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
