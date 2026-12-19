--!strict
-- PlotData (G13b): the only World module that knows G13a's instance names, attributes and Summary encoding.
--   Geometry: Config.WorldLayout (plain numbers, never streamed).
--   Owners:   workspace.World.Plots.Plot<i> attributes OwnerUserId (0 = vacant), OwnerName, Summary (JSON).
--   Summary:  Core/Lib/PlotSummary.decode -> { cowCount, facilities, tiers (0..4), cows = { {id, breedId, coat?,
--             stars, stage, size, sex, finished} }, repTier, legacy, vip, founder }.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Lib = Shared:WaitForChild("Core"):WaitForChild("Lib")
local Signal = require(Lib:WaitForChild("Signal"))
local PlotSummary = require(Lib:WaitForChild("PlotSummary"))
local WorldCore = require(script.Parent.WorldCore)

export type Pad = { cframe: CFrame, size: Vector2 } -- centre of the top face (+Y up, front = LookVector), footprint X, Z
export type PlotGeometry = {
	index: number,
	origin: CFrame, -- plot frame (ground level); LookVector points at the town
	center: Vector3,
	pasture: Pad, -- wander rectangle; cframe at the pasture's top surface
	gate: Vector3, -- ground point where animals arrive and leave
	pads: { [string]: Pad }, -- facilityId -> pad
	padOrder: { string },
}
export type OwnerInfo = { userId: number, name: string, isLocal: boolean, summary: any? }

local PlotData = {}
PlotData.order = 10

PlotData.changed = Signal.new() -- (plotIndex: number)  owner or summary changed
PlotData.localChanged = Signal.new() -- (plotIndex: number?) the local plot index changed
PlotData.ready = Signal.new() -- () geometry available

local initialized = false
local isReadyFlag = false
local geometry: { [number]: PlotGeometry } = {}
local owners: { [number]: OwnerInfo } = {}
local models: { [number]: Model } = {}
local localIndex: number? = nil
local plotCount = 0
local town: { center: Vector3, radius: number }? = nil

local function num(v: any, default: number): number
	if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
		return v
	end
	return default
end

local function buildGeometry(layout: any)
	if type(layout) ~= "table" or type(layout.list) ~= "table" then
		return
	end
	local P = layout.PASTURE or { x = 0, z = 6, sizeX = 68, sizeZ = 52, topY = 0.7 }
	local G = layout.GATE or { x = 0, z = -16 }
	local padTop = num(layout.PAD_TOP_Y, 0.8)
	for _, plot in layout.list do
		if type(plot) == "table" and type(plot.index) == "number" then
			local origin = CFrame.new(num(plot.x, 0), num(plot.y, 0), num(plot.z, 0))
				* CFrame.Angles(0, math.rad(num(plot.yaw, 0)), 0)
			local topY = num(P.topY, 0.7)
			local pads: { [string]: Pad } = {}
			local order: { string } = {}
			if type(layout.PADS) == "table" then
				for _, pad in layout.PADS do
					if type(pad) == "table" and type(pad.id) == "string" then
						pads[pad.id] = {
							cframe = origin * CFrame.new(num(pad.x, 0), padTop, num(pad.z, 0))
								* CFrame.Angles(0, math.rad(num(pad.yaw, 0)), 0),
							size = Vector2.new(num(pad.sizeX, 20), num(pad.sizeZ, 20)),
						}
						table.insert(order, pad.id)
					end
				end
			end
			geometry[plot.index] = {
				index = plot.index,
				origin = origin,
				center = origin.Position,
				pasture = {
					cframe = origin * CFrame.new(num(P.x, 0), topY, num(P.z, 0)),
					size = Vector2.new(num(P.sizeX, 68), num(P.sizeZ, 52)),
				},
				gate = (origin * CFrame.new(num(G.x, 0), topY, num(G.z, -16))).Position,
				pads = pads,
				padOrder = order,
			}
			plotCount = math.max(plotCount, plot.index)
		end
	end
	local T = layout.TOWN
	if type(T) == "table" then
		town = {
			center = Vector3.new(num(T.x, 0), num(T.plazaTopY, 0.4), num(T.z, 0)),
			radius = num(T.freeRadius, 30),
		}
	end
