--!nonstrict
-- Json.luau (Roblox JSONEncode / JSONDecode semantics) and HttpService.
local Json = require("../Services/Json")
local Install = require("../Services/InstallPlatform")

local function W(t, opts)
	local w = t.world(opts)
	Install(w, w.lib, w.D, w.Enum)
	return w
end

return function(t)
	t.test("arrays versus objects as Roblox decides them", function()
		t.eq(Json.encode({}), "[]")
		t.eq(Json.encode({ 1, 2, 3 }), "[1,2,3]")
		t.eq(Json.encode({ b = 2, a = 1 }), '{"a":1,"b":2}')
		t.eq(Json.encode({ { x = true }, {} }), '[{"x":true},[]]')
		local lossy = {}
		local function rec(path, problem)
			table.insert(lossy, path .. ": " .. problem)
		end
		t.eq(Json.encode({ 1, 2, x = 3 }, { onLossy = rec }), "[1,2]")
		t.eq(#lossy, 1)
		t.eq(Json.encode({ [1] = "a", [3] = "c" }, { onLossy = rec }), '["a"]')
		t.eq(Json.encode({ [5] = "a", [10] = "b" }, { onLossy = rec }), '{"10":"b","5":"a"}')
		t.ok(#lossy >= 4, "lossy conversions reported")
		-- numeric keys come back as strings
		t.eq(Json.decode(Json.encode({ [7] = true })), { ["7"] = true })
		-- metatables are ignored
		t.eq(Json.encode(setmetatable({ a = 1 }, { __index = function() return 5 end })), '{"a":1}')
	end)

	t.test("numbers: integers, floats, NaN and infinity", function()
		t.eq(Json.encode(1), "1")
		t.eq(Json.encode(-42), "-42")
		t.eq(Json.encode(1.5), "1.5")
		t.eq(Json.encode(0.1), "0.1")
		t.eq(Json.encode(123456789012), "123456789012")
		for _, n in ipairs({ 1 / 3, 1e300, -2.5e-8, 2 ^ 60, 12345.678 }) do
			t.eq(Json.decode(Json.encode(n)), n, "round trip " .. tostring(n))
		end
		t.eq(Json.encode(math.huge), "inf")
		t.eq(Json.encode(-math.huge), "-inf")
		t.eq(Json.encode(0 / 0), "nan")
		t.eq(Json.decode("inf"), math.huge)
		t.eq(Json.decode("[-inf]"), { -math.huge })
		local n = Json.decode("nan")
		t.ok(n ~= n, "nan decodes to NaN")
		t.eq(Json.decode("-12.5e2"), -1250)
		t.eq(Json.decode("  7  "), 7)
	end)

	t.test("string escapes and unicode", function()
		t.eq(Json.encode('a"b\\c\n\t\1/'), '"a\\"b\\\\c\\n\\t\\u0001/"')
		t.eq(Json.encode("caf\195\169"), '"caf\195\169"')
		t.eq(Json.decode('"caf\\u00e9"'), "caf\195\169")
		t.eq(Json.decode('"\\ud83d\\udc04"'), "\240\159\144\132")
		t.eq(Json.decode('"\\u20ac \\/ \\b\\f\\r"'), "\226\130\172 / \b\f\r")
		t.eq(Json.decode(Json.encode("\0\31\127")), "\0\31\127")
	end)

	t.test("decode structures, nulls and errors", function()
		local v = Json.decode('{"a":[1,null,3],"b":{"c":true,"e":[]},"d":null}')
		t.eq(v.a[1], 1)
		t.eq(v.a[2], nil)
		t.eq(v.a[3], 3)
		t.eq(v.b, { c = true, e = {} })
		t.eq(v.d, nil)
		t.eq(Json.decode("[]"), {})
		t.eq(Json.decode("{}"), {})
		t.eq(Json.decode('{"k":1,"k":2}').k, 2)
		for _, bad in ipairs({ "{", "[1,]", '{"a" 1}', "tru", '"abc', "[1] x", "", "{'a':1}", '"\\q"' }) do
			t.throws(function()
				Json.decode(bad)
			end, "Can't parse JSON")
		end
	end)

	t.test("unsupported values: strict errors, lenient null; cycles error", function()
		local lossy = 0
		t.eq(Json.encode({ f = print, n = 1 }, { onLossy = function() lossy += 1 end }), '{"f":null,"n":1}')
		t.eq(lossy, 1)
		t.throws(function()
			Json.encode({ f = print }, { strict = true })
		end, "Can't convert to JSON")
		local c = {}
		c.self = c
		t.throws(function()
			Json.encode(c)
		end, "cyclic")
	end)

	t.test("HttpService JSONEncode / JSONDecode and lossy reports", function()
		local w = W(t)
		local Http = w.game:GetService("HttpService")
		t.eq(Http:JSONEncode({ a = { 1, 2 }, b = "x" }), '{"a":[1,2],"b":"x"}')
		t.eq(Http:JSONDecode('{"a":[1,2]}'), { a = { 1, 2 } })
		t.throws(function()
			Http:JSONDecode("{bad")
		end, "Can't parse JSON")
		Http:JSONEncode({ [3] = "x" })
		t.ok(#w.report.marshal >= 1, "lossy JSONEncode recorded in report.marshal")
		t.ok(string.find(w.report.marshal[1].where, "JSONEncode", 1, true) ~= nil)
	end)

	t.test("GenerateGUID is well-formed and deterministic per world", function()
		local a, b, c = W(t, { seed = 7 }), W(t, { seed = 7 }), W(t, { seed = 8 })
		local ha, hb, hc = a.game:GetService("HttpService"), b.game:GetService("HttpService"), c.game:GetService("HttpService")
		local g1 = ha:GenerateGUID()
		t.ok(string.match(g1, "^{%x%x%x%x%x%x%x%x%-%x%x%x%x%-4%x%x%x%-[89AB]%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x}$") ~= nil, g1)
		t.eq(string.upper(g1), g1)
		t.eq(hb:GenerateGUID(), g1)
		t.ok(hc:GenerateGUID() ~= g1, "different seed, different GUIDs")
		local g2 = ha:GenerateGUID(false)
		t.ok(string.match(g2, "^%x+%-") ~= nil and g2 ~= string.sub(g1, 2, -2), g2)
		t.eq(a.http.guids, 2)
	end)

	t.test("HTTP requests are disabled unless enabled; UrlEncode", function()
		local w = W(t)
		local Http = w.game:GetService("HttpService")
		t.throws(function()
			Http:GetAsync("https://example.invalid/")
		end, "Http requests are not enabled")
		w.http.enabled = true
		w.http.handler = function(req)
			return { StatusCode = 200, Body = "pong:" .. req.Method }
		end
		t.eq(Http:GetAsync("https://example.invalid/"), "pong:GET")
		t.eq(Http:RequestAsync({ Url = "https://example.invalid/", Method = "POST" }).Body, "pong:POST")
		t.eq(#w.http.calls, 3)
		t.eq(Http:UrlEncode("a b&c/é"), "a%20b%26c%2F%C3%A9")
	end)
end
