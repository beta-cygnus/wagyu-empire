--!strict
-- Nameplates (G13b): a BillboardGui over each of the local player's own cows.
--   Full plate (near): stars, name, mood / lock icons, stage chip, progress bar with percent, care-ready dot.
--   Compact plate (mid): stars + progress bar. Hidden beyond PLATE_COMPACT.
--   A bouncing "Ready!" badge when the animal is finished and free to sell (static with reduced motion).
--   The whole plate is one button (>= 44 px tall): Nameplates.activated fires (cowId) and Interactions routes it.
--   PlayerGui children named "WE_Nameplate_<cowId>" (ResetOnSpawn = false), attribute CowId.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Core = Shared:WaitForChild("Core")
local Signal = require(Core:WaitForChild("Lib"):WaitForChild("Signal"))
local Cattle = require(Core:WaitForChild("Lib"):WaitForChild("Cattle"))
local Herd = require(Core:WaitForChild("Systems"):WaitForChild("Herd"))

local WorldCore = require(script.Parent.WorldCore)
local WorldTuning = require(script.Parent.WorldTuning)
local WorldMath = require(script.Parent.WorldMath)
local CowAnimator = require(script.Parent.CowAnimator)
local RanchRenderer = require(script.Parent.RanchRenderer)

type Plate = {
	cowId: string,
	gui: BillboardGui,
	card: TextButton,
	stars: TextLabel,
	name: TextLabel,
	icons: TextLabel,
	chip: TextLabel,
	barFill: Frame,
	pct: TextLabel,
	badge: TextLabel,
	dot: TextLabel,
	full: boolean,
	ready: boolean,
	scale: number,
}

local Nameplates = {}
Nameplates.order = 40
Nameplates.activated = Signal.new() -- (cowId: string)

local initialized = false
local plates: { [string]: Plate } = {}
local selected: string? = nil
local ring: BasePart? = nil
local FULL_SIZE = UDim2.fromOffset(176, 56)
local COMPACT_SIZE = UDim2.fromOffset(112, 30)

local function playerGui(): Instance?
	return Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
end

local function newLabel(parent: Instance, name: string, text: string, color: string, font: Enum.Font): TextLabel
	local l = Instance.new("TextLabel")
	l.Name = name
	l.BackgroundTransparency = 1
	l.Font = font
	l.TextScaled = true
	l.Text = WorldCore.safeText(text)
	l.TextColor3 = WorldCore.color(color)
	l.Parent = parent
	return l
end

