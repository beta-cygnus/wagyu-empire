--!nonstrict
-- unit (ST): the project's product unit specs (tests/specs/*.spec.luau) on the real Roblox Luau VM.
-- The test place mirrors the repository under ServerStorage.Repo ({ src = { shared, client, server }, tests }),
-- so the specs' relative string requires ("../TestKit", "../../src/shared/...") resolve unchanged.
-- This replaces the Lune-only parts of tests/run.luau (file discovery, process arguments): the spec modules are
-- the ModuleScripts named "<Name>.spec" under Repo.tests.specs. Tests are collected and run exactly like
-- tests/TestKit.luau's TestKit.run (same declaration order, hooks, failure messages and counting), except that
-- this copy yields between tests so no script timeout fires on the real engine.
-- Run: node tools/studio/run.mjs --suite unit --mode run [--args '{"rt":true,"only":"Sim,Wallet","slow":5}']
--   rt    = also run RT_* specs (skipped by default)
--   only  = comma/space separated spec names (run.luau rule: exact name wins, otherwise case-insensitive substring)
--   slow  = seconds after which a single test counts as too long (default 5)
-- Only ever runs when the framework calls run(ctx) (a test session); requiring it has no side effects.

local unit = { timeout = 330 }

local function keyOf(name: string): string
	return string.lower(name)
end

-- run.luau's selection rule
local function selectNames(names: { string }, filters: { string }): { string }
	if #filters == 0 then
		return names
	end
	local picked = {}
	for _, f in filters do
		local exact = false
		for _, n in names do
			if keyOf(n) == f then
				picked[n] = true
				exact = true
			end
		end
		if not exact then
			for _, n in names do
				if string.find(keyOf(n), f, 1, true) then
					picked[n] = true
				end
			end
		end
	end
	local out = {}
	for _, n in names do
		if picked[n] then
			table.insert(out, n)
		end
	end
	return out
end

local function fullName(suite, leaf: string): string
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

local function chain(suite)
	local list = {}
	local s = suite
	while s ~= nil do
		table.insert(list, 1, s)
		s = s.parent
	end
	return list
end

-- A copy of TestKit.run that yields between tests (whenever >= 25 ms of work ran since the last yield) and
-- times every test. Returns the TestKit result plus { times = { {name, seconds} }, cpu = seconds in tests }.
local function runSpec(TestKit, specFn)
	local result = { passed = 0, failed = 0, total = 0, failures = {}, broken = nil, times = {}, cpu = 0 }
	local root = { name = "", parent = nil, before = {}, after = {}, items = {} }
	local current = root
	local collecting = true

	local T: any = {}
	function T.describe(name: string, fn: () -> ())
		if not collecting then
			error("T.describe called inside a running test", 2)
		end
		local suite = { name = tostring(name), parent = current, before = {}, after = {}, items = {} }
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
	T.expect = TestKit.expect
	function T.fail(message: string?)
		error(message or "failed", 0)
	end

	local c0 = os.clock()
	local ok, err = pcall(specFn, T)
	result.cpu += os.clock() - c0
	collecting = false
	if not ok then
		result.broken = tostring(err)
		result.failed += 1
		result.total += 1
		table.insert(result.failures, { name = "(spec file)", message = tostring(err) })
	end

	local lastYield = os.clock()
	local function between()
		if os.clock() - lastYield >= 0.025 then
			task.wait()
			lastYield = os.clock()
		end
	end

	local function runTest(item)
		local name = fullName(item.suite, item.name)
		result.total += 1
		local t0 = os.clock()
		local suites = chain(item.suite)
		local message = nil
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
		local dt = os.clock() - t0
		result.cpu += dt
		table.insert(result.times, { name, dt })
		if message == nil then
			result.passed += 1
		else
			result.failed += 1
			table.insert(result.failures, { name = name, message = message })
		end
		between()
	end

	local function walk(suite)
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

local function oneLine(s: any): string
	return (string.gsub(tostring(s), "[\r\n]+", " | "))
end

-- Probes of require-by-string in the mirror (compared with the file layout the specs were written for).
local function requireProbes(ctx, repo)
	local tests = repo:FindFirstChild("tests")
	local specs = tests and tests:FindFirstChild("specs")
	local shared = repo:FindFirstChild("src") and repo.src:FindFirstChild("shared")
	-- the instance a spec's "../TestKit" names is the one required here by instance: same cached table?
	local okKit, kitByInstance = pcall(require, tests:FindFirstChild("TestKit"))
	ctx.check("require: Repo.tests.TestKit loads by instance", okKit and type(kitByInstance) == "table", tostring(kitByInstance))
	-- Helpers.luau requires "../src/shared/Core/Util"; the specs require "../../src/shared/Core/Util": one module
	local helpers = tests:FindFirstChild("Helpers")
	local core = shared and shared:FindFirstChild("Core")
	local util = core and core:FindFirstChild("Util")
	if helpers and util then
		local okH, H = pcall(require, helpers)
		local okU, U = pcall(require, util)
		ctx.check("require: Helpers loads (its string requires resolve from Repo.tests)", okH, tostring(H))
		ctx.check("require: Core/Util loads by instance", okU, tostring(U))
	end
	-- a dotted module name ("Sim.spec") is one path segment for require-by-string: specs never use it, but
	-- record the instance names the build produced for the spec files
	local dotted = 0
	if specs then
		for _, m in specs:GetChildren() do
			if m:IsA("ModuleScript") and string.find(m.Name, "%.spec$") then
				dotted += 1
			end
		end
	end
	ctx.metric("specModules", dotted)
