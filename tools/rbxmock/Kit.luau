--!nonstrict
-- Tiny test kit for rbxmock specs: t.test t.ok t.eq t.near t.throws t.world
local Host = require("./Host")
local Mock = require("./Mock")

local Kit = {}

Kit.TMP = "tools/rbxmock/tests/.tmp"
local counter = 0

Kit.DEFAULT_PROJECT = {
	name = "KitProject",
	tree = {
		["$className"] = "DataModel",
		ReplicatedStorage = { Shared = { ["$path"] = "src/shared" } },
		ServerScriptService = { Server = { ["$path"] = "src/server" } },
		StarterPlayer = { StarterPlayerScripts = { Client = { ["$path"] = "src/client" } } },
		Workspace = { ["$properties"] = { FilteringEnabled = true } },
	},
}
Kit.EMPTY_PROJECT = { name = "Empty", tree = { ["$className"] = "DataModel" } }

---------------------------------------------------------------- JSON (for temp project files)
local function encode(v, out)
	local t = type(v)
	if t == "nil" then
		table.insert(out, "null")
	elseif t == "boolean" then
		table.insert(out, v and "true" or "false")
	elseif t == "number" then
		table.insert(out, tostring(v))
	elseif t == "string" then
		local s = string.gsub(v, '[%c"\\]', function(c)
			if c == '"' then
				return '\\"'
			elseif c == "\\" then
				return "\\\\"
			elseif c == "\n" then
				return "\\n"
			end
			return string.format("\\u%04x", string.byte(c))
		end)
		table.insert(out, '"' .. s .. '"')
	elseif t == "table" then
		if #v > 0 then
			table.insert(out, "[")
			for i, x in ipairs(v) do
				if i > 1 then
					table.insert(out, ",")
				end
				encode(x, out)
			end
			table.insert(out, "]")
		else
			local keys = {}
			for k in pairs(v) do
				table.insert(keys, tostring(k))
			end
			table.sort(keys)
			table.insert(out, "{")
			for i, k in ipairs(keys) do
				if i > 1 then
					table.insert(out, ",")
				end
				encode(k, out)
				table.insert(out, ":")
				encode(v[k], out)
			end
			table.insert(out, "}")
		end
	else
		error("cannot encode " .. t)
	end
end
function Kit.encodeJson(v): string
	local out = {}
	encode(v, out)
	return table.concat(out)
end

---------------------------------------------------------------- deep equality
local function deepEqual(a, b, path, seen)
	if a == b then
		return true
	end
	if type(a) ~= type(b) then
		return false, path .. ": " .. type(a) .. " vs " .. type(b) .. " (" .. tostring(a) .. " vs " .. tostring(b) .. ")"
	end
	if type(a) == "number" and a ~= a and b ~= b then
		return true
	end
	if type(a) ~= "table" then
		return false, path .. ": " .. tostring(a) .. " ~= " .. tostring(b)
	end
	seen = seen or {}
	if seen[a] == b then
		return true
	end
	seen[a] = b
	for k, v in pairs(a) do
		local ok, msg = deepEqual(v, b[k], path .. "." .. tostring(k), seen)
		if not ok then
			return false, msg
		end
	end
	for k in pairs(b) do
		if a[k] == nil then
			return false, path .. "." .. tostring(k) .. ": missing on left"
		end
	end
	return true
end
Kit.deepEqual = deepEqual

---------------------------------------------------------------- worlds on temporary projects
local function writeProject(files, project)
	counter = counter + 1
	local root = Kit.TMP .. "/w" .. tostring(counter)
	Host.writeDir(root .. "/src/shared")
	Host.writeDir(root .. "/src/server")
	Host.writeDir(root .. "/src/client")
	Host.writeFile(root .. "/default.project.json", Kit.encodeJson(project))
	for rel, src in pairs(files) do
		local dir = string.match(rel, "^(.*)/[^/]+$")
		if dir then
			Host.writeDir(root .. "/" .. dir)
		end
		Host.writeFile(root .. "/" .. rel, src)
	end
	return root
end
Kit.writeProject = writeProject

-- opts: any Mock.new option, plus files = { ["src/server/X.server.luau"] = source }, project = table.
-- With files the project is written to disk under tools/rbxmock/tests/.tmp (removed by Kit.cleanup()).
function Kit.world(opts)
	opts = opts or {}
	local mo = {}
	for k, v in pairs(opts) do
		if k ~= "files" then
			mo[k] = v
		end
	end
	-- The core's own unit tests run on the bare core: no service modules and no class database unless the
	-- spec asks (loadServices = true, platform = true, visual = true, classes = true | ClassDB).
	if mo.loadServices == nil then
		mo.loadServices = false
	end
	if mo.classes == nil then
		mo.classes = false
	end
	if opts.files then
		mo.root = writeProject(opts.files, opts.project or Kit.DEFAULT_PROJECT)
		mo.projectFile = "default.project.json"
		mo.project = nil
	else
		mo.root = Kit.TMP
		mo.project = opts.project or Kit.EMPTY_PROJECT
	end
	return Mock.new(mo)
end

function Kit.cleanup()
	Host.removeDir(Kit.TMP)
end

---------------------------------------------------------------- test object
function Kit.new(fileName: string?)
	local t = { tests = {}, file = fileName }
	function t.test(name, fn)
		table.insert(t.tests, { name = name, fn = fn })
	end
	function t.ok(v, msg)
		if not v then
			error("expected truthy" .. (msg and (": " .. tostring(msg)) or ""), 2)
		end
	end
	function t.eq(a, b, msg)
		local ok, why = deepEqual(a, b, "value")
		if not ok then
			error((msg and (tostring(msg) .. ": ") or "") .. "expected " .. tostring(b) .. ", got " .. tostring(a) .. " [" .. tostring(why) .. "]", 2)
		end
	end
	function t.near(a, b, eps)
		eps = eps or 1e-6
		if type(a) ~= "number" or type(b) ~= "number" or math.abs(a - b) > eps then
			error("expected " .. tostring(b) .. " +/- " .. tostring(eps) .. ", got " .. tostring(a), 2)
		end
	end
	function t.throws(fn, pattern)
		local ok, err = pcall(fn)
		if ok then
			error("expected an error" .. (pattern and (" matching '" .. pattern .. "'") or ""), 2)
		end
		local msg = tostring(err)
		if pattern and not string.find(msg, pattern, 1, true) then
			error("error '" .. msg .. "' does not contain '" .. pattern .. "'", 2)
		end
		return msg
	end
	t.world = Kit.world
	return t
end

-- Runs one spec module (a function(t)); returns passed, failed. `print` receives ok / FAIL lines.
function Kit.runSpec(fileName: string, spec, filter: string?)
	local passed, failed = 0, 0
	local t = Kit.new(fileName)
	local ok, err = pcall(spec, t)
	if not ok then
		print("FAIL " .. fileName .. " (spec setup): " .. tostring(err))
		return 0, 1
	end
	local fileMatch = filter == nil or string.find(fileName, filter, 1, true) ~= nil
	for _, tc in ipairs(t.tests) do
		if fileMatch or string.find(tc.name, filter, 1, true) then
			local tok, terr = pcall(tc.fn)
			if tok then
				passed = passed + 1
				print("ok   " .. fileName .. " > " .. tc.name)
			else
				failed = failed + 1
				print("FAIL " .. fileName .. " > " .. tc.name .. ": " .. tostring(terr))
			end
		end
	end
	return passed, failed
end

return Kit
