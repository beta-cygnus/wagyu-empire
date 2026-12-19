--!strict
-- Interactions (G13b): the 30-second loop directly in the world, for the local player's OWN cows and buildings.
--   Tap / click a cow (app.Input.onWorldTap)  -> care it (Herd.Care) with hearts, or open Cow Detail
--   Right click a cow / tap its nameplate      -> Cow Detail
--   ProximityPrompts: BrushPrompt (E / X) + DetailPrompt (F / Y) on the nearest own cow; one "Prompt" per own building
--   Tap / prompt a building                    -> its screen (WorldTuning.FACILITY_SCREEN), else Facilities
--   Server-built interactables (CollectionService tag "WorldInteract", attrs OpenScreen / PromptText / PromptObject)
-- Input gate: nothing happens while a blocking screen is open, while any setEnabled(false, reason) holds, or
-- without a character. Other players' ranches are look-only.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Core = Shared:WaitForChild("Core")
local Signal = require(Core:WaitForChild("Lib"):WaitForChild("Signal"))
local Herd = require(Core:WaitForChild("Systems"):WaitForChild("Herd"))

local WorldCore = require(script.Parent.WorldCore)
local WorldTuning = require(script.Parent.WorldTuning)
local WorldMath = require(script.Parent.WorldMath)
local CowAnimator = require(script.Parent.CowAnimator)
local RanchRenderer = require(script.Parent.RanchRenderer)
local Ambience = require(script.Parent.Ambience)
local Nameplates = require(script.Parent.Nameplates)

export type Interaction = {
	kind: string, -- "cow" | "facility" | "static"
	id: string, -- cowId, facilityId, or the static interactable's screen id
	action: string, -- "brush" | "details" | "sell" | "open" | "build" | "denied"
	source: string, -- "tap" | "prompt" | "nameplate" | "api"
	ok: boolean,
	code: string?, -- Herd.Care error code, or "InputDisabled" | "Throttled" | "Cooldown" | "Locked"
	careActionId: string?, -- care action sent (brush, massage, ...)
}

local Interactions = {}
Interactions.order = 50
Interactions.interacted = Signal.new() -- (info: Interaction)

local initialized = false
local app: any = nil
local disabled: { [string]: boolean } = {}
local gateOpen = false
local inFlight: { [string]: boolean } = {}
local lastCare: { [string]: number } = {}
local lastAny = 0
local pausedUntil = 0

local brushPrompt: ProximityPrompt? = nil
local detailPrompt: ProximityPrompt? = nil
local promptCow: string? = nil
local buildingPrompts: { [string]: ProximityPrompt } = {}
local staticPrompts: { [Instance]: { prompt: ProximityPrompt, proxy: BasePart } } = {}

local function report(info: Interaction)
	WorldCore.fire(Interactions.interacted, info)
end

local function gate(): boolean
	if next(disabled) ~= nil then
		return false
	end
	if app == nil then
		return false
	end
	local okB, blocking = pcall(app.Screens.isBlocking)
	if okB and blocking == true then
		return false
	end
	return WorldCore.characterRoot() ~= nil
end

local function stateCow(cowId: string): any
	local state = WorldCore.state()
	if state and type(state.herd) == "table" and type(state.herd.cows) == "table" then
		local cow = state.herd.cows[cowId]
		if type(cow) == "table" then
			return cow
		end
	end
	return nil
end

local function careActions(): { any }
	local config = WorldCore.config()
	if config and config.CareActions and type(config.CareActions.list) == "table" then
		return config.CareActions.list
	end
	return {}
end

local function careName(actionId: string): string
	local config = WorldCore.config()
	local entry = if config and config.CareActions and type(config.CareActions.byId) == "table" then config.CareActions.byId[actionId] else nil
	if type(entry) == "table" and type(entry.name) == "string" then
		return entry.name
	end
	return "Brush"
end

local function pickCare(cow: any): (string?, number)
	local state = WorldCore.state()
	return WorldMath.chooseCare(careActions(), cow.care, WorldCore.serverNow(), function(action: any): boolean
		local ok, r = pcall(Herd.careUnlocked, state, action)
		return ok and r == true
	end, WorldTuning.TAP_CARE_ACTION_ID)
end

local function openScreen(id: string, params: any)
	if app then
		pcall(app.Screens.open, id, params)
	end
end

