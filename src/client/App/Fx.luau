--!strict
-- Fx (G9b): app.Fx (design/specs/G9b_App.md §7.5). Every effect renders in the `fx` layer (WE_Fx.Root), never
-- catches input, honours reduced motion (setting or Roblox's own option) and low detail (Device.lowDetail()).
-- FxTarget: a GuiObject (its centre), a Vector2 in GUI pixels (AbsolutePosition space) or a Vector3 world point.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Layers = require(script.Parent.Layers)
local AppLogic = require(script.Parent.AppLogic)

local Fx = {}

type Piece = { gui: Frame, pos: Vector2, vel: Vector2, rot: number, spin: number, wobble: number }

local CONFETTI_COLORS = {
	Color3.fromHex("C8372D"),
	Color3.fromHex("D4A537"),
	Color3.fromHex("2B4162"),
	Color3.fromHex("6A994E"),
	Color3.fromHex("F5EEDC"),
}
local GOLD_COLORS = {
	Color3.fromHex("D4A537"),
	Color3.fromHex("F2D27A"),
	Color3.fromHex("B8892A"),
	Color3.fromHex("FFF1C1"),
}
local PAPER = Color3.fromHex("F5EEDC")
local INK = Color3.fromHex("1F1B18")
local GOLD = Color3.fromHex("D4A537")

local function robloxReducedMotion(): boolean
	local ok, value = pcall(function(): any
		return (GuiService :: any).ReducedMotionEnabled
	end)
	return ok and value == true
end

function Fx.new(app: any, layers: Layers.LayerSet): any
	local root = layers.fx
	local lastFlashes: { number } = {}
	local player = Players.LocalPlayer

	local api = {}

	function api.reducedMotion(): boolean
		return app.Settings.get("reducedMotion") == true or robloxReducedMotion()
	end

	local function scale(): number
		return app.Device.scale()
	end

	-- Resolves an FxTarget to dp inside the fx Root; nil when it cannot be placed (behind the camera, gone).
	local function toLocal(target: any): Vector2?
		if typeof(target) == "Instance" then
			if not target:IsA("GuiObject") or not target:IsDescendantOf(game) then
				return nil
			end
			local g = target :: GuiObject
			return Layers.toLocal(root, g.AbsolutePosition + g.AbsoluteSize / 2, scale())
		elseif typeof(target) == "Vector2" then
			return Layers.toLocal(root, target, scale())
		elseif typeof(target) == "Vector3" then
			local camera = workspace.CurrentCamera
			if camera == nil then
				return nil
			end
			local point = camera:WorldToScreenPoint(target)
			if point.Z <= 0 then
				return nil
			end
			return Layers.toLocal(root, Vector2.new(point.X, point.Y), scale())
		end
		return nil
	end

	local function rootSize(): Vector2
		return root.AbsoluteSize / scale()
	end

	local function label(text: string, size: number, color: Color3): TextLabel
		local l = Instance.new("TextLabel")
		l.BackgroundTransparency = 1
		l.AnchorPoint = Vector2.new(0.5, 0.5)
		l.Size = UDim2.fromOffset(240, size + 8)
		l.Font = Enum.Font.GothamBlack
		l.TextSize = size
		l.TextColor3 = color
		l.TextStrokeColor3 = INK
		l.TextStrokeTransparency = 0.55
		l.Text = text
		l.Active = false
		l.ZIndex = 20
		return l
	end

	-------------------------------------------------------------------------------------------- floatText
	function api.floatText(text: string, at: any, opts: { color: Color3?, seconds: number?, size: number? }?)
		local pos = toLocal(at)
		if pos == nil then
			return
		end
		local o = opts or {}
		local seconds = if type(o.seconds) == "number" then math.clamp(o.seconds, 0.3, 5) else 1
		local l = label(tostring(text), if type(o.size) == "number" then math.clamp(o.size, 10, 48) else 20, o.color or GOLD)
		l.Position = UDim2.fromOffset(pos.X, pos.Y)
		l.Parent = root
		local goal: { [string]: any } = { TextTransparency = 1, TextStrokeTransparency = 1 }
		if not api.reducedMotion() then
			goal.Position = UDim2.fromOffset(pos.X, pos.Y - 40)
		end
		local tween = TweenService:Create(l, TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.In), goal)
		tween.Completed:Once(function()
			l:Destroy()
		end)
		tween:Play()
	end

	-------------------------------------------------------------------------------------------- pop / shake
	function api.pop(target: GuiObject, opts: { scale: number?, seconds: number? }?)
		if api.reducedMotion() or typeof(target) ~= "Instance" or not target:IsA("GuiObject") then
			return
		end
		local o = opts or {}
		local peak = if type(o.scale) == "number" then math.clamp(o.scale, 1, 2) else 1.12
		local seconds = if type(o.seconds) == "number" then math.clamp(o.seconds, 0.05, 2) else 0.22
		local existing = target:FindFirstChildOfClass("UIScale")
		local s: UIScale
		local temporary = false
		if existing then
			s = existing
		else
			s = Instance.new("UIScale")
			s.Name = "FxPop"
			s.Parent = target
			temporary = true
		end
		local base = if temporary then 1 else s.Scale
		local up = TweenService:Create(s, TweenInfo.new(seconds * 0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = base * peak })
		up.Completed:Once(function()
			local down = TweenService:Create(s, TweenInfo.new(seconds * 0.55, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = base })
			down.Completed:Once(function()
				if temporary then
					s:Destroy()
				end
			end)
			down:Play()
		end)
		up:Play()
	end

	local shaking: { [GuiObject]: boolean } = {}
	function api.shake(target: GuiObject, opts: { strength: number?, seconds: number? }?)
		if api.reducedMotion() or typeof(target) ~= "Instance" or not target:IsA("GuiObject") or shaking[target] then
			return
		end
		local o = opts or {}
		local strength = if type(o.strength) == "number" then math.clamp(o.strength, 1, 30) else 6
		local seconds = if type(o.seconds) == "number" then math.clamp(o.seconds, 0.05, 2) else 0.3
		local origin = target.Position
		shaking[target] = true
		local t = 0
		local conn: RBXScriptConnection
		conn = RunService.RenderStepped:Connect(function(dt: number)
			t += dt
			if t >= seconds or not target.Parent then
				conn:Disconnect()
				target.Position = origin
				shaking[target] = nil
				return
			end
			local decay = 1 - t / seconds
			local dx = math.sin(t * 60) * strength * decay
			target.Position = origin + UDim2.fromOffset(dx, 0)
		end)
	end

	-------------------------------------------------------------------------------------------- countTo
	function api.countTo(labelObj: TextLabel, from: number, to: number, opts: { seconds: number?, format: ((n: number) -> string)? }?): () -> ()
		local o = opts or {}
		local format = o.format or app.Format.yen
		if api.reducedMotion() or from == to then
			labelObj.Text = format(to)
			return function() end
		end
		local seconds = if type(o.seconds) == "number" then math.clamp(o.seconds, 0.05, 10) else 0.6
		local t = 0
		local cancelled = false
		local conn: RBXScriptConnection
		conn = RunService.Heartbeat:Connect(function(dt: number)
			if cancelled then
				return
			end
			t += dt
			local a = math.clamp(t / seconds, 0, 1)
			local eased = 1 - (1 - a) ^ 3
			labelObj.Text = format(from + (to - from) * eased)
			if a >= 1 then
				labelObj.Text = format(to)
				conn:Disconnect()
			end
		end)
		return function()
			cancelled = true
			conn:Disconnect()
		end
	end

	-------------------------------------------------------------------------------------------- flash
	function api.flash(opts: { color: Color3?, opacity: number?, seconds: number? }?)
		if api.reducedMotion() then
			return
		end
		local now = os.clock()
		local recent = {}
		for _, t in lastFlashes do
			if now - t < 1 then
				table.insert(recent, t)
			end
		end
		lastFlashes = recent
		if #lastFlashes >= 2 then
			return
		end
		table.insert(lastFlashes, now)
		local o = opts or {}
		local opacity = if type(o.opacity) == "number" then math.clamp(o.opacity, 0, 0.6) else 0.45
		local seconds = if type(o.seconds) == "number" then math.clamp(o.seconds, 0.1, 2) else 0.35
		local f = Instance.new("Frame")
		f.Name = "Flash"
		f.BorderSizePixel = 0
		f.BackgroundColor3 = o.color or PAPER
		f.BackgroundTransparency = 1 - opacity
		f.Position = UDim2.fromOffset(-400, -400)
		f.Size = UDim2.new(1, 800, 1, 800)
		f.Active = false
		f.ZIndex = 50
		f.Parent = root
		local tween = TweenService:Create(f, TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundTransparency = 1 })
		tween.Completed:Once(function()
			f:Destroy()
		end)
		tween:Play()
	end

	-------------------------------------------------------------------------------------------- confetti
	local function edgeGlow(color: Color3)
		local f = Instance.new("Frame")
		f.Name = "Glow"
		f.BackgroundTransparency = 1
		f.Size = UDim2.fromScale(1, 1)
		f.Active = false
		local stroke = Instance.new("UIStroke")
		stroke.Color = color
		stroke.Thickness = 14
		stroke.Transparency = 0.35
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Parent = f
		f.Parent = root
		local tween = TweenService:Create(stroke, TweenInfo.new(0.5, Enum.EasingStyle.Sine), { Transparency = 1 })
		tween.Completed:Once(function()
			f:Destroy()
		end)
		tween:Play()
	end

	function api.confetti(opts: { origin: any?, count: number?, gold: boolean?, colors: { Color3 }?, seconds: number? }?)
		local o = opts or {}
		if api.reducedMotion() then
			edgeGlow(GOLD)
			return
		end
		app.Sound.play("fx.confetti")
		local size = rootSize()
		local origin = if o.origin ~= nil then toLocal(o.origin) else nil
		local fromTop = origin == nil
		local start = origin or Vector2.new(size.X / 2, -10)
		local count = if type(o.count) == "number" then math.clamp(math.floor(o.count), 1, 200) elseif o.gold then 120 else 80
		if app.Device.lowDetail() then
			count = math.max(1, math.floor(count * 0.4))
		end
		local palette = if type(o.colors) == "table" and #o.colors > 0 then o.colors elseif o.gold then GOLD_COLORS else CONFETTI_COLORS
		local seconds = if type(o.seconds) == "number" then math.clamp(o.seconds, 0.5, 6) else 2.2
		local rng = Random.new()
		local pieces: { Piece } = {}
		for i = 1, count do
			local piece = Instance.new("Frame")
			piece.BorderSizePixel = 0
			piece.AnchorPoint = Vector2.new(0.5, 0.5)
			piece.BackgroundColor3 = palette[rng:NextInteger(1, #palette)]
			piece.Size = UDim2.fromOffset(rng:NextNumber(6, 11), rng:NextNumber(10, 16))
			piece.Active = false
			piece.ZIndex = 40
			local vel: Vector2
			local pos: Vector2
			if fromTop then
				pos = Vector2.new(rng:NextNumber(0, size.X), rng:NextNumber(-80, -10))
				vel = Vector2.new(rng:NextNumber(-60, 60), rng:NextNumber(60, 220))
			else
				pos = start
				local angle = rng:NextNumber(-math.pi * 0.9, -math.pi * 0.1)
				local speed = rng:NextNumber(260, 620)
				vel = Vector2.new(math.cos(angle) * speed, math.sin(angle) * speed)
			end
			piece.Position = UDim2.fromOffset(pos.X, pos.Y)
			piece.Parent = root
			pieces[i] = { gui = piece, pos = pos, vel = vel, rot = rng:NextNumber(0, 360), spin = rng:NextNumber(-540, 540), wobble = rng:NextNumber(0, math.pi * 2) }
		end
		local t = 0
		local conn: RBXScriptConnection
		conn = RunService.RenderStepped:Connect(function(dt: number)
			t += dt
			local fade = math.clamp((t - seconds * 0.7) / (seconds * 0.3), 0, 1)
			for _, p in pieces do
				p.vel = Vector2.new(p.vel.X * (1 - 1.2 * dt), math.min(p.vel.Y + 520 * dt, 340))
				p.pos += p.vel * dt + Vector2.new(math.sin(t * 6 + p.wobble) * 18 * dt, 0)
				p.rot += p.spin * dt
				p.gui.Position = UDim2.fromOffset(p.pos.X, p.pos.Y)
				p.gui.Rotation = p.rot
				p.gui.BackgroundTransparency = fade
			end
			if t >= seconds then
				conn:Disconnect()
				for _, p in pieces do
					p.gui:Destroy()
				end
			end
		end)
	end

	-------------------------------------------------------------------------------------------- coinBurst
	function api.coinBurst(from: any, opts: { to: any?, count: number?, icon: string?, text: string? }?)
		local o = opts or {}
		local start = toLocal(from)
		if start == nil then
			return
		end
		if type(o.text) == "string" and o.text ~= "" then
			api.floatText(o.text, from, { color = GOLD, size = 22 })
		end
		if api.reducedMotion() then
			return
		end
		local targetGui: any = o.to
		if targetGui == nil then
			targetGui = app.Hud.anchor("yen")
		end
		local finish = if targetGui ~= nil then toLocal(targetGui) else nil
		if finish == nil then
			finish = Vector2.new(rootSize().X / 2, 24)
		end
		local count = if type(o.count) == "number" then math.clamp(math.floor(o.count), 1, 24) else 10
		if app.Device.lowDetail() then
			count = math.min(count, 4)
		end
		local icon = if type(o.icon) == "string" and o.icon ~= "" then o.icon else AppLogic.COIN_ICON
		local rng = Random.new()
		local flight = 0.7
		local endPos = finish :: Vector2
		local arrived = 0
		for i = 1, count do
			local coin = label(icon, 22, GOLD)
			coin.Size = UDim2.fromOffset(28, 28)
			coin.TextStrokeTransparency = 1
			coin.Position = UDim2.fromOffset(start.X, start.Y)
			coin.Parent = root
			local delay = (i - 1) * 0.035
			local spread = Vector2.new(rng:NextNumber(-70, 70), rng:NextNumber(-90, -20))
			local control = (start + endPos) / 2 + spread + Vector2.new(0, -60)
			local t = -delay
			local conn: RBXScriptConnection
			conn = RunService.RenderStepped:Connect(function(dt: number)
				t += dt
				if t < 0 then
					return
				end
				local a = math.clamp(t / flight, 0, 1)
				local e = a * a * (3 - 2 * a)
				local p = start:Lerp(control, e):Lerp(control:Lerp(endPos, e), e)
				coin.Position = UDim2.fromOffset(p.X, p.Y)
				if a >= 1 then
					conn:Disconnect()
					coin:Destroy()
					arrived += 1
					app.Sound.play("coin.tick")
					if arrived == 1 and typeof(targetGui) == "Instance" and targetGui:IsA("GuiObject") then
						api.pop(targetGui)
					end
				end
			end)
		end
	end

	-- mirror for code without an app handle (Kit internals)
	local function mirror()
		player:SetAttribute("WE_ReducedMotion", api.reducedMotion())
	end
	app.Settings.observe("reducedMotion", function()
		mirror()
	end)
	pcall(function()
		GuiService:GetPropertyChangedSignal("ReducedMotionEnabled" :: any):Connect(mirror)
	end)
	mirror()

	return api
end

return Fx
