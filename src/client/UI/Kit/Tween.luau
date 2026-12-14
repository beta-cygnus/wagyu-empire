--!strict
-- Tween (G9a): motion helpers that honour reduced motion. One shared Heartbeat drives every custom
-- animation and interval timer the Kit runs (no per-widget connections).
-- Rule: under reduced motion, movement / scaling is skipped and the end state is applied at once; colour
-- and transparency changes still happen (instantly unless `force` is passed).

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Env = require(script.Parent.Env)
local KitMath = require(script.Parent.KitMath)
local Theme = require(script.Parent.Parent.Theme)

local Tween = {}

export type TweenOpts = {
	duration: number?,
	style: Enum.EasingStyle?,
	direction: Enum.EasingDirection?,
	delay: number?,
	force: boolean?, -- animate even under reduced motion (only for small colour / opacity changes)
	onDone: (() -> ())?,
}

type Job = {
	t: number,
	duration: number,
	step: (alpha: number) -> (),
	onDone: (() -> ())?,
	style: Enum.EasingStyle,
	direction: Enum.EasingDirection,
	alive: boolean,
}
type Timer = { interval: number, acc: number, fn: (dt: number) -> (), alive: boolean }

local jobs: {Job} = {}
local timers: {Timer} = {}
local heartbeat: RBXScriptConnection? = nil

local function safeCall(fn: any, ...: any)
	local ok, err = pcall(fn, ...)
	if not ok then
		warn("[Kit] animation callback failed: " .. tostring(err))
	end
end

local function onHeartbeat(dt: number)
	local i = 1
	while i <= #jobs do
		local job = jobs[i]
		if not job.alive then
			table.remove(jobs, i)
			continue
		end
		job.t += dt
		local raw = if job.duration <= 0 then 1 else math.clamp(job.t / job.duration, 0, 1)
		local eased = TweenService:GetValue(raw, job.style, job.direction)
		safeCall(job.step, eased)
		if raw >= 1 then
			job.alive = false
			table.remove(jobs, i)
			if job.onDone then
				safeCall(job.onDone)
			end
			continue
		end
		i += 1
	end
	local j = 1
	while j <= #timers do
		local timer = timers[j]
		if not timer.alive then
			table.remove(timers, j)
			continue
		end
		timer.acc += dt
		if timer.acc >= timer.interval then
			local elapsed = timer.acc
			timer.acc = 0
			safeCall(timer.fn, elapsed)
		end
		j += 1
	end
	if #jobs == 0 and #timers == 0 and heartbeat then
		heartbeat:Disconnect()
		heartbeat = nil
	end
end

local function ensureHeartbeat()
	if heartbeat == nil then
		heartbeat = RunService.Heartbeat:Connect(onHeartbeat)
	end
end

function Tween.reducedMotion(): boolean
	return Env.reducedMotion()
end

-- Runs step(easedAlpha) every frame for `duration` seconds. Returns cancel(). Under reduced motion (unless
-- opts.force) step(1) runs immediately. onDone runs after the final step (not after cancel).
function Tween.animate(duration: number, step: (alpha: number) -> (), opts: TweenOpts?): () -> ()
	local o: TweenOpts = opts or {}
	local d = KitMath.num(duration, 0)
	if d <= 0 or (Env.reducedMotion() and not o.force) then
		safeCall(step, 1)
		if o.onDone then
			safeCall(o.onDone)
		end
		return function() end
	end
	local job: Job = {
		t = -(o.delay or 0),
		duration = d,
		step = step,
		onDone = o.onDone,
		style = o.style or Theme.Motion.easing,
		direction = o.direction or Enum.EasingDirection.Out,
		alive = true,
	}
	table.insert(jobs, job)
	ensureHeartbeat()
	return function()
		job.alive = false
	end
end

-- Calls fn(elapsed) about every `interval` seconds until stop() is called.
function Tween.every(interval: number, fn: (dt: number) -> ()): () -> ()
	local timer: Timer = { interval = math.max(0, KitMath.num(interval, 0.25)), acc = 0, fn = fn, alive = true }
	table.insert(timers, timer)
	ensureHeartbeat()
	return function()
		timer.alive = false
	end
end