------------------------------------------------------------------------------------------------ actions
function Interactions.details(cowId: string, source: string)
	if not gateOpen and source ~= "api" then
		report({ kind = "cow", id = cowId, action = "denied", source = source, ok = false, code = "InputDisabled" })
		return
	end
	openScreen("CowDetail", { cowId = cowId, source = "world" })
	report({ kind = "cow", id = cowId, action = "details", source = source, ok = true })
end

local function deny(cowId: string, source: string, code: string, bubble: string?)
	local agent = RanchRenderer.localAgent(cowId)
	if agent then
		CowAnimator.react(agent, "deny")
	end
	if bubble then
		Ambience.text({ cowId = cowId }, bubble, "info")
	end
	WorldCore.sound("denied")
	report({ kind = "cow", id = cowId, action = "denied", source = source, ok = false, code = code })
end

local function sendCare(cowId: string, actionId: string, source: string, cowName: string)
	inFlight[cowId] = true
	lastCare[cowId] = os.clock()
	lastAny = os.clock()
	task.spawn(function()
		local ok, code = false, "Internal"
		local okCall, r1, r2 = pcall(app.Net.command, "Herd.Care", { cowId = cowId, actionId = actionId }, { silent = true })
		if okCall then
			ok, code = r1 == true, if r1 == true then "" else tostring(r2)
		end
		inFlight[cowId] = nil
		if ok then
			Ambience.hearts({ cowId = cowId }, 3)
			WorldCore.sound("brush")
			report({ kind = "cow", id = cowId, action = "brush", source = source, ok = true, careActionId = actionId })
			return
		end
		if code == "Cooldown" then
			local cow = stateCow(cowId)
			local waitS = 0
			if cow then
				local _, w = pickCare(cow)
				waitS = w
			end
			deny(cowId, source, code, WorldMath.waitText(waitS))
			return
		elseif code == "Busy" then
			WorldCore.toast(cowName .. " is busy right now", "info")
		elseif code == "Locked" then
			WorldCore.toast("That care action is not unlocked yet", "info")
		elseif code == "InsufficientFunds" then
			WorldCore.toast("Not enough yen for that", "warn")
		elseif code == "Requirements" then
			WorldCore.toast("Not unlocked yet", "info")
		elseif code == "RateLimited" then
			pausedUntil = os.clock() + 1
		elseif code == "NotFound" or code == "BadArgs" or code == "Invalid" or code == "NotReady" then
			-- the next state patch resyncs the view
		else
			WorldCore.toast("Couldn't do that (" .. code .. ")", "warn")
		end
		report({ kind = "cow", id = cowId, action = "denied", source = source, ok = false, code = code, careActionId = actionId })
	end)
end

-- The primary action on an own cow (tap, BrushPrompt)
function Interactions.primary(cowId: string, source: string)
	if not gateOpen and source ~= "api" then
		report({ kind = "cow", id = cowId, action = "denied", source = source, ok = false, code = "InputDisabled" })
		return
	end
	local cow = stateCow(cowId)
	if cow == nil then
		return
	end
	local okOpen, detailOpen = pcall(app.Screens.isOpen, "CowDetail")
	if okOpen and detailOpen then
		Interactions.details(cowId, source)
		return
	end
	if cow.lock ~= nil or (cow.keep and cow.stage == "finished") then
		Interactions.details(cowId, source)
		return
	end
	if cow.stage == "finished" then
		openScreen("CowDetail", { cowId = cowId, intent = "sell", source = "world" })
		report({ kind = "cow", id = cowId, action = "sell", source = source, ok = true })
		return
	end
	local now = os.clock()
	if inFlight[cowId] or now < pausedUntil or now - (lastCare[cowId] or -1e9) < WorldTuning.CARE_THROTTLE_COW or now - lastAny < WorldTuning.CARE_THROTTLE_GLOBAL then
		report({ kind = "cow", id = cowId, action = "denied", source = source, ok = false, code = "Throttled" })
		return
	end
	local actionId, waitS = pickCare(cow)
	if actionId == nil then
		deny(cowId, source, "Cooldown", WorldMath.waitText(waitS))
		return
	end
	sendCare(cowId, actionId :: string, source, if type(cow.name) == "string" then cow.name else "This cow")
end

