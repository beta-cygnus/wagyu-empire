--!strict
-- PlotSummary (G13a, layer L4): the PUBLIC ranch summary every client uses to draw other players' ranches.
--
-- Pure: no Roblox API. build() turns a player's state into a compact, plain table holding only what the
-- world renderer needs (facility levels / visual tiers, up to N cows with their look), never anything private
-- (no wallet, no genes, no inventory, no contracts). encode() / decode() are a small deterministic JSON codec
-- so the server and every client agree byte-for-byte without HttpService (keys are sorted on encode, so an
-- unchanged summary always produces the identical string and PlotService can skip the write).
--
-- Cross-group reads (frame contracts only): Facilities.level / Facilities.visualTier (G5),
-- Cattle.targetWeight (G1), config.Facilities.list, config.Breeds.byId[*].coat, config.WorldLayout.
-- Those modules are required lazily so tests can inject replacements through `deps`.

export type SummaryCow = {
	id: string,
	breedId: string,
	coat: string?, -- Breeds[breedId].coat when it is a string
	stars: number, -- 1..5
	stage: string, -- "calf" | "grower" | "finisher" | "finished"
	size: number, -- 0..1 growth fraction = weight / target weight, 2 decimals
	sex: string, -- "F" | "M"
	finished: boolean,
}

export type Summary = {
	v: number, -- schema version (1)
	cowCount: number, -- herd size (all cows the player owns, including ones not listed)
	facilities: { [string]: number }, -- facilityId -> level (integer >= 0)
	tiers: { [string]: number }, -- facilityId -> Facilities.visualTier (integer 0..4)
	cows: { SummaryCow }, -- at most config.WorldLayout.SUMMARY_MAX_COWS, highest stars first
	repTier: number, -- 1..6 current reputation tier (run stat "rep.tier")
	legacy: number, -- completed Legacy runs (stat "prestige.count")
	vip: boolean, -- owns the vip pass
	founder: boolean, -- has the perm.founder flag
}

export type Deps = {
	level: ((state: any, facilityId: string) -> number)?,
	visualTier: ((state: any, facilityId: string) -> number)?,
	targetWeight: ((cow: any, config: any) -> number)?,
}

local PlotSummary = {}

PlotSummary.VERSION = 1
PlotSummary.DEFAULT_MAX_COWS = 40
PlotSummary.MAX_FACILITY_LEVEL = 1000
PlotSummary.DEFAULT_FACILITY_IDS = {
	"pens",
	"barn",
	"feed_mill",
	"butchery",
	"cold_storage",
	"sales_office",
	"bunkhouse",
	"genetics_lab",
	"research_institute",
	"farm_shop",
	"ranch_house",
}
PlotSummary.STAGES = { calf = true, grower = true, finisher = true, finished = true } :: { [string]: boolean }
-- size used when a cow's target weight is unavailable
PlotSummary.STAGE_SIZE = { calf = 0.25, grower = 0.55, finisher = 0.85, finished = 1 } :: { [string]: number }

---------------------------------------------------------------------------------------------------------------
-- small helpers
---------------------------------------------------------------------------------------------------------------

local function isFinite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function clampInt(v: any, lo: number, hi: number, default: number): number
	if not isFinite(v) then
		return default
	end
	local n = math.floor(v :: number)
	if n < lo then
		return lo
	elseif n > hi then
		return hi
	end
	return n
end

local function round2(v: number): number
	return math.floor(v * 100 + 0.5) / 100
end

-- Natural id order: shorter first, then alphabetical ("c2" before "c10").
local function idLess(a: string, b: string): boolean
	if #a ~= #b then
		return #a < #b
	end
	return a < b
end
PlotSummary.idLess = idLess

local cachedDefaults: Deps? = nil

local function defaultDeps(): Deps
	if cachedDefaults then
		return cachedDefaults
	end
	local deps: Deps = {}
	local okF, Facilities = pcall(function()
		return require("../Systems/Facilities") :: any
	end)
	if okF and type(Facilities) == "table" then
		if type(Facilities.level) == "function" then
			deps.level = Facilities.level
		end
		if type(Facilities.visualTier) == "function" then
			deps.visualTier = Facilities.visualTier
		end
	end
	local okC, Cattle = pcall(function()
		return require("./Cattle") :: any
	end)
	if okC and type(Cattle) == "table" and type(Cattle.targetWeight) == "function" then
		deps.targetWeight = Cattle.targetWeight
	end
	cachedDefaults = deps
	return deps
end

