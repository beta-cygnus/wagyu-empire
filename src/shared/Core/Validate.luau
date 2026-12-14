--!strict
-- Save-data hygiene (TECH_FRAME §2). Used by sim:prepare on every load and by specs.
--   sanitize(state, maxDepth?) -> repairs : in-place repair so the state is JSON-safe
--   check(value, maxDepth?)   -> (ok, problemPath?) : read-only verdict, also flags mixed array/dict tables
--   jsonSize(value)           -> approximate JSON byte length (state budget < 150 KB)
local Validate = {}

local HUGE = math.huge
Validate.DEFAULT_MAX_DEPTH = 32

local function badKey(k: any): boolean
	local kt = type(k)
	if kt == "string" then
		return string.find(k, "/", 1, true) ~= nil
	elseif kt == "number" then
		return k % 1 ~= 0 or k == HUGE or k == -HUGE
	end
	return true
end

local function scrub(t: any, depth: number, maxDepth: number, ancestors: { [any]: boolean }): number
	local repairs = 0
	for k, v in t do
		if badKey(k) then
			t[k] = nil
			repairs += 1
			continue
		end
		local vt = type(v)
		if vt == "number" then
			if v ~= v or v == HUGE or v == -HUGE then
				t[k] = 0
				repairs += 1
			end
		elseif vt == "table" then
			if depth + 1 > maxDepth or ancestors[v] then
				t[k] = nil
				repairs += 1
			else
				ancestors[v] = true
				repairs += scrub(v, depth + 1, maxDepth, ancestors)
				ancestors[v] = nil
			end
		elseif vt ~= "string" and vt ~= "boolean" then
			t[k] = nil -- function, userdata, thread, vector, buffer, ...
			repairs += 1
		end
	end
	return repairs
end

-- Repair in place: non-finite numbers -> 0; functions / userdata / threads (any non-plain value) removed;
-- keys that contain "/" or are not strings / whole numbers removed; tables nested deeper than maxDepth
-- (default 32) and cycles removed. Returns the number of repairs (0 = already clean).
function Validate.sanitize(state: any, maxDepth: number?): number
	if type(state) ~= "table" then
		return 0
	end
	local ancestors = { [state] = true }
	return scrub(state, 0, maxDepth or Validate.DEFAULT_MAX_DEPTH, ancestors)
end

local function checkValue(v: any, path: string, depth: number, maxDepth: number, ancestors: { [any]: boolean }): string?
	local vt = type(v)
	if vt == "number" then
		if v ~= v or v == HUGE or v == -HUGE then
			return path .. " (non-finite number)"
		end
		return nil
	elseif vt == "string" or vt == "boolean" then
		return nil
	elseif vt ~= "table" then
		return path .. " (" .. vt .. ")"
	end
	if depth > maxDepth then
		return path .. " (too deep)"
	end
	if ancestors[v] then
		return path .. " (cycle)"
	end
	ancestors[v] = true
	local hasNum, hasStr = false, false
	for k, x in v do
		if badKey(k) then
			ancestors[v] = nil
			return path .. "/" .. tostring(k) .. " (bad key)"
		end
		if type(k) == "number" then
			hasNum = true
		else
			hasStr = true
		end
		local problem = checkValue(x, path .. "/" .. tostring(k), depth + 1, maxDepth, ancestors)
		if problem then
			ancestors[v] = nil
			return problem
		end
	end
	ancestors[v] = nil
	if hasNum and hasStr then
		return path .. " (mixed array/dictionary)"
	end
	if hasNum then
		local n = #v
		local count = 0
		for _ in v do
			count += 1
		end
		if count ~= n then
			return path .. " (sparse array)"
		end
	end
	return nil
end

-- Read-only: (true) when value is plain JSON-safe data obeying TECH_FRAME §2, else (false, "path (reason)").
function Validate.check(value: any, maxDepth: number?): (boolean, string?)
	local problem = checkValue(value, "", 0, maxDepth or Validate.DEFAULT_MAX_DEPTH, {})
	if problem then
		return false, problem
	end
	return true, nil
end

local function size(v: any, depth: number): number
	local vt = type(v)
	if vt == "string" then
		return #v + 2
	elseif vt == "number" then
		if v == math.floor(v) and math.abs(v) < 1e15 then
			return #string.format("%d", v)
		end
		return #string.format("%.17g", v)
	elseif vt == "boolean" then
		return if v then 4 else 5
	elseif vt ~= "table" or depth > 64 then
		return 4 -- null
	end
	local n = #v
	local total = 2
	local count = 0
	local isArr = true
	for k in v do
		count += 1
		if type(k) ~= "number" then
			isArr = false
		end
	end
	if isArr and count == n then
		for i = 1, n do
			total += size(v[i], depth + 1)
		end
	else
		for k, x in v do
			total += #tostring(k) + 3 + size(x, depth + 1)
		end
	end
	if count > 1 then
		total += count - 1
	end
	return total
end

-- Approximate length in bytes of the JSON encoding of value.
function Validate.jsonSize(value: any): number
	return size(value, 0)
end

return Validate
