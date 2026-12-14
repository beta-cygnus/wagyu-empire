--!nonstrict
-- The global environment every mocked script sees. One base table per world (Roblox globals + standard
-- library, all clocks virtual), copied into a fresh table per script so `script`, `require`, `_G` and
-- `shared` are per script / per realm.
local DataTypes = require("./DataTypes")

local Env = {}

-- Standard library captured from the host runtime.
local STD = {
	assert = assert, error = error, pcall = pcall, xpcall = xpcall, select = select, type = type,
	tostring = tostring, tonumber = tonumber, next = next, pairs = pairs, ipairs = ipairs, rawget = rawget,
	rawset = rawset, rawequal = rawequal, rawlen = rawlen, setmetatable = setmetatable,
	getmetatable = getmetatable, unpack = unpack or table.unpack, newproxy = newproxy, gcinfo = gcinfo,
	string = string, table = table, bit32 = bit32, utf8 = utf8, coroutine = coroutine, debug = debug,
	buffer = buffer, _VERSION = _VERSION,
}

local function joinArgs(...)
	local n = select("#", ...)
	local parts = table.create(n)
	local args = { ... }
	for i = 1, n do
		parts[i] = tostring(args[i])
	end
	return table.concat(parts, " ")
end
Env.joinArgs = joinArgs

local function scriptName(script)
	if script == nil then
		return "?"
	end
	local ok, n = pcall(function()
		return script:GetFullName()
	end)
	return ok and n or "?"
end

-- Built once per world.
function Env.base(world)
	local sched = world.scheduler
	local lib = world.lib
	local D = world.D
	local base = {}
	for k, v in pairs(STD) do
		base[k] = v
	end
	base.collectgarbage = function(opt)
		if opt == "count" then
			return gcinfo and gcinfo() or 0
		end
		return 0
	end

	-- deterministic math.random per world
	local mathT = table.clone(math)
	local rng = D.Random.new(world.seed or 1)
	mathT.random = function(a, b)
		if a == nil then
			return rng:NextNumber()
		elseif b == nil then
			return rng:NextInteger(1, a)
		end
		return rng:NextInteger(a, b)
	end
	mathT.randomseed = function(s)
		rng = D.Random.new(s)
	end
	base.math = mathT

	-- virtual os
	local realOs = os
	base.os = {
		time = function(t)
			if t ~= nil then
				return realOs.time(t)
			end
			return math.floor(sched:now())
		end,
		clock = function()
			return sched:elapsed()
		end,
		date = function(f, t)
			return realOs.date(f, t or math.floor(sched:now()))
		end,
		difftime = function(a, b)
			return a - (b or 0)
		end,
	}

	base.print = function(...)
		local line = joinArgs(...)
		table.insert(world.report.output, line)
		if world.echo then
			print(line)
		end
	end
	base.warn = function(...)
		local line = joinArgs(...)
		table.insert(world.report.warnings, line)
		if world.echo then
			warn(line)
		end
	end
	base.typeof = DataTypes.typeof

	base.tick = function()
		return sched:now()
	end
	base.time = function()
		return sched:elapsed()
	end
	base.elapsedTime = function()
		return sched:elapsed()
	end

	base.task = table.freeze({
		spawn = function(f, ...)
			return sched:spawn(f, ...)
		end,
		defer = function(f, ...)
			return sched:defer(f, ...)
		end,
		delay = function(t, f, ...)
			return sched:delay(t, f, ...)
		end,
		wait = function(t)
			return sched:wait(t)
		end,
		cancel = function(co)
			sched:cancel(co)
		end,
		synchronize = function() end,
		desynchronize = function() end,
	})

	base.game = world.game
	base.Game = world.game
	base.workspace = world.workspace
	base.Workspace = world.workspace
	base.Enum = D.Enum
	base.Instance = table.freeze({
		new = lib.new,
		fromExisting = function(inst)
			local c = lib.create(inst.ClassName)
			local src, dst = lib.rec(inst), lib.rec(c)
			for k, v in pairs(src.props) do
				dst.props[k] = v
			end
			for k, v in pairs(src.attrs) do
				dst.attrs[k] = v
			end
			dst.name = src.name
			return c
		end,
	})
	for _, name in ipairs({
		"Vector3", "Vector2", "CFrame", "Color3", "UDim", "UDim2", "Rect", "NumberRange", "NumberSequence",
		"NumberSequenceKeypoint", "ColorSequence", "ColorSequenceKeypoint", "TweenInfo", "BrickColor", "Font",
		"Random", "Ray", "Region3", "RaycastParams", "OverlapParams", "PhysicalProperties",
	}) do
		base[name] = D[name]
	end
	local dt = table.clone(D.DateTime)
	dt.now = function()
		return D._dtMillis(sched:now() * 1000)
	end
	base.DateTime = table.freeze(dt)

	base.UserSettings = function()
		return world:_singleton("UserSettings")
	end
	base.settings = function()
		return world:_singleton("GlobalSettings")
	end
	return base
end

local function realmGlobals(world, realm)
	local rg = world.realmGlobals[realm]
	if rg == nil then
		rg = { _G = {}, shared = {} }
		world.realmGlobals[realm] = rg
	end
	return rg
end
Env.realmGlobals = realmGlobals

-- Environment for one script instance in the current realm.
function Env.build(world, script, requireFn)
	local base = world.envBase
	local sched = world.scheduler
	local lib = world.lib
	local env = {}
	for k, v in pairs(base) do
		env[k] = v
	end
	local rg = realmGlobals(world, sched:currentRealm())
	env._G = rg._G
	env.shared = rg.shared
	env.script = script
	env.require = requireFn
	local who = scriptName(script)
	env.wait = function(t)
		lib.warnOnce("wait:" .. who, "deprecated global 'wait' used in " .. who .. " (use task.wait)")
		local e = sched:wait(t == nil and 0.03 or t)
		return e, sched:elapsed()
	end
	env.spawn = function(f)
		lib.warnOnce("spawn:" .. who, "deprecated global 'spawn' used in " .. who .. " (use task.spawn / task.defer)")
		return sched:delay(0.03, f)
	end
	env.delay = function(t, f)
		lib.warnOnce("delay:" .. who, "deprecated global 'delay' used in " .. who .. " (use task.delay)")
		return sched:delay(t, f)
	end
	return env
end

return Env