-- Tweens instance properties. Returns the Tween, or nil when applied instantly (reduced motion / 0 s).
function Tween.to(instance: Instance, goals: {[string]: any}, opts: TweenOpts?): Tween?
	local o: TweenOpts = opts or {}
	local duration = KitMath.num(o.duration, Theme.Motion.base)
	if duration <= 0 or (Env.reducedMotion() and not o.force) then
		for key, value in goals do
			pcall(function()
				(instance :: any)[key] = value
			end)
		end
		if o.onDone then
			safeCall(o.onDone)
		end
		return nil
	end
	local info = TweenInfo.new(
		duration,
		o.style or Theme.Motion.easing,
		o.direction or Enum.EasingDirection.Out,
		0,
		false,
		math.max(0, o.delay or 0)
	)
	local ok, tween = pcall(function()
		return TweenService:Create(instance, info, goals)
	end)
	if not ok or tween == nil then
		warn("[Kit] Tween.to failed: " .. tostring(tween))
		return nil
	end
	local tw = tween :: Tween
	if o.onDone then
		local onDone = o.onDone
		tw.Completed:Once(function(state: Enum.PlaybackState)
			if state == Enum.PlaybackState.Completed then
				safeCall(onDone)
			end
		end)
	end
	tw:Play()
	return tw
end

-- Colour / transparency tween that still plays (briefly) under reduced motion.
function Tween.color(instance: Instance, goals: {[string]: any}, duration: number?): Tween?
	return Tween.to(instance, goals, {
		duration = duration or Theme.Motion.fast,
		style = Enum.EasingStyle.Sine,
		force = true,
	})
end

-- The one UIScale the Kit uses on a GuiObject (press feedback, pop, pulse share it).
function Tween.scaleOf(gui: GuiObject): UIScale
	local existing = gui:FindFirstChild("KitScale")
	if existing and existing:IsA("UIScale") then
		return existing
	end
	local s = Instance.new("UIScale")
	s.Name = "KitScale"
	s.Scale = 1
	s.Parent = gui
	return s
end

-- Scale bump 1 → scale → 1 (skipped under reduced motion).
function Tween.pop(gui: GuiObject, scale: number?, duration: number?)
	if Env.reducedMotion() then
		return
	end
	local s = Tween.scaleOf(gui)
	local peak = scale or 1.12
	local d = duration or 0.22
	Tween.to(s, { Scale = peak }, {
		duration = d * 0.4,
		style = Enum.EasingStyle.Quad,
		onDone = function()
			Tween.to(s, { Scale = 1 }, { duration = d * 0.6, style = Enum.EasingStyle.Back })
		end,
	})
end

-- Endless gentle breathing scale; returns stop(). No-op under reduced motion.
function Tween.pulse(gui: GuiObject, scale: number?, period: number?): () -> ()
	if Env.reducedMotion() then
		return function() end
	end
	local s = Tween.scaleOf(gui)
	local info = TweenInfo.new((period or 1.2) / 2, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
	local tw = TweenService:Create(s, info, { Scale = scale or 1.06 })
	tw:Play()
	return function()
		tw:Cancel()
		s.Scale = 1
	end
end

-- Horizontal shake around the current position, restored afterwards. Skipped under reduced motion.
function Tween.shake(gui: GuiObject, strength: number?, duration: number?)
	if Env.reducedMotion() then
		return
	end
	if gui:GetAttribute("KitShaking") then
		return
	end
	gui:SetAttribute("KitShaking", true)
	local origin = gui.Position
	local amp = strength or 6
	Tween.animate(duration or 0.3, function(a: number)
		local decay = 1 - a
		local dx = math.sin(a * math.pi * 8) * amp * decay
		gui.Position = origin + UDim2.fromOffset(math.floor(dx + 0.5), 0)
	end, {
		style = Enum.EasingStyle.Linear,
		onDone = function()
			gui.Position = origin
			gui:SetAttribute("KitShaking", nil)
		end,
	})
end

-- Fades a CanvasGroup (GroupTransparency) or a plain GuiObject's own transparency.
function Tween.fade(gui: GuiObject, visible: boolean, duration: number?, onDone: (() -> ())?)
	local target = if visible then 0 else 1
	local goals: {[string]: any} = {}
	if gui:IsA("CanvasGroup") then
		goals.GroupTransparency = target
	else
		goals.BackgroundTransparency = target
		if gui:IsA("TextLabel") or gui:IsA("TextButton") then
			goals.TextTransparency = target
		end
	end
	Tween.to(gui, goals, { duration = duration or Theme.Motion.base, style = Enum.EasingStyle.Sine, force = true, onDone = onDone })
end

-- Eases label.Text from → to. format defaults to Format.yen. Returns cancel().
function Tween.countTo(
	label: TextLabel | TextButton,
	from: number,
	to: number,
	opts: { duration: number?, format: ((n: number) -> string)? }?
): () -> ()
	local o = opts or {}
	local fmt: (n: number) -> string = o.format or Env.Format.yen
	local a0 = KitMath.num(from, 0)
	local a1 = KitMath.num(to, 0)
	if a0 == a1 then
		label.Text = fmt(a1)
		return function() end
	end
	return Tween.animate(o.duration or Theme.Motion.tick, function(alpha: number)
		local v = if alpha >= 1 then a1 else a0 + (a1 - a0) * alpha
		label.Text = fmt(v)
	end, { style = Enum.EasingStyle.Quart })
end

return Tween
