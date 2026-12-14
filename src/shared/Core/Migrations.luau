--!strict
-- Save-schema migrations. state.v is the schema version; Migrations.CURRENT is what this build writes.
-- migrate(data) upgrades step by step (steps[n] turns version n into n + 1) and tolerates garbage:
--   * not a table, a table that is not a ranch (see below) whose `v` is missing or unreadable, or a step that
--     throws / returns a non-table  => nil (caller starts fresh)
--   * a ranch is a table that has a `meta` table OR holds at least one slice: a string key (other than "v" and
--     the rebuilt "derived") whose value is a non-empty table (herd, wallet, stats, research ...). A ranch that
--     lost its meta table and / or its version (STUDIO dataNoMeta) is damaged, never a new player: starting
--     fresh would let the next autosave write an empty ranch over the player's herd. Its missing meta is
--     rebuilt by the caller's kernel repair (Sim.prepare) and every system `init`.
--   * a ranch whose `v` is unreadable (string, fraction, negative, NaN, boolean ...) has a corrupted version
--     field, never a new player (RT4): it is read as CURRENT (an integral numeric string such as "1" is read as
--     that number) and the caller's sanitize / init repair the rest; a meta-less ranch with no `v` is read as
--     CURRENT, an unversioned one WITH meta as 0 (pre-release layout)
--   * CURRENT < v <= CURRENT + MAX_FUTURE_GAP, integral (written by a newer build, e.g. during a rollback)
--     => returned untouched, never destroyed;
--     Migrations.isTooNew(data) tells the caller to refuse it (Sim.prepare throws "SchemaTooNew")
--   * otherwise => the upgraded table (may be the same table) with v == CURRENT
-- Systems handle their own missing fields in `init`; a step is only needed for renames / reshapes.
local Migrations = {}

Migrations.CURRENT = 1
-- An integral version more than this far above CURRENT cannot come from a real newer build (one schema step per
-- release); it is a corrupted field and is read like any other unreadable version (otherwise a bit-flipped
-- `v = 1e301` would lock the player out of their ranch forever).
Migrations.MAX_FUTURE_GAP = 1000

local function validVersion(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v % 1 == 0 and v >= 0 and v <= Migrations.CURRENT + Migrations.MAX_FUTURE_GAP
end

-- True when `data` is a table written by a newer build (integral v > CURRENT). Such data must not be changed.
function Migrations.isTooNew(data: any): boolean
	return type(data) == "table" and validVersion(data.v) and data.v > Migrations.CURRENT
end

local steps: { [number]: (any) -> any } = {
	-- 0 -> 1: unversioned pre-release saves share the v1 layout; they only lack the version field.
	[0] = function(data: any): any
		return data
	end,
}

-- True when `data` (a table) holds ranch data: a `meta` table or at least one non-empty table slice.
function Migrations.isRanch(data: any): boolean
	if type(data) ~= "table" then
		return false
	end
	if type(data.meta) == "table" then
		return true
	end
	for k, val in data do
		if type(k) == "string" and k ~= "v" and k ~= "derived" and type(val) == "table" and next(val) ~= nil then
			return true
		end
	end
	return false
end

function Migrations.migrate(data: any): any?
	if type(data) ~= "table" then
		return nil
	end
	local hasMeta = type(data.meta) == "table"
	local ranch = Migrations.isRanch(data)
	local v = data.v
	if v == nil then
		if not ranch then
			return nil
		end
		v = if hasMeta then 0 else Migrations.CURRENT
		data.v = v
	end
	if not validVersion(v) then
		if not ranch then
			return nil
		end
		-- corrupted version field on a real ranch: never treat it as a new player
		local n = if type(v) == "string" then tonumber(v) else nil
		if validVersion(n) and (n :: number) <= Migrations.CURRENT then
			v = n
		else
			v = Migrations.CURRENT
		end
		data.v = v
	end
	if v > Migrations.CURRENT then
		return data
	end
	local current = data
	while v < Migrations.CURRENT do
		local step = steps[v]
		if step == nil then
			return nil
		end
		local ok, out = pcall(step, current)
		if not ok or type(out) ~= "table" then
			return nil
		end
		current = out
		v += 1
		current.v = v
	end
	current.v = Migrations.CURRENT
	return current
end

return Migrations