-- Building action: its screen when built and unlocked, else Facilities, else explain the gate
function Interactions.openFacility(facilityId: string, source: string)
	if not gateOpen and source ~= "api" then
		report({ kind = "facility", id = facilityId, action = "denied", source = source, ok = false, code = "InputDisabled" })
		return
	end
	local level = RanchRenderer.buildingLevel(nil, facilityId)
	local screen, why = WorldMath.buildingRoute(facilityId, level, WorldTuning.FACILITY_SCREEN, function(id: string): boolean
		local ok, r = pcall(app.Screens.isUnlocked, id)
		return ok and r == true
	end)
	if screen == nil then
		WorldCore.toast("🔒 Sell your first cow to unlock facilities", "info")
		report({ kind = "facility", id = facilityId, action = "denied", source = source, ok = false, code = "Locked" })
		return
	end
	openScreen(screen :: string, { facilityId = facilityId, source = "world" })
	report({ kind = "facility", id = facilityId, action = if why == "screen" then "open" else "build", source = source, ok = true })
end

local function openStatic(part: Instance, source: string)
	local screen = part:GetAttribute("OpenScreen")
	if type(screen) ~= "string" or screen == "" then
		return
	end
	if not gateOpen then
		report({ kind = "static", id = screen, action = "denied", source = source, ok = false, code = "InputDisabled" })
		return
	end
	openScreen(screen, { source = "world" })
	report({ kind = "static", id = screen, action = "open", source = source, ok = true })
end

------------------------------------------------------------------------------------------------ hit testing
local function classify(hit: Instance): (string?, string?, Instance?)
	local static = hit:GetAttribute("WorldInteractTarget")
	if typeof(static) == "string" then
		for target, s in staticPrompts do
			if s.proxy == hit then
				return "static", static, target
			end
		end
	end
	local node: Instance? = hit
	while node and node ~= workspace do
		if node:IsA("Model") then
			local cowId = node:GetAttribute("CowId")
			if type(cowId) == "string" and node:GetAttribute("Own") == true then
				return "cow", cowId, node
			end
			local fid = node:GetAttribute("FacilityId")
			if type(fid) == "string" and node:GetAttribute("Own") == true then
				return "facility", fid, node
			end
		end
		node = node.Parent
	end
	return nil, nil, nil
end

local function raycast(ray: Ray): RaycastResult?
	local idx = RanchRenderer.localIndex()
	local list: { Instance } = {}
	local rec = if idx then RanchRenderer.plot(idx) else nil
	if rec then
		table.insert(list, rec.cows)
		table.insert(list, rec.buildings)
	end
	for _, s in staticPrompts do
		table.insert(list, s.proxy)
	end
	if #list == 0 then
		return nil
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = list
	return workspace:Raycast(ray.Origin, ray.Direction.Unit * WorldTuning.TAP_DISTANCE, params)
end

local function onTap(ray: Ray, secondary: boolean)
	if not gateOpen then
		return
	end
	local result = raycast(ray)
	if result == nil then
		return
	end
	local kind, id, inst = classify(result.Instance)
	if kind == "cow" and id then
		if secondary then
			Interactions.details(id, "tap")
		else
			Interactions.primary(id, "tap")
		end
	elseif kind == "facility" and id then
		Interactions.openFacility(id, "tap")
	elseif kind == "static" and inst then
		openStatic(inst, "tap")
	end
end

------------------------------------------------------------------------------------------------ prompts
local function makePrompt(name: string, key: Enum.KeyCode, pad: Enum.KeyCode, distance: number): ProximityPrompt
	local p = Instance.new("ProximityPrompt")
	p.Name = name
	p.KeyboardKeyCode = key
	p.GamepadKeyCode = pad
	p.HoldDuration = 0
	p.RequiresLineOfSight = false
	p.MaxActivationDistance = distance
	p.Style = Enum.ProximityPromptStyle.Default
	return p
end

