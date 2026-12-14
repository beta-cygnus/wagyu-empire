--!strict
-- CameraDirector (G13b): flies the camera to a cow, a building, a ranch, a hint or a point, and back.
--   While focused the camera is Scriptable; G13b is the only code that changes CameraType.
--   Release: clear(), hold expiry, player input (move keys, jump, right-drag, wheel, touch, thumbsticks) unless
--   releaseOnInput == false, the target vanishing for 0.5 s, or a respawn. Release flies back (0.35 s) to where
--   the camera was, shifted by how far the character moved, then hands control back (Custom, Humanoid subject).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Signal = require(Shared:WaitForChild("Core"):WaitForChild("Lib"):WaitForChild("Signal"))

local WorldCore = require(script.Parent.WorldCore)
local WorldTuning = require(script.Parent.WorldTuning)
local WorldMath = require(script.Parent.WorldMath)
local PlotData = require(script.Parent.PlotData)
local CowAnimator = require(script.Parent.CowAnimator)
local RanchRenderer = require(script.Parent.RanchRenderer)
local BuildingKit = require(script.Parent.BuildingKit)

export type FocusTarget = {
	kind: string, -- "cow" | "facility" | "plot" | "hint" | "point"
	id: string?,
	plotIndex: number?,
	position: Vector3?,
}

