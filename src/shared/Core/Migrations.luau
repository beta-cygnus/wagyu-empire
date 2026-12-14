--!strict
-- Save-schema migrations. state.v is the schema version; Migrations.CURRENT is what this build writes.
-- migrate(data) upgrades step by step (steps[n] turns version n into n + 1) and tolerates garbage:
--   * not a table, a table without a `meta` table whose `v` is missing or unreadable, or a step that
--     throws / returns a non-table  => nil (caller starts fresh)
--   * a table WITH a `meta` table whose `v` is unreadable (string, fraction, negative, NaN, boolean ...) is a
--     ranch with a corrupted version field, never a new player (RT4): it is read as CURRENT (an integral
--     numeric string such as "1" is read as that number) and the caller's sanitize / init repair the rest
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

function Migrations.migrate(data: any): any?
	if type(data) ~= "table" then
		return nil
	end
	local hasMeta = type(data.meta) == "table"
	local v = data.v
	if v == nil then
		if not hasMeta then
			return nil
		end
		v = 0
	end
	if not validVersion(v) then
		if not hasMeta then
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
