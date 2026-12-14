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

Ids.CORRUPT_RESTART = CORRUPT_RESTART

return Ids
