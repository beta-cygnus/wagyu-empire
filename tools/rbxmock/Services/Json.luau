--!nonstrict
-- Pure-Luau JSON with Roblox HttpService semantics (JSONEncode / JSONDecode). Used by HttpService and as the
-- serialiser of DataStore / MemoryStore / MessagingService values (deep copies in and out).
-- This module returns a table (not a service installer), so Mock.new's Services/ auto-loader skips it.
--
-- Encoding rules (as Roblox decides them):
--   * empty table -> []                       * t[1] ~= nil -> array of t[1..n] (n = first nil border);
--     any other key of such a table is dropped (reported as lossy)
--   * otherwise a dictionary; number keys are stringified (lossy: they read back as strings), keys of other
--     types are dropped (lossy). Keys are emitted sorted (Roblox order is unspecified; sorted = deterministic).
--   * metatables are ignored (raw contents are encoded)
--   * functions, threads, userdata, Instances and Roblox datatypes are not JSON: `strict` -> error,
--     otherwise null + lossy report
--   * NaN / inf encode as the bare tokens nan / inf / -inf (what Roblox emits as far as we know; see openIssues)
--   * strings: " \ and control characters escaped (\b \f \n \r \t, others \u00XX); bytes >= 0x80 pass through
-- Decoding: full JSON incl. \uXXXX with surrogate pairs (-> UTF-8), null array items leave holes, null object
-- members are absent, top-level scalars allowed; also accepts nan / inf / -inf / NaN / Infinity / -Infinity.
local Json = {}

Json.ENCODE_ERROR = "Can't convert to JSON"
Json.DECODE_ERROR = "Can't parse JSON"

-- typeof-like name without needing DataTypes: __type of the metatable wins.
local function typeName(v): string
	local t = type(v)
	if t == "table" or t == "userdata" then
		local ok, mt = pcall(getmetatable, v)
		if ok and type(mt) == "table" then
			local tt = rawget(mt, "__type")
			if type(tt) == "string" then
				return tt
			end
		end
	end
	return t
end
Json.typeName = typeName

local function isPlainTable(v): boolean
	return type(v) == "table" and typeName(v) == "table"
end
Json.isPlainTable = isPlainTable

---------------------------------------------------------------- encode
local ESC = {
	['"'] = '\\"',
	["\\"] = "\\\\",
	["\b"] = "\\b",
	["\f"] = "\\f",
	["\n"] = "\\n",
	["\r"] = "\\r",
	["\t"] = "\\t",
}

local function encodeString(s: string): string
	local body = string.gsub(s, '[%c"\\]', function(c)
		local e = ESC[c]
		if e then
			return e
		end
		local b = string.byte(c)
		if b == 127 then
			return c
		end
		return string.format("\\u%04x", b)
	end)
	return '"' .. body .. '"'
end
Json.encodeString = encodeString

local function encodeNumber(n: number): string
	if n ~= n then
		return "nan"
	elseif n == math.huge then
		return "inf"
	elseif n == -math.huge then
		return "-inf"
	end
	if n == math.floor(n) and math.abs(n) < 2 ^ 53 then
		return string.format("%d", n)
	end
	for p = 14, 17 do
		local s = string.format("%." .. tostring(p) .. "g", n)
		if tonumber(s) == n then
			return s
		end
	end
	return string.format("%.17g", n)
end
Json.encodeNumber = encodeNumber

local function keyPath(path: string, k): string
	if type(k) == "number" then
		return path .. "[" .. tostring(k) .. "]"
	end
	return path .. "." .. tostring(k)
end

local encodeValue

local function lossy(ctx, path, problem)
	if ctx.onLossy then
		ctx.onLossy(path, problem)
	end
end

local function unsupported(ctx, out, path, tn)
	if ctx.strict then
		if ctx.unsupportedError then
			error(ctx.unsupportedError(tn, path), 0)
		end
		error(Json.ENCODE_ERROR .. ": " .. tn .. " at " .. path, 0)
	end
	lossy(ctx, path, tn .. " is not JSON-serialisable; encoded as null")
	table.insert(out, "null")
end

