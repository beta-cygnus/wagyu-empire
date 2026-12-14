--!strict
-- Responsive (G9a): breakpoints, safe-area insets and a responsive root.
-- Inside the App the one global UIScale belongs to G9b (app.Device); the Kit only reads it. A standalone root
-- (previews, tools, anything running without the App) adds its own viewport UIScale and safe-area padding.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")

local Base = require(script.Parent.Base)
local Env = require(script.Parent.Env)
local KitMath = require(script.Parent.KitMath)
local Theme = require(script.Parent.Parent.Theme)

local Responsive = {}

export type Insets = { top: number, bottom: number, left: number, right: number }
-- Roblox's own top bar (logo / menu / chat buttons on the left, more on the right), in dp. A HUD row in the
-- top strip must start at left and end before right, or sit below height (Round C: GuiService.TopbarInset).
export type Topbar = { left: number, right: number, height: number, width: number }
export type Info = {
	breakpoint: string, -- "phone" | "tablet" | "desktop"
	viewport: Vector2, -- safe area in dp
	scale: number, -- dp → pixel factor
	compact: boolean, -- phone-height layout (viewport.Y < 480 dp)
	insets: Insets, -- safe-area insets in dp
	topbar: Topbar, -- Roblox top-bar free area in dp (Responsive.topbar)
}

local function cameraViewport(): Vector2
	local cam = workspace.CurrentCamera
	if cam then
		return cam.ViewportSize
	end
	return Vector2.new(1280, 720)
end

-- Safe-area insets in pixels (Roblox top bar / device cut-outs).
local function pixelInsets(): Insets
	local ok, topLeft, bottomRight = pcall(function()
		return GuiService:GetGuiInset()
	end)
	if ok and typeof(topLeft) == "Vector2" and typeof(bottomRight) == "Vector2" then
		return { top = topLeft.Y, left = topLeft.X, bottom = bottomRight.Y, right = bottomRight.X }
	end
	return { top = 0, bottom = 0, left = 0, right = 0 }
end

-- Roblox top-bar free area in pixels from GuiService.TopbarInset (Min.X = where Roblox's left buttons end,
-- Max.X = where its right buttons start, Max.Y = bar height). Without it: the GetGuiInset top as height and
-- a conservative 120 px reserved for the left buttons.
local function pixelTopbar(): Topbar
	local vpX = cameraViewport().X
	local ok, rect = pcall(function()
		return (GuiService :: any).TopbarInset
	end)
	if ok and typeof(rect) == "Rect" and rect.Max.Y > 0 then
		local left = math.max(0, rect.Min.X)
		local right = math.max(0, vpX - rect.Max.X)
		return { left = left, right = right, height = rect.Max.Y, width = math.max(0, vpX - left - right) }
	end
	local h = pixelInsets().top
	local left = if h > 0 then 120 else 0
	return { left = left, right = 0, height = h, width = math.max(0, vpX - left) }
end

