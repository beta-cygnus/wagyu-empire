--!nonstrict
-- Project mapping (Rojo default.project.json -> instance tree), script loading and the per-realm module cache.
local Host = require("./Host")
local Env = require("./Env")
local Instance = require("./Instance")

local Loader = {}

---------------------------------------------------------------- minimal JSON decoder (project files only)
local function decodeJson(s: string)
	local pos = 1
	local function ws()
		pos = string.find(s, "[^ \t\r\n]", pos) or (#s + 1)
	end
	local function fail(msg)
		error("project JSON: " .. msg .. " at byte " .. pos, 0)
	end
	local value
	local function str()
		pos = pos + 1
		local out = {}
		while true do
			local c = string.sub(s, pos, pos)
			if c == "" then
				fail("unterminated string")
			elseif c == '"' then
				pos = pos + 1
				break
			elseif c == "\\" then
				local e = string.sub(s, pos + 1, pos + 1)
				local map = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }
				if map[e] then
					table.insert(out, map[e])
					pos = pos + 2
				elseif e == "u" then
					local hex = string.sub(s, pos + 2, pos + 5)
					table.insert(out, utf8.char(tonumber(hex, 16) or 63))
					pos = pos + 6
				else
					fail("bad escape")
				end
			else
				table.insert(out, c)
				pos = pos + 1
			end
		end
		return table.concat(out)
	end
	value = function()
		ws()
		local c = string.sub(s, pos, pos)
		if c == "{" then
			pos = pos + 1
			local obj = {}
			ws()
			if string.sub(s, pos, pos) == "}" then
				pos = pos + 1
				return obj
			end
			while true do
				ws()
				if string.sub(s, pos, pos) ~= '"' then
					fail("expected key")
				end
				local k = str()
				ws()
				if string.sub(s, pos, pos) ~= ":" then
					fail("expected ':'")
				end
				pos = pos + 1
				obj[k] = value()
				ws()
				local d = string.sub(s, pos, pos)
				pos = pos + 1
				if d == "}" then
					return obj
				elseif d ~= "," then
					fail("expected ',' or '}'")
				end
			end
		elseif c == "[" then
			pos = pos + 1
			local arr = {}
			ws()
			if string.sub(s, pos, pos) == "]" then
				pos = pos + 1
				return arr
			end
			while true do
				table.insert(arr, value())
				ws()
				local d = string.sub(s, pos, pos)
				pos = pos + 1
				if d == "]" then
					return arr
				elseif d ~= "," then
					fail("expected ',' or ']'")
				end
			end
		elseif c == '"' then
			return str()
		elseif string.sub(s, pos, pos + 3) == "true" then
			pos = pos + 4
			return true
		elseif string.sub(s, pos, pos + 4) == "false" then
			pos = pos + 5
			return false
		elseif string.sub(s, pos, pos + 3) == "null" then
			pos = pos + 4
			return nil
		end
		local numStr = string.match(s, "^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
		if numStr == nil or numStr == "" then
			fail("unexpected character '" .. c .. "'")
		end
		pos = pos + #numStr
		return tonumber(numStr)
	end
	local v = value()
	return v
end
Loader.decodeJson = decodeJson

---------------------------------------------------------------- paths
local function join(a: string, b: string): string
	if a == "" or a == "." then
		return b
	end
	return a .. "/" .. b
end

local function normalize(path: string): string
	local norm = string.gsub(path, "\\", "/")
	local out = {}
	for _, seg in ipairs(string.split(norm, "/")) do
		if seg == ".." then
			if #out > 0 and out[#out] ~= ".." then
				table.remove(out)
			else
				table.insert(out, "..")
			end
		elseif seg ~= "." and seg ~= "" then
			table.insert(out, seg)
		end
	end
	return table.concat(out, "/")
end
Loader.normalize = normalize

-- Reads a project-relative file, honouring the in-memory overlay (opts.files).
function Loader.readFile(world, rel: string): string?
	if world.files and world.files[rel] then
		return world.files[rel]
	end
	return Host.readFile(join(world.root, rel))
end

local function scriptKind(fileName: string)
	local base = string.match(fileName, "^(.+)%.server%.luau?$")
	if base then
		return "Script", base
	end
	base = string.match(fileName, "^(.+)%.client%.luau?$")
	if base then
		return "LocalScript", base
	end
	base = string.match(fileName, "^(.+)%.luau?$")
	if base then
		return "ModuleScript", base
	end
	return nil, nil
end

local function listDir(world, rel: string)
	local names = {}
	local seen = {}
	for _, n in ipairs(Host.readDir(join(world.root, rel))) do
		seen[n] = true
		table.insert(names, n)
	end
	if world.files then
		local prefix = rel .. "/"
		for path in pairs(world.files) do
			if string.sub(path, 1, #prefix) == prefix then
				local rest = string.sub(path, #prefix + 1)
				local first = string.split(rest, "/")[1]
				if not seen[first] then
					seen[first] = true
					table.insert(names, first)
				end
			end
		end
	end
	table.sort(names)
	return names
end

local function isDir(world, rel: string): boolean
	if Host.isDir(join(world.root, rel)) then
		return true
	end
	if world.files then
		local prefix = rel .. "/"
		for path in pairs(world.files) do
			if string.sub(path, 1, #prefix) == prefix then
				return true
			end
		end
	end
	return false
end

local function isFile(world, rel: string): boolean
	return (world.files ~= nil and world.files[rel] ~= nil) or Host.isFile(join(world.root, rel))
end

local function makeScript(world, className, name, rel)
	local lib = world.lib
	local inst = lib.create(className)
	local rec = lib.rec(inst)
	rec.name = name
	rec.file = rel
	world.fileIndex[rel] = inst
	return inst
end

-- Build the instance for a filesystem path (file or directory).
local function loadPath(world, rel: string, name: string)
	local lib = world.lib
	if isDir(world, rel) then
		local entries = listDir(world, rel)
		local inst = nil
		for _, e in ipairs(entries) do
			local kind, base = scriptKind(e)
			if base == "init" then
				inst = makeScript(world, kind, name, rel .. "/" .. e)
				break
			end
		end
		if inst == nil then
			inst = lib.create("Folder")
			lib.rec(inst).name = name
		end
		for _, e in ipairs(entries) do
			local childRel = rel .. "/" .. e
			if isDir(world, childRel) then
				local child = loadPath(world, childRel, e)
				Instance.setParent(child, inst)
			else
				local kind, base = scriptKind(e)
				if kind and base ~= "init" then
					local child = makeScript(world, kind, base, childRel)
					Instance.setParent(child, inst)
				end
			end
		end
		return inst
	elseif isFile(world, rel) then
		local fileName = string.match(rel, "([^/]+)$")
		local kind = scriptKind(fileName)
		if kind then
			return makeScript(world, kind, name, rel)
		end
	end
	return nil
end

local function propValue(world, v)
	if type(v) ~= "table" then
		return v
	end
	local D = world.D
	for k, args in pairs(v) do
		if k == "Enum" then
			return args
		end
		local ctor = D[k]
		if type(ctor) == "table" and ctor.new and type(args) == "table" then
			return ctor.new(table.unpack(args))
		end
	end
	return nil
end

local function applyNode(world, inst, node)
	local props = node["$properties"]
	if type(props) == "table" then
		for k, v in pairs(props) do
			if k == "Name" then
				inst.Name = v
			else
				Instance.rawSet(inst, k, propValue(world, v))
			end
		end
	end
	local keys = {}
	for k in pairs(node) do
		if string.sub(k, 1, 1) ~= "$" then
			table.insert(keys, k)
		end
	end
	table.sort(keys)
	for _, k in ipairs(keys) do
		local child = node[k]
		local existing = world.lib.findChild(inst, k)
		local ci = nil
		if child["$path"] then
			ci = loadPath(world, normalize(child["$path"]), k)
			if ci == nil then
				world:_warn("project: $path not found: " .. tostring(child["$path"]))
			end
		end
		if ci == nil then
			if existing and child["$className"] == nil then
				ci = existing
			else
				ci = world.lib.create(child["$className"] or "Folder")
				world.lib.rec(ci).name = k
			end
		end
		if ci ~= existing then
			Instance.setParent(ci, inst)
		end
		applyNode(world, ci, child)
	end
end

-- Maps the Rojo project onto world.game. `project` may be a decoded table; otherwise read from projectFile.
function Loader.build(world, project)
	if project == nil then
		local src = Loader.readFile(world, world.projectFile)
		if src == nil then
			return false
		end
		project = decodeJson(src)
	end
	local tree = project.tree or {}
	local keys = {}
	for k in pairs(tree) do
		if string.sub(k, 1, 1) ~= "$" then
			table.insert(keys, k)
		end
	end
	table.sort(keys)
	for _, k in ipairs(keys) do
		local node = tree[k]
		local svcClass = node["$className"] or k
		local svc = world.services[svcClass] or world:_createService(svcClass)
		if node["$path"] then
			local content = loadPath(world, normalize(node["$path"]), k)
			if content then
				for _, c in ipairs(content:GetChildren()) do
					Instance.setParent(c, svc)
				end
			end
		end
		applyNode(world, svc, node)
	end
	return true
end

---------------------------------------------------------------- loading + running
function Loader.source(world, inst)
	local rec = world.lib.rec(inst)
	local raw = rec.props.Source
	if type(raw) == "string" then
		return raw, world.lib.fullName(inst)
	end
	if rec.file then
		local src = Loader.readFile(world, rec.file)
		if src == nil then
			error("cannot read script source: " .. rec.file, 0)
		end
		return src, join(world.root, rec.file)
	end
	return "", world.lib.fullName(inst)
end

function Loader.load(world, inst)
	local source, chunkName = Loader.source(world, inst)
	if string.sub(source, 1, 3) == "\239\187\191" then
		source = string.sub(source, 4)
	end
	local env = Env.build(world, inst, function(target)
		return Loader.require(world, target, inst)
	end)
	local fn, err = Host.load(source, chunkName, env)
	if not fn then
		error(err, 0)
	end
	return fn
end

-- Runs a Script / LocalScript body in the current (scheduler) thread.
function Loader.runScript(world, inst)
	local fn = Loader.load(world, inst)
	fn()
end

local function resolveString(world, spec: string, from)
	local lib = world.lib
	if string.sub(spec, 1, 1) == "@" then
		error("require: alias '" .. spec .. "' is not supported headlessly", 0)
	end
	if from == nil then
		error("require: a relative path needs a requiring script", 0)
	end
	local clean = string.gsub(spec, "%.luau?$", "")
	local segs = string.split(clean, "/")
	local cur = lib.rec(from).parent
	local ok = cur ~= nil
	for i, seg in ipairs(segs) do
		if not ok then
			break
		end
		if seg == "." or (seg == "" and i == 1) then
			-- stay
		elseif seg == ".." then
			if i == 1 then
				cur = lib.rec(cur).parent
			else
				cur = lib.rec(cur).parent
			end
			ok = cur ~= nil
		else
			cur = lib.findChild(cur, seg)
			ok = cur ~= nil
		end
	end
	if ok and cur then
		return cur
	end
	-- fall back to the file system mapping
	local file = lib.rec(from).file
	if file then
		local dir = string.match(file, "^(.*)/[^/]+$") or ""
		local base = normalize(join(dir, clean))
		for _, cand in ipairs({ base .. ".luau", base .. ".lua", base .. "/init.luau", base .. "/init.lua" }) do
			local inst = world.fileIndex[cand]
			if inst then
				return inst
			end
		end
	end
	error("require: could not resolve '" .. spec .. "' from " .. lib.fullName(from), 0)
end
Loader.resolveString = resolveString

-- require(ModuleScript | relative string) — cached once per realm, like separate VMs.
function Loader.require(world, target, from)
	local lib = world.lib
	if type(target) == "string" then
		target = resolveString(world, target, from)
	end
	if not lib.is(target) or lib.rec(target).class ~= "ModuleScript" then
		error("Attempted to call require with invalid argument(s).", 2)
	end
	local sched = world.scheduler
	local realm = sched:currentRealm()
	local cache = world.moduleCache[realm]
	if cache == nil then
		cache = {}
		world.moduleCache[realm] = cache
	end
	local e = cache[target]
	while e and e.state == "loading" do
		local co = coroutine.running()
		if e.thread == co then
			error("Requested module was required recursively: " .. lib.fullName(target), 2)
		end
		sched:yieldable("require")
		table.insert(e.waiters, co)
		coroutine.yield()
		e = cache[target]
	end
	if e then
		if e.state == "done" then
			return e.value
		end
		error("Requested module experienced an error while loading: " .. lib.fullName(target) .. ": " .. tostring(e.err), 2)
	end
	e = { state = "loading", thread = coroutine.running(), waiters = {} }
	cache[target] = e
	local ok, res = pcall(function()
		local fn = Loader.load(world, target)
		return table.pack(fn())
	end)
	local waiters = e.waiters
	e.waiters = {}
	if not ok then
		e.state = "error"
		e.err = res
	elseif res.n ~= 1 then
		e.state = "error"
		e.err = "Module code did not return exactly one value"
	else
		e.state = "done"
		e.value = res[1]
		-- test hooks: fn(moduleScript, realm, value, file) after a module loaded in a realm (E2EKit uses this
		-- to capture the client App); a hook error is a mock error, never the game's
		local hooks = world.requireHooks
		if hooks then
			for _, hook in ipairs(hooks) do
				local hok, herr = pcall(hook, target, realm, e.value, lib.rec(target).file)
				if not hok then
					world:_error("rbxmock: require hook failed: " .. tostring(herr), "", "mock")
				end
			end
		end
	end
	for _, co in ipairs(waiters) do
		sched:resumeLater(co)
	end
	if e.state == "error" then
		error("Requested module experienced an error while loading: " .. lib.fullName(target) .. ": " .. tostring(e.err), 2)
	end
	return e.value
end

return Loader
