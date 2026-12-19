--!strict
-- PlotService (G13a): ranch plot ownership, arrival points and the public ranch Summary (TECH_FRAME 6.2).
--
--   PlotService.init()
--   PlotService.assign(player): number?          lowest free plot; moves the character there now and on respawn
--   PlotService.release(player)                  frees the plot (idempotent; also runs on PlayerRemoving)
--   PlotService.publish(player, state)           Summary attribute, rate-limited, written only when changed
--   PlotService.teleport(visitor, hostUserId): boolean     visitor arrival point (own id = home spawn)
--   PlotService.getPlotIndex(player): number?    PlotService.getOwnerUserId(index): number?
--   PlotService.getPlotModel(index): Model?      PlotService.getSummary(player): Summary?
--
-- Plot model attributes: PlotIndex, PlotId, PlotName, OwnerUserId (0 = vacant), OwnerName ("" = vacant),
-- Summary (JSON from PlotSummary.encode, "" = vacant / not yet published). Player attribute: PlotIndex.
-- Never mutates a state table and never requires GameService.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local WorldLayout = require(Shared:WaitForChild("Config"):WaitForChild("WorldLayout")) :: any
local PlotSummary = require(Shared:WaitForChild("Core"):WaitForChild("Lib"):WaitForChild("PlotSummary"))

local WorldFolder = script.Parent.Parent:WaitForChild("World")
local WorldBuilder = require(WorldFolder:WaitForChild("WorldBuilder"))
local Ranch = require(WorldFolder:WaitForChild("Ranch"))

type Rec = {
	player: Player,
	userId: number,
	index: number,
	lastAt: number, -- os.clock() of the last Summary build
	lastJson: string,
	summary: PlotSummary.Summary?,
	pending: any, -- latest state handed to publish(), not yet built
	scheduled: boolean,
	conns: { RBXScriptConnection },
	warned: boolean,
}

local PlotService = {}

PlotService.TIER_NAMES = { "Unknown", "Local", "Regional", "National", "International", "Legendary" }

local initialized = false
local config: any = nil
local owners: { [number]: number } = {} -- plot index -> userId
local recs: { [number]: Rec } = {} -- userId -> record
local boardScheduled = false
local boardLastAt = -math.huge

---------------------------------------------------------------------------------------------------------------
-- helpers
---------------------------------------------------------------------------------------------------------------

local function loadConfig(): any
	local ok, agg = pcall(function()
		return require(Shared:WaitForChild("Config"):WaitForChild("Config", 10) :: ModuleScript) :: any
	end)
	if ok and type(agg) == "table" then
		return agg
	end
	warn("[PlotService] Config aggregator unavailable, summaries use defaults: " .. tostring(agg))
	return { WorldLayout = WorldLayout }
end

local function anchorCFrame(index: number, name: string): CFrame?
	local model = WorldBuilder.getPlotModel(index)
	local anchors = model and model:FindFirstChild("Anchors")
	local part = anchors and anchors:FindFirstChild(name)
	if part and part:IsA("BasePart") then
		return part.CFrame
	end
	return nil
end

-- Places a character standing on `cf` (a ground-level anchor), facing its LookVector.
local function pivotCharacter(character: Model, cf: CFrame): boolean
	local found = character:FindFirstChild("HumanoidRootPart")
	if found == nil or not found:IsA("BasePart") then
		return false
	end
	local hrp = found :: BasePart
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local hip = if humanoid then humanoid.HipHeight else 2
	local lift = hip + hrp.Size.Y / 2 + 0.25
	local ok = pcall(function()
		character:PivotTo(cf + Vector3.new(0, lift, 0))
	end)
	if ok then
		hrp.AssemblyLinearVelocity = Vector3.zero
	end
	return ok
end

