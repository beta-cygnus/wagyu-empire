--!strict
-- Compiles every .luau file in the project and reports syntax errors. Catches what a blind author misses
-- in files that cannot be executed headlessly (client UI, server shell). Run with Lune from the project root:
--   .tools\lune\lune.exe run tools/compile-all.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local ROOTS = { "src", "tests", "tools" }

local compiled = 0
local failed = 0
local lines = 0

local function countLines(source: string): number
	local n = 1
	for _ in string.gmatch(source, "\n") do
		n += 1
	end
	return n
end

local function walk(dir: string)
	local names = fs.readDir(dir)
	table.sort(names)
	for _, name in names do
		local path = dir .. "/" .. name
		if fs.isDir(path) then
			walk(path)
		elseif string.sub(name, -5) == ".luau" then
			compiled += 1
			local source = fs.readFile(path)
			lines += countLines(source)
			local ok, err = pcall(function()
				return luau.compile(source, { optimizationLevel = 1, debugLevel = 1 })
			end)
			if not ok then
				failed += 1
				print("FAIL " .. path .. "\n     " .. tostring(err))
			end
		end
	end
end

for _, root in ROOTS do
	if fs.isDir(root) then
		walk(root)
	end
end

print(string.format("RESULT compiled=%d failed=%d lines=%d", compiled, failed, lines))
process.exit(if failed > 0 then 1 else 0)