local function makePlate(cowId: string): Plate
	local gui = Instance.new("BillboardGui")
	gui.Name = "WE_Nameplate_" .. cowId
	gui:SetAttribute("CowId", cowId)
	gui.ResetOnSpawn = false
	gui.Active = true
	gui.LightInfluence = 0
	gui.Size = FULL_SIZE
	gui.MaxDistance = WorldCore.pick(WorldTuning.PLATE_COMPACT)
	gui.ClipsDescendants = false

	local card = Instance.new("TextButton")
	card.Name = "Card"
	card.AutoButtonColor = true
	card.Text = ""
	card.Size = UDim2.fromScale(1, 1)
	card.BackgroundColor3 = WorldCore.color("washi")
	card.BackgroundTransparency = 0.08
	card.Selectable = true
	card.Parent = gui
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = card
	local stroke = Instance.new("UIStroke")
	stroke.Color = WorldCore.color("sumi")
	stroke.Transparency = 0.6
	stroke.Thickness = 1.5
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = card

	local stars = newLabel(card, "Stars", "★", "gold", Enum.Font.GothamBlack)
	stars.TextXAlignment = Enum.TextXAlignment.Left
	local name = newLabel(card, "CowName", "", "sumi", Enum.Font.GothamBold)
	name.TextXAlignment = Enum.TextXAlignment.Left
	local icons = newLabel(card, "Icons", "", "sumi", Enum.Font.GothamBold)
	icons.TextXAlignment = Enum.TextXAlignment.Right

	local chip = newLabel(card, "Stage", "", "washi", Enum.Font.GothamBold)
	chip.BackgroundTransparency = 0
	local chipCorner = Instance.new("UICorner")
	chipCorner.CornerRadius = UDim.new(0, 6)
	chipCorner.Parent = chip

	local bar = Instance.new("Frame")
	bar.Name = "Bar"
	bar.BackgroundColor3 = WorldCore.color("sumi")
	bar.BackgroundTransparency = 0.75
	bar.BorderSizePixel = 0
	bar.Parent = card
	local barCorner = Instance.new("UICorner")
	barCorner.CornerRadius = UDim.new(0, 4)
	barCorner.Parent = bar
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BorderSizePixel = 0
	fill.BackgroundColor3 = WorldCore.color("green")
	fill.Size = UDim2.fromScale(0, 1)
	fill.Parent = bar
	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(0, 4)
	fillCorner.Parent = fill
	local pct = newLabel(bar, "Percent", "", "sumi", Enum.Font.GothamBold)
	pct.Size = UDim2.fromScale(1, 1)
	pct.ZIndex = 3

	local badge = newLabel(gui, "Ready", "Ready!", "sumi", Enum.Font.GothamBlack)
	badge.BackgroundTransparency = 0
	badge.BackgroundColor3 = WorldCore.color("gold")
	badge.AnchorPoint = Vector2.new(0.5, 1)
	badge.Size = UDim2.fromOffset(78, 22)
	badge.Position = UDim2.new(0.5, 0, 0, -3)
	badge.Visible = false
	local badgeCorner = Instance.new("UICorner")
	badgeCorner.CornerRadius = UDim.new(0, 8)
	badgeCorner.Parent = badge

	local dot = newLabel(gui, "CareDot", "🧽", "sumi", Enum.Font.GothamBold)
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Size = UDim2.fromOffset(20, 20)
	dot.Position = UDim2.new(1, -2, 0, 2)
	dot.Visible = false

	local plate: Plate = {
		cowId = cowId,
		gui = gui,
		card = card,
		stars = stars,
		name = name,
		icons = icons,
		chip = chip,
		barFill = fill,
		pct = pct,
		badge = badge,
		dot = dot,
		full = false,
		ready = false,
		scale = 1,
	}
	card.Activated:Connect(function()
		WorldCore.fire(Nameplates.activated, cowId)
	end)
	gui.Parent = playerGui()
	return plate
end

local function layout(p: Plate, full: boolean)
	p.full = full
	p.gui.Size = if full then FULL_SIZE else COMPACT_SIZE
	p.name.Visible = full
	p.icons.Visible = full
	p.chip.Visible = full
	p.dot.Visible = p.dot.Visible and full
	if full then
		p.stars.Position = UDim2.fromOffset(8, 4)
		p.stars.Size = UDim2.fromOffset(48, 18)
		p.name.Position = UDim2.fromOffset(56, 4)
		p.name.Size = UDim2.new(1, -100, 0, 18)
		p.icons.Position = UDim2.new(1, -44, 0, 4)
		p.icons.Size = UDim2.fromOffset(36, 18)
		p.chip.Position = UDim2.fromOffset(8, 28)
		p.chip.Size = UDim2.fromOffset(58, 20)
		local bar = p.barFill.Parent :: Frame
		bar.Position = UDim2.fromOffset(72, 30)
		bar.Size = UDim2.new(1, -80, 0, 16)
	else
		p.stars.Position = UDim2.fromOffset(6, 2)
		p.stars.Size = UDim2.new(1, -12, 0, 12)
		local bar = p.barFill.Parent :: Frame
		bar.Position = UDim2.fromOffset(6, 15)
		bar.Size = UDim2.new(1, -12, 0, 12)
	end
end

