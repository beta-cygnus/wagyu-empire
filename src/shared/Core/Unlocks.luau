--!strict
-- Persisted unlock flags (TECH_FRAME §3.4, GAME_FRAME §7). state.unlocks = { [flag] = true }.
-- On prestige the kernel clears every flag not starting with "perm."; systems re-grant in init.
local Unlocks = {}

local MAX_FLAG_LEN = 96

local function validFlag(flag: any): boolean
	return type(flag) == "string" and #flag >= 1 and #flag <= MAX_FLAG_LEN and string.find(flag, "/", 1, true) == nil
end

function Unlocks.has(state: any, flag: string): boolean
	local u = state.unlocks
	return type(u) == "table" and u[flag] == true
end

-- Grant a flag. Returns true only if it was newly granted; then emits "Unlocks.Granted" { flag }.
-- ctx may be nil (no event).
function Unlocks.grant(state: any, flag: string, ctx: any): boolean
	if not validFlag(flag) then
		return false
	end
	local u = state.unlocks
	if type(u) ~= "table" then
		u = {}
		state.unlocks = u
	end
	if u[flag] == true then
		return false
	end
	u[flag] = true
	if type(ctx) == "table" and type(ctx.emit) == "function" then
		ctx.emit("Unlocks.Granted", { flag = flag })
	end
	return true
end

-- Remove a flag. Returns true when it was set.
function Unlocks.revoke(state: any, flag: string): boolean
	local u = state.unlocks
	if type(u) ~= "table" or u[flag] == nil then
		return false
	end
	u[flag] = nil
	return true
end

-- True for flags that survive prestige ("perm.<anything>").
function Unlocks.isPermanent(flag: string): boolean
	return type(flag) == "string" and string.sub(flag, 1, 5) == "perm."
end

-- Every granted flag, sorted.
function Unlocks.list(state: any): { string }
	local out = {}
	local u = state.unlocks
	if type(u) == "table" then
		for flag, v in u do
			if v == true and type(flag) == "string" then
				table.insert(out, flag)
			end
		end
	end
	table.sort(out)
	return out
end

-- Kernel (prestige): clear every flag not starting with "perm.". Returns how many were cleared.
function Unlocks.clearRun(state: any): number
	local u = state.unlocks
	if type(u) ~= "table" then
		state.unlocks = {}
		return 0
	end
	local n = 0
	for flag in u do
		if not Unlocks.isPermanent(flag) then
			u[flag] = nil
			n += 1
		end
	end
	return n
end

return Unlocks
