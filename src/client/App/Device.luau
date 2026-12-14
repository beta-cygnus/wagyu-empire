--!strict
-- Device (G9b): app.Device (design/specs/G9b_App.md §8.3) — the one global UI scale applied to every layer Root,
-- the safe-area viewport in dp, the compact flag and the low-detail decision (performanceMode + fps watchdog).
-- Mirrors WE_UiScale / WE_LowDetail on the LocalPlayer.

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local AppLogic = require(script.Parent.AppLogic)
local Layers = require(script.Parent.Layers)
local SafeSignal = require(script.Parent.SafeSignal)

local Device = {}

local FPS_WINDOW = 10 -- seconds
local FPS_THRESHOLD = 40
local COMPACT_HEIGHT = 480
local LIGHTING_EFFECTS = { "WorldBloom", "WorldGrade", "WorldSunRays" } -- PostEffects only (Atmosphere stays)

export type Controller = { api: any, relayout: () -> () }

function Device.new(app: any, layers: Layers.LayerSet): Controller
	local changed = SafeSignal.new("Device.changed")
	local current = { scale = 0, viewport = Vector2.zero, compact = false, lowDetail = false }
	local autoLow = false
	local player = Players.LocalPlayer

	local function shortSidePx(): number
		local camera = workspace.CurrentCamera
		local vp = if camera then camera.ViewportSize else layers.guis.hud.AbsoluteSize
		local s = math.min(vp.X, vp.Y)
		if s <= 1 then
			local abs = layers.guis.hud.AbsoluteSize
			s = math.min(abs.X, abs.Y)
		end
		return s
	end

	local function computeScale(): number
		return AppLogic.deviceScale(shortSidePx(), app.Settings.get("uiScale"))
	end

	local function computeLow(): boolean
		local mode = app.Settings.get("performanceMode")
		if mode == "on" then
			return true
		elseif mode == "off" then
			return false
		end
		return autoLow
	end

	local api = {}
	api.changed = changed

	function api.scale(): number
		if current.scale <= 0 then
			return computeScale()
		end
		return current.scale
	end

	function api.viewport(): Vector2
		local abs = layers.guis.hud.AbsoluteSize
		local s = api.scale()
		return Vector2.new(abs.X / s, abs.Y / s)
	end

	function api.isCompact(): boolean
		return api.viewport().Y < COMPACT_HEIGHT
	end

	function api.lowDetail(): boolean
		return computeLow()
	end

	-- Low detail also switches off the world's post effects locally (G13a names them; Lighting replicates from
	-- the server, so this only changes what this client renders).
	local lightingLow = false
	local function applyLighting(low: boolean)
		for _, name in LIGHTING_EFFECTS do
			local effect = Lighting:FindFirstChild(name)
			if effect and effect:IsA("PostEffect") then
				effect.Enabled = not low
			end
		end
	end

	local function relayout()
		local scale = computeScale()
		Layers.applyScale(layers, scale)
		local abs = layers.guis.hud.AbsoluteSize
		local viewport = Vector2.new(abs.X / scale, abs.Y / scale)
		local compact = viewport.Y < COMPACT_HEIGHT
		local low = computeLow()
		local differs = math.abs(scale - current.scale) > 1e-4
			or (viewport - current.viewport).Magnitude > 0.5
			or compact ~= current.compact
			or low ~= current.lowDetail
		current.scale = scale
		current.viewport = viewport
		current.compact = compact
		current.lowDetail = low
		player:SetAttribute("WE_UiScale", scale)
		player:SetAttribute("WE_LowDetail", low)
		if low ~= lightingLow then
			lightingLow = low
			applyLighting(low)
		end
		if differs then
			changed:fire()
		end
	end

	-- watch every layer size (they can differ: safe area vs full bleed) and the camera
	for _, gui in layers.guis do
		gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(relayout)
	end
	local cameraConn: RBXScriptConnection? = nil
	local function watchCamera()
		if cameraConn then
			cameraConn:Disconnect()
			cameraConn = nil
		end
		local camera = workspace.CurrentCamera
		if camera then
			cameraConn = camera:GetPropertyChangedSignal("ViewportSize"):Connect(relayout)
		end
		relayout()
	end
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchCamera)
	watchCamera()

	app.Settings.changed:connect(function(id: string)
		if id == "uiScale" or id == "performanceMode" then
			relayout()
		end
	end)

	-- fps watchdog: average under FPS_THRESHOLD over a FPS_WINDOW second window => low detail for the session
	-- (the first WARMUP seconds are ignored: joining and streaming the world always hitch)
	local frames = 0
	local elapsed = 0
	local warmup = 20
	local watchdog: RBXScriptConnection? = nil
	watchdog = RunService.Heartbeat:Connect(function(dt: number)
		if autoLow then
			return
		end
		if warmup > 0 then
			warmup -= dt
			return
		end
		frames += 1
		elapsed += dt
		if elapsed >= FPS_WINDOW then
			local fps = frames / elapsed
			frames = 0
			elapsed = 0
			if fps < FPS_THRESHOLD then
				autoLow = true
				if watchdog then
					watchdog:Disconnect()
					watchdog = nil
				end
				relayout()
			end
		end
	end)

	return { api = api, relayout = relayout }
end

return Device