local function facilityIds(config: any): { string }
	local ids: { string } = {}
	local seen: { [string]: boolean } = {}
	local facilities = if type(config) == "table" then config.Facilities else nil
	if type(facilities) == "table" and type(facilities.list) == "table" then
		for _, entry in facilities.list do
			if type(entry) == "table" and type(entry.id) == "string" and not seen[entry.id] then
				seen[entry.id] = true
				table.insert(ids, entry.id)
			end
		end
	end
	if #ids == 0 then
		for _, id in PlotSummary.DEFAULT_FACILITY_IDS do
			table.insert(ids, id)
		end
	end
	return ids
end

local function maxCows(config: any): number
	local layout = if type(config) == "table" then config.WorldLayout else nil
	if type(layout) == "table" and isFinite(layout.SUMMARY_MAX_COWS) then
		return clampInt(layout.SUMMARY_MAX_COWS, 0, 200, PlotSummary.DEFAULT_MAX_COWS)
	end
	return PlotSummary.DEFAULT_MAX_COWS
end

local function breedCoat(config: any, breedId: string): string?
	local breeds = if type(config) == "table" then config.Breeds else nil
	if type(breeds) ~= "table" or type(breeds.byId) ~= "table" then
		return nil
	end
	local breed = breeds.byId[breedId]
	if type(breed) == "table" and type(breed.coat) == "string" then
		return breed.coat
	end
	return nil
end

local function safeCall(fn: any, a: any, b: any): any
	if type(fn) ~= "function" then
		return nil
	end
	local ok, result = pcall(fn, a, b)
	if ok then
		return result
	end
	return nil
end

---------------------------------------------------------------------------------------------------------------
-- build
---------------------------------------------------------------------------------------------------------------

-- One summary cow from a state Cow. Nil when the entry is not a usable cow.
function PlotSummary.cowEntry(cow: any, config: any, deps: Deps?): SummaryCow?
	if type(cow) ~= "table" or type(cow.id) ~= "string" then
		return nil
	end
	local d = deps or defaultDeps()
	local stage = if type(cow.stage) == "string" and PlotSummary.STAGES[cow.stage] then cow.stage else "calf"
	local size: number
	local target = safeCall(d.targetWeight, cow, config)
	if isFinite(target) and target > 0 and isFinite(cow.weight) then
		size = math.clamp((cow.weight :: number) / (target :: number), 0, 1)
	else
		size = PlotSummary.STAGE_SIZE[stage] or 1
	end
	if stage == "finished" then
		size = math.max(size, 0.95)
	end
	local breedId = if type(cow.breedId) == "string" then cow.breedId else ""
	return {
		id = cow.id,
		breedId = breedId,
		coat = breedCoat(config, breedId),
		stars = clampInt(cow.stars, 1, 5, 1),
		stage = stage,
		size = round2(size),
		sex = if cow.sex == "M" then "M" else "F",
		finished = stage == "finished",
	}
end

