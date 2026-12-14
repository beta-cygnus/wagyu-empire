--!strict
-- WorldCore (G13b): shared runtime for every World module.
--   * holds the `app` handed to the World loader (TECH_FRAME 6.3 / G9b 2.2 step 9)
--   * quality: performance mode (app.Device.lowDetail) and reduced motion (app.Fx.reducedMotion)
--   * the workspace.ClientWorld instance tree, colour conversion, part factory
--   * the World hint registry (HintId attribute + app.Hints.register) and throttled sounds
-- Every function is safe to call before init (returns defaults).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Signal = require(Shared:WaitForChild("Core"):WaitForChild("Lib"):WaitForChild("Signal"))
local WorldTuning = require(script.Parent.WorldTuning)
local WorldMath = require(script.Parent.WorldMath)

export type Quality = {
	performance: boolean, -- performance mode: half detail
	reducedMotion: boolean,
	detail: number, -- 1 or 0.5
	governor: number, -- 0..2 automatic frame-budget level
}

local WorldCore = {}
WorldCore.order = 3

local app: any = nil
local initialized = false
local quality: Quality = { performance = false, reducedMotion = false, detail = 1, governor = 0 }

WorldCore.qualityChanged = Signal.new() -- (quality: Quality)
WorldCore.hintChanged = Signal.new() -- (hintId: string, instance: Instance?)

local root: Folder? = nil
local folders: { [string]: Folder } = {}

-- Fire a signal without letting a subscriber error escape into World code.
function WorldCore.fire(sig: any, ...: any)
	local ok, err = pcall(sig.fire, sig, ...)
	if not ok then
		warn("[World] signal handler failed: " .. tostring(err))
	end
end

function WorldCore.app(): any
	return app
end

function WorldCore.isInitialized(): boolean
	return initialized
end

function WorldCore.config(): any
	return if app ~= nil then app.Config else nil
end

function WorldCore.state(): any
	if app == nil then
		return nil
	end
	local ok, s = pcall(app.State.get)
	if ok and type(s) == "table" then
		return s
	end
	return nil
end

function WorldCore.serverNow(): number
	if app ~= nil then
		local ok, t = pcall(app.State.serverNow)
		if ok and type(t) == "number" then
			return t
		end
	end
	return workspace:GetServerTimeNow()
end

------------------------------------------------------------------------------------------------ quality
function WorldCore.quality(): Quality
	return quality
end

function WorldCore.perf(): boolean
	return quality.performance
end

function WorldCore.reducedMotion(): boolean
	return quality.reducedMotion
end

-- Pick from a { normal, performance } pair
function WorldCore.pick(pair: { any }): any
	return if quality.performance then pair[2] else pair[1]
end

function WorldCore.setGovernor(level: number)
	if level ~= quality.governor then
		quality.governor = level
		WorldCore.fire(WorldCore.qualityChanged, quality)
	end
end

local function readQuality()
	if app == nil then
		return
	end
	local perf = false
	local reduced = false
	pcall(function()
		perf = app.Device.lowDetail() == true
	end)
	pcall(function()
		reduced = app.Fx.reducedMotion() == true
	end)
	if perf ~= quality.performance or reduced ~= quality.reducedMotion then
		quality.performance = perf
		quality.reducedMotion = reduced
		quality.detail = if perf then 0.5 else 1
		local folder = root
		if folder then
			folder:SetAttribute("Detail", quality.detail)
		end
		WorldCore.fire(WorldCore.qualityChanged, quality)
	end
end

------------------------------------------------------------------------------------------------ colours
local colorCache: { [string]: Color3 } = {}

function WorldCore.color(hexOrName: string): Color3
	local cached = colorCache[hexOrName]
	if cached then
		return cached
	end
	local hex = WorldTuning.PALETTE[hexOrName] or hexOrName
	local r, g, b = WorldMath.parseHex(hex)
	local c = if r and g and b then Color3.fromRGB(r, g, b) else Color3.fromRGB(255, 0, 255)
	colorCache[hexOrName] = c
	return c
end

-- Parse a hex string; nil when malformed
function WorldCore.tryColor(hex: any): Color3?
	local r, g, b = WorldMath.parseHex(hex)
	if r and g and b then
		return Color3.fromRGB(r, g, b)
	end
	return nil
end

------------------------------------------------------------------------------------------------ instances
function WorldCore.root(): Folder
	local r = root
	if r and r.Parent then
		return r
	end
	local existing = workspace:FindFirstChild("ClientWorld")
	local f: Folder
	if existing and existing:IsA("Folder") then
		f = existing
	else
		f = Instance.new("Folder")
		f.Name = "ClientWorld"
		f:SetAttribute("Version", WorldTuning.VERSION)
		f:SetAttribute("Ready", false)
		f:SetAttribute("Detail", quality.detail)
		f.Parent = workspace
	end
	root = f
	return f
end

-- A named child folder of ClientWorld (created on demand)
function WorldCore.folder(name: string): Folder
	local f = folders[name]
	if f and f.Parent then
		return f
	end
	local r = WorldCore.root()
	local existing = r:FindFirstChild(name)
	if existing and existing:IsA("Folder") then
		f = existing
	else
		f = Instance.new("Folder")
		f.Name = name
		f.Parent = r
	end
	folders[name] = f
	return f
end

export type PartOpts = {
	shape: string?, -- "Block" | "Ball" | "Cylinder" | "Wedge" | "Corner"
	material: Enum.Material?,
	transparency: number?,
	solid: boolean?, -- CanCollide (players collide)
	query: boolean?, -- CanQuery (taps / raycasts)
	shadow: boolean?,
	name: string?,
}