local function updateCowPrompts()
	local bp, dp = brushPrompt, detailPrompt
	if bp == nil or dp == nil then
		return
	end
	local hrp = WorldCore.characterRoot()
	local idx = RanchRenderer.localIndex()
	local rec = if idx then RanchRenderer.plot(idx) else nil
	local best: string? = nil
	local bestD = WorldTuning.PROMPT_DISTANCE_COW
	if hrp and rec then
		for key, cr in rec.cowRecs do
			local agent = cr.agent
			if agent and cr.cowId then
				local d = (CowAnimator.positionOf(agent) - hrp.Position).Magnitude
				local rank = d - (if key == promptCow then 1.5 else 0)
				if d <= WorldTuning.PROMPT_DISTANCE_COW and rank < bestD then
					best, bestD = key, rank
				end
			end
		end
	end
	if best == nil then
		bp.Parent = nil
		dp.Parent = nil
		promptCow = nil
		return
	end
	local agent = RanchRenderer.localAgent(best :: string)
	if agent == nil then
		return
	end
	if bp.Parent ~= agent.cow.hitbox then
		bp.Parent = agent.cow.hitbox
		dp.Parent = agent.cow.hitbox
	end
	promptCow = best
	local cow = stateCow(best :: string)
	if cow then
		local name = if type(cow.name) == "string" then cow.name else ""
		local shown = WorldCore.safeText(name, 24)
		bp.ObjectText = shown
		dp.ObjectText = shown
		if cow.lock ~= nil or (cow.keep and cow.stage == "finished") then
			bp.ActionText = "Details"
		elseif cow.stage == "finished" then
			bp.ActionText = "Sell…"
		else
			local actionId = pickCare(cow)
			bp.ActionText = if actionId then WorldCore.safeText(careName(actionId :: string), 20) else "Brush"
		end
	end
	bp.Enabled = gateOpen
	dp.Enabled = gateOpen and cow ~= nil and bp.ActionText ~= "Details"
end

-- Building prompts live on their own invisible anchor at each pad (never inside the rebuilt building model)
local promptAnchors: { [string]: BasePart } = {}
local promptPlot: number? = nil

local function reconcileBuildingPrompts()
	local idx = RanchRenderer.localIndex()
	local rec = if idx then RanchRenderer.plot(idx) else nil
	if idx ~= promptPlot then
		for id, p in buildingPrompts do
			p:Destroy()
			buildingPrompts[id] = nil
		end
		for id, anchorPart in promptAnchors do
			anchorPart:Destroy()
			promptAnchors[id] = nil
		end
		promptPlot = idx
	end
	if rec == nil then
		return
	end
	for _, id in rec.geo.padOrder do
		local br = rec.buildRecs[id]
		local pad = rec.geo.pads[id]
		-- a prompt once the pad shows a lot or a building (none while the facilities system is still locked)
		local shown = br ~= nil and (br.tier >= 0 or br.want >= 0)
		local existing = buildingPrompts[id]
		if not shown and existing then
			existing:Destroy()
			buildingPrompts[id] = nil
		end
		if br and pad and shown then
			local anchorPart = promptAnchors[id]
			if anchorPart == nil then
				local part = WorldCore.part(Vector3.new(1, 1, 1), pad.cframe * CFrame.new(0, 3, 0), Color3.new(1, 1, 1), { name = "PromptAnchor_" .. id, transparency = 1 })
				part.Parent = WorldCore.folder("Interactables")
				promptAnchors[id] = part
				anchorPart = part
			end
			local p = buildingPrompts[id]
			if p == nil then
				local prompt = makePrompt("Prompt", Enum.KeyCode.E, Enum.KeyCode.ButtonX, WorldTuning.PROMPT_DISTANCE_BUILDING)
				local facilityId = id
				prompt.Triggered:Connect(function()
					Interactions.openFacility(facilityId, "prompt")
				end)
				prompt.Parent = anchorPart
				buildingPrompts[id] = prompt
				p = prompt
			end
			local prompt = p :: ProximityPrompt
			prompt.ObjectText = WorldCore.safeText(br.label, 28)
			prompt.ActionText = if br.tier >= 1 then "Open" else "Build"
			prompt.Enabled = gateOpen
		end
	end
end

local function addStatic(part: Instance)
	if not part:IsA("BasePart") or staticPrompts[part] then
		return
	end
	local p = makePrompt("WorldPrompt", Enum.KeyCode.E, Enum.KeyCode.ButtonX, WorldTuning.PROMPT_DISTANCE_STATIC)
	local text = part:GetAttribute("PromptText")
	local object = part:GetAttribute("PromptObject")
	p.ActionText = if type(text) == "string" and text ~= "" then WorldCore.safeText(text, 20) else "Open"
	p.ObjectText = if type(object) == "string" then WorldCore.safeText(object, 28) else ""
	p.Triggered:Connect(function()
		openStatic(part, "prompt")
	end)
	p.Parent = part
	-- an invisible, queryable twin so taps land even when the server part has CanQuery off
	local bp = part :: BasePart
	local proxy = WorldCore.part(bp.Size + Vector3.new(0.4, 0.4, 0.4), bp.CFrame, Color3.new(1, 1, 1), { name = "TapProxy", transparency = 1, query = true })
	proxy:SetAttribute("WorldInteractTarget", tostring(part:GetAttribute("OpenScreen")))
	proxy.Parent = WorldCore.folder("Interactables")
	staticPrompts[part] = { prompt = p, proxy = proxy }