local function refreshPlate(p: Plate, cow: any, state: any)
	local config = WorldCore.config()
	local stars = if type(cow.stars) == "number" then math.clamp(math.floor(cow.stars), 1, 5) else 1
	p.stars.Text = string.rep("★", stars)
	p.name.Text = WorldCore.safeText(if type(cow.name) == "string" then cow.name else "?", 20)
	local mood = WorldMath.moodOf(cow.stress, cow.health, WorldTuning.MOOD_STRESSED, WorldTuning.MOOD_SICK)
	local icon = if mood == "sick" then "🤒" elseif mood == "stressed" then "😣" else "😊"
	if cow.lock == "breeding" then
		icon = "💞"
	elseif cow.lock == "pregnant" then
		icon = "🍼"
	elseif cow.unfed then
		icon = "🌾"
	end
	p.icons.Text = WorldCore.safeText(icon)
	local stage = if type(cow.stage) == "string" then cow.stage else "calf"
	p.chip.Text = WorldTuning.STAGE_TEXT[stage] or stage
	p.chip.BackgroundColor3 = WorldCore.color(WorldTuning.STAGE_COLOR[stage] or "green")
	local progress = 0
	local derived = if type(state.derived) == "table" and type(state.derived.herd) == "table" and type(state.derived.herd.cows) == "table" then state.derived.herd.cows[p.cowId] else nil
	if type(derived) == "table" and type(derived.progress) == "number" then
		progress = derived.progress
	else
		local ok, v = pcall(Cattle.finishProgress, cow, config)
		if ok and type(v) == "number" then
			progress = v
		end
	end
	progress = math.clamp(progress, 0, 1)
	p.barFill.Size = UDim2.fromScale(progress, 1)
	p.barFill.BackgroundColor3 = WorldCore.color(WorldTuning.STAGE_COLOR[stage] or "green")
	p.pct.Text = string.format("%d%%", math.floor(progress * 100))
	p.ready = stage == "finished" and cow.lock == nil
	p.badge.Visible = p.ready
end

local function careReady(cow: any, state: any): boolean
	if cow.lock == "processing" or cow.stage == "finished" then
		return false
	end
	local config = WorldCore.config()
	local actions = if config and config.CareActions and type(config.CareActions.list) == "table" then config.CareActions.list else {}
	local id = WorldMath.chooseCare(actions, cow.care, WorldCore.serverNow(), function(action: any): boolean
		local ok, r = pcall(Herd.careUnlocked, state, action)
		return ok and r == true
	end, WorldTuning.TAP_CARE_ACTION_ID)
	return id ~= nil
end

local function reconcile()
	local idx = RanchRenderer.localIndex()
	local rec = if idx then RanchRenderer.plot(idx) else nil
	local state = WorldCore.state()
	local cows = if state and type(state.herd) == "table" and type(state.herd.cows) == "table" then state.herd.cows else {}
	local seen: { [string]: boolean } = {}
	if rec then
		for key, cr in rec.cowRecs do
			local agent = cr.agent
			local cow = cows[key]
			if agent and cr.cowId and type(cow) == "table" then
				seen[key] = true
				local p = plates[key]
				if p == nil then
					p = makePlate(key)
					plates[key] = p
					layout(p, true)
				end
				local plate = p :: Plate
				if plate.gui.Adornee ~= agent.cow.hitbox then
					plate.gui.Adornee = agent.cow.hitbox
				end
				refreshPlate(plate, cow, state)
			end
		end
	end
	for id, p in plates do
		if not seen[id] then
			p.gui:Destroy()
			plates[id] = nil
		end
	end
	-- World.Nameplate hint follows the World.Cow carrier
	local carrier = WorldCore.getHint(WorldTuning.HINT.Cow)
	local hintId = if carrier then carrier:GetAttribute("CowId") else nil
	local hp = if type(hintId) == "string" then plates[hintId] else nil
	WorldCore.setHint(WorldTuning.HINT.Nameplate, if hp then hp.card else nil)
end

