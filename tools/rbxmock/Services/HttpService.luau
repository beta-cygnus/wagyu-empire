--!nonstrict
-- HttpService: JSONEncode / JSONDecode (pure-Luau Json.luau), GenerateGUID (deterministic per world), UrlEncode,
-- and honest HTTP requests: disabled unless world.http.enabled (Mock.new opts.httpEnabled); when enabled, a
-- test supplies world.http.handler(request) -> { StatusCode, Body, Headers? }. Every call is recorded.
--   world.http = { enabled, handler, calls = { {method, url, realm, at} }, guids = number }
local Json = require("./Json")

return function(world, _Instance, D, _Enum)
	world._m3a = world._m3a or {}
	if world._m3a.HttpService then
		return
	end
	world._m3a.HttpService = true

	local lib = world.lib
	local sched = world.scheduler
	local opts = world.opts or {}

	local http = {
		enabled = opts.httpEnabled == true,
		handler = opts.httpHandler,
		latency = 0.1,
		calls = {},
		guids = 0,
	}
	world.http = http

	-- deterministic xorshift32 seeded from world.seed and jobId
	local function hashString(s: string): number
		local h = 2166136261
		for i = 1, #s do
			h = bit32.bxor(h, string.byte(s, i))
			h = (h * 16777619) % 4294967296
		end
		return h
	end
	local state = bit32.bxor(hashString(tostring(opts.jobId or "headless-1")), (tonumber(world.seed) or 1) * 2654435761 % 4294967296)
	if state == 0 then
		state = 0x9E3779B9
	end
	local function nextU32(): number
		local x = state
		x = bit32.bxor(x, bit32.lshift(x, 13))
		x = bit32.bxor(x, bit32.rshift(x, 17))
		x = bit32.bxor(x, bit32.lshift(x, 5))
		state = x
		return x
	end

	local function newGuid(): string
		http.guids = http.guids + 1
		local a, b, c, d = nextU32(), nextU32(), nextU32(), nextU32()
		b = bit32.bor(bit32.band(b, 0xFFFF0FFF), 0x00004000) -- version 4
		c = bit32.bor(bit32.band(c, 0x3FFFFFFF), 0x80000000) -- variant 10xx
		return string.format(
			"%08X-%04X-%04X-%04X-%04X%08X",
			a,
			bit32.rshift(b, 16),
			bit32.band(b, 0xFFFF),
			bit32.rshift(c, 16),
			bit32.band(c, 0xFFFF),
			d
		)
	end
	http.newGuid = newGuid

	local function pause(t)
		if t and t > 0 and sched:isManaged() then
			sched:wait(t)
		end
	end

	local function record(method, url)
		local c = { method = method, url = url, realm = sched:currentRealm(), at = sched:now() }
		table.insert(http.calls, c)
		return c
	end

	local function onLossy(where)
		return function(path, problem)
			table.insert(world.report.marshal, { where = where .. " " .. path, problem = problem })
		end
	end

	local function request(method, url, body, headers)
		local c = record(method, url)
		if type(url) ~= "string" then
			error("Argument 1 missing or nil", 0)
		end
		if sched:currentRealm() ~= "server" then
			error("Http requests can only be executed by game server", 0)
		end
		if not http.enabled then
			c.err = "disabled"
			error("Http requests are not enabled. Enable via game settings", 0)
		end
		pause(http.latency)
		if type(http.handler) ~= "function" then
			c.err = "no handler"
			error("HttpError: ConnectFail", 0)
		end
		local res = http.handler({ Url = url, Method = method, Body = body, Headers = headers or {} })
		if type(res) ~= "table" then
			res = { StatusCode = 200, Body = tostring(res or "") }
		end
		res.StatusCode = res.StatusCode or 200
		res.StatusMessage = res.StatusMessage or (res.StatusCode < 300 and "OK" or "Error")
		res.Success = res.StatusCode >= 200 and res.StatusCode < 300
		res.Headers = res.Headers or {}
		res.Body = res.Body or ""
		c.status = res.StatusCode
		return res
	end

	lib.registerMethods("HttpService", {
		JSONEncode = function(_self, value)
			return Json.encode(value, { onLossy = onLossy("HttpService:JSONEncode") })
		end,
		JSONDecode = function(_self, s)
			if type(s) ~= "string" then
				error("Argument 1 missing or nil", 0)
			end
			return Json.decode(s)
		end,
		GenerateGUID = function(_self, wrapInCurlyBraces)
			local g = newGuid()
			if wrapInCurlyBraces == false then
				return g
			end
			return "{" .. g .. "}"
		end,
		UrlEncode = function(_self, s)
			s = tostring(s)
			return (string.gsub(s, "[^%w%-_%.~]", function(ch)
				return string.format("%%%02X", string.byte(ch))
			end))
		end,
		GetAsync = function(_self, url, _noCache, headers)
			local res = request("GET", url, nil, headers)
			if not res.Success then
				error("HTTP " .. tostring(res.StatusCode) .. " (" .. tostring(res.StatusMessage) .. ")", 0)
			end
			return res.Body
		end,
		PostAsync = function(_self, url, data, _contentType, _compress, headers)
			local res = request("POST", url, data, headers)
			if not res.Success then
				error("HTTP " .. tostring(res.StatusCode) .. " (" .. tostring(res.StatusMessage) .. ")", 0)
			end
			return res.Body
		end,
		RequestAsync = function(_self, req)
			if type(req) ~= "table" or type(req.Url) ~= "string" then
				error("Argument 1 missing or nil", 0)
			end
			return request(req.Method or "GET", req.Url, req.Body, req.Headers)
		end,
		GetSecret = function(_self, key)
			record("GetSecret", tostring(key))
			error("Can't find secret with given key", 0)
		end,
	})
	lib.registerGetters("HttpService", {
		HttpEnabled = function()
			return http.enabled
		end,
	})
	lib.registerSetters("HttpService", {
		HttpEnabled = function(_self, v)
			http.enabled = v == true
		end,
	})
	local _ = D
end