end

-- args.conformance: the luau-node conformance cases (prepared by tests/studio/unit-conformance.mjs into
-- Repo.conformance) on the real VM; each case's printed output is compared with its .expected text.
-- Differences are runtime facts, not game results: they are printed ("UNIT CONF ...") and noted, never failed.
local function runConformance(ctx, repo)
	local conf = repo:FindFirstChild("conformance")
	local casesFolder = conf and conf:FindFirstChild("cases")
	local expectedModule = conf and conf:FindFirstChild("Expected")
	if casesFolder == nil or expectedModule == nil then
		ctx.note("conformance requested but Repo.conformance is missing (build with --project build/unit-conformance/unit.project.json)")
		return
	end
	local okE, expected = pcall(require, expectedModule)
	if not okE or type(expected) ~= "table" then
		ctx.note("conformance: Expected module failed: " .. tostring(expected))
		return
	end
	local names = {}
	for name in expected do
		if name ~= "__skipped" then
			table.insert(names, name)
		end
	end
	table.sort(names)
	local same, diff, missing = 0, 0, 0
	local diffNames = {}
	local c0 = os.clock()
	for _, name in names do
		task.wait()
		local m = casesFolder:FindFirstChild(name)
		if m == nil then
			missing += 1
			print("UNIT CONF MISSING " .. name)
			continue
		end
		local lines = {}
		local function capture(...)
			local n = select("#", ...)
			local parts = table.create(n)
			for i = 1, n do
				parts[i] = tostring((select(i, ...)))
			end
			table.insert(lines, table.concat(parts, "\t"))
		end
		local t0 = os.clock()
		local okR, fn = pcall(require, m)
		local okRun, err = false, nil
		if okR and type(fn) == "function" then
			okRun, err = pcall(fn, capture)
		else
			err = "load: " .. tostring(fn)
		end
		local dt = os.clock() - t0
		local got = if #lines > 0 then table.concat(lines, "\n") .. "\n" else ""
		local want = expected[name]
		if got == want then
			same += 1
		else
			diff += 1
			table.insert(diffNames, name)
			-- first differing line
			local gl = string.split(got, "\n")
			local wl = string.split(want, "\n")
			local at = 1
			while at <= math.max(#gl, #wl) and gl[at] == wl[at] do
				at += 1
			end
			print(string.format("UNIT CONF DIFF %s line %d: got %s | want %s%s", name, at, string.format("%q", gl[at] or "<end>"),
				string.format("%q", wl[at] or "<end>"), if okRun then "" else " | error: " .. oneLine(err)))
		end
		if not okRun and got == want then
			print(string.format("UNIT CONF ERROR-BUT-SAME %s: %s", name, oneLine(err)))
		end
		if dt > 2 then
			print(string.format("UNIT CONF SLOW %s %.2f s", name, dt))
		end
	end
	local skipped = expected.__skipped or {}
	print(string.format("UNIT CONF RESULT same=%d diff=%d missing=%d skipped=%d seconds=%.2f", same, diff, missing, #skipped, os.clock() - c0))
	ctx.metric("confSame", same)
	ctx.metric("confDiff", diff)
	ctx.metric("confMissing", missing)
	ctx.note(string.format("conformance on the real VM: %d same, %d differ, %d missing, %d not carried: %s", same, diff, missing, #skipped,
		table.concat(diffNames, " ")))
end

function unit.run(ctx)
	local args = ctx.args or {}
	if args.conformance then
		runConformance(ctx, ctx.repo)
		if args.specs == false then
			return
		end
	end
	local wallStart = os.clock()
	local repo = ctx.repo
	if not ctx.check("ServerStorage.Repo mirror present", repo ~= nil, "no ServerStorage.Repo in the test place") then
		return
	end
	local tests = repo:FindFirstChild("tests")
	local specs = tests and tests:FindFirstChild("specs")
	local kitModule = tests and tests:FindFirstChild("TestKit")
	if not ctx.check("Repo.tests.specs and Repo.tests.TestKit present", specs ~= nil and kitModule ~= nil, "mirror incomplete") then
		return
	end
	local okKit, TestKit = pcall(require, kitModule)
	if not ctx.check("TestKit loads", okKit and type(TestKit) == "table" and type(TestKit.expect) == "function", tostring(TestKit)) then
		return
	end
	requireProbes(ctx, repo)

	-- discovery: ModuleScripts "<Name>.spec"; RT_* only with args.rt
	local names, byName = {}, {}
	local skippedRt = 0
	for _, m in specs:GetChildren() do
		if m:IsA("ModuleScript") and string.sub(m.Name, -5) == ".spec" then
			local n = string.sub(m.Name, 1, -6)
			if string.sub(n, 1, 3) == "RT_" and not args.rt then
				skippedRt += 1
			else
				table.insert(names, n)
				byName[n] = m
			end
		end
	end
	table.sort(names)
	local filters = {}
	if type(args.only) == "string" then
		for f in string.gmatch(args.only, "[^,%s]+") do
			table.insert(filters, string.lower(f))
		end
	end
	local selected = selectNames(names, filters)
	ctx.check("spec files found", #selected > 0, string.format("%d spec modules, %d selected", #names, #selected))
	if skippedRt > 0 then
		ctx.note(string.format("skipped %d RT_* spec files (pass --args '{\"rt\":true}' to include them)", skippedRt))
	end

	local slow = tonumber(args.slow) or 5
	local totalPassed, totalFailed, broken = 0, 0, 0
	local cpu = 0
	local slowest = {}
	local perFile = {}
	for _, name in selected do
		task.wait() -- yield between files
		local f0 = os.clock()
		local okLoad, spec = pcall(require, byName[name])
		local loadSeconds = os.clock() - f0
		if not okLoad or type(spec) ~= "function" then
			broken += 1
			totalFailed += 1
			local why = if okLoad then "spec module did not return a function" else oneLine(spec)
			print(string.format("UNIT BROKEN %s (load): %s", name, why))
			ctx.fail(name .. " (load)", why)
			table.insert(perFile, string.format("%s:BROKEN", name))
			continue
		end
		local okRun, result = pcall(runSpec, TestKit, spec)
		if not okRun then
			broken += 1
			totalFailed += 1
			print(string.format("UNIT BROKEN %s (runner): %s", name, oneLine(result)))
			ctx.fail(name .. " (runner)", oneLine(result))
			table.insert(perFile, string.format("%s:BROKEN", name))
			continue
		end
		if result.broken ~= nil then
			broken += 1
		end
		totalPassed += result.passed
		totalFailed += result.failed
		cpu += result.cpu + loadSeconds
		for _, t in result.times do
			if t[2] >= slow then
				ctx.fail(name .. ": " .. t[1] .. " (too long)", string.format("one test ran %.2f s on the real VM (limit %s s)", t[2], tostring(slow)))
			end
			table.insert(slowest, { name .. ": " .. t[1], t[2] })
		end
		for _ = 1, result.passed do
			ctx.pass(name)
		end
		local fileSeconds = os.clock() - f0
		if result.failed == 0 then
			print(string.format("UNIT PASS   %s  (%d tests) %.3f s", name, result.passed, fileSeconds))
		else
			print(string.format("UNIT FAIL   %s  %d failed, %d passed  %.3f s", name, result.failed, result.passed, fileSeconds))
			for _, f in result.failures do
				print("UNIT     x " .. oneLine(f.name) .. ": " .. oneLine(f.message))
				ctx.fail(name .. ": " .. f.name, oneLine(f.message))
			end
		end
		table.insert(perFile, string.format("%s:%d/%d", name, result.passed, result.failed))
	end

	table.sort(slowest, function(a, b)
		return a[2] > b[2]
	end)
	local top = {}
	for i = 1, math.min(5, #slowest) do
		table.insert(top, string.format("%s %.3fs", slowest[i][1], slowest[i][2]))
	end
	local wall = os.clock() - wallStart
	print(string.format("UNIT Total: %d passed, %d failed in %d files (%d broken)", totalPassed, totalFailed, #selected, broken))
	print(string.format("UNIT RESULT passed=%d failed=%d files=%d brokenFiles=%d wall=%.2fs cpu=%.2fs", totalPassed, totalFailed, #selected, broken, wall, cpu))
	ctx.metric("unitPassed", totalPassed)
	ctx.metric("unitFailed", totalFailed)
	ctx.metric("unitFiles", #selected)
	ctx.metric("unitBrokenFiles", broken)
	ctx.metric("unitWallSeconds", math.floor(wall * 100 + 0.5) / 100)
	ctx.metric("unitCpuSeconds", math.floor(cpu * 100 + 0.5) / 100)
	ctx.note("slowest tests: " .. table.concat(top, "; "))
	-- per-file counts (passed/failed), in chunks that fit the report's 400-character notes
	local chunk = {}
	local len = 0
	for _, s in perFile do
		if len + #s + 1 > 380 then
			ctx.note("files " .. table.concat(chunk, " "))
			chunk, len = {}, 0
		end
		table.insert(chunk, s)
		len += #s + 1
	end
	if #chunk > 0 then
		ctx.note("files " .. table.concat(chunk, " "))
	end
	ctx.note(string.format("unit totals: %d passed, %d failed in %d files (%d broken), wall %.2f s, cpu in specs %.2f s", totalPassed, totalFailed, #selected, broken, wall, cpu))
end

return unit
