--!strict
-- Lune test runner.   lune run tests/run.luau -- [NameFilter ...]
-- Discovers tests/specs/*.spec.luau (run from the project root), optionally filtered by spec name
-- (case-insensitive: an exact name match wins, otherwise substring), loads each spec inside pcall so one broken
-- file is reported instead of aborting the run, prints per-file and total counts with failure messages, ends
-- with "RESULT passed=<n> failed=<n> files=<n> brokenFiles=<n>" and exits 1 on any failure.
local fs = require("@lune/fs")
local process = require("@lune/process")
local stdio = require("@lune/stdio")
local TestKit = require("./TestKit")

local function out(line: string)
	stdio.write(line .. "\n")
end

local specDir = "tests/specs"
if not fs.isDir(specDir) then
	specDir = "specs"
end
if not fs.isDir(specDir) then
	out("cannot find tests/specs (run from the project root)")
	out("RESULT passed=0 failed=0 files=0 brokenFiles=1")
	process.exit(1)
end

local filters: { string } = {}
for _, arg in process.args do
	if arg ~= "--" and arg ~= "" then
		table.insert(filters, string.lower(arg))
	end
end

local names: { string } = {}
for _, file in fs.readDir(specDir) do
	if string.sub(file, -10) == ".spec.luau" then
		table.insert(names, string.sub(file, 1, -11))
	end
end
table.sort(names)

local selected: { string } = {}
if #filters == 0 then
	selected = names
else
	local picked: { [string]: boolean } = {}
	for _, f in filters do
		local exact = false
		for _, n in names do
			if string.lower(n) == f then
				picked[n] = true
				exact = true
			end
		end
		if not exact then
			for _, n in names do
				if string.find(string.lower(n), f, 1, true) then
					picked[n] = true
				end
			end
		end
	end
	for _, n in names do
		if picked[n] then
			table.insert(selected, n)
		end
	end
end

local totalPassed, totalFailed, broken = 0, 0, 0

for _, name in selected do
	local okLoad, spec = pcall(function()
		return require("./specs/" .. name .. ".spec")
	end)
	if not okLoad or type(spec) ~= "function" then
		broken += 1
		totalFailed += 1
		local why = if okLoad then "spec module did not return a function" else tostring(spec)
		out(string.format("BROKEN %s", name))
		out("    x (load): " .. why)
		continue
	end
	local okRun, result = pcall(TestKit.run, spec)
	if not okRun then
		broken += 1
		totalFailed += 1
		out(string.format("BROKEN %s", name))
		out("    x (runner): " .. tostring(result))
		continue
	end
	if result.broken ~= nil then
		broken += 1
	end
	totalPassed += result.passed
	totalFailed += result.failed
	if result.failed == 0 then
		out(string.format("PASS   %s  (%d tests)", name, result.passed))
	else
		out(string.format("FAIL   %s  %d failed, %d passed", name, result.failed, result.passed))
		for _, f in result.failures do
			out("    x " .. f.name .. ": " .. f.message)
		end
	end
end

out("")
out(string.format("Total: %d passed, %d failed in %d files (%d broken)", totalPassed, totalFailed, #selected, broken))
out(string.format("RESULT passed=%d failed=%d files=%d brokenFiles=%d", totalPassed, totalFailed, #selected, broken))

if totalFailed > 0 or broken > 0 or #selected == 0 then
	process.exit(1)
end
process.exit(0)