encodeValue = function(v, out, ctx, path)
	local t = type(v)
	if v == nil then
		table.insert(out, "null")
	elseif t == "boolean" then
		table.insert(out, v and "true" or "false")
	elseif t == "number" then
		if v ~= v or v == math.huge or v == -math.huge then
			lossy(ctx, path, "non-finite number " .. tostring(v) .. " (encoded as a bare token)")
		end
		table.insert(out, encodeNumber(v))
	elseif t == "string" then
		if ctx.checkString then
			ctx.checkString(v, path)
		end
		table.insert(out, encodeString(v))
	elseif t == "table" and isPlainTable(v) then
		local seen = ctx.seen
		if seen[v] then
			if ctx.cycleError then
				error(ctx.cycleError(path), 0)
			end
			error(Json.ENCODE_ERROR .. ": tables cannot be cyclic (" .. path .. ")", 0)
		end
		seen[v] = true
		if next(v) == nil then
			table.insert(out, "[]")
		elseif rawget(v, 1) ~= nil then
			local n = 0
			while rawget(v, n + 1) ~= nil do
				n = n + 1
			end
			local total = 0
			for _ in next, v do
				total = total + 1
			end
			if total > n then
				lossy(ctx, path, "mixed or sparse table: " .. tostring(total - n) .. " key(s) beyond the array part dropped")
			end
			table.insert(out, "[")
			for i = 1, n do
				if i > 1 then
					table.insert(out, ",")
				end
				encodeValue(rawget(v, i), out, ctx, path .. "[" .. tostring(i) .. "]")
			end
			table.insert(out, "]")
		else
			local keys = {}
			local map = {}
			for k, val in next, v do
				local tk = type(k)
				if tk == "string" then
					if map[k] == nil then
						table.insert(keys, k)
					end
					map[k] = { val = val, path = keyPath(path, k) }
				elseif tk == "number" then
					local sk = encodeNumber(k)
					lossy(ctx, keyPath(path, k), "number key " .. sk .. " stored as string key \"" .. sk .. "\"")
					if map[sk] == nil then
						table.insert(keys, sk)
					end
					map[sk] = { val = val, path = keyPath(path, k) }
				else
					lossy(ctx, path, "key of type " .. typeName(k) .. " dropped")
				end
			end
			table.sort(keys)
			table.insert(out, "{")
			for i, k in ipairs(keys) do
				if i > 1 then
					table.insert(out, ",")
				end
				table.insert(out, encodeString(k))
				table.insert(out, ":")
				encodeValue(map[k].val, out, ctx, map[k].path)
			end
			table.insert(out, "}")
		end
		seen[v] = nil
	else
		unsupported(ctx, out, path, typeName(v))
	end
end

-- opts: { strict: boolean?, onLossy: ((path, problem) -> ())?, unsupportedError: ((typeName, path) -> string)?,
--         cycleError: ((path) -> string)?, checkString: ((s, path) -> ())? }
function Json.encode(value, opts): string
	local ctx = {
		strict = opts and opts.strict or false,
		onLossy = opts and opts.onLossy,
		unsupportedError = opts and opts.unsupportedError,
		cycleError = opts and opts.cycleError,
		checkString = opts and opts.checkString,
		seen = {},
	}
	local out = {}
	encodeValue(value, out, ctx, "value")
	return table.concat(out)
end

---------------------------------------------------------------- decode
local function decodeError(src, pos, what)
	error(Json.DECODE_ERROR .. " (" .. what .. " at byte " .. tostring(pos) .. ")", 0)
end

local function skipWs(src, pos)
	local _, e = string.find(src, "^[ \t\r\n]*", pos)
	return e + 1
end

local function utf8Encode(cp: number): string
	if cp < 0x80 then
		return string.char(cp)
	elseif cp < 0x800 then
		return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
	elseif cp < 0x10000 then
		return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
	end
	return string.char(
		0xF0 + math.floor(cp / 0x40000),
		0x80 + math.floor(cp / 0x1000) % 0x40,
		0x80 + math.floor(cp / 0x40) % 0x40,
		0x80 + cp % 0x40
	)
end
Json.utf8Encode = utf8Encode

local SIMPLE_ESC = { [34] = '"', [92] = "\\", [47] = "/", [98] = "\b", [102] = "\f", [110] = "\n", [114] = "\r", [116] = "\t" }

local function decodeString(src, pos)
	-- src[pos] == '"'
	local parts = {}
	local i = pos + 1
	while true do
		local s, e = string.find(src, '^[^"\\%c]+', i)
		if s then
			table.insert(parts, string.sub(src, s, e))
			i = e + 1
		end
		local b = string.byte(src, i)
		if b == nil then
			decodeError(src, i, "unterminated string")
		elseif b == 34 then
			return table.concat(parts), i + 1
		elseif b == 92 then
			local c = string.byte(src, i + 1)
			if c == 117 then
				local hex = string.sub(src, i + 2, i + 5)
				if not string.match(hex, "^%x%x%x%x$") then
					decodeError(src, i, "bad \\u escape")
				end
				local cp = tonumber(hex, 16)
				i = i + 6
				if cp >= 0xD800 and cp <= 0xDBFF then
					local hex2 = string.match(src, "^\\u(%x%x%x%x)", i)
					local lo = hex2 and tonumber(hex2, 16)
					if lo and lo >= 0xDC00 and lo <= 0xDFFF then
						cp = 0x10000 + (cp - 0xD800) * 0x400 + (lo - 0xDC00)
						i = i + 6
					else
						cp = 0xFFFD
					end
				elseif cp >= 0xDC00 and cp <= 0xDFFF then
					cp = 0xFFFD
				end
				table.insert(parts, utf8Encode(cp))
			else
				local r = c and SIMPLE_ESC[c]
				if r == nil then
					decodeError(src, i, "bad escape")
				end
				table.insert(parts, r)
				i = i + 2
			end
		elseif b < 32 then
			decodeError(src, i, "control character in string")
		else
			-- byte 127 (matched by %c) is allowed raw
			table.insert(parts, string.char(b))
			i = i + 1
		end
	end