end

local function removeStatic(part: Instance)
	local s = staticPrompts[part]
	if s then
		s.prompt:Destroy()
		s.proxy:Destroy()
		staticPrompts[part] = nil
	end
end

local function refreshGate()
	local open = gate()
	if open == gateOpen then
		return
	end
	gateOpen = open
	for _, p in buildingPrompts do
		p.Enabled = open
	end
	for _, s in staticPrompts do
		s.prompt.Enabled = open
	end
	local bp, dp = brushPrompt, detailPrompt
	if bp then
		bp.Enabled = open
	end
	if dp then
		dp.Enabled = open and bp ~= nil and bp.ActionText ~= "Details"
	end
end

------------------------------------------------------------------------------------------------ public
function Interactions.setEnabled(enabled: boolean, reason: string?)
	local r = reason or "api"
	if enabled then
		disabled[r] = nil
	else
		disabled[r] = true
	end
	refreshGate()
end

function Interactions.isEnabled(): boolean
	return gateOpen
end

function Interactions.init(a: any)
	if initialized then
		return
	end
	initialized = true
	app = a
	WorldCore.init(a)
	RanchRenderer.init(a)
	Ambience.init(a)
	Nameplates.init(a)

	local bp = makePrompt("BrushPrompt", Enum.KeyCode.E, Enum.KeyCode.ButtonX, WorldTuning.PROMPT_DISTANCE_COW)
	bp.ActionText = "Brush"
	bp.Triggered:Connect(function()
		local id = promptCow
		if id then
			Interactions.primary(id, "prompt")
		end
	end)
	brushPrompt = bp
	local dp = makePrompt("DetailPrompt", Enum.KeyCode.F, Enum.KeyCode.ButtonY, WorldTuning.PROMPT_DISTANCE_COW)
	bp.UIOffset = Vector2.new(0, -52)
	dp.UIOffset = Vector2.new(0, 52)
	dp.ActionText = "Details"
	dp.Triggered:Connect(function()
		local id = promptCow
		if id then
			Interactions.details(id, "prompt")
		end
	end)
	detailPrompt = dp

	Nameplates.activated:connect(function(cowId: string)
		Interactions.details(cowId, "nameplate")
	end)
	pcall(function()
		a.Input.onWorldTap(function(_screenPos: Vector2, ray: Ray)
			refreshGate()
			onTap(ray, false)
		end)
	end)
	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed or input.UserInputType ~= Enum.UserInputType.MouseButton2 then
			return
		end
		refreshGate()
		local cam = workspace.CurrentCamera
		if cam == nil or not gateOpen then
			return
		end
		local ray = cam:ViewportPointToRay(input.Position.X, input.Position.Y)
		local result = raycast(ray)
		if result then
			local kind, id = classify(result.Instance)
			if kind == "cow" and id then
				Interactions.details(id, "tap")
			end
		end
	end)
	RanchRenderer.plotChanged:connect(function(index: number)
		if index == RanchRenderer.localIndex() then
			reconcileBuildingPrompts()
		end
	end)
	RanchRenderer.buildingChanged:connect(function(index: number)
		if index == RanchRenderer.localIndex() then
			reconcileBuildingPrompts()
		end
	end)
	for _, part in CollectionService:GetTagged("WorldInteract") do
		addStatic(part)
	end
	CollectionService:GetInstanceAddedSignal("WorldInteract"):Connect(addStatic)
	CollectionService:GetInstanceRemovedSignal("WorldInteract"):Connect(removeStatic)
	Players.LocalPlayer.CharacterAdded:Connect(function()
		task.defer(refreshGate)
	end)

	local acc = 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc >= 0.2 then
			acc = 0
			refreshGate()
			updateCowPrompts()
			reconcileBuildingPrompts()
		end
	end)
	refreshGate()
	reconcileBuildingPrompts()
end

return Interactions
