--!strict
-- Env (G9a): the Kit's link to the running App (G9b). Everything here degrades gracefully when the App
-- has not been bound with Kit.init(app): reduced motion falls back to the WE_ReducedMotion attribute,
-- sounds go silent, popups use PlayerGui.WE_Popups.Root, time uses workspace:GetServerTimeNow().

local Players = game:GetService("Players")
local GuiService = game:GetService("GuiService")
local UserInputService = game:GetService("UserInputService")

local KitMath = require(script.Parent.KitMath)
local Theme = require(script.Parent.Parent.Theme)

local Env = {}

local boundApp: any = nil
local reducedOverride: boolean? = nil
local fallbackGui: ScreenGui? = nil
local selectionImage: Frame? = nil

-- Binds the App context (idempotent; a later call with a different app replaces the binding).
function Env.bind(app: any)
	if type(app) == "table" then
		boundApp = app
	end
end

function Env.app(): any
	return boundApp
end

local function localPlayer(): Player?
	return Players.LocalPlayer
end

-- Forces reduced motion on / off (nil = follow the App / player setting). Used by previews and tests.
function Env.setReducedMotion(value: boolean?)
	reducedOverride = value
end

function Env.reducedMotion(): boolean
	if reducedOverride ~= nil then
		return reducedOverride
	end
	local app = boundApp
	if app and type(app.Fx) == "table" and type(app.Fx.reducedMotion) == "function" then
		local ok, value = pcall(app.Fx.reducedMotion)
		if ok then
			return value == true
		end
	end
	local player = localPlayer()
	if player and player:GetAttribute("WE_ReducedMotion") == true then
		return true
	end
	local ok, accessibility = pcall(function(): any
		return (GuiService :: any).ReducedMotionEnabled
	end)
	return ok and accessibility == true
end

function Env.lowDetail(): boolean
	local app = boundApp
	if app and type(app.Device) == "table" and type(app.Device.lowDetail) == "function" then
		local ok, value = pcall(app.Device.lowDetail)
		if ok then
			return value == true
		end
	end
	local player = localPlayer()
	return player ~= nil and player:GetAttribute("WE_LowDetail") == true
end

-- Plays a UI sound through app.Sound (silent when unbound or key is nil / "").
function Env.sound(key: string?)
	if key == nil or key == "" then
		return
	end
	local app = boundApp
	if app and type(app.Sound) == "table" and type(app.Sound.play) == "function" then
		task.spawn(function()
			pcall(app.Sound.play, key)
		end)
	end
end

-- Server-synchronised unix seconds.
function Env.now(): number
	local app = boundApp
	if app and type(app.State) == "table" and type(app.State.serverNow) == "function" then
		local ok, value = pcall(app.State.serverNow)
		if ok and type(value) == "number" then
			return value
		end
	end
	return workspace:GetServerTimeNow()
end

-- "touch" | "mouse" | "gamepad"
function Env.inputMode(): string
	local app = boundApp
	if app and type(app.Input) == "table" and type(app.Input.mode) == "function" then
		local ok, value = pcall(app.Input.mode)
		if ok and type(value) == "string" then
			return value
		end
	end
	local player = localPlayer()
	local attr = player and player:GetAttribute("WE_InputMode")
	if type(attr) == "string" then
		return attr
	end
	local last = UserInputService:GetLastInputType()
	if last.Name:sub(1, 7) == "Gamepad" then
		return "gamepad"
	elseif last == Enum.UserInputType.Touch then
		return "touch"
	end
	return if UserInputService.TouchEnabled and not UserInputService.MouseEnabled then "touch" else "mouse"
end

-- Moves gamepad selection to `target` (no-op outside gamepad mode).
function Env.focus(target: GuiObject?)
	local app = boundApp
	if app and type(app.Input) == "table" and type(app.Input.focus) == "function" then
		pcall(app.Input.focus, target)
		return
	end
	if Env.inputMode() == "gamepad" then
		GuiService.SelectedObject = target
	end
end

