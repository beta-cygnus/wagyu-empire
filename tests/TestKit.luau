--!strict
-- Tiny BDD test kit (TECH_FRAME §5). Runtime-agnostic (Lune or Roblox): no requires, no I/O.
--
-- Spec file: return function(T: TestKit.T) T.describe("X", function() T.it("does y", function()
--   T.expect(v).toBe(x) end) end) end
-- Matchers: toBe toEqual toBeCloseTo(x, eps = 1e-6) toBeTruthy toBeFalsy toBeNil toBeGreaterThan
--   toBeGreaterThanOrEqual toBeLessThan toBeLessThanOrEqual toContain toThrow(substring?) plus extras
--   toBeType(typeName) toHaveLength(n) toMatch(luaPattern); negate with .never
-- Hooks: T.beforeEach / T.afterEach (apply to tests of the enclosing describe and its children).
-- TestKit.run(specFn) collects the tree first, then runs every test in declaration order, each in pcall.
local TestKit = {}

export type Expectation = any

export type T = {
	describe: (name: string, fn: () -> ()) -> (),
	it: (name: string, fn: () -> ()) -> (),
	beforeEach: (fn: () -> ()) -> (),
	afterEach: (fn: () -> ()) -> (),
	expect: (value: any) -> Expectation,
	fail: (message: string?) -> (),
}

export type Failure = { name: string, message: string }

export type Result = {
	passed: number,
	failed: number,
	total: number,
	failures: { Failure },
	broken: string?, -- the spec function itself threw while declaring tests
}

-- ------------------------------------------------------------------ value formatting

local function keyLess(a: any, b: any): boolean
	local ta, tb = type(a), type(b)
	if ta == tb and (ta == "number" or ta == "string") then
		return a < b
	end
	if ta ~= tb then
		return ta < tb
	end
	return tostring(a) < tostring(b)
end