end

local decodeValue

local LITERALS = {
	{ "true", true },
	{ "false", false },
	{ "null", nil },
	{ "-Infinity", -math.huge },
	{ "Infinity", math.huge },
	{ "-inf", -math.huge },
	{ "inf", math.huge },
	{ "NaN", 0 / 0 },
	{ "nan", 0 / 0 },
	{ "-nan", 0 / 0 },
}

local function decodeNumber(src, pos)
	local s, e = string.find(src, "^-?%d+", pos)
	if not s then
		return nil
	end
	local _, e2 = string.find(src, "^%.%d+", e + 1)
	if e2 then
		e = e2
	end
	local _, e3 = string.find(src, "^[eE][-+]?%d+", e + 1)
	if e3 then
		e = e3
	end
	local n = tonumber(string.sub(src, s, e))
	if n == nil then
		decodeError(src, pos, "bad number")
	end
	return n, e + 1
end

decodeValue = function(src, pos, depth)
	if depth > 512 then
		decodeError(src, pos, "nesting too deep")
	end
	pos = skipWs(src, pos)
	local b = string.byte(src, pos)
	if b == nil then
		decodeError(src, pos, "unexpected end")
	elseif b == 123 then -- {
		local obj = {}
		pos = skipWs(src, pos + 1)
		if string.byte(src, pos) == 125 then
			return obj, pos + 1
		end
		while true do
			pos = skipWs(src, pos)
			if string.byte(src, pos) ~= 34 then
				decodeError(src, pos, "object key expected")
			end
			local k
			k, pos = decodeString(src, pos)
			pos = skipWs(src, pos)
			if string.byte(src, pos) ~= 58 then
				decodeError(src, pos, "':' expected")
			end
			local v
			v, pos = decodeValue(src, pos + 1, depth + 1)
			obj[k] = v
			pos = skipWs(src, pos)
			local c = string.byte(src, pos)
			if c == 44 then
				pos = pos + 1
			elseif c == 125 then
				return obj, pos + 1
			else
				decodeError(src, pos, "',' or '}' expected")
			end
		end
	elseif b == 91 then -- [
		local arr = {}
		pos = skipWs(src, pos + 1)
		if string.byte(src, pos) == 93 then
			return arr, pos + 1
		end
		local i = 0
		while true do
			local v
			v, pos = decodeValue(src, pos, depth + 1)
			i = i + 1
			if v ~= nil then
				arr[i] = v
			end
			pos = skipWs(src, pos)
			local c = string.byte(src, pos)
			if c == 44 then
				pos = pos + 1
			elseif c == 93 then
				return arr, pos + 1
			else
				decodeError(src, pos, "',' or ']' expected")
			end
		end
	elseif b == 34 then
		return decodeString(src, pos)
	end
	local n, np = decodeNumber(src, pos)
	if n ~= nil then
		-- "-inf" / "-nan" / "-Infinity" start with '-' but are not numbers
		return n, np
	end
	for _, lit in ipairs(LITERALS) do
		local word = lit[1]
		if string.sub(src, pos, pos + #word - 1) == word then
			local after = string.byte(src, pos + #word)
			if after == nil or not string.match(string.char(after), "[%w_]") then
				return lit[2], pos + #word
			end
		end
	end
	decodeError(src, pos, "unexpected character")
	return nil, pos
end

function Json.decode(src: string)
	if type(src) ~= "string" then
		error(Json.DECODE_ERROR .. " (string expected, got " .. typeName(src) .. ")", 0)
	end
	local v, pos = decodeValue(src, 1, 0)
	pos = skipWs(src, pos)
	if pos <= #src then
		decodeError(src, pos, "trailing characters")
	end
	return v
end

-- Deep copy through JSON (non-strict): what a value looks like after a round trip through Roblox.
function Json.roundTrip(v, onLossy)
	return Json.decode(Json.encode(v, { onLossy = onLossy }))
end

return Json
