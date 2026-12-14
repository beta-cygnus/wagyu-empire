--!nonstrict
-- M3b ContextActionService: per-realm action bindings with priorities (higher first, then most recently
-- bound), dispatched by world:key. A handler returning Enum.ContextActionResult.Pass lets the input
-- continue to the next binding; anything else (including nil or a yielding handler) sinks it.
-- world.input.action(player, actionName, state?) invokes a bound action directly (touch button press).
return function(world, Instance, D, Enum)
	local m3b = world.m3b or {}
	world.m3b = m3b
	if m3b.ContextActionService then
		return m3b.ContextActionService
	end
	local Parts = require("./Parts")(world, Instance, D, Enum)
	local U = Parts.util
	local lib = Instance
	local M = {}
	m3b.ContextActionService = M
	local sched = world.scheduler
	local DEFAULT_PRIORITY = 2000
	local bindings = {} -- realm -> { binding }
	M.bindings = bindings
	local seq = 0

	local function list(realm)
		local l = bindings[realm]
		if l == nil then
			l = {}
			bindings[realm] = l
		end
		return l
	end

	local function sortList(l)
		table.sort(l, function(a, b)
			if a.priority ~= b.priority then
				return a.priority > b.priority
			end
			return a.seq > b.seq
		end)
	end

	local function unbind(realm, name)
		local l = list(realm)
		for i = #l, 1, -1 do
			if l[i].name == name then
				table.remove(l, i)
			end
		end
	end

	local function bind(name, fn, touch, priority, ...)
		if type(name) ~= "string" then
			error("invalid argument #1 to 'BindAction' (string expected)", 3)
		end
		if type(fn) ~= "function" then
			error("invalid argument #2 to 'BindAction' (function expected)", 3)
		end
		local inputs = { ... }
		for i, v in ipairs(inputs) do
			if D.typeof(v) ~= "EnumItem" then
				error("invalid argument #" .. tostring(i + 3) .. " to 'BindAction' (EnumItem expected, got " .. D.typeof(v) .. ")", 3)
			end
		end
		local realm = sched:currentRealm()
		unbind(realm, name)
		seq = seq + 1
		local l = list(realm)
		table.insert(l, {
			name = name,
			fn = fn,
			touch = touch == true,
			priority = tonumber(priority) or DEFAULT_PRIORITY,
			seq = seq,
			inputs = inputs,
			title = nil,
			description = nil,
			image = nil,
		})
		sortList(l)
	end

	local function info(b, stackOrder)
		return {
			inputTypes = table.clone(b.inputs),
			priorityLevel = b.priority,
			stackOrder = stackOrder,
			createTouchButton = b.touch,
			title = b.title,
			description = b.description,
			image = b.image,
		}
	end

	local function find(realm, name)
		for i, b in ipairs(list(realm)) do
			if b.name == name then
				return b, i
			end
		end
		return nil
	end

	local function matches(b, io)
		local kc = lib.rawGet(io, "KeyCode")
		local ut = lib.rawGet(io, "UserInputType")
		for _, x in ipairs(b.inputs) do
			if x == kc or x == ut then
				return true
			end
		end
		return false
	end

	-- Runs the handler in the realm; returns the first result, or nil when it errored or yielded.
	local function call(realm, b, state, io)
		local res = nil
		sched:spawnRealm(realm, function()
			res = table.pack(b.fn(b.name, state, io))
		end)
		return res and res[1]
	end

	-- Dispatch one input to the bindings of `realm`; returns true when it was sunk.
	function M.dispatch(realm, io)
		local l = bindings[realm]
		if l == nil or #l == 0 then
			return false
		end
		local state = lib.rawGet(io, "UserInputState")
		for _, b in ipairs(table.clone(l)) do
			if matches(b, io) then
				local r = call(realm, b, state, io)
				if r ~= Enum.ContextActionResult.Pass then
					return true
				end
			end
		end
		return false
	end

	lib.registerMethods("ContextActionService", {
		BindAction = function(_self, name, fn, touch, ...)
			bind(name, fn, touch, DEFAULT_PRIORITY, ...)
		end,
		BindActionAtPriority = function(_self, name, fn, touch, priority, ...)
			bind(name, fn, touch, priority, ...)
		end,
		BindActionToInputTypes = function(_self, name, fn, touch, ...)
			bind(name, fn, touch, DEFAULT_PRIORITY, ...)
		end,
		UnbindAction = function(_self, name)
			unbind(sched:currentRealm(), name)
		end,
		UnbindAllActions = function()
			bindings[sched:currentRealm()] = {}
		end,
		GetBoundActionInfo = function(_self, name)
			local b, i = find(sched:currentRealm(), name)
			if b == nil then
				return {}
			end
			return info(b, i)
		end,
		GetAllBoundActionInfo = function()
			local out = {}
			for i, b in ipairs(list(sched:currentRealm())) do
				out[b.name] = info(b, i)
			end
			return out
		end,
		SetTitle = function(_self, name, title)
			local b = find(sched:currentRealm(), name)
			if b then
				b.title = title
			end
		end,
		SetDescription = function(_self, name, d)
			local b = find(sched:currentRealm(), name)
			if b then
				b.description = d
			end
		end,
		SetImage = function(_self, name, image)
			local b = find(sched:currentRealm(), name)
			if b then
				b.image = image
			end
		end,
		SetPosition = function(_self, name, pos)
			local b = find(sched:currentRealm(), name)
			if b then
				b.position = pos
			end
		end,
		GetButton = function()
			return nil
		end,
		GetCurrentLocalToolIcon = function()
			return ""
		end,
		BindActivate = function() end,
		UnbindActivate = function() end,
		CallFunction = function(_self, name, state, io)
			local realm = sched:currentRealm()
			local b = find(realm, name)
			if b then
				return call(realm, b, state, io)
			end
			return nil
		end,
		FireActionButtonFoundSignal = function() end,
	})

	world.input = world.input or {}
	function world.input.action(player, name, state)
		local realm = world:realmOf(player)
		local b = find(realm, name)
		if b == nil then
			return false
		end
		state = state or Enum.UserInputState.Begin
		local uis = m3b.UserInputService
		local io = uis and uis.inputObject({ UserInputType = Enum.UserInputType.Touch, UserInputState = state }) or nil
		call(realm, b, state, io)
		world:flush()
		return true
	end

	U.retrofit()
	return M
end