local function fmt(v: any, depth: number): string
	local t = type(v)
	if t == "string" then
		return string.format("%q", v)
	elseif t ~= "table" then
		return tostring(v)
	end
	if depth >= 3 then
		return "{...}"
	end
	local keys = {}
	for k in v do
		table.insert(keys, k)
	end
	table.sort(keys, keyLess)
	local parts = {}
	local isArray = #keys == #v
	for i, k in keys do
		if i > 12 then
			table.insert(parts, string.format("... (%d more)", #keys - 12))
			break
		end
		if isArray then
			table.insert(parts, fmt(v[k], depth + 1))
		else
			local ks = if type(k) == "string" and string.match(k, "^[%a_][%w_]*$") then k else "[" .. fmt(k, depth + 1) .. "]"
			table.insert(parts, ks .. " = " .. fmt(v[k], depth + 1))
		end
	end
	return "{" .. table.concat(parts, ", ") .. "}"
end

function TestKit.format(v: any): string
	return fmt(v, 0)
end

-- ------------------------------------------------------------------ deep equality

local function deepEqual(a: any, b: any, depth: number): boolean
	if a == b then
		return true
	end
	local ta = type(a)
	if ta ~= type(b) then
		return false
	end
	if ta == "number" then
		return a ~= a and b ~= b
	end
	if ta ~= "table" or depth > 100 then
		return false
	end
	for k, v in a do
		if b[k] == nil or not deepEqual(v, b[k], depth + 1) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

-- First differing path between two values (for toEqual messages).
local function firstDiff(a: any, b: any, path: string, depth: number): string?
	if deepEqual(a, b, 0) then
		return nil
	end
	if type(a) ~= "table" or type(b) ~= "table" or depth > 20 then
		return string.format("%s: got %s, want %s", if path == "" then "(root)" else path, fmt(a, 1), fmt(b, 1))
	end
	local keys = {}
	local seen = {}
	for k in a do
		table.insert(keys, k)
		seen[k] = true
	end
	for k in b do
		if not seen[k] then
			table.insert(keys, k)
		end
	end
	table.sort(keys, keyLess)
	for _, k in keys do
		local d = firstDiff(a[k], b[k], path .. "/" .. tostring(k), depth + 1)
		if d then
			return d
		end
	end
	return nil
end

TestKit.deepEqual = function(a: any, b: any): boolean
	return deepEqual(a, b, 0)
end

-- ------------------------------------------------------------------ matchers

local function makeMatchers(actual: any, negate: boolean): any
	local m: any = {}
	local function check(pass: boolean, msg: string, negMsg: string)
		if negate then
			if pass then
				error(negMsg, 0)
			end
		elseif not pass then
			error(msg, 0)
		end
	end
	local a = fmt(actual, 0)
	local function num(x: any, what: string)
		if type(x) ~= "number" then
			error(string.format("%s expects numbers, got %s", what, fmt(x, 0)), 0)
		end
	end

	function m.toBe(x: any)
		local pass = actual == x or (type(actual) == "number" and type(x) == "number" and actual ~= actual and x ~= x)
		check(pass, string.format("expected %s to be %s", a, fmt(x, 0)), string.format("expected %s not to be %s", a, fmt(x, 0)))
	end
	function m.toEqual(x: any)
		local pass = deepEqual(actual, x, 0)
		local why = if pass then "" else (firstDiff(actual, x, "", 0) or "")
		check(pass, string.format("expected %s to deep-equal %s (%s)", a, fmt(x, 0), why), string.format("expected %s not to deep-equal %s", a, fmt(x, 0)))
	end
	function m.toBeCloseTo(x: number, eps: number?)
		num(actual, "toBeCloseTo")
		num(x, "toBeCloseTo")
		local e = eps or 1e-6
		local pass = math.abs(actual - x) <= e
		check(pass, string.format("expected %s to be within %s of %s", a, tostring(e), tostring(x)), string.format("expected %s not to be within %s of %s", a, tostring(e), tostring(x)))
	end
	function m.toBeTruthy()
		check(actual ~= nil and actual ~= false, string.format("expected %s to be truthy", a), string.format("expected %s to be falsy", a))
	end
	function m.toBeFalsy()
		check(actual == nil or actual == false, string.format("expected %s to be falsy", a), string.format("expected %s to be truthy", a))
	end
	function m.toBeNil()
		check(actual == nil, string.format("expected %s to be nil", a), "expected a non-nil value")
	end
	function m.toBeGreaterThan(x: number)
		num(actual, "toBeGreaterThan")
		num(x, "toBeGreaterThan")
		check(actual > x, string.format("expected %s > %s", a, tostring(x)), string.format("expected %s <= %s", a, tostring(x)))
	end
	function m.toBeGreaterThanOrEqual(x: number)
		num(actual, "toBeGreaterThanOrEqual")
		num(x, "toBeGreaterThanOrEqual")
		check(actual >= x, string.format("expected %s >= %s", a, tostring(x)), string.format("expected %s < %s", a, tostring(x)))
	end
	function m.toBeLessThan(x: number)
		num(actual, "toBeLessThan")
		num(x, "toBeLessThan")
		check(actual < x, string.format("expected %s < %s", a, tostring(x)), string.format("expected %s >= %s", a, tostring(x)))
	end
	function m.toBeLessThanOrEqual(x: number)
		num(actual, "toBeLessThanOrEqual")
		num(x, "toBeLessThanOrEqual")
		check(actual <= x, string.format("expected %s <= %s", a, tostring(x)), string.format("expected %s > %s", a, tostring(x)))
	end
	function m.toContain(x: any)
		local pass = false
		if type(actual) == "string" and type(x) == "string" then
			pass = string.find(actual, x, 1, true) ~= nil
		elseif type(actual) == "table" then
			for _, v in actual do
				if deepEqual(v, x, 0) then
					pass = true
					break
				end
			end
		else
			error("toContain expects a string or a table, got " .. a, 0)
		end
		check(pass, string.format("expected %s to contain %s", a, fmt(x, 0)), string.format("expected %s not to contain %s", a, fmt(x, 0)))
	end
	function m.toThrow(substring: string?)
		if type(actual) ~= "function" then
			error("toThrow expects a function, got " .. a, 0)
		end
		local ok, err = pcall(actual)
		local pass = not ok
		if pass and substring ~= nil then
			pass = string.find(tostring(err), substring, 1, true) ~= nil
		end
		local what = if substring then string.format(" containing %q", substring) else ""
		check(pass, string.format("expected function to throw%s%s", what, if ok then "" else " (threw: " .. tostring(err) .. ")"), string.format("expected function not to throw%s (threw: %s)", what, tostring(err)))
	end
	function m.toBeType(typeName: string)
		check(type(actual) == typeName, string.format("expected %s to be of type %s", a, typeName), string.format("expected %s not to be of type %s", a, typeName))
	end
	function m.toHaveLength(n: number)
		local len = if type(actual) == "table" or type(actual) == "string" then #actual else -1
		check(len == n, string.format("expected length %d, got %d (%s)", n, len, a), string.format("expected length not %d", n))
	end
	function m.toMatch(pattern: string)
		local pass = type(actual) == "string" and string.match(actual, pattern) ~= nil
		check(pass, string.format("expected %s to match %q", a, pattern), string.format("expected %s not to match %q", a, pattern))
	end
	return m
end

local function expect(actual: any): Expectation
	local m = makeMatchers(actual, false)
	m.never = makeMatchers(actual, true)
	return m
end

TestKit.expect = expect

-- ------------------------------------------------------------------ collection + run

type Suite = {
	name: string,
	parent: Suite?,
	before: { () -> () },
	after: { () -> () },
	items: { any },
}

local function fullName(suite: Suite?, leaf: string): string
	local parts = { leaf }
	local s = suite
	while s ~= nil do
		if s.name ~= "" then
			table.insert(parts, 1, s.name)
		end
		s = s.parent
	end
	return table.concat(parts, " > ")
end

local function chain(suite: Suite): { Suite }
	local list = {}
	local s: Suite? = suite
	while s ~= nil do
		table.insert(list, 1, s)
		s = s.parent
	end
	return list
end

function TestKit.run(specFn: (T) -> (), opts: { filter: string? }?): Result
	local result: Result = { passed = 0, failed = 0, total = 0, failures = {}, broken = nil }
	local root: Suite = { name = "", parent = nil, before = {}, after = {}, items = {} }
	local current = root
	local collecting = true

	local T: any = {}
	function T.describe(name: string, fn: () -> ())
		if not collecting then
			error("T.describe called inside a running test", 2)
		end
		local suite: Suite = { name = tostring(name), parent = current, before = {}, after = {}, items = {} }
		table.insert(current.items, { kind = "suite", suite = suite })
		local prev = current
		current = suite
		local ok, err = pcall(fn)
		current = prev
		if not ok then
			table.insert(current.items, { kind = "error", name = fullName(suite, "(describe body)"), message = tostring(err) })
		end
	end
	function T.it(name: string, fn: () -> ())
		if not collecting then
			error("T.it called inside a running test", 2)
		end
		table.insert(current.items, { kind = "test", name = tostring(name), fn = fn, suite = current })
	end
	function T.beforeEach(fn: () -> ())
		table.insert(current.before, fn)
	end
	function T.afterEach(fn: () -> ())
		table.insert(current.after, fn)
	end
	T.expect = expect
	function T.fail(message: string?)
		error(message or "failed", 0)
	end

	local ok, err = pcall(specFn, T :: T)
	collecting = false
	if not ok then
		result.broken = tostring(err)
		result.failed += 1
		result.total += 1
		table.insert(result.failures, { name = "(spec file)", message = tostring(err) })
	end

	local filter = if opts and opts.filter then string.lower(opts.filter) else nil

	local function runTest(item: any)
		local name = fullName(item.suite, item.name)
		if filter and not string.find(string.lower(name), filter, 1, true) then
			return
		end
		result.total += 1
		local suites = chain(item.suite)
		local message: string? = nil
		for _, s in suites do
			for _, hook in s.before do
				local hok, herr = pcall(hook)
				if not hok and message == nil then
					message = "beforeEach: " .. tostring(herr)
				end
			end
		end
		if message == nil then
			local tok, terr = pcall(item.fn)
			if not tok then
				message = tostring(terr)
			end
		end
		for i = #suites, 1, -1 do
			for _, hook in suites[i].after do
				local aok, aerr = pcall(hook)
				if not aok and message == nil then
					message = "afterEach: " .. tostring(aerr)
				end
			end
		end
		if message == nil then
			result.passed += 1
		else
			result.failed += 1
			table.insert(result.failures, { name = name, message = message })
		end
	end

	local function walk(suite: Suite)
		for _, item in suite.items do
			if item.kind == "suite" then
				walk(item.suite)
			elseif item.kind == "test" then
				runTest(item)
			else
				result.total += 1
				result.failed += 1
				table.insert(result.failures, { name = item.name, message = item.message })
			end
		end
	end
	walk(root)
	return result
end

return TestKit