-- The public summary of one player's ranch. Never mutates `state`.
function PlotSummary.build(state: any, config: any, deps: Deps?): Summary
	local d = deps or defaultDeps()
	local summary: Summary = {
		v = PlotSummary.VERSION,
		cowCount = 0,
		facilities = {},
		tiers = {},
		cows = {},
		repTier = 1,
		legacy = 0,
		vip = false,
		founder = false,
	}
	if type(state) ~= "table" then
		return summary
	end

	-- facilities
	for _, id in facilityIds(config) do
		local level = clampInt(safeCall(d.level, state, id), 0, PlotSummary.MAX_FACILITY_LEVEL, 0)
		summary.facilities[id] = level
		local tier = safeCall(d.visualTier, state, id)
		if tier == nil then
			tier = if level > 0 then 1 else 0
		end
		summary.tiers[id] = clampInt(tier, 0, 4, 0)
	end

	-- cows
	local herd = state.herd
	local cows = if type(herd) == "table" and type(herd.cows) == "table" then herd.cows else nil
	if cows then
		local listed: { any } = {}
		local total = 0
		for key, cow in cows do
			if type(key) ~= "string" or type(cow) ~= "table" then
				continue
			end
			total += 1
			if cow.lock == "processing" then
				continue -- on its way to the butchery: no longer at the ranch
			end
			if type(cow.id) ~= "string" then
				continue
			end
			table.insert(listed, cow)
		end
		summary.cowCount = total
		table.sort(listed, function(a: any, b: any): boolean
			local sa = clampInt(a.stars, 1, 5, 1)
			local sb = clampInt(b.stars, 1, 5, 1)
			if sa ~= sb then
				return sa > sb
			end
			return idLess(a.id, b.id)
		end)
		local limit = maxCows(config)
		for i = 1, math.min(limit, #listed) do
			local entry = PlotSummary.cowEntry(listed[i], config, d)
			if entry then
				table.insert(summary.cows, entry)
			end
		end
	end

	-- public badges
	local runStats = state.runStats
	if type(runStats) == "table" then
		summary.repTier = clampInt(runStats["rep.tier"], 1, 6, 1)
	end
	local stats = state.stats
	if type(stats) == "table" then
		summary.legacy = clampInt(stats["prestige.count"], 0, 1000000, 0)
	end
	local mon = state.monetization
	if type(mon) == "table" and type(mon.passes) == "table" then
		summary.vip = mon.passes.vip == true or (type(mon.passes.vip) == "table")
	end
	local unlocks = state.unlocks
	if type(unlocks) == "table" then
		summary.founder = unlocks["perm.founder"] == true
	end
	return summary
end

---------------------------------------------------------------------------------------------------------------
-- normalize (used by decode, and by clients that build summaries from other sources)
---------------------------------------------------------------------------------------------------------------

-- Returns a well-formed Summary from any decoded table; unknown fields are dropped, bad values defaulted.
function PlotSummary.normalize(raw: any): Summary?
	if type(raw) ~= "table" then
		return nil
	end
	local out: Summary = {
		v = clampInt(raw.v, 1, 1000, 1),
		cowCount = clampInt(raw.cowCount, 0, 100000, 0),
		facilities = {},
		tiers = {},
		cows = {},
		repTier = clampInt(raw.repTier, 1, 6, 1),
		legacy = clampInt(raw.legacy, 0, 1000000, 0),
		vip = raw.vip == true,
		founder = raw.founder == true,
	}
	if type(raw.facilities) == "table" then
		for id, level in raw.facilities do
			if type(id) == "string" then
				out.facilities[id] = clampInt(level, 0, PlotSummary.MAX_FACILITY_LEVEL, 0)
			end
		end
	end
	if type(raw.tiers) == "table" then
		for id, tier in raw.tiers do
			if type(id) == "string" then
				out.tiers[id] = clampInt(tier, 0, 4, 0)
			end
		end
	end
	if type(raw.cows) == "table" then
		local seen: { [string]: boolean } = {}
		for _, c in ipairs(raw.cows) do
			if type(c) ~= "table" or type(c.id) ~= "string" or seen[c.id] then
				continue
			end
			seen[c.id] = true
			local stage = if type(c.stage) == "string" and PlotSummary.STAGES[c.stage] then c.stage else "calf"
			local size = if isFinite(c.size) then math.clamp(c.size, 0, 1) else (PlotSummary.STAGE_SIZE[stage] or 1)
			table.insert(out.cows, {
				id = c.id,
				breedId = if type(c.breedId) == "string" then c.breedId else "",
				coat = if type(c.coat) == "string" then c.coat else nil,
				stars = clampInt(c.stars, 1, 5, 1),
				stage = stage,
				size = round2(size),
				sex = if c.sex == "M" then "M" else "F",
				finished = c.finished == true or stage == "finished",
			})
		end
	end
	if out.cowCount < #out.cows then
		out.cowCount = #out.cows
	end
	return out
end

---------------------------------------------------------------------------------------------------------------
-- JSON codec (deterministic: object keys sorted; integers without a fraction; NaN / inf -> null)
---------------------------------------------------------------------------------------------------------------

local ESCAPES: { [string]: string } = {
	['"'] = '\\"',
	["\\"] = "\\\\",
	["\b"] = "\\b",
	["\f"] = "\\f",
	["\n"] = "\\n",
	["\r"] = "\\r",
	["\t"] = "\\t",
}

local function encodeString(s: string): string
	local escaped = string.gsub(s, '[%c"\\]', function(ch: string): string
		local e = ESCAPES[ch]
		if e then
			return e
		end
		return string.format("\\u%04x", string.byte(ch))
	end)
	return '"' .. escaped .. '"'
end

local function encodeNumber(n: number): string
	if not isFinite(n) then
		return "null"
	end
	if n == math.floor(n) and math.abs(n) < 2 ^ 53 then
		return string.format("%d", n)
	end
	return string.format("%.6g", n)
end

local function isArray(t: { [any]: any }): boolean
	local n = 0
	for k in t do
		if type(k) ~= "number" then
			return false
		end
		n += 1
	end
	for i = 1, n do
		if t[i] == nil then
			return false
		end
	end
	return true
end

local function encodeValue(v: any, depth: number, out: { string })
	if depth > 32 then
		error("PlotSummary.encode: nesting too deep")
	end
	local t = type(v)
	if v == nil then
		table.insert(out, "null")
	elseif t == "boolean" then
		table.insert(out, if v then "true" else "false")
	elseif t == "number" then
		table.insert(out, encodeNumber(v))
	elseif t == "string" then
		table.insert(out, encodeString(v))
	elseif t == "table" then
		if isArray(v) then
			-- empty tables encode as [] (same as HttpService:JSONEncode)
			table.insert(out, "[")
			for i = 1, #v do
				if i > 1 then
					table.insert(out, ",")
				end
				encodeValue(v[i], depth + 1, out)
			end
			table.insert(out, "]")
		else
			local keys: { string } = {}
			for k in v do
				if type(k) ~= "string" then
					error("PlotSummary.encode: mixed or non-string keys")
				end
				table.insert(keys, k)
			end
			table.sort(keys)
			table.insert(out, "{")
			for i, k in keys do
				if i > 1 then
					table.insert(out, ",")
				end
				table.insert(out, encodeString(k))
				table.insert(out, ":")
				encodeValue(v[k], depth + 1, out)
			end
			table.insert(out, "}")
		end
	else
		error("PlotSummary.encode: unsupported type " .. t)
	end
end

-- Any plain JSON-compatible value -> JSON text. Throws on unsupported values.
function PlotSummary.encodeJson(value: any): string
	local out: { string } = {}
	encodeValue(value, 0, out)
	return table.concat(out)
end

-- Summary -> attribute string.
function PlotSummary.encode(summary: Summary): string
	return PlotSummary.encodeJson(summary)
end

type Parser = { s: string, i: number }

local parseValue: (p: Parser, depth: number) -> any

local function skipWs(p: Parser)
	local _, e = string.find(p.s, "^[ \t\r\n]*", p.i)
	p.i = (e :: number) + 1
end

local function parseError(p: Parser, what: string): never
	error(string.format("PlotSummary.decode: %s at %d", what, p.i))
end

local function parseString(p: Parser): string
	-- p.i points at the opening quote
	local s = p.s
	local i = p.i + 1
	local parts: { string } = {}
	while true do
		local ch = string.sub(s, i, i)
		if ch == "" then
			parseError(p, "unterminated string")
		elseif ch == '"' then
			break
		elseif ch == "\\" then
			local esc = string.sub(s, i + 1, i + 1)
			if esc == "u" then
				local hex = string.sub(s, i + 2, i + 5)
				if not string.match(hex, "^%x%x%x%x$") then
					parseError(p, "bad unicode escape")
				end
				local code = tonumber(hex, 16) :: number
				local nextI = i + 6
				-- surrogate pair
				if code >= 0xD800 and code <= 0xDBFF and string.sub(s, nextI, nextI + 1) == "\\u" then
					local hex2 = string.sub(s, nextI + 2, nextI + 5)
					local low = tonumber(hex2, 16)
					if low and low >= 0xDC00 and low <= 0xDFFF then
						code = 0x10000 + (code - 0xD800) * 0x400 + (low - 0xDC00)
						nextI += 6
					end
				end
				if code >= 0xD800 and code <= 0xDFFF then
					code = 0xFFFD
				end
				table.insert(parts, utf8.char(code))
				i = nextI
			else
				local map: { [string]: string } = {
					['"'] = '"',
					["\\"] = "\\",
					["/"] = "/",
					b = "\b",
					f = "\f",
					n = "\n",
					r = "\r",
					t = "\t",
				}
				local rep = map[esc]
				if rep == nil then
					parseError(p, "bad escape")
				end
				table.insert(parts, rep :: string)
				i += 2
			end
		else
			local j = string.find(s, '["\\]', i)
			if j == nil then
				parseError(p, "unterminated string")
			end
			table.insert(parts, string.sub(s, i, (j :: number) - 1))
			i = j :: number
		end
	end
	p.i = i + 1
	return table.concat(parts)
end

local function parseNumber(p: Parser): number
	local token = string.match(p.s, "^-?%d+%.?%d*[eE]?[-+]?%d*", p.i)
	if token == nil or token == "" or token == "-" then
		parseError(p, "bad number")
	end
	local n = tonumber(token)
	if n == nil then
		parseError(p, "bad number")
	end
	p.i += #(token :: string)
	return n :: number
end

parseValue = function(p: Parser, depth: number): any
	if depth > 32 then
		parseError(p, "nesting too deep")
	end
	skipWs(p)
	local ch = string.sub(p.s, p.i, p.i)
	if ch == "{" then
		p.i += 1
		local obj: { [string]: any } = {}
		skipWs(p)
		if string.sub(p.s, p.i, p.i) == "}" then
			p.i += 1
			return obj
		end
		while true do
			skipWs(p)
			if string.sub(p.s, p.i, p.i) ~= '"' then
				parseError(p, "expected key")
			end
			local key = parseString(p)
			skipWs(p)
			if string.sub(p.s, p.i, p.i) ~= ":" then
				parseError(p, "expected ':'")
			end
			p.i += 1
			obj[key] = parseValue(p, depth + 1)
			skipWs(p)
			local sep = string.sub(p.s, p.i, p.i)
			p.i += 1
			if sep == "}" then
				return obj
			elseif sep ~= "," then
				parseError(p, "expected ',' or '}'")
			end
		end
	elseif ch == "[" then
		p.i += 1
		local arr: { any } = {}
		skipWs(p)
		if string.sub(p.s, p.i, p.i) == "]" then
			p.i += 1
			return arr
		end
		local n = 0
		while true do
			n += 1
			arr[n] = parseValue(p, depth + 1)
			skipWs(p)
			local sep = string.sub(p.s, p.i, p.i)
			p.i += 1
			if sep == "]" then
				return arr
			elseif sep ~= "," then
				parseError(p, "expected ',' or ']'")
			end
		end
	elseif ch == '"' then
		return parseString(p)
	elseif ch == "t" and string.sub(p.s, p.i, p.i + 3) == "true" then
		p.i += 4
		return true
	elseif ch == "f" and string.sub(p.s, p.i, p.i + 4) == "false" then
		p.i += 5
		return false
	elseif ch == "n" and string.sub(p.s, p.i, p.i + 3) == "null" then
		p.i += 4
		return nil
	elseif ch == "-" or string.match(ch, "%d") then
		return parseNumber(p)
	end
	return parseError(p, "unexpected character")
end

-- JSON text -> value. Returns (true, value) or (false, message); never throws.
function PlotSummary.decodeJson(text: any): (boolean, any)
	if type(text) ~= "string" then
		return false, "not a string"
	end
	if #text > 1000000 then
		return false, "too long"
	end
	return pcall(function(): any
		local p: Parser = { s = text, i = 1 }
		local value = parseValue(p, 0)
		skipWs(p)
		if p.i <= #text then
			parseError(p, "trailing characters")
		end
		return value
	end)
end

-- Attribute string -> normalized Summary, or nil for an empty / malformed string. Never throws.
function PlotSummary.decode(text: any): Summary?
	if type(text) ~= "string" or text == "" then
		return nil
	end
	local ok, value = PlotSummary.decodeJson(text)
	if not ok then
		return nil
	end
	return PlotSummary.normalize(value)
end

-- One row of the town board "Ranches of the Valley": "<rank>. <name> · <tier> ranch · <n> head[ 🌸<legacy>]".
-- `tierNames[i]` is the name of reputation tier i (Config.ReputationTiers.list[i].name); tier is clamped into
-- that list and an empty list falls back to "Tier <n>". The word "ranch" after the tier name keeps the first
-- tier ("Unknown ranch") from reading as a missing value. Only plain characters and one plain emoji (U+1F338,
-- no variation selector) so every glyph renders on the real engine. Never throws.
function PlotSummary.boardRow(rank: any, name: any, tier: any, cows: any, legacy: any, tierNames: { string }?): string
	-- finite integer in [lo, hi] (NaN / non-numbers -> fallback) so %d never sees NaN or infinity
	local function int(x: any, lo: number, hi: number, fallback: number): number
		local v = tonumber(x)
		if v == nil or v ~= v then
			return fallback
		end
		return math.clamp(math.floor(v), lo, hi)
	end
	local r = int(rank, 1, 999, 1)
	local n = if type(name) == "string" and name ~= "" then name else "Rancher"
	local names = tierNames or {}
	local tierName: string
	if #names > 0 then
		tierName = names[int(tier, 1, #names, 1)]
	else
		tierName = "Tier " .. tostring(int(tier, 1, 99, 1))
	end
	local c = int(cows, 0, 1e9, 0)
	local l = int(legacy, 0, 1e9, 0)
	local legacyText = if l > 0 then string.format(" 🌸%d", l) else ""
	return string.format("%d. %s · %s ranch · %d head%s", r, n, tierName, c, legacyText)
end

return PlotSummary