-- Anchored, untouchable part (unparented). Default: no collision, no query, no shadow, SmoothPlastic.
function WorldCore.part(size: Vector3, cf: CFrame, color: Color3, opts: PartOpts?): BasePart
	local o: PartOpts = opts or {}
	local p: BasePart
	if o.shape == "Wedge" then
		p = Instance.new("WedgePart")
	elseif o.shape == "Corner" then
		p = Instance.new("CornerWedgePart")
	else
		local part = Instance.new("Part")
		if o.shape == "Ball" then
			part.Shape = Enum.PartType.Ball
		elseif o.shape == "Cylinder" then
			part.Shape = Enum.PartType.Cylinder
		end
		p = part
	end
	p.Name = o.name or "Part"
	p.Anchored = true
	p.CanCollide = o.solid == true
	p.CanQuery = o.query == true or o.solid == true
	p.CanTouch = false
	p.CastShadow = o.shadow == true
	p.Material = o.material or Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Color = color
	p.Transparency = o.transparency or 0
	p.Size = Vector3.new(math.max(0.05, size.X), math.max(0.05, size.Y), math.max(0.05, size.Z))
	p.CFrame = cf
	return p
end

------------------------------------------------------------------------------------------------ hints
local hintCarrier: { [string]: Instance } = {}
local hintUnregister: { [string]: () -> () } = {}

-- Set (or clear with nil) the carrier of a World.* hint. Each id lives on at most one instance.
function WorldCore.setHint(hintId: string, instance: Instance?)
	local old = hintCarrier[hintId]
	if old == instance then
		return
	end
	if old then
		if old:GetAttribute("HintId") == hintId then
			old:SetAttribute("HintId", nil)
		end
		local unreg = hintUnregister[hintId]
		if unreg then
			pcall(unreg)
		end
		hintUnregister[hintId] = nil
	end
	hintCarrier[hintId] = instance
	if instance then
		instance:SetAttribute("HintId", hintId)
		if app ~= nil and app.Hints ~= nil then
			local ok, unreg = pcall(app.Hints.register, hintId, instance)
			if ok and type(unreg) == "function" then
				hintUnregister[hintId] = unreg
			end
		end
	end
	WorldCore.fire(WorldCore.hintChanged, hintId, instance)
end

function WorldCore.getHint(hintId: string): Instance?
	local inst = hintCarrier[hintId]
	if inst and inst.Parent == nil then
		return nil
	end
	return inst
end

function WorldCore.listHints(): { string }
	local list: { string } = {}
	for id, inst in hintCarrier do
		if inst.Parent ~= nil then
			table.insert(list, id)
		end
	end
	table.sort(list)
	return list
end

------------------------------------------------------------------------------------------------ sound
local lastPlayed: { [string]: number } = {}
local soundKnown: { [string]: boolean } = {}

-- Plays a logical World sound (WorldTuning.SOUND key) if the App knows it, throttled per key.
function WorldCore.sound(logical: string)
	if app == nil then
		return
	end
	local key = WorldTuning.SOUND[logical] or logical
	local known = soundKnown[key]
	if known == nil then
		local ok, has = pcall(app.Sound.has, key)
		known = ok and has == true
		soundKnown[key] = known
	end
	if not known then
		return
	end
	local now = os.clock()
	local minGap = WorldTuning.SOUND_INTERVAL[key] or 0.2
	if now - (lastPlayed[key] or -1e9) < minGap then
		return
	end
	lastPlayed[key] = now
	pcall(app.Sound.play, key)
end

------------------------------------------------------------------------------------------------ misc
function WorldCore.camera(): Camera?
	return workspace.CurrentCamera
end

function WorldCore.cameraPosition(): Vector3
	local cam = workspace.CurrentCamera
	if cam then
		return cam.CFrame.Position
	end
	return Vector3.zero
end

function WorldCore.characterRoot(): BasePart?
	local char = Players.LocalPlayer.Character
	if char == nil then
		return nil
	end
	local hrp = char:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		return hrp
	end
	return nil
end

function WorldCore.toast(text: string, kind: string?)
	if app ~= nil then
		pcall(app.Toasts.show, text, kind or "info")
	end
end

-- Text for any world label (billboards, signs, floats): clipped by code point (WorldMath.clipText, never a
-- half character) and passed through app.Format.safeText so glyphs the real engine cannot draw (variation
-- selectors, joined emoji, Emoji 14+) are dropped (STUDIO round C). Never throws.
function WorldCore.safeText(text: any, maxChars: number?): string
	local s = WorldMath.clipText(text, maxChars)
	if app ~= nil and type(app.Format) == "table" and type(app.Format.safeText) == "function" then
		local ok, r = pcall(app.Format.safeText, s)
		if ok and type(r) == "string" then
			return r
		end
	end
	return s
end

function WorldCore.formatYen(n: number): string
	if app ~= nil and app.Format ~= nil then
		local ok, s = pcall(app.Format.yen, n)
		if ok and type(s) == "string" then
			return s
		end
	end
	return "¥" .. tostring(math.floor(n + 0.5))
end

function WorldCore.init(a: any)
	if initialized then
		return
	end
	initialized = true
	app = a
	WorldCore.root()
	readQuality()
	pcall(function()
		app.Device.changed:connect(readQuality)
	end)
	pcall(function()
		app.Settings.changed:connect(function(id: string)
			if id == "reducedMotion" or id == "performanceMode" then
				readQuality()
			end
		end)
	end)
	-- Roblox's own reduced-motion option changes without a settings event: re-check now and then.
	task.spawn(function()
		while true do
			task.wait(2)
			readQuality()
		end
	end)
	if not RunService:IsClient() then
		warn("[World] WorldCore running outside a client")
	end
end

return WorldCore
