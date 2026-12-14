--!nonstrict
-- Smoke boot (diagnostic, never throws, always exits 0): boots the REAL game from default.project.json.
--
--   node tools/luau-node/run.mjs --co tools/rbxmock/tests/smoke-boot.luau [-- options]
--   lune run tools/rbxmock/tests/smoke-boot.luau -- [options]
--
-- Options:  --no-classes      run permissively (no class database validation)
--           --seconds=<n>     virtual seconds to advance with both players in (default 20)
--           --dt=<n>          step size (default 1/30)
--           --limit=<n>       report entries to print (default 40)
--           --echo            echo game print/warn output live
--           --output          also print every game print() line at the end
--           --require-all     before shutdown, require every mapped ModuleScript in its realm (client
--                             modules in client:101 when that client runs) and record load failures
--
-- Steps: map the project -> list scripts/modules -> startServer (if src/server/Main.server.luau exists)
-- -> two players join -> start their clients (if src/client/Main.client.luau exists) -> advance -> one
-- player leaves -> shutdown (BindToClose) -> print counts and the first entries of world.report.
-- Identical report entries are folded into one line with an "xN" count.
local Host = require("../Host")

local opts = { classes = true, seconds = 20, dt = 1 / 30, limit = 40, echo = false, output = false }
for _, a in ipairs(Host.args()) do
	if a == "--no-classes" then
		opts.classes = false
	elseif a == "--require-all" then
		opts.requireAll = true
	elseif a == "--echo" then
		opts.echo = true
	elseif a == "--output" then
		opts.output = true
	else
		local k, v = string.match(a, "^%-%-(%w+)=(.+)$")
		if k and tonumber(v) and opts[k] ~= nil then
			opts[k] = tonumber(v)
		end
	end
end

local stages = {} -- { name, ok, err }
local function stage(name, fn, ...)
	local res = table.pack(pcall(fn, ...))
	table.insert(stages, { name = name, ok = res[1], err = (not res[1]) and tostring(res[2]) or nil })
	if not res[1] then
		print("STAGE FAIL " .. name .. ": " .. tostring(res[2]))
		return nil
	end
	return table.unpack(res, 2, res.n)
end

local function firstLines(s: string, n: number): string
	local out = {}
	for line in string.gmatch(s .. "\n", "([^\n]*)\n") do
		if line ~= "" then
			table.insert(out, line)
			if #out >= n then
				break
			end
		end
	end
	return table.concat(out, "\n      ")
end

local Mock = stage("load Mock", function()
	return require("../Mock")
end)