export type FocusOpts = {
	distance: number?, -- 6..400
	pitch: number?, -- degrees above the horizon, 5..85
	yaw: number?, -- world yaw in degrees (default: keep the camera's current heading)
	duration: number?, -- 0..3 s (0 with reduced motion)
	hold: number?, -- auto release after 0.5..120 s
	follow: boolean?, -- track a moving target (default true for cows)
	highlight: boolean?, -- gold ring under the target (default true)
	releaseOnInput: boolean?, -- default true
	screenOffset: Vector2?, -- target position on screen in viewport fractions from the centre, -0.4..0.4 each
}

local CameraDirector = {}
CameraDirector.order = 60
CameraDirector.changed = Signal.new() -- (target: FocusTarget?)

local BIND = "WE_WorldCamera"
local DEFAULTS = {
	cow = { pitch = 24 },
	facility = { pitch = 30 },
	plot = { pitch = 42 },
	hint = { pitch = 26 },
	point = { distance = 20, pitch = 26 },
}

local initialized = false
local mode = "idle" -- "idle" | "focus" | "return"
local target: FocusTarget? = nil
local opts: FocusOpts = {}
local fromCF = CFrame.identity
local savedCF = CFrame.identity
local savedChar: Vector3? = nil
local flightT = 0
local flightDur = 0
local yawRad = 0
local holdUntil: number? = nil
local goneSince: number? = nil
local frozenGoal: CFrame? = nil
local ring: BasePart? = nil
local bound = false

-- Look-at point, default distance and whether the target moves
local function resolve(t: FocusTarget): (Vector3?, number, boolean)
	if t.kind == "cow" and type(t.id) == "string" then
		local agent = RanchRenderer.localAgent(t.id)
		if agent then
			local s = agent.cow.scale
			return CowAnimator.positionOf(agent) + Vector3.new(0, 2.2 * s, 0), 16 * math.max(0.7, s), true
		end
		return nil, 0, true
	elseif t.kind == "facility" and type(t.id) == "string" then
		local index = t.plotIndex or RanchRenderer.localIndex()
		local geo = if index then PlotData.geometry(index) else nil
		local pad = if geo then geo.pads[t.id] else nil
		if pad == nil then
			return nil, 0, false
		end
		local model = RanchRenderer.getBuilding(index, t.id)
		local h = if model then BuildingKit.heightOf(model) else 4
		return pad.cframe.Position + Vector3.new(0, h * 0.4, 0), 1.2 * math.max(pad.size.X, pad.size.Y) + 16, false
	elseif t.kind == "plot" and type(t.plotIndex) == "number" then
		local geo = PlotData.geometry(t.plotIndex)
		if geo == nil then
			return nil, 0, false
		end
		local p = geo.pasture
		return p.cframe.Position, 0.9 * math.max(p.size.X, p.size.Y) + 50, false
	elseif t.kind == "hint" and type(t.id) == "string" then
		local inst = WorldCore.getHint(t.id)
		if inst and inst:IsA("BasePart") then
			local moving = inst:GetAttribute("CowId") ~= nil
			return inst.Position, if moving then 14 else 20, moving
		elseif inst and inst:IsA("Model") then
			return inst:GetPivot().Position, 20, false
		end
		return nil, 0, false
	elseif t.kind == "point" and typeof(t.position) == "Vector3" then
		return t.position, 20, false
	end
	return nil, 0, false
end

local function goalFor(p: Vector3, defaultDistance: number): CFrame
	local d = math.clamp(opts.distance or defaultDistance, 6, 400)
	local def = DEFAULTS[(target :: FocusTarget).kind] or DEFAULTS.point
	local pitch = math.rad(math.clamp(opts.pitch or def.pitch, 5, 85))
	local dir = Vector3.new(math.sin(yawRad) * math.cos(pitch), math.sin(pitch), math.cos(yawRad) * math.cos(pitch))
	local cf = CFrame.lookAt(p + dir * d, p)
	local so = opts.screenOffset
	if so then
		local cam = workspace.CurrentCamera
		local vfov = math.rad(if cam then cam.FieldOfView else 70)
		local vp = if cam then cam.ViewportSize else Vector2.new(16, 9)
		local aspect = if vp.Y > 0 then vp.X / vp.Y else 16 / 9
		local h = 2 * d * math.tan(vfov / 2)
		local w = h * aspect
		local sx = math.clamp(so.X, -0.4, 0.4)
		local sy = math.clamp(so.Y, -0.4, 0.4)
		cf = cf * CFrame.new(-sx * w, sy * h, 0)
	end
	return cf
end

local function setRing(p: Vector3?, size: number)
	local r = ring
	if p == nil or opts.highlight == false or size <= 0 then
		if r then
			r.Transparency = 1
		end
		return
	end
	if r == nil then
		local part = WorldCore.part(Vector3.new(0.15, 6, 6), CFrame.new(0, -50, 0), WorldCore.color("gold"), { shape = "Cylinder", name = "FocusRing", transparency = 1 })
		part.Material = Enum.Material.Neon
		part.Parent = WorldCore.folder("Effects")
		ring = part
		r = part
	end
	local rr = r :: BasePart
	rr.Transparency = 0.4
	rr.Size = Vector3.new(0.15, size, size)
	-- ground below the look-at point
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { WorldCore.root() }
	local hit = workspace:Raycast(p + Vector3.new(0, 2, 0), Vector3.new(0, -40, 0), params)
	local y = if hit then hit.Position.Y + 0.1 else p.Y - 2
	rr.CFrame = CFrame.new(p.X, y, p.Z) * CFrame.Angles(0, 0, math.rad(90))
end

local function unbind()
	if bound then
		RunService:UnbindFromRenderStep(BIND)
		bound = false
	end
end

local function restoreDefaultCamera()
	local cam = workspace.CurrentCamera
	if cam then
		cam.CameraType = Enum.CameraType.Custom
		local char = Players.LocalPlayer.Character
		local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
		if hum then
			cam.CameraSubject = hum
		end
	end
end

local function finishRelease()
	unbind()
	mode = "idle"
	restoreDefaultCamera()
end

local renderStep: (dt: number) -> ()

local function ensureBound()
	if not bound then
		RunService:BindToRenderStep(BIND, Enum.RenderPriority.Camera.Value + 1, function(dt: number)
			renderStep(dt)
		end)
		bound = true
	end
end

function CameraDirector.clear(instant: boolean?)
	if mode ~= "focus" then
		return
	end
	target = nil
	holdUntil = nil
	goneSince = nil
	setRing(nil, 0)
	WorldCore.fire(CameraDirector.changed, nil)
	local cam = workspace.CurrentCamera
	if cam == nil then
		finishRelease()
		return
	end
	local back = savedCF
	local hrp = WorldCore.characterRoot()
	if hrp and savedChar then
		back = back + (hrp.Position - (savedChar :: Vector3))
	end
	if instant or WorldCore.reducedMotion() then
		cam.CFrame = back
		finishRelease()
		return
	end
	mode = "return"
	fromCF = cam.CFrame
	frozenGoal = back
	flightT = 0
	flightDur = WorldTuning.FOCUS_RETURN
	ensureBound()
end

renderStep = function(dt: number)
	local cam = workspace.CurrentCamera
	if cam == nil then
		return
	end
	if mode == "return" then
		flightT += dt
		local k = if flightDur > 0 then math.clamp(flightT / flightDur, 0, 1) else 1
		cam.CFrame = fromCF:Lerp(frozenGoal or fromCF, WorldMath.easeInOut(k))
		if k >= 1 then
			finishRelease()
		end
		return
	end
	if mode ~= "focus" or target == nil then
		return
	end
	if cam.CameraType ~= Enum.CameraType.Scriptable then
		cam.CameraType = Enum.CameraType.Scriptable
	end
	local now = os.clock()
	if holdUntil and now >= (holdUntil :: number) then
		CameraDirector.clear(false)
		return
	end
	local p, dist, moving = resolve(target :: FocusTarget)
	if p == nil then
		goneSince = goneSince or now
		if now - (goneSince :: number) >= 0.5 then
			CameraDirector.clear(false)
		end
		return
	end
	goneSince = nil
	local follow = if opts.follow == nil then moving else opts.follow
	local goal: CFrame
	if follow or frozenGoal == nil then
		goal = goalFor(p :: Vector3, dist)
		if not follow then
			frozenGoal = goal
		end
	else
		goal = frozenGoal :: CFrame
	end
	flightT += dt
	local k = if flightDur > 0 then math.clamp(flightT / flightDur, 0, 1) else 1
	cam.CFrame = if k >= 1 then goal else fromCF:Lerp(goal, WorldMath.easeInOut(k))
	local t = target :: FocusTarget
	setRing(p, if t.kind == "cow" then 7 elseif t.kind == "plot" then 0 else 10)
end

-- Start (or retarget) a focus. true = the target resolved and the move started.
function CameraDirector.focus(t: FocusTarget, o: FocusOpts?): boolean
	if type(t) ~= "table" or type(t.kind) ~= "string" then
		return false
	end
	local cam = workspace.CurrentCamera
	if cam == nil then
		return false
	end
	local p = resolve(t)
	if p == nil then
		return false
	end
	if mode ~= "focus" then
		savedCF = cam.CFrame
		local hrp = WorldCore.characterRoot()
		savedChar = if hrp then hrp.Position else nil
	end
	target = t
	opts = if type(o) == "table" then o else {}
	local look = cam.CFrame.LookVector
	if type(opts.yaw) == "number" then
		yawRad = math.rad(opts.yaw :: number)
	else
		yawRad = math.atan2(-look.X, -look.Z)
	end
	fromCF = cam.CFrame
	frozenGoal = nil
	flightT = 0
	flightDur = if WorldCore.reducedMotion() then 0 else math.clamp(opts.duration or WorldTuning.FOCUS_DURATION, 0, 3)
	holdUntil = if type(opts.hold) == "number" then os.clock() + math.clamp(opts.hold :: number, 0.5, 120) else nil
	goneSince = nil
	mode = "focus"
	cam.CameraType = Enum.CameraType.Scriptable
	ensureBound()
	WorldCore.sound("focus")
	WorldCore.fire(CameraDirector.changed, t)
	return true
end

function CameraDirector.current(): FocusTarget?
	return if mode == "focus" then target else nil
end

function CameraDirector.isFocused(): boolean
	return mode == "focus"
end

local MOVE_KEYS = {
	[Enum.KeyCode.W] = true,
	[Enum.KeyCode.A] = true,
	[Enum.KeyCode.S] = true,
	[Enum.KeyCode.D] = true,
	[Enum.KeyCode.Up] = true,
	[Enum.KeyCode.Down] = true,
	[Enum.KeyCode.Left] = true,
	[Enum.KeyCode.Right] = true,
	[Enum.KeyCode.Space] = true,
	[Enum.KeyCode.ButtonA] = true,
}

local function userMoved()
	if mode == "focus" and opts.releaseOnInput ~= false then
		CameraDirector.clear(false)
	end
end

function CameraDirector.init(app: any)
	if initialized then
		return
	end
	initialized = true
	WorldCore.init(app)
	RanchRenderer.init(app)
	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed then
			return
		end
		if input.UserInputType == Enum.UserInputType.Keyboard or input.UserInputType == Enum.UserInputType.Gamepad1 then
			if MOVE_KEYS[input.KeyCode] then
				userMoved()
			end
		elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
			userMoved()
		end
	end)
	UserInputService.InputChanged:Connect(function(input: InputObject, processed: boolean)
		if processed then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseWheel then
			userMoved()
		elseif input.UserInputType == Enum.UserInputType.Touch then
			-- a drag or pinch releases; a plain tap keeps the focus (world taps still work while focused)
			if input.Delta.Magnitude > 6 then
				userMoved()
			end
		elseif input.KeyCode == Enum.KeyCode.Thumbstick1 or input.KeyCode == Enum.KeyCode.Thumbstick2 then
			if input.Position.Magnitude > 0.4 then
				userMoved()
			end
		end
	end)
	Players.LocalPlayer.CharacterAdded:Connect(function()
		if mode ~= "idle" then
			target = nil
			setRing(nil, 0)
			finishRelease()
			WorldCore.fire(CameraDirector.changed, nil)
		end
	end)
end

return CameraDirector
