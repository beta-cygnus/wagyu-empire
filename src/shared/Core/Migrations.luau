--!strict
-- Save-schema migrations. state.v is the schema version; Migrations.CURRENT is what this build writes.
-- migrate(data) upgrades step by step (steps[n] turns version n into n + 1) and tolerates garbage:
--   * not a table, a non-integer / negative `v`, an unversioned table without a `meta` table, or a step that
--     throws / returns a non-table  => nil (caller starts fresh)
--   * v > CURRENT (written by a newer build, e.g. during a rollback) => returned untouched, never destroyed
--   * otherwise => the upgraded table (may be the same table) with v == CURRENT
-- Systems handle their own missing fields in `init`; a step is only needed for renames / reshapes.
local Migrations = {}

Migrations.CURRENT = 1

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
	local v = data.v
	if v == nil then
		if type(data.meta) ~= "table" then
			return nil
		end
		v = 0
	end
	if type(v) ~= "number" or v ~= v or v == math.huge or v % 1 ~= 0 or v < 0 then
		return nil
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