end

local function refreshLocal()
	local me = Players.LocalPlayer.UserId
	local found: number? = nil
	for i, info in owners do
		if info.userId == me and me ~= 0 then
			found = i
		end
	end
	if found == nil then
		local attr = Players.LocalPlayer:GetAttribute("PlotIndex")
		if type(attr) == "number" and geometry[attr] then
			local info = owners[attr]
			if info == nil or info.userId == me then
				found = attr
			end
		end
	end
	for i, info in owners do
		info.isLocal = (i == found)
	end
	if found ~= localIndex then
		localIndex = found
		WorldCore.fire(PlotData.localChanged, found)
	end
end

local function readPlot(index: number)
	local model = models[index]
	if model == nil then
		return
	end
	local userId = model:GetAttribute("OwnerUserId")
	local uid = if type(userId) == "number" then userId else 0
	-- Studio assigns negative IDs to test players. Only zero denotes an empty plot.
	if uid == 0 then
		if owners[index] ~= nil then
			owners[index] = nil
			refreshLocal()
			WorldCore.fire(PlotData.changed, index)
		end
		return
	end
	local name = model:GetAttribute("OwnerName")
	local summary = nil
	local ok, decoded = pcall(PlotSummary.decode, model:GetAttribute("Summary"))
	if ok then
		summary = decoded
	end
	owners[index] = {
		userId = uid,
		name = if type(name) == "string" then name else "",
		isLocal = false,
		summary = summary,
	}
	refreshLocal()
	WorldCore.fire(PlotData.changed, index)
end

local function watchPlot(index: number, model: Model)
	models[index] = model
	for _, attr in { "OwnerUserId", "OwnerName", "Summary" } do
		model:GetAttributeChangedSignal(attr):Connect(function()
			readPlot(index)
		end)
	end
	readPlot(index)
end

function PlotData.isReady(): boolean
	return isReadyFlag
end

function PlotData.localIndex(): number?
	return localIndex
end

function PlotData.count(): number
	return plotCount
end

function PlotData.geometry(index: number): PlotGeometry?
	return geometry[index]
end

function PlotData.owner(index: number): OwnerInfo?
	return owners[index]
end

function PlotData.summary(index: number): any?
	local o = owners[index]
	return if o then o.summary else nil
end

function PlotData.model(index: number): Model?
	return models[index]
end

function PlotData.town(): { center: Vector3, radius: number }?
	return town
end

-- Plot index whose owner has this user id
function PlotData.indexOfUser(userId: number): number?
	for i, info in owners do
		if info.userId == userId then
			return i
		end
	end
	return nil
end

function PlotData.init(app: any)
	if initialized then
		return
	end
	initialized = true
	WorldCore.init(app)
	local config = WorldCore.config()
	buildGeometry(if config then config.WorldLayout else nil)
	isReadyFlag = next(geometry) ~= nil
	if not isReadyFlag then
		warn("[World] Config.WorldLayout missing: the client world stays idle")
		return
	end
	WorldCore.fire(PlotData.ready)
	Players.LocalPlayer:GetAttributeChangedSignal("PlotIndex"):Connect(refreshLocal)
	task.spawn(function()
		local worldFolder = workspace:WaitForChild("World", 30)
		local plots = if worldFolder then worldFolder:WaitForChild("Plots", 30) else nil
		if plots == nil then
			warn("[World] workspace.World.Plots not found: other ranches will not render")
			return
		end
		for i = 1, plotCount do
			task.spawn(function()
				local m = plots:WaitForChild("Plot" .. tostring(i), 30)
				if m and m:IsA("Model") then
					watchPlot(i, m)
				end
			end)
		end
	end)
end

return PlotData