local function onHerd()
	local state = WorldCore.state()
	if state == nil or type(state.herd) ~= "table" or type(state.herd.cows) ~= "table" then
		return
	end
	for id, p in plates do
		local cow = state.herd.cows[id]
		if type(cow) == "table" and p.gui.Enabled then
			refreshPlate(p, cow, state)
		end
	end
end

local lastSlow = 0
local function slowTick()
	local cam = WorldCore.cameraPosition()
	local fullD = WorldCore.pick(WorldTuning.PLATE_FULL)
	local compactD = WorldCore.pick(WorldTuning.PLATE_COMPACT)
	local now = os.clock()
	local careCheck = now - lastSlow >= 1
	if careCheck then
		lastSlow = now
	end
	local state = WorldCore.state()
	for id, p in plates do
		local agent = RanchRenderer.localAgent(id)
		if agent == nil then
			p.gui.Enabled = false
			continue
		end
		local pos = CowAnimator.positionOf(agent)
		local d = (pos - cam).Magnitude
		local isSel = selected == id
		local wantFull = d <= fullD or (isSel and d <= compactD)
		p.gui.Enabled = d <= compactD
		p.gui.MaxDistance = compactD
		if wantFull ~= p.full then
			layout(p, wantFull)
		end
		local s = agent.cow.scale
		if s ~= p.scale then
			p.scale = s
		end
		p.gui.StudsOffsetWorldSpace = Vector3.new(0, 2.6 * s + 1.4, 0)
		if careCheck and state and p.full then
			local cow = if type(state.herd) == "table" and type(state.herd.cows) == "table" then state.herd.cows[id] else nil
			p.dot.Visible = type(cow) == "table" and careReady(cow, state)
		end
	end
end

local function bounce(now: number)
	local still = WorldCore.reducedMotion()
	for _, p in plates do
		if p.ready and p.gui.Enabled then
			local off = if still then 0 else -math.abs(math.sin(now * math.pi * 1.4)) * 6
			p.badge.Position = UDim2.new(0.5, 0, 0, -3 + off)
		end
	end
	local r = ring
	local sel = selected
	if r and sel then
		local agent = RanchRenderer.localAgent(sel)
		if agent then
			local s = agent.cow.scale
			local pos = CowAnimator.positionOf(agent)
			r.Size = Vector3.new(0.15, 7.5 * s, 7.5 * s)
			r.CFrame = CFrame.new(pos + Vector3.new(0, 0.12, 0)) * CFrame.Angles(0, 0, math.rad(90))
			r.Transparency = 0.35
		else
			r.Transparency = 1
		end
	end
end

------------------------------------------------------------------------------------------------ public
-- Gold ring under a local cow and its plate shown in full up to the compact range (nil clears)
function Nameplates.setSelected(cowId: string?)
	selected = cowId
	if cowId == nil then
		local r = ring
		if r then
			r.Transparency = 1
		end
		return
	end
	if ring == nil then
		local p = WorldCore.part(Vector3.new(0.15, 7, 7), CFrame.new(0, -50, 0), WorldCore.color("gold"), { shape = "Cylinder", name = "SelectRing", transparency = 1 })
		p.Material = Enum.Material.Neon
		p.Parent = WorldCore.folder("Effects")
		ring = p
	end
end

function Nameplates.getSelected(): string?
	return selected
end

function Nameplates.plateOf(cowId: string): BillboardGui?
	local p = plates[cowId]
	return if p then p.gui else nil
end

function Nameplates.init(app: any)
	if initialized then
		return
	end
	initialized = true
	WorldCore.init(app)
	RanchRenderer.init(app)
	RanchRenderer.localCowsChanged:connect(reconcile)
	pcall(function()
		app.State.observe("herd", function()
			onHerd()
		end)
	end)
	local acc = 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc >= 0.25 then
			acc = 0
			slowTick()
		end
		bounce(os.clock())
	end)
	reconcile()
end

return Nameplates
