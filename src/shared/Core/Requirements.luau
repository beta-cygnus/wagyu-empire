--!strict
-- Gate requirements (TECH_FRAME §3.5).
--   { unlocks = {flag...}?, run = {[statKey] = min}?, life = {[statKey] = min}? }
-- unlocks: every flag granted; run: Stats.getRun >= min; life: Stats.get >= min. nil requirement => met.
-- A requirement that is not a table (config bug) is never met and reports "invalid".
local Stats = require("./Stats")
local Unlocks = require("./Unlocks")
local Types = require("./Types")

export type Requirement = Types.Requirement

export type Part = {
	kind: "unlock" | "run" | "life" | "invalid",
	key: string,
	have: number, -- flags: 1 when granted, else 0
	need: number, -- flags: 1
	ok: boolean,
}

local Requirements = {}

local function fmt(n: number): string
	if n == math.floor(n) and math.abs(n) < 1e15 then
		return string.format("%d", n)
	end
	return tostring(n)
end

local function sortedStringKeys(t: any): { string }
	local keys = {}
	for k in t do
		if type(k) == "string" then
			table.insert(keys, k)
		end
	end
	table.sort(keys)
	return keys
end

-- Every condition of the requirement, in a stable order (unlocks in list order, then run, then life keys sorted).
function Requirements.parts(state: any, req: Requirement?): { Part }
	local out: { Part } = {}
	if req == nil then
		return out
	end
	if type(req) ~= "table" then
		table.insert(out, { kind = "invalid", key = "", have = 0, need = 1, ok = false })
		return out
	end
	local r = req :: any
	if type(r.unlocks) == "table" then
		for _, flag in ipairs(r.unlocks) do
			if type(flag) == "string" then
				local has = Unlocks.has(state, flag)
				table.insert(out, { kind = "unlock", key = flag, have = if has then 1 else 0, need = 1, ok = has })
			end
		end
	end
	if type(r.run) == "table" then
		for _, key in sortedStringKeys(r.run) do
			local need = r.run[key]
			if type(need) == "number" then
				local have = Stats.getRun(state, key)
				table.insert(out, { kind = "run", key = key, have = have, need = need, ok = have >= need })
			end
		end
	end
	if type(r.life) == "table" then
		for _, key in sortedStringKeys(r.life) do
			local need = r.life[key]
			if type(need) == "number" then
				local have = Stats.get(state, key)
				table.insert(out, { kind = "life", key = key, have = have, need = need, ok = have >= need })
			end
		end
	end
	return out
end

-- nil requirement => true.
function Requirements.met(state: any, req: Requirement?): boolean
	if req == nil then
		return true
	end
	if type(req) ~= "table" then
		return false
	end
	local r = req :: any
	if type(r.unlocks) == "table" then
		for _, flag in ipairs(r.unlocks) do
			if type(flag) == "string" and not Unlocks.has(state, flag) then
				return false
			end
		end
	end
	if type(r.run) == "table" then
		for key, need in r.run do
			if type(key) == "string" and type(need) == "number" and Stats.getRun(state, key) < need then
				return false
			end
		end
	end
	if type(r.life) == "table" then
		for key, need in r.life do
			if type(key) == "string" and type(need) == "number" and Stats.get(state, key) < need then
				return false
			end
		end
	end
	return true
end

-- Unmet conditions as strings: "unlock:sys.breeding", "run:rep.tier>=3", "life:cows.sold>=10", "invalid".
function Requirements.missing(state: any, req: Requirement?): { string }
	local out = {}
	for _, part in Requirements.parts(state, req) do
		if not part.ok then
			if part.kind == "unlock" then
				table.insert(out, "unlock:" .. part.key)
			elseif part.kind == "invalid" then
				table.insert(out, "invalid")
			else
				table.insert(out, part.kind .. ":" .. part.key .. ">=" .. fmt(part.need))
			end
		end
	end
	return out
end

-- 0..1 mean completion of every condition (stat conditions count partially); 1 for nil / empty.
function Requirements.progress(state: any, req: Requirement?): number
	local parts = Requirements.parts(state, req)
	if #parts == 0 then
		return 1
	end
	local total = 0
	for _, part in parts do
		if part.ok then
			total += 1
		elseif part.kind == "run" or part.kind == "life" then
			if part.need > 0 and part.have > 0 then
				total += math.clamp(part.have / part.need, 0, 1)
			end
		end
	end
	return total / #parts
end

return Requirements