local classDB, enums = nil, nil
if Mock and opts.classes then
	stage("build class database", function()
		local D = require("../DataTypes")
		local Classes = require("../Classes")
		classDB = Classes.build(D, D.Enum)
		enums = Classes.enums
		if type(classDB.problems) == "table" and #classDB.problems > 0 then
			print("NOTE class database reports " .. #classDB.problems .. " internal problems")
		end
	end)
end

local world = nil
if Mock then
	world = stage("Mock.new(default.project.json)", function()
		return Mock.new({
			root = ".",
			projectFile = "default.project.json",
			strict = "warn",
			classes = classDB,
			enums = enums,
			echo = opts.echo,
			now = 1765000000,
		})
	end)
end

local counts = { Script = 0, LocalScript = 0, ModuleScript = 0 }
if world then
	stage("list mapped scripts", function()
		local rels = {}
		for rel in pairs(world.fileIndex) do
			table.insert(rels, rel)
		end
		table.sort(rels)
		for _, rel in ipairs(rels) do
			local inst = world.fileIndex[rel]
			local class = world.lib.rec(inst).class
			counts[class] = (counts[class] or 0) + 1
			print(string.format("MAP %-12s %s  <- %s", class, world.lib.fullName(inst), rel))
		end
		print(string.format("MAPPED scripts=%d localScripts=%d modules=%d", counts.Script, counts.LocalScript, counts.ModuleScript))
	end)

	local hasServer = Host.isFile("src/server/Main.server.luau")
	local hasClient = Host.isFile("src/client/Main.client.luau")
	print("HAS src/server/Main.server.luau=" .. tostring(hasServer) .. " src/client/Main.client.luau=" .. tostring(hasClient))

	if hasServer then
		stage("startServer", function()
			world:startServer()
		end)
		stage("settle 1s", function()
			world:advance(1, opts.dt)
		end)
	end
	local p1 = stage("addPlayer 101", function()
		return world:addPlayer({ userId = 101, name = "Rancher101", accountAge = 400, locale = "en-us" })
	end)
	local p2 = stage("addPlayer 102", function()
		return world:addPlayer({ userId = 102, name = "Rancher102", accountAge = 3, locale = "en-us", touch = true })
	end)
	if hasClient then
		for _, p in ipairs({ p1, p2 }) do
			stage("startClient " .. tostring(p and p.Name), function()
				world:startClient(p)
			end)
		end
	end
	stage(string.format("advance %gs", opts.seconds), function()
		world:advance(opts.seconds, opts.dt)
	end)
	if p2 then
		stage("removePlayer 102", function()
			world:removePlayer(p2)
		end)
		stage("settle 2s", function()
			world:advance(2, opts.dt)
		end)
	end
	if opts.requireAll then
		-- Require every mapped ModuleScript in the realm that would load it (client modules in client:101,
		-- everything else on the server); load failures land in report.errors like any thread error.
		local rels = {}
		for rel in pairs(world.fileIndex) do
			table.insert(rels, rel)
		end
		table.sort(rels)
		local okCount, failCount = 0, 0
		for _, rel in ipairs(rels) do
			local inst = world.fileIndex[rel]
			if world.lib.rec(inst).class == "ModuleScript" then
				local realm = string.sub(rel, 1, 11) == "src/client/" and "client:101" or "server"
				if realm ~= "server" and p1 and not world.clients[101] then
					realm = "server" -- no client running: still prove the module loads
				end
				local ok, err = pcall(function()
					return world:require(inst, realm)
				end)
				if ok then
					okCount += 1
				else
					failCount += 1
					world:_error("require-all: " .. rel .. ": " .. tostring(err), "", realm)
				end
			end
		end
		print(string.format("REQUIRE-ALL ok=%d failed=%d", okCount, failCount))
	end
	local closed = stage("shutdown", function()
		return world:shutdown()
	end)
	if closed == false then
		print("NOTE BindToClose callbacks still pending after 30 virtual seconds")
	end
end

---------------------------------------------------------------- report
local report = world and world.report or { errors = {}, warnings = {}, output = {}, unknown = {}, unimplemented = {}, marshal = {} }
local distinctUnimpl, totalUnimpl = 0, 0
for _, n in pairs(report.unimplemented) do
	distinctUnimpl += 1
	totalUnimpl += n
end
local failedStages = 0
for _, s in ipairs(stages) do
	if not s.ok then
		failedStages += 1
	end
end

-- fold identical entries, keep first-seen order
local entries, byKey = {}, {}
local function add(key, text)
	local e = byKey[key]
	if e then
		e.n += 1
		return
	end
	e = { text = text, n = 1 }
	byKey[key] = e
	table.insert(entries, e)
end
for _, e in ipairs(report.errors) do
	local tb = tostring(e.traceback or "")
	local text = "ERROR [" .. tostring(e.realm) .. "] " .. string.sub(tostring(e.message), 1, 400)
	if tb ~= "" and tb ~= e.message then
		text = text .. "\n      " .. firstLines(tb, 8)
	end
	add("E" .. tostring(e.realm) .. tostring(e.message), text)
end
for _, u in ipairs(report.unknown) do
	local text = "UNKNOWN " .. tostring(u.kind) .. " " .. tostring(u.class) .. "." .. tostring(u.member)
	add(text, text .. (u.where and (" @ " .. tostring(u.where)) or ""))
end
local unimplKeys = {}
for k in pairs(report.unimplemented) do
	table.insert(unimplKeys, k)
end
table.sort(unimplKeys)
for _, k in ipairs(unimplKeys) do
	add("U" .. k, "UNIMPLEMENTED " .. k .. " (called " .. tostring(report.unimplemented[k]) .. "x)")
end
for _, m in ipairs(report.marshal) do
	local text = "MARSHAL " .. tostring(m.where) .. ": " .. tostring(m.problem)
	add(text, text)
end

print(string.rep("-", 72))
print(string.format(
	"COUNTS errors=%d warnings=%d output=%d unknown=%d unimplemented=%d(distinct %d) marshal=%d distinctEntries=%d failedStages=%d",
	#report.errors, #report.warnings, #report.output, #report.unknown, totalUnimpl, distinctUnimpl, #report.marshal, #entries, failedStages
))
for i = 1, math.min(opts.limit, #entries) do
	local e = entries[i]
	print(string.format("%2d. %s%s", i, e.text, e.n > 1 and ("   (x" .. e.n .. ")") or ""))
end
if #entries > opts.limit then
	print("... " .. (#entries - opts.limit) .. " more distinct entries")
end
local shownWarn = 0
for _, w in ipairs(report.warnings) do
	if shownWarn >= 10 then
		print("WARN ... " .. (#report.warnings - shownWarn) .. " more")
		break
	end
	shownWarn += 1
	print("WARN " .. string.sub(tostring(w), 1, 300))
end
if opts.output then
	for _, line in ipairs(report.output) do
		print("OUT " .. line)
	end
end
print(string.format(
	"SMOKE scripts=%d localScripts=%d modules=%d errors=%d unknown=%d unimplemented=%d marshal=%d warnings=%d failedStages=%d",
	counts.Script, counts.LocalScript, counts.ModuleScript, #report.errors, #report.unknown, distinctUnimpl, #report.marshal,
	#report.warnings, failedStages
))