-- The current global UI scale (App's Device.scale, else the WE_UiScale mirror, else derived from viewport).
function Responsive.scale(): number
	local app = Env.app()
	if app and type(app.Device) == "table" and type(app.Device.scale) == "function" then
		local ok, v = pcall(app.Device.scale)
		if ok and type(v) == "number" and v > 0 then
			return v
		end
	end
	local player = Players.LocalPlayer
	local attr = player and player:GetAttribute("WE_UiScale")
	if type(attr) == "number" and attr > 0 then
		return attr
	end
	local vp = cameraViewport()
	return KitMath.autoScale(vp.X, vp.Y, 1)
end

function Responsive.insets(): Insets
	local px = pixelInsets()
	local s = Responsive.scale()
	return { top = px.top / s, bottom = px.bottom / s, left = px.left / s, right = px.right / s }
end

-- Roblox's top-bar free area in dp (see Topbar). Place a top HUD row at x = left, width = width, or below height.
function Responsive.topbar(): Topbar
	local px = pixelTopbar()
	local s = Responsive.scale()
	return { left = px.left / s, right = px.right / s, height = px.height / s, width = px.width / s }
end

function Responsive.info(): Info
	local s = Responsive.scale()
	local insets = Responsive.insets()
	local viewport: Vector2
	local app = Env.app()
	local fromApp: Vector2? = nil
	if app and type(app.Device) == "table" and type(app.Device.viewport) == "function" then
		local ok, v = pcall(app.Device.viewport)
		if ok and typeof(v) == "Vector2" then
			fromApp = v
		end
	end
	if fromApp then
		viewport = fromApp
	else
		local px = cameraViewport()
		viewport = Vector2.new(px.X / s - insets.left - insets.right, px.Y / s - insets.top - insets.bottom)
	end
	local bp = Theme.Breakpoints
	return {
		breakpoint = KitMath.breakpoint(viewport.X, viewport.Y, bp.phoneMaxWidth, bp.phoneMaxHeight, bp.tabletMaxWidth),
		viewport = viewport,
		scale = s,
		compact = viewport.Y < bp.phoneMaxHeight,
		insets = insets,
		topbar = Responsive.topbar(),
	}
end

function Responsive.breakpoint(): string
	return Responsive.info().breakpoint
end

-- Picks a value per breakpoint: Responsive.pick({ phone = 1, tablet = 2, desktop = 3 }).
-- Missing entries fall back towards the nearest smaller breakpoint (desktop → tablet → phone).
function Responsive.pick<T>(values: { phone: T?, tablet: T?, desktop: T? }, breakpoint: string?): T?
	local bp = breakpoint or Responsive.breakpoint()
	if bp == "desktop" then
		return values.desktop or values.tablet or values.phone
	elseif bp == "tablet" then
		return values.tablet or values.phone or values.desktop
	end
	return values.phone or values.tablet or values.desktop
end

-- Calls fn(info) now and whenever the viewport, the UI scale or the App's Device changes. Returns disconnect().
function Responsive.observe(fn: (info: Info) -> ()): () -> ()
	local conns: {RBXScriptConnection} = {}
	local appConn: any = nil
	local lastKey = ""
	local function fire()
		local info = Responsive.info()
		local key = string.format("%s|%d|%d|%.3f|%d|%d|%d", info.breakpoint, math.floor(info.viewport.X), math.floor(info.viewport.Y), info.scale, math.floor(info.topbar.left), math.floor(info.topbar.right), math.floor(info.topbar.height))
		if key == lastKey then
			return
		end
		lastKey = key
		local ok, err = pcall(fn, info)
		if not ok then
			warn("[Kit] Responsive.observe handler failed: " .. tostring(err))
		end
	end
	local camConn: RBXScriptConnection? = nil
	local function hookCamera()
		if camConn then
			camConn:Disconnect()
			camConn = nil
		end
		local cam = workspace.CurrentCamera
		if cam then
			camConn = cam:GetPropertyChangedSignal("ViewportSize"):Connect(fire)
		end
	end
	hookCamera()
	table.insert(conns, workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		hookCamera()
		fire()
	end))
	local okTop, topConn = pcall(function()
		return GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(fire)
	end)
	if okTop and typeof(topConn) == "RBXScriptConnection" then
		table.insert(conns, topConn)
	end
	local player = Players.LocalPlayer
	if player then
		table.insert(conns, player:GetAttributeChangedSignal("WE_UiScale"):Connect(fire))
	end
	local app = Env.app()
	if app and type(app.Device) == "table" and type(app.Device.changed) == "table" then
		local ok, c = pcall(function()
			return app.Device.changed:connect(fire)
		end)
		if ok then
			appConn = c
		end
	end
	fire()
	return function()
		for _, c in conns do
			c:Disconnect()
		end
		table.clear(conns)
		if camConn then
			camConn:Disconnect()
			camConn = nil
		end
		if appConn then
			if type(appConn.disconnect) == "function" then
				pcall(appConn.disconnect, appConn)
			elseif typeof(appConn) == "RBXScriptConnection" then
				appConn:Disconnect()
			end
			appConn = nil
		end
	end
end

-- root(props) → { instance, content, info(), onChange(fn) → disconnect, destroy }
--   A transparent Frame filling its parent that tracks the breakpoint (attribute "Breakpoint" on the
--   instance; onChange(fn(info)) fires on every change). props: CommonProps + standalone (true only outside
--   the App: adds a viewport-derived UIScale and safe-area padding), padding (dp inside the safe area)
function Responsive.root(props: any?): any
	local p = props or {}
	local frame = Base.frame()
	frame.Name = p.name or "ResponsiveRoot"
	local scaleObj: UIScale? = nil
	local pad: UIPadding? = nil
	if p.standalone then
		local s = Instance.new("UIScale")
		s.Name = "KitViewportScale"
		s.Parent = frame
		scaleObj = s
		pad = Base.padding(frame, 0)
	elseif p.padding then
		pad = Base.padding(frame, p.padding)
	end

	local listeners: {(info: Info) -> ()} = {}
	local current: Info = Responsive.info()

	local stop = Responsive.observe(function(info: Info)
		current = info
		frame:SetAttribute("Breakpoint", info.breakpoint)
		frame:SetAttribute("Compact", info.compact)
		if p.standalone and scaleObj and pad then
			local vp = cameraViewport()
			local s = KitMath.autoScale(vp.X, vp.Y, 1)
			scaleObj.Scale = s
			local px = pixelInsets()
			local extra = p.padding or 0
			pad.PaddingTop = UDim.new(0, px.top / s + extra)
			pad.PaddingBottom = UDim.new(0, px.bottom / s + extra)
			pad.PaddingLeft = UDim.new(0, px.left / s + extra)
			pad.PaddingRight = UDim.new(0, px.right / s + extra)
		end
		for _, l in listeners do
			local ok, err = pcall(l, info)
			if not ok then
				warn("[Kit] Responsive root listener failed: " .. tostring(err))
			end
		end
	end)

	Base.applyCommon(frame, p)
	local self: any = { instance = frame, content = frame }
	function self.info(): Info
		return current
	end
	function self.onChange(fn: (info: Info) -> ()): () -> ()
		table.insert(listeners, fn)
		local ok, err = pcall(fn, current)
		if not ok then
			warn("[Kit] Responsive root listener failed: " .. tostring(err))
		end
		return function()
			local i = table.find(listeners, fn)
			if i then
				table.remove(listeners, i)
			end
		end
	end
	function self.destroy()
		stop()
		table.clear(listeners)
		frame:Destroy()
	end

	frame.Destroying:Connect(stop)
	Base.mount(frame, p)
	return self
end

return Responsive
