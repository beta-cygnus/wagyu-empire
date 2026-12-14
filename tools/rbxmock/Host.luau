--!nonstrict
-- Host adapter: the ONLY rbxmock file that touches Lune built-ins (@lune/fs, @lune/luau, @lune/process).
-- Runs unchanged on real Lune and on tools/luau-node.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local Host = {}

function Host.readFile(path: string): string?
	local ok, res = pcall(fs.readFile, path)
	if ok then
		return res
	end
	return nil
end

function Host.writeFile(path: string, contents: string)
	fs.writeFile(path, contents)
end

function Host.isFile(path: string): boolean
	local ok, res = pcall(fs.isFile, path)
	return ok and res == true
end

function Host.isDir(path: string): boolean
	local ok, res = pcall(fs.isDir, path)
	return ok and res == true
end

-- Sorted entry names (not paths). Empty list when the directory does not exist.
function Host.readDir(path: string): { string }
	local ok, res = pcall(fs.readDir, path)
	if not ok or type(res) ~= "table" then
		return {}
	end
	local names = {}
	for _, n in ipairs(res) do
		table.insert(names, n)
	end
	table.sort(names)
	return names
end

-- Creates the directory and all missing parents.
function Host.writeDir(path: string)
	local norm = string.gsub(path, "\\", "/")
	local parts = string.split(norm, "/")
	local acc = ""
	for i, part in ipairs(parts) do
		if part ~= "" and part ~= "." then
			if acc == "" then
				acc = part
			else
				acc = acc .. "/" .. part
			end
			if not Host.isDir(acc) then
				pcall(fs.writeDir, acc)
			end
		elseif i == 1 and part == "" then
			acc = "/"
		end
	end
end

function Host.removeDir(path: string)
	if Host.isDir(path) then
		pcall(fs.removeDir, path)
	end
end

-- Compiles `source` and binds the given environment table as the chunk's globals.
-- Returns (fn) or (nil, errorMessage).
function Host.load(source: string, chunkName: string, env: { [string]: any }?)
	local ok, res = pcall(function()
		if env then
			return luau.load(source, { debugName = chunkName, environment = env })
		end
		return luau.load(source, { debugName = chunkName })
	end)
	if ok then
		return res, nil
	end
	return nil, tostring(res)
end

function Host.args(): { string }
	local out = {}
	if type(process.args) == "table" then
		for _, a in ipairs(process.args) do
			table.insert(out, a)
		end
	end
	return out
end

function Host.exit(code: number)
	process.exit(code)
end

return Host