-- Registers a Back handler (LIFO). handler returns true when it consumed the press. Returns remove().
function Env.onBack(handler: () -> boolean): () -> ()
	local app = boundApp
	if app and type(app.Input) == "table" and type(app.Input.onBack) == "function" then
		local ok, remove = pcall(app.Input.onBack, handler)
		if ok and type(remove) == "function" then
			return remove
		end
	end
	local conn = UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if UserInputService:GetFocusedTextBox() then
			return
		end
		if input.KeyCode == Enum.KeyCode.ButtonB or input.KeyCode == Enum.KeyCode.Backspace then
			handler()
		end
	end)
	return function()
		conn:Disconnect()
	end
end

-------------------------------------------------------------------------------------------- Format
local function viaApp(name: string, fallback: (any, any?) -> string): (any, any?) -> string
	return function(a: any, b: any?): string
		local app = boundApp
		local fmt = app and app.Format
		if type(fmt) == "table" and type(fmt[name]) == "function" then
			local ok, out = pcall(fmt[name], a, b)
			if ok and type(out) == "string" then
				return out
			end
		end
		return fallback(a, b)
	end
end

Env.Format = {
	yen = viaApp("yen", function(n: any): string
		return KitMath.yen(n)
	end),
	compact = viaApp("compact", function(n: any): string
		return KitMath.compact(n)
	end),
	number = viaApp("number", function(n: any): string
		return KitMath.number(n)
	end),
	signed = viaApp("signed", function(n: any): string
		return KitMath.signed(n)
	end),
	percent = viaApp("percent", function(n: any, d: any?): string
		return KitMath.percent(n, d)
	end),
	duration = viaApp("duration", function(n: any): string
		return KitMath.duration(n)
	end),
	kg = viaApp("kg", function(n: any): string
		return KitMath.number(n) .. " kg"
	end),
}

-------------------------------------------------------------------------------------------- Layers
-- The popup layer: app.Layers.popups → PlayerGui.WE_Popups.Root → a Kit-owned fallback (only when the
-- App is not running, e.g. in isolated previews).
function Env.popupLayer(): GuiObject?
	local app = boundApp
	if app and type(app.Layers) == "table" and typeof(app.Layers.popups) == "Instance" then
		return app.Layers.popups
	end
	local player = localPlayer()
	if not player then
		return nil
	end
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if not playerGui then
		return nil
	end
	local popups = playerGui:FindFirstChild("WE_Popups")
	local root = popups and popups:FindFirstChild("Root")
	if root and root:IsA("GuiObject") then
		return root
	end
	if fallbackGui == nil or fallbackGui.Parent == nil then
		local gui = Instance.new("ScreenGui")
		gui.Name = "WE_KitPopups"
		gui.ResetOnSpawn = false
		gui.DisplayOrder = 40
		gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
		local frame = Instance.new("Frame")
		frame.Name = "Root"
		frame.BackgroundTransparency = 1
		frame.Size = UDim2.fromScale(1, 1)
		frame.Parent = gui
		gui.Parent = playerGui
		fallbackGui = gui
	end
	local fb = fallbackGui :: ScreenGui
	return fb:FindFirstChild("Root") :: GuiObject?
end

-- Pixel → dp factor of a layer: the UIScale on the layer (or an ancestor up to its ScreenGui), else 1.
function Env.layerScale(layer: Instance?): number
	local node: Instance? = layer
	local scale = 1
	while node and not node:IsA("LayerCollector") do
		local s = node:FindFirstChildOfClass("UIScale")
		if s then
			scale *= s.Scale
		end
		node = node.Parent
	end
	if scale <= 0 then
		return 1
	end
	return scale
end

-- Converts a GUI-space pixel position into dp inside `layer`.
function Env.toLayer(layer: GuiObject, pixel: Vector2): Vector2
	local s = Env.layerScale(layer)
	return (pixel - layer.AbsolutePosition) / s
end

-- Shared gamepad selection indicator (gold ring) assigned to every Kit selectable.
function Env.selectionImage(): Frame
	if selectionImage == nil then
		local f = Instance.new("Frame")
		f.Name = "KitSelection"
		f.BackgroundTransparency = 1
		f.Size = UDim2.new(1, 8, 1, 8)
		f.Position = UDim2.fromOffset(-4, -4)
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, Theme.Radius.md + 4)
		corner.Parent = f
		local stroke = Instance.new("UIStroke")
		stroke.Color = Theme.Color.focus
		stroke.Thickness = Theme.Stroke.focus.thickness
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Parent = f
		selectionImage = f
	end
	return selectionImage :: Frame
end

return Env
