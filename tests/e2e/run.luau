--!nonstrict
-- End-to-end runner:  node tools/luau-node/run.mjs --co tests/e2e/run.luau [filter]
--                or:  lune run tests/e2e/run.luau -- [filter]
-- Run from the project root. Discovers tests/e2e/*.e2e.luau; each returns function(t) and declares tests with
--   t.test(name, function(g, t) ... end, worldOpts?)
-- where g is a FRESH E2EKit world (server started) built with worldOpts for every test. Assertions:
-- t.ok t.eq t.near t.throws (tools/rbxmock/Kit.luau); t.world(opts) builds an extra world (second server).
-- A filter selects files or tests whose name contains it. Prints ok / FAIL lines, then
--   RESULT passed=<n> failed=<n> files=<n>
-- and exits 1 when a test failed. Guide: tools/rbxmock/E2E.md.
local Host = require("../../tools/rbxmock/Host")
local Kit = require("../../tools/rbxmock/Kit")
local E2E = require("../../tools/rbxmock/E2EKit")

local args = Host.args()
local filter = args[1]
if filter == "" then
	filter = nil
end

local files = {}
for _, f in ipairs(Host.readDir("tests/e2e")) do
	local stem = string.match(f, "^(.+%.e2e)%.luau$")
	if stem then
		table.insert(files, stem)
	end
end
table.sort(files)

local passed, failed, fileCount = 0, 0, 0
for _, stem in ipairs(files) do
	local okLoad, spec = pcall(function()
		return require("./" .. stem)
	end)
	if not okLoad or type(spec) ~= "function" then
		print("FAIL " .. stem .. " (load): " .. tostring(spec))
		failed += 1
		fileCount += 1
		continue
	end
	local base = Kit.new(stem)
	local tests = {}
	local t = {
		ok = base.ok,
		eq = base.eq,
		near = base.near,
		throws = base.throws,
		world = E2E.world,
		E2E = E2E,
	}
	function t.test(name, fn, worldOpts)
		table.insert(tests, { name = name, fn = fn, opts = worldOpts })
	end
	local okSetup, setupErr = pcall(spec, t)
	if not okSetup then
		print("FAIL " .. stem .. " (setup): " .. tostring(setupErr))
		failed += 1
		fileCount += 1
		continue
	end
	local fileMatch = filter == nil or string.find(stem, filter, 1, true) ~= nil
	local ran = 0
	for _, tc in ipairs(tests) do
		if fileMatch or string.find(tc.name, filter, 1, true) then
			ran += 1
			local okRun, err = pcall(function()
				local g = E2E.world(tc.opts) -- fresh world per test
				tc.fn(g, t)
			end)
			if okRun then
				passed += 1
				print("ok   " .. stem .. " > " .. tc.name)
			else
				failed += 1
				print("FAIL " .. stem .. " > " .. tc.name .. ": " .. tostring(err))
			end
		end
	end
	if ran > 0 then
		fileCount += 1
	end
end
Kit.cleanup()
print(string.format("RESULT passed=%d failed=%d files=%d", passed, failed, fileCount))
if failed > 0 then
	Host.exit(1)
end
