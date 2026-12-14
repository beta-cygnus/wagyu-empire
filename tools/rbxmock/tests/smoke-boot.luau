--!nonstrict
-- Boot check: the project's standard "does the real game boot cleanly on the mock" report.
--
--   node tools/luau-node/run.mjs --co tools/rbxmock/tests/smoke-boot.luau [options]
--   lune run tools/rbxmock/tests/smoke-boot.luau -- [options]
--
-- Phases (each on the virtual clock, default world = class database + platform + visual services):
--   boot      Mock.new(default.project.json), startServer, settle 2 s
--   join      players 101 (desktop) and 102 (touch phone) join, each with a client; wait until both clients
--             show their HUD (at most 20 s)
--   play      30 virtual seconds with both players in
--   leave     player 102 leaves, settle 3 s
--   rejoin    player 102 joins again with a new client; wait for the HUD again (at most 20 s), settle 3 s
--   shutdown  game:BindToClose callbacks (saves), up to 30 virtual seconds; then the DataStore must hold both
--             players' saves
-- Per phase it prints the errors with tracebacks (realm, file:line), warnings, unknown members,
-- unimplemented methods that were hit (with counts) and marshalling losses. Identical entries are folded
-- with an xN count. It ends with exactly one line:
--   RESULT errors=<n> unknown=<n> unimplemented=<n> marshal=<n> warnings=<n>
-- (unimplemented = distinct methods hit). The exit code is always 0: this is a report, not a test.
--
-- Options:  --json <file>      also write the full report as JSON
--           --no-classes       permissive mode (no class database)
--           --seconds=<n>      length of the play phase (default 30)
--           --dt=<n>           step size (default 1/30)
--           --limit=<n>        entries printed per category and phase (default 25)
--           --echo             stream game print / warn output live
--           --output           print every game print() line at the end
--           --require-all      after play, require every mapped ModuleScript in its realm
--           --quiet            only the per-phase count lines and RESULT
local Host = require("../Host")
local Json = require("../Services/Json")

local opts = { classes = true, seconds = 30, dt = 1 / 30, limit = 25, echo = false, output = false, json = nil }
do
	local args = Host.args()
	local i = 1
	while i <= #args do
		local a = args[i]
		if a == "--no-classes" then
			opts.classes = false
		elseif a == "--require-all" then
			opts.requireAll = true
		elseif a == "--echo" then
			opts.echo = true
		elseif a == "--output" then
			opts.output = true
		elseif a == "--quiet" then
			opts.quiet = true
		elseif a == "--json" then
			opts.json = args[i + 1]
			i += 1
		else
			local k, v = string.match(a, "^%-%-(%w+)=(.+)$")
			if k == "json" then
				opts.json = v
			elseif k and tonumber(v) and opts[k] ~= nil then
				opts[k] = tonumber(v)
			end
		end
		i += 1
	end
end

local function say(s)
	if not opts.quiet then
		print(s)
	end
end

---------------------------------------------------------------- report bookkeeping
local phases = {} -- { name, ok, failure, errors = {}, warnings = {}, unknown = {}, unimplemented = {}, marshal = {} }
local world = nil
local mark = { errors = 0, warnings = 0, unknown = 0, marshal = 0, unimpl = {} }

local function snapshot()
	local r = world and world.report
	if not r then
		return
	end
	mark.errors, mark.warnings, mark.unknown, mark.marshal = #r.errors, #r.warnings, #r.unknown, #r.marshal
	mark.unimpl = table.clone(r.unimplemented)
end

-- First game frame of a traceback ("src/...:<line>"), else the first file:line of any frame.
local function locate(msg, tb)
	local text = tostring(msg) .. "\n" .. tostring(tb or "")
	local loc = string.match(text, "(src/[%w_/%.%-]+%.luau:%d+)")
	if loc then
		return loc
	end
	loc = string.match(text, "([%w_/%.%-]+%.luau:%d+)")
	return loc or "?"
end

