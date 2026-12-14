--!strict
-- WorldBuilder (G13a): builds the static world once at boot (TECH_FRAME 6.2: WorldBuilder.build()).
--
-- workspace.World (Folder)  attrs Version, Built, PartCount
--   Base (Part)             rolling green base, top at WorldLayout.GROUND_Y
--   Town (Model)            market town (see Town.luau), Persistent
--   Paths (Folder)          ring road + spokes
--   Plots (Folder)          Plot1..Plot8 (Model, Persistent) — see Ranch.luau / design/specs/G13a_World.md
--   Hills, Trees, Rocks, Mountains (Folders)
-- The whole tree is assembled off-workspace and parented in one step. Idempotent.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local WorldLayout = require(Shared:WaitForChild("Config"):WaitForChild("WorldLayout")) :: any

local Parts = require(script.Parent.Parts)
local Nature = require(script.Parent.Nature)
local Town = require(script.Parent.Town)
local Ranch = require(script.Parent.Ranch)
local Atmosphere = require(script.Parent.Atmosphere)

local WorldBuilder = {}

WorldBuilder.ROOT_NAME = "World"

local root: Folder? = nil

-- Builds the world (first call) and returns workspace.World.
function WorldBuilder.build(): Folder
	local existing = root
	if existing and existing.Parent then
		return existing
	end
	local found = workspace:FindFirstChild(WorldBuilder.ROOT_NAME)
	if found and found:IsA("Folder") and found:GetAttribute("Built") == true then
		root = found
		return found
	end

	local startCount = Parts.count
	local folder = Instance.new("Folder")
	folder.Name = WorldBuilder.ROOT_NAME

	Nature.ground(folder)
	Town.build(folder)
	Nature.roads(folder)
	local plots = Parts.folder(folder, "Plots")
	for _, plot in WorldLayout.list do
		Ranch.build(plots, plot)
	end
	Nature.scatter(folder)

	local built = Parts.count - startCount
	folder:SetAttribute("Version", WorldLayout.VERSION)
	folder:SetAttribute("PartCount", built)
	folder:SetAttribute("Built", true)
	if built > WorldLayout.PART_WARN then
		warn(string.format("[WorldBuilder] static world uses %d parts (budget %d)", built, WorldLayout.PART_BUDGET))
	end
	folder.Parent = workspace
	root = folder

	local ok, err = pcall(function()
		Atmosphere.apply()
		Atmosphere.startDayCycle()
	end)
	if not ok then
		warn("[WorldBuilder] atmosphere setup failed: " .. tostring(err))
	end
	return folder
end

-- workspace.World, or nil before build().
function WorldBuilder.getRoot(): Folder?
	local r = root
	if r and r.Parent then
		return r
	end
	return nil
end

-- The plot model for index 1..8, or nil.
function WorldBuilder.getPlotModel(index: number): Model?
	local r = WorldBuilder.getRoot()
	local plots = r and r:FindFirstChild("Plots")
	local m = plots and plots:FindFirstChild("Plot" .. tostring(index))
	if m and m:IsA("Model") then
		return m
	end
	return nil
end

-- The town model, or nil.
function WorldBuilder.getTown(): Model?
	local r = WorldBuilder.getRoot()
	local m = r and r:FindFirstChild("Town")
	if m and m:IsA("Model") then
		return m
	end
	return nil
end

-- Writes up to 8 rows onto a town leaderboard ("valley" | "earnings" | "grades"). Server only.
-- PlotService owns "valley"; the other two are free for LeaderboardService (G8).
function WorldBuilder.setBoard(boardId: string, rows: { string }, title: string?): boolean
	if type(boardId) ~= "string" or type(rows) ~= "table" then
		return false
	end
	return Town.setBoard(boardId, rows, title)
end

-- Clock hour (0..24) the day cycle shows at server time t.
function WorldBuilder.clockAt(t: number): number
	return Atmosphere.clockAt(t)
end

return WorldBuilder
