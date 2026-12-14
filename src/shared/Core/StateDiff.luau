--!strict
-- State patches (TECH_FRAME §6.1).
--   diff(old, new) -> {Op}   Op = { p = "herd/cows/c12/weight", v = 412.5 }; a missing v deletes the key.
--     Dictionaries recurse; arrays (non-empty dense tables) and scalars are replaced whole. Values in ops are
--     deep copies, so ops never alias `new`. Order of ops is unspecified (paths are independent).
--   apply(target, ops) -> target   creates missing intermediate tables for sets; deletes under a missing
--     parent are no-ops; malformed ops are skipped. Values are assigned as given (not copied).
-- Path segments are the keys' tostring; state keys never contain "/" (TECH_FRAME §2). A path "" replaces
-- the whole target's contents.
local Util = require("./Util")
local Types = require("./Types")

export type Op = Types.PatchOp

local StateDiff = {}

local function isNonEmptyArray(t: any): boolean
	return t[1] ~= nil and Util.isArray(t)
end

local function join(prefix: string, k: any): string
	local key = if type(k) == "string" then k else tostring(k)
	if prefix == "" then
		return key
	end
	return prefix .. "/" .. key
end

local function diffInto(old: any, new: any, prefix: string, ops: { Op })
	for k, nv in new do
		local ov = old[k]
		if ov == nil then
			table.insert(ops, { p = join(prefix, k), v = Util.deepCopy(nv) })
		elseif type(nv) == "table" and type(ov) == "table" then
			if isNonEmptyArray(nv) or isNonEmptyArray(ov) then
				if not Util.deepEqual(ov, nv) then
					table.insert(ops, { p = join(prefix, k), v = Util.deepCopy(nv) })
				end
			else
				diffInto(ov, nv, join(prefix, k), ops)
			end
		elseif ov ~= nv then
			table.insert(ops, { p = join(prefix, k), v = Util.deepCopy(nv) })
		end
	end
	for k in old do
		if new[k] == nil then
			table.insert(ops, { p = join(prefix, k) })
		end
	end
end

-- Ops that turn `old` into `new`. Non-table roots yield a single root replacement when they differ.
function StateDiff.diff(old: any, new: any): { Op }
	local ops: { Op } = {}
	if type(old) == "table" and type(new) == "table" then
		if isNonEmptyArray(new) or isNonEmptyArray(old) then
			if not Util.deepEqual(old, new) then
				table.insert(ops, { p = "", v = Util.deepCopy(new) })
			end
		else
			diffInto(old, new, "", ops)
		end
	elseif not Util.deepEqual(old, new) then
		table.insert(ops, { p = "", v = Util.deepCopy(new) })
	end
	return ops
end

-- Apply ops in order to target (mutated in place). Returns target.
function StateDiff.apply(target: any, ops: { Op }): any
	if type(target) ~= "table" or type(ops) ~= "table" then
		return target
	end
	for _, op in ipairs(ops) do
		if type(op) ~= "table" or type(op.p) ~= "string" then
			continue
		end
		local p = op.p
		local v = op.v
		if p == "" then
			if type(v) == "table" then
				table.clear(target)
				for k, x in v do
					target[k] = x
				end
			end
			continue
		end
		local segs = string.split(p, "/")
		local t = target
		local reachable = true
		for i = 1, #segs - 1 do
			local s = segs[i]
			local nxt = t[s]
			if type(nxt) ~= "table" then
				if v == nil then
					reachable = false
					break
				end
				nxt = {}
				t[s] = nxt
			end
			t = nxt
		end
		if reachable then
			t[segs[#segs]] = v
		end
	end
	return target
end

return StateDiff