-- After a (re)spawn, wait for the root part and move the character to its ranch.
local function sendHome(rec: Rec, character: Model)
	task.spawn(function()
		local hrp = character:WaitForChild("HumanoidRootPart", 10)
		-- CharacterAdded can arrive before Workspace parenting in a multi-client session.
		local deadline = os.clock() + 10
		while character.Parent == nil and recs[rec.userId] == rec and os.clock() < deadline do
			task.wait(0.1)
		end
		if hrp == nil or recs[rec.userId] ~= rec or character.Parent == nil then
			return
		end
		task.wait()
		local cf = anchorCFrame(rec.index, "Spawn")
		if cf == nil or rec.player.Character ~= character then
			return
		end
		pivotCharacter(character, cf)
		-- the engine may still settle the spawn; correct once if the character ended up elsewhere
		task.wait(0.3)
		if recs[rec.userId] == rec and rec.player.Character == character and hrp.Parent then
			local root = hrp :: BasePart
			if (root.Position - cf.Position).Magnitude > 40 then
				pivotCharacter(character, cf)
			end
		end
	end)
end

local function boardRows(): { string }
	local list: { { name: string, tier: number, cows: number, legacy: number, index: number } } = {}
	for _, rec in recs do
		local s = rec.summary
		local name = rec.player.DisplayName
		table.insert(list, {
			name = name,
			tier = if s then s.repTier else 1,
			cows = if s then s.cowCount else 0,
			legacy = if s then s.legacy else 0,
			index = rec.index,
		})
	end
	table.sort(list, function(a, b)
		if a.legacy ~= b.legacy then
			return a.legacy > b.legacy
		end
		if a.tier ~= b.tier then
			return a.tier > b.tier
		end
		if a.cows ~= b.cows then
			return a.cows > b.cows
		end
		return a.index < b.index
	end)
	local rows: { string } = {}
	for i, e in list do
		-- "<tier> ranch" so the first tier reads as a reputation ("Unknown ranch"), not as a missing value
		-- (same defect class as STUDIO's "Unknown" HUD pill). See PlotSummary.boardRow.
		table.insert(rows, PlotSummary.boardRow(i, e.name, e.tier, e.cows, e.legacy, PlotService.TIER_NAMES))
	end
	if #rows == 0 then
		rows[1] = "The valley awaits its ranchers"
	end
	return rows
end

local function refreshBoard()
	boardLastAt = os.clock()
	local ok, err = pcall(function()
		WorldBuilder.setBoard("valley", boardRows())
	end)
	if not ok then
		warn("[PlotService] board refresh failed: " .. tostring(err))
	end
end

-- Coalesces board refreshes to at most one per BOARD_REFRESH seconds.
local function markBoard()
	if boardScheduled then
		return
	end
	local waitFor = boardLastAt + WorldLayout.BOARD_REFRESH - os.clock()
	if waitFor <= 0 then
		refreshBoard()
		return
	end
	boardScheduled = true
	task.delay(waitFor, function()
		boardScheduled = false
		refreshBoard()
	end)
end

local function flush(rec: Rec)
	if recs[rec.userId] ~= rec then
		return
	end
	local state = rec.pending
	rec.pending = nil
	if state == nil then
		return
	end
	rec.lastAt = os.clock()
	local ok, result = pcall(function()
		local summary = PlotSummary.build(state, config)
		return { summary = summary, json = PlotSummary.encode(summary) }
	end)
	if not ok then
		if not rec.warned then
			rec.warned = true
			warn("[PlotService] summary build failed for " .. tostring(rec.userId) .. ": " .. tostring(result))
		end
		return
	end
	if result.json == rec.lastJson then
		return
	end
	local model = WorldBuilder.getPlotModel(rec.index)
	if model == nil or owners[rec.index] ~= rec.userId then
		return
	end
	model:SetAttribute("Summary", result.json)
	rec.lastJson = result.json
	rec.summary = result.summary
	markBoard()
end

---------------------------------------------------------------------------------------------------------------
-- public
---------------------------------------------------------------------------------------------------------------

function PlotService.init()
	if initialized then
		return
	end
	initialized = true
	WorldBuilder.build()
	config = loadConfig()
	-- Tier names follow Config.ReputationTiers (single source of truth); the built-in list is the fallback.
	local tiers = config.ReputationTiers
	if type(tiers) == "table" and type(tiers.list) == "table" and #tiers.list > 0 then
		local names: { string } = {}
		for i, def in tiers.list do
			names[i] = if type(def) == "table" and type(def.name) == "string" then def.name
				else (PlotService.TIER_NAMES[i] or ("Tier " .. i))
		end
		PlotService.TIER_NAMES = names
	end
	for i = 1, WorldLayout.PLOT_COUNT do
		local model = WorldBuilder.getPlotModel(i)
		if model then
			model:SetAttribute("OwnerUserId", 0)
			model:SetAttribute("OwnerName", "")
			model:SetAttribute("Summary", "")
			Ranch.setOwner(model, nil)
		else
			warn("[PlotService] plot model missing: " .. i)
		end
	end
	Players.PlayerRemoving:Connect(function(player: Player)
		PlotService.release(player)
	end)
	refreshBoard()
end

function PlotService.assign(player: Player): number?
	if not initialized then
		PlotService.init()
	end
	local existing = recs[player.UserId]
	if existing then
		if player.Character then
			sendHome(existing, player.Character)
		end
		return existing.index
	end
	if player.Parent ~= Players then
		return nil
	end
	local index: number? = nil
	for i = 1, WorldLayout.PLOT_COUNT do
		if owners[i] == nil and WorldBuilder.getPlotModel(i) ~= nil then
			index = i
			break
		end
	end
	if index == nil then
		warn("[PlotService] no free plot for " .. player.Name)
		return nil
	end
	local plotIndex = index :: number
	local model = WorldBuilder.getPlotModel(plotIndex) :: Model
	local rec: Rec = {
		player = player,
		userId = player.UserId,
		index = plotIndex,
		lastAt = -math.huge,
		lastJson = "",
		summary = nil,
		pending = nil,
		scheduled = false,
		conns = {},
		warned = false,
	}
	owners[plotIndex] = player.UserId
	recs[player.UserId] = rec

	model:SetAttribute("OwnerUserId", player.UserId)
	model:SetAttribute("OwnerName", player.DisplayName)
	model:SetAttribute("Summary", "")
	Ranch.setOwner(model, player.DisplayName)
	player:SetAttribute("PlotIndex", plotIndex)

	table.insert(rec.conns, player.CharacterAdded:Connect(function(character: Model)
		sendHome(rec, character)
	end))
	if player.Character then
		sendHome(rec, player.Character)
	end
	markBoard()
	return plotIndex
end

function PlotService.release(player: Player)
	local rec = recs[player.UserId]
	if rec == nil then
		return
	end
	recs[player.UserId] = nil
	for _, c in rec.conns do
		c:Disconnect()
	end
	table.clear(rec.conns)
	rec.pending = nil
	if owners[rec.index] == rec.userId then
		owners[rec.index] = nil
		local model = WorldBuilder.getPlotModel(rec.index)
		if model then
			model:SetAttribute("OwnerUserId", 0)
			model:SetAttribute("OwnerName", "")
			model:SetAttribute("Summary", "")
			Ranch.setOwner(model, nil)
		end
	end
	pcall(function()
		player:SetAttribute("PlotIndex", nil)
	end)
	markBoard()
end

function PlotService.publish(player: Player, state: any)
	local rec = recs[player.UserId]
	if rec == nil or type(state) ~= "table" then
		return
	end
	rec.pending = state
	if rec.scheduled then
		return
	end
	local waitFor = rec.lastAt + WorldLayout.SUMMARY_MIN_INTERVAL - os.clock()
	if waitFor <= 0 then
		flush(rec)
		return
	end
	rec.scheduled = true
	task.delay(waitFor, function()
		rec.scheduled = false
		flush(rec)
	end)
end

function PlotService.teleport(visitor: Player, hostUserId: number): boolean
	if type(hostUserId) ~= "number" then
		return false
	end
	local host = recs[hostUserId]
	if host == nil then
		return false
	end
	local character = visitor.Character
	if character == nil then
		return false
	end
	local cf = anchorCFrame(host.index, if visitor.UserId == hostUserId then "Spawn" else "Visitor")
	if cf == nil then
		return false
	end
	return pivotCharacter(character, cf)
end

function PlotService.getPlotIndex(player: Player): number?
	local rec = recs[player.UserId]
	return if rec then rec.index else nil
end

function PlotService.getOwnerUserId(index: number): number?
	return owners[index]
end

function PlotService.getPlotModel(index: number): Model?
	return WorldBuilder.getPlotModel(index)
end

function PlotService.getSummary(player: Player): PlotSummary.Summary?
	local rec = recs[player.UserId]
	return if rec then rec.summary else nil
end

return PlotService
