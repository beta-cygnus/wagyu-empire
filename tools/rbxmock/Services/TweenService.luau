--!nonstrict
-- M3b TweenService: Create validates instance / TweenInfo / goals (property exists, type matches, type is
-- tweenable); Tween objects with Play / Pause / Cancel, PlaybackState, Completed(Enum.PlaybackState).
-- Values advance on the virtual clock from a world step hook (after RunService events, before deferred
-- threads), for number, boolean / EnumItem (switch at the end), Vector2, Vector3, UDim, UDim2, Color3, Rect,
-- CFrame. Every EasingStyle x EasingDirection with exact end values; RepeatCount (-1 = forever), Reverses,
-- DelayTime (applied before every repetition). A newer tween playing on the same instance and property
-- cancels the older one. Also TweenService:GetValue / SmoothDamp and the legacy GuiObject:TweenPosition /
-- TweenSize / TweenSizeAndPosition.
return function(world, Instance, D, Enum)
	local m3b = world.m3b or {}
	world.m3b = m3b
	if m3b.TweenService then
		return m3b.TweenService
	end
	local Parts = require("./Parts")(world, Instance, D, Enum)
	local U = Parts.util
	local lib = Instance
	local M = {}
	m3b.TweenService = M
	local UD = D.UDim
	local sched = world.scheduler
	local PI = math.pi

	---------------------------------------------------------------- easing
	local function bounceOut(t)
		local n1, d1 = 7.5625, 2.75
		if t < 1 / d1 then
			return n1 * t * t
		elseif t < 2 / d1 then
			t = t - 1.5 / d1
			return n1 * t * t + 0.75
		elseif t < 2.5 / d1 then
			t = t - 2.25 / d1
			return n1 * t * t + 0.9375
		end
		t = t - 2.625 / d1
		return n1 * t * t + 0.984375
	end
	local C1 = 1.70158
	local C3 = C1 + 1
	local C4 = (2 * PI) / 3
	local IN = {
		Linear = function(t)
			return t
		end,
		Sine = function(t)
			return 1 - math.cos(t * PI / 2)
		end,
		Quad = function(t)
			return t * t
		end,
		Cubic = function(t)
			return t * t * t
		end,
		Quart = function(t)
			return t * t * t * t
		end,
		Quint = function(t)
			return t * t * t * t * t
		end,
		Exponential = function(t)
			if t <= 0 then
				return 0
			end
			return 2 ^ (10 * t - 10)
		end,
		Circular = function(t)
			return 1 - math.sqrt(math.max(0, 1 - t * t))
		end,
		Back = function(t)
			return C3 * t * t * t - C1 * t * t
		end,
		Elastic = function(t)
			if t <= 0 then
				return 0
			elseif t >= 1 then
				return 1
			end
			return -(2 ^ (10 * t - 10)) * math.sin((t * 10 - 10.75) * C4)
		end,
		Bounce = function(t)
			return 1 - bounceOut(1 - t)
		end,
	}
	M.IN = IN

	function M.ease(alpha, style, direction)
		local a = tonumber(alpha) or 0
		if a <= 0 then
			return 0
		elseif a >= 1 then
			return 1
		end
		local sname = style and style.Name or "Quad"
		local dname = direction and direction.Name or "Out"
		local f = IN[sname]
		if f == nil then
			f = IN.Quad
		end
		if dname == "In" then
			return f(a)
		elseif dname == "Out" then
			return 1 - f(1 - a)
		end
		if a < 0.5 then
			return f(2 * a) / 2
		end
		return 1 - f(2 - 2 * a) / 2
	end

	---------------------------------------------------------------- value types
	local TWEENABLE = {
		number = true, boolean = true, CFrame = true, Rect = true, Color3 = true, UDim = true, UDim2 = true,
		Vector2 = true, Vector3 = true, EnumItem = true, Vector2int16 = true,
	}
	local DISCRETE = { boolean = true, EnumItem = true }
	local DBTYPE = { float = "number", double = "number", int = "number", int64 = "number", number = "number", bool = "boolean", boolean = "boolean" }

	local function lerp(a, b, t, ty)
		if ty == "number" then
			return a + (b - a) * t
		elseif ty == "UDim" then
			return UD.new(a.Scale + (b.Scale - a.Scale) * t, a.Offset + (b.Offset - a.Offset) * t)
		elseif ty == "Rect" then
			return D.Rect.new(a.Min:Lerp(b.Min, t), a.Max:Lerp(b.Max, t))
		elseif ty == "Vector2int16" then
			return b
		end
		return a:Lerp(b, t)
	end
	M.lerp = lerp

	local function readProp(inst, key)
		local rec = lib.rec(inst)
		local g = lib.resolve("getters", rec.class, key)
		if g then
			return g(inst)
		end
		return U.P(inst, key, nil)
	end

	---------------------------------------------------------------- tween objects
	local active = {} -- ordered list of tween records
	M.active = active
	local byInst = setmetatable({}, { __mode = "k" }) -- target -> { tween records }

	local function recOf(tween)
		return lib.rec(tween).internal.tw
	end

	local function setState(tw, state)
		if tw.state ~= state then
			tw.state = state
			U.notify(tw.proxy, "PlaybackState")
		end
	end

	local function removeActive(tw)
		for i = #active, 1, -1 do
			if active[i] == tw then
				table.remove(active, i)
			end
		end
	end

	local function apply(tw, key, value)
		local ok, err = pcall(function()
			tw.target[key] = value
		end)
		if not ok then
			tw.failed = true
			world:_error("Tween could not set " .. key .. " on " .. lib.fullName(tw.target) .. ": " .. tostring(err), "", "mock")
		end
	end

	local function captureStart(tw)
		for _, p in ipairs(tw.props) do
			local cur = readProp(tw.target, p.key)
			if cur == nil or D.typeof(cur) ~= p.type then
				cur = p.goal
			end
			p.start = cur
		end
		tw.started = true
	end

	local function finish(tw, state)
		removeActive(tw)
		tw.elapsed = 0
		tw.started = false
		setState(tw, state)
		lib.fire(tw.proxy, "Completed", state)
	end

	local function cancel(tw, silent)
		if tw.state == Enum.PlaybackState.Playing or tw.state == Enum.PlaybackState.Delayed or tw.state == Enum.PlaybackState.Paused then
			removeActive(tw)
			tw.elapsed = 0
			tw.started = false
			setState(tw, Enum.PlaybackState.Cancelled)
			if not silent then
				lib.fire(tw.proxy, "Completed", Enum.PlaybackState.Cancelled)
			end
			return true
		end
		return false
	end

	local function advance(tw, dt)
		if not U.isLive(tw.target) then
			removeActive(tw)
			setState(tw, Enum.PlaybackState.Cancelled)
			return
		end
		tw.elapsed = tw.elapsed + dt
		local info = tw.info
		local T = math.max(0, info.Time)
		local delay = math.max(0, info.DelayTime)
		local legs = info.Reverses and 2 or 1
		local cycle = delay + T * legs
		local rc = info.RepeatCount
		local reps = rc < 0 and math.huge or (math.floor(rc) + 1)
		local e = tw.elapsed
		if reps ~= math.huge and e >= cycle * reps - 1e-9 then
			if not tw.started then
				captureStart(tw)
			end
			for _, p in ipairs(tw.props) do
				apply(tw, p.key, info.Reverses and p.start or p.goal)
			end
			finish(tw, Enum.PlaybackState.Completed)
			return
		end
		if cycle <= 0 then
			-- infinite repetitions of a zero-length tween: hold the goal
			if not tw.started then
				captureStart(tw)
			end
			for _, p in ipairs(tw.props) do
				apply(tw, p.key, p.goal)
			end
			setState(tw, Enum.PlaybackState.Playing)
			return
		end
		local rep = math.floor(e / cycle)
		local within = e - rep * cycle
		if within < delay then
			setState(tw, Enum.PlaybackState.Delayed)
			return
		end
		setState(tw, Enum.PlaybackState.Playing)
		if not tw.started then
			captureStart(tw)
		end
		local lt = within - delay
		local leg, u
		if T > 0 then
			leg = math.min(math.floor(lt / T), legs - 1)
			u = math.clamp((lt - leg * T) / T, 0, 1)
		else
			leg, u = legs - 1, 1
		end
		if leg == 1 then
			u = 1 - u
		end
		local a = M.ease(u, info.EasingStyle, info.EasingDirection)
		for _, p in ipairs(tw.props) do
			if DISCRETE[p.type] then
				apply(tw, p.key, u >= 1 and p.goal or p.start)
			else
				apply(tw, p.key, lerp(p.start, p.goal, a, p.type))
			end
		end
	end

	function M.step(dt)
		if #active == 0 then
			return
		end
		for _, tw in ipairs(table.clone(active)) do
			if table.find(active, tw) then
				advance(tw, dt)
			end
		end
	end
	world:addStepHook(M.step)

	local function play(tw)
		if not U.isLive(tw.proxy) then
			return
		end
		local st = tw.state
		if st == Enum.PlaybackState.Playing or st == Enum.PlaybackState.Delayed then
			return
		end
		-- newer tween wins on shared properties
		local list = byInst[tw.target]
		if list then
			for _, other in ipairs(table.clone(list)) do
				if other ~= tw and table.find(active, other) then
					for _, p in ipairs(tw.props) do
						if other.keys[p.key] then
							cancel(other, false)
							break
						end
					end
				end
			end
		end
		if st ~= Enum.PlaybackState.Paused then
			tw.elapsed = 0
			tw.started = false
		end
		table.insert(active, tw)
		if tw.elapsed < math.max(0, tw.info.DelayTime) then
			setState(tw, Enum.PlaybackState.Delayed)
		else
			setState(tw, Enum.PlaybackState.Playing)
		end
		if not tw.started and tw.info.DelayTime <= 0 then
			captureStart(tw)
		end
	end

	local function validate(inst, info, goals, level)
		level = (level or 2) + 1
		if not lib.is(inst) then
			error("Unable to cast value to Object", level)
		end
		if D.typeof(info) ~= "TweenInfo" then
			error("Unable to cast value to TweenInfo", level)
		end
		if type(goals) ~= "table" then
			error("Unable to cast to Dictionary", level)
		end
		local rec = lib.rec(inst)
		local def = lib.classDef(rec.class)
		local keys = {}
		for k in pairs(goals) do
			if type(k) ~= "string" then
				error("Unable to cast to Dictionary", level)
			end
			table.insert(keys, k)
		end
		table.sort(keys)
		local props = {}
		for _, key in ipairs(keys) do
			local goal = goals[key]
			local gt = D.typeof(goal)
			local hasGetter = lib.resolve("getters", rec.class, key) ~= nil
			local cur = readProp(inst, key)
			local ptype
			if def then
				local pd = def.props[key]
				if pd == nil and not hasGetter then
					error("TweenService:Create no property named '" .. key .. "' for object '" .. rec.name .. "'", level)
				end
				if pd then
					ptype = DBTYPE[pd.type] or pd.type
					if pd.readonly then
						error("TweenService:Create property named '" .. key .. "' on object '" .. rec.name .. "' is read-only", level)
					end
				end
			end
			if ptype == nil and cur ~= nil then
				ptype = D.typeof(cur)
			end
			if ptype == nil and lib.resolve("methods", rec.class, key) then
				error("TweenService:Create no property named '" .. key .. "' for object '" .. rec.name .. "'", level)
			end
			if ptype ~= nil and (string.sub(ptype, 1, 5) == "Enum." or ptype == "EnumItem") then
				if gt ~= "EnumItem" then
					error("TweenService:Create property named '" .. key .. "' cannot be tweened due to type mismatch (property is a 'EnumItem', but given type is '" .. gt .. "')", level)
				end
				ptype = "EnumItem"
			end
			if ptype ~= nil and not TWEENABLE[ptype] then
				error("TweenService:Create property named '" .. key .. "' on object '" .. rec.name .. "' is not tweenable", level)
			end
			if not TWEENABLE[gt] then
				error("TweenService:Create property named '" .. key .. "' cannot be tweened due to type mismatch (property is a '" .. tostring(ptype or gt) .. "', but given type is '" .. gt .. "')", level)
			end
			if ptype ~= nil and ptype ~= gt then
				error("TweenService:Create property named '" .. key .. "' cannot be tweened due to type mismatch (property is a '" .. ptype .. "', but given type is '" .. gt .. "')", level)
			end
			table.insert(props, { key = key, goal = goal, type = gt, start = nil })
		end
		return props
	end

	local function create(inst, info, goals, level)
		local props = validate(inst, info, goals, (level or 2) + 1)
		local tween = lib.create("Tween")
		local keys = {}
		for _, p in ipairs(props) do
			keys[p.key] = true
		end
		local tw = {
			proxy = tween, target = inst, info = info, props = props, keys = keys,
			state = Enum.PlaybackState.Begin, elapsed = 0, started = false,
		}
		lib.rec(tween).internal.tw = tw
		lib.rawSet(tween, "Instance", inst)
		lib.rawSet(tween, "TweenInfo", info)
		local list = byInst[inst]
		if list == nil then
			list = {}
			byInst[inst] = list
		end
		table.insert(list, tw)
		return tween
	end
	M.create = create

	U.readonly("TweenBase", {
		PlaybackState = function(self)
			local tw = recOf(self)
			return tw and tw.state or Enum.PlaybackState.Begin
		end,
	})
	lib.registerSetters("Tween", {
		Instance = function()
			error("Unable to assign property Instance. Property is read only", 3)
		end,
		TweenInfo = function()
			error("Unable to assign property TweenInfo. Property is read only", 3)
		end,
	})
	lib.registerMethods("TweenBase", {
		Play = function(self)
			local tw = recOf(self)
			if tw then
				play(tw)
			end
		end,
		Pause = function(self)
			local tw = recOf(self)
			if tw and (tw.state == Enum.PlaybackState.Playing or tw.state == Enum.PlaybackState.Delayed) then
				removeActive(tw)
				setState(tw, Enum.PlaybackState.Paused)
			end
		end,
		Cancel = function(self)
			local tw = recOf(self)
			if tw then
				cancel(tw, false)
			end
		end,
	})
	table.insert(lib.destroyHooks, function(inst)
		local i = lib.rec(inst).internal
		if i and i.tw then
			removeActive(i.tw)
		end
	end)

	lib.registerMethods("TweenService", {
		Create = function(_self, inst, info, goals)
			return create(inst, info, goals, 2)
		end,
		GetValue = function(_self, alpha, style, direction)
			if type(alpha) ~= "number" then
				error("invalid argument #1 to 'GetValue' (number expected)", 2)
			end
			return M.ease(alpha, style, direction)
		end,
		SmoothDamp = function(_self, current, target, velocity, smoothTime, maxSpeed, dt)
			smoothTime = math.max(0.0001, tonumber(smoothTime) or 0.0001)
			maxSpeed = tonumber(maxSpeed) or math.huge
			dt = tonumber(dt) or (1 / 60)
			local omega = 2 / smoothTime
			local x = omega * dt
			local ex = 1 / (1 + x + 0.48 * x * x + 0.235 * x * x * x)
			local change = current - target
			local maxChange = maxSpeed * smoothTime
			local isNum = type(current) == "number"
			local mag = isNum and math.abs(change) or change.Magnitude
			if mag > maxChange and mag > 0 then
				change = change * (maxChange / mag)
			end
			local t2 = current - change
			local temp = (velocity + change * omega) * dt
			local newVel = (velocity - temp * omega) * ex
			local out = t2 + (change + temp) * ex
			return out, newVel
		end,
	})

	---------------------------------------------------------------- legacy GuiObject tweens
	local legacy = setmetatable({}, { __mode = "k" }) -- gui -> tween record
	local function legacyTween(gui, goals, dir, style, time, override, callback)
		local cur = legacy[gui]
		if cur and table.find(active, cur) then
			if not override then
				return false
			end
			cancel(cur, false)
		end
		local info = D.TweenInfo.new(tonumber(time) or 1, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out)
		local tween = create(gui, info, goals, 3)
		local tw = recOf(tween)
		legacy[gui] = tw
		if type(callback) == "function" then
			local conn
			conn = lib.signal(tween, "Completed"):Connect(function(state)
				conn:Disconnect()
				callback(state == Enum.PlaybackState.Completed and Enum.TweenStatus.Completed or Enum.TweenStatus.Canceled)
			end)
		end
		play(tw)
		return true
	end
	local function asEnum(v, enumName)
		if v == nil then
			return nil
		end
		if D.typeof(v) == "EnumItem" then
			return v
		end
		local e = Enum[enumName]
		return (type(v) == "string" and e:FromName(v)) or (type(v) == "number" and e:FromValue(v)) or nil
	end
	lib.registerMethods("GuiObject", {
		TweenPosition = function(self, endPos, dir, style, time, override, callback)
			return legacyTween(self, { Position = endPos }, asEnum(dir, "EasingDirection"), asEnum(style, "EasingStyle"), time, override, callback)
		end,
		TweenSize = function(self, endSize, dir, style, time, override, callback)
			return legacyTween(self, { Size = endSize }, asEnum(dir, "EasingDirection"), asEnum(style, "EasingStyle"), time, override, callback)
		end,
		TweenSizeAndPosition = function(self, endSize, endPos, dir, style, time, override, callback)
			return legacyTween(self, { Size = endSize, Position = endPos }, asEnum(dir, "EasingDirection"), asEnum(style, "EasingStyle"), time, override, callback)
		end,
	})

	world.tweens = M
	return M
end