local function gameFrames(tb)
	local out = {}
	for line in string.gmatch(tostring(tb or "") .. "\n", "([^\n]*)\n") do
		if string.find(line, "src/", 1, true) then
			local frame = string.match(line, "(src/[%w_/%.%-]+%.luau:%d+[^\n]*)") or line
			frame = string.gsub(frame, "^%s+", "")
			if out[#out] ~= frame then
				table.insert(out, frame)
			end
			if #out >= 8 then
				break
			end
		end
	end
	return out
end

local function collect(phase)
	local r = world and world.report
	if not r then
		return
	end
	for i = mark.errors + 1, #r.errors do
		local e = r.errors[i]
		table.insert(phase.errors, {
			realm = tostring(e.realm),
			at = locate(e.message, e.traceback),
			message = tostring(e.message),
			frames = gameFrames(e.traceback),
		})
	end
	for i = mark.warnings + 1, #r.warnings do
		table.insert(phase.warnings, tostring(r.warnings[i]))
	end
	for i = mark.unknown + 1, #r.unknown do
		local u = r.unknown[i]
		table.insert(phase.unknown, { kind = tostring(u.kind), class = tostring(u.class), member = tostring(u.member), where = tostring(u.where or "?") })
	end
	for k, n in pairs(r.unimplemented) do
		local d = n - (mark.unimpl[k] or 0)
		if d > 0 then
			phase.unimplemented[k] = d
		end
	end
	for i = mark.marshal + 1, #r.marshal do
		local m = r.marshal[i]
		table.insert(phase.marshal, { where = tostring(m.where), problem = tostring(m.problem) })
	end
	snapshot()
end

local function runPhase(name, fn)
	local phase = { name = name, ok = true, failure = nil, notes = {}, errors = {}, warnings = {}, unknown = {}, unimplemented = {}, marshal = {} }
	table.insert(phases, phase)
	local ok, err = pcall(fn, phase)
	if not ok then
		phase.ok = false
		phase.failure = tostring(err)
	end
	collect(phase)
	return phase
end

---------------------------------------------------------------- helpers on the world
local function hudReady(player)
	if world == nil or player == nil then
		return false
	end
	local lib = world.lib
	local rec = lib.rec(player)
	if rec == nil or rec.destroyed then
		return false
	end
	local pg = lib.findChild(player, "PlayerGui")
	local hud = pg and lib.findChild(pg, "WE_Hud")
	if hud == nil or lib.rawGet(hud, "Enabled") == false then
		return false
	end
	local loadingGui = lib.findChild(pg, "WE_Loading")
	if loadingGui and lib.rawGet(loadingGui, "Enabled") ~= false then
		return false
	end
	for _, d in ipairs(lib.descendants(hud)) do
		if lib.rec(d).attrs.HintId == "Hud.Herd" then
			return true
		end
	end
	return false
end

local function waitUntil(pred, seconds)
	local t = 0
	while t < seconds do
		if pred() then
			return true, t
		end
		world:step(opts.dt)
		t += opts.dt
	end
	return pred(), t
end

---------------------------------------------------------------- phases
local Mock = nil
local p1, p2 = nil, nil
local hasServer = Host.isFile("src/server/Main.server.luau")
local hasClient = Host.isFile("src/client/Main.client.luau")

runPhase("boot", function(phase)
	Mock = require("../Mock")
	world = Mock.new({
		root = ".",
		projectFile = "default.project.json",
		strict = "warn",
		classes = opts.classes and true or false,
		echo = opts.echo,
		now = 1765000000,
	})
	snapshot()
	local counts = { Script = 0, LocalScript = 0, ModuleScript = 0 }
	for _, inst in pairs(world.fileIndex) do
		local c = world.lib.rec(inst).class
		counts[c] = (counts[c] or 0) + 1
	end
	table.insert(phase.notes, string.format("mapped scripts=%d localScripts=%d modules=%d", counts.Script, counts.LocalScript, counts.ModuleScript))
	if not hasServer then
		error("src/server/Main.server.luau is missing")
	end
	world:startServer()
	world:advance(2, opts.dt)
end)

runPhase("join", function(phase)
	assert(world, "no world")
	p1 = world:addPlayer({ userId = 101, name = "Rancher101", accountAge = 400, locale = "en-us" })
	p2 = world:addPlayer({ userId = 102, name = "Rancher102", accountAge = 3, locale = "en-us", touch = true, viewport = { 844, 390 } })
	if not hasClient then
		error("src/client/Main.client.luau is missing")
	end
	world:startClient(p1)
	world:startClient(p2)
	local ok, t = waitUntil(function()
		return hudReady(p1) and hudReady(p2)
	end, 20)
	table.insert(phase.notes, ok and string.format("both HUDs shown after %.1f s", t) or "HUD not shown within 20 s (101 ready=" .. tostring(hudReady(p1)) .. ", 102 ready=" .. tostring(hudReady(p2)) .. ")")
	if not ok then
		phase.ok = false
		phase.failure = "clients not ready"
	end
end)

runPhase("play", function(phase)
	assert(world, "no world")
	world:advance(opts.seconds, opts.dt)
	if opts.requireAll then
		local okCount, failCount = 0, 0
		local rels = {}
		for rel in pairs(world.fileIndex) do
			table.insert(rels, rel)
		end
		table.sort(rels)
		for _, rel in ipairs(rels) do
			local inst = world.fileIndex[rel]
			if world.lib.rec(inst).class == "ModuleScript" then
				local realm = string.sub(rel, 1, 11) == "src/client/" and "client:101" or "server"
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
		table.insert(phase.notes, string.format("require-all ok=%d failed=%d", okCount, failCount))
	end
end)

runPhase("leave", function()
	assert(world and p2, "no player 102")
	world:removePlayer(p2)
	world:advance(3, opts.dt)
end)

runPhase("rejoin", function(phase)
	assert(world, "no world")
	p2 = world:addPlayer({ userId = 102, name = "Rancher102", accountAge = 3, locale = "en-us", touch = true, viewport = { 844, 390 } })
	world:startClient(p2)
	local ok, t = waitUntil(function()
		return hudReady(p2)
	end, 20)
	table.insert(phase.notes, ok and string.format("HUD shown after %.1f s", t) or "HUD not shown within 20 s")
	if not ok then
		phase.ok = false
		phase.failure = "rejoined client not ready"
	end
	world:advance(3, opts.dt)
end)

runPhase("shutdown", function(phase)
	assert(world, "no world")
	local closed = world:shutdown()
	if not closed then
		phase.ok = false
		phase.failure = "BindToClose callbacks still pending after 30 virtual seconds"
	end
	local saved = {}
	if world.datastore then
		for storeId, entries in pairs(world.datastore:dump()) do
			for key in pairs(entries) do
				if key == "u_101" or key == "u_102" then
					saved[key] = storeId
				end
			end
		end
	end
	for _, key in ipairs({ "u_101", "u_102" }) do
		if saved[key] then
			table.insert(phase.notes, "saved " .. key .. " in " .. saved[key])
		else
			phase.ok = false
			phase.failure = (phase.failure and (phase.failure .. "; ") or "") .. "no save for " .. key
		end
	end
end)

---------------------------------------------------------------- printing
local totals = { errors = 0, unknown = 0, unimplemented = 0, marshal = 0, warnings = 0 }
local unimplAll = {}

local function folded(list, keyOf, textOf)
	local out, byKey = {}, {}
	for _, item in ipairs(list) do
		local k = keyOf(item)
		local e = byKey[k]
		if e then
			e.n += 1
		else
			e = { item = item, n = 1 }
			byKey[k] = e
			table.insert(out, e)
		end
	end
	local lines = {}
	for i, e in ipairs(out) do
		if i > opts.limit then
			table.insert(lines, "  ... " .. (#out - opts.limit) .. " more distinct")
			break
		end
		table.insert(lines, textOf(e.item) .. (e.n > 1 and ("   (x" .. e.n .. ")") or ""))
	end
	return lines
end

for _, ph in ipairs(phases) do
	local nUnimpl = 0
	for k, n in pairs(ph.unimplemented) do
		nUnimpl += 1
		unimplAll[k] = (unimplAll[k] or 0) + n
	end
	totals.errors += #ph.errors
	totals.unknown += #ph.unknown
	totals.marshal += #ph.marshal
	totals.warnings += #ph.warnings
	print(string.format(
		"PHASE %-8s %s errors=%d warnings=%d unknown=%d unimplemented=%d marshal=%d%s",
		ph.name, ph.ok and "ok  " or "FAIL", #ph.errors, #ph.warnings, #ph.unknown, nUnimpl, #ph.marshal,
		ph.failure and ("  -- " .. ph.failure) or ""
	))
	if not opts.quiet then
		for _, n in ipairs(ph.notes) do
			print("  note " .. n)
		end
		for _, l in ipairs(folded(ph.errors, function(e)
			return e.realm .. "|" .. e.message
		end, function(e)
			local s = "  ERROR [" .. e.realm .. "] " .. e.at .. ": " .. string.sub(e.message, 1, 400)
			if #e.frames > 0 then
				s = s .. "\n        " .. table.concat(e.frames, "\n        ")
			end
			return s
		end)) do
			print(l)
		end
		for _, l in ipairs(folded(ph.warnings, function(w)
			return w
		end, function(w)
			return "  WARN " .. string.sub(w, 1, 300)
		end)) do
			print(l)
		end
		for _, l in ipairs(folded(ph.unknown, function(u)
			return u.kind .. u.class .. u.member
		end, function(u)
			return "  UNKNOWN " .. u.kind .. " " .. u.class .. "." .. u.member .. " @ " .. u.where
		end)) do
			print(l)
		end
		local keys = {}
		for k in pairs(ph.unimplemented) do
			table.insert(keys, k)
		end
		table.sort(keys)
		for _, k in ipairs(keys) do
			print("  UNIMPLEMENTED " .. k .. " (called " .. ph.unimplemented[k] .. "x)")
		end
		for _, l in ipairs(folded(ph.marshal, function(m)
			return m.where .. m.problem
		end, function(m)
			return "  MARSHAL " .. m.where .. ": " .. m.problem
		end)) do
			print(l)
		end
	end
end
for _ in pairs(unimplAll) do
	totals.unimplemented += 1
end

if opts.output and world then
	for _, line in ipairs(world.report.output) do
		print("OUT " .. line)
	end
end

if opts.json then
	local ok, err = pcall(function()
		Host.writeFile(opts.json, Json.encode({
			phases = phases,
			totals = totals,
			unimplemented = unimplAll,
			output = world and world.report.output or {},
		}))
	end)
	if not ok then
		print("NOTE could not write " .. tostring(opts.json) .. ": " .. tostring(err))
	end
end

print(string.format(
	"RESULT errors=%d unknown=%d unimplemented=%d marshal=%d warnings=%d",
	totals.errors, totals.unknown, totals.unimplemented, totals.marshal, totals.warnings
))
