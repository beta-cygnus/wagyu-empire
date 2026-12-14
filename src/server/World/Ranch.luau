--!strict
-- Ranch (G13a): builds one ranch plot from WorldLayout and keeps its sign in sync with the owner.
--
-- Plot model (workspace.World.Plots.Plot<i>), PrimaryPart = Ground, pivot = plot frame (see WorldLayout):
--   Ground (slab, top Y 0.6) · Pasture (top Y 0.7) · Pads/<facilityId> (top Y 0.8, flat and EMPTY) ·
--   Paths · Fence · Hedge · Arch · Sign · Decor · Anchors/{Spawn, Visitor, Gate}
-- The server never builds facility buildings, cows or prompts on pads (G13b renders those).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local WorldLayout = require(Shared:WaitForChild("Config"):WaitForChild("WorldLayout")) :: any
local Parts = require(script.Parent.Parts)
local Nature = require(script.Parent.Nature)

local C = Parts.C
local Ranch = {}

Ranch.VACANT_TEXT = "Unclaimed ranch"

-- The plot frame: local Y equals world height.
function Ranch.plotCFrame(plot: any): CFrame
	return CFrame.new(plot.x, plot.y, plot.z) * CFrame.Angles(0, math.rad(plot.yaw), 0)
end

-- World CFrame of a pad's top-face centre; the building front faces its LookVector.
function Ranch.padCFrame(plot: any, pad: any): CFrame
	return Ranch.plotCFrame(plot)
		* CFrame.new(pad.x, WorldLayout.PAD_TOP_Y, pad.z)
		* CFrame.Angles(0, math.rad(pad.yaw), 0)
end

local function anchor(parent: Instance, name: string, cf: CFrame): Part
	return Parts.block(parent, {
		name = name,
		size = Vector3.new(1, 1, 1),
		cf = cf,
		kind = "anchor",
	})
end

local function buildFence(parent: Instance, L: (x: number, y: number, z: number) -> CFrame)
	local fence = Parts.model(nil, "Fence")
	local P = WorldLayout.PASTURE
	local x0, x1 = P.x - P.sizeX / 2, P.x + P.sizeX / 2
	local z0, z1 = P.z - P.sizeZ / 2, P.z + P.sizeZ / 2
	local gateHalf = 5
	local baseY = P.topY
	local segments = {
		{ x0, z1, x1, z1 }, -- back
		{ x0, z0, x0, z1 }, -- left
		{ x1, z0, x1, z1 }, -- right
		{ x0, z0, P.x - gateHalf, z0 }, -- front left
		{ P.x + gateHalf, z0, x1, z0 }, -- front right
	}
	local posts: { [string]: boolean } = {}
	local function post(x: number, z: number)
		local key = string.format("%.1f:%.1f", x, z)
		if posts[key] then
			return
		end
		posts[key] = true
		Parts.block(fence, {
			name = "Post",
			size = Vector3.new(0.8, 3.5, 0.8),
			cf = L(x, baseY + 1.65, z), -- bottom on the slab (0.6)
			color = C.woodDark,
			material = Enum.Material.Wood,
			kind = "solid",
			shadow = false,
		})
	end
	for i, s in segments do
		local ax, az, bx, bz = s[1], s[2], s[3], s[4]
		local len = math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
		local n = math.max(1, math.ceil(len / 8.6))
		for k = 0, n do
			local t = k / n
			post(ax + (bx - ax) * t, az + (bz - az) * t)
		end
		for j, h in { 1.5, 2.8 } do
			local a = L(ax, baseY + h, az).Position
			local b = L(bx, baseY + h, bz).Position
			Parts.between(fence, "Rail" .. i .. "_" .. j, a, b, 0.35, 0.35, C.wood, Enum.Material.Wood, "solid")
		end
	end
	-- gate posts and lintel
	for i, side in { -1, 1 } do
		Parts.block(fence, {
			name = "GatePost" .. i,
			size = Vector3.new(1.2, 5.5, 1.2),
			cf = L(P.x + side * gateHalf, baseY + 2.65, z0),
			color = C.woodDark,
			material = Enum.Material.Wood,
			kind = "solid",
			shadow = false,
		})
	end
	Parts.block(fence, {
		name = "GateBeam",
		size = Vector3.new(gateHalf * 2 + 2.4, 0.8, 1),
		cf = L(P.x, baseY + 5.6, z0),
		color = C.woodDark,
		material = Enum.Material.Wood,
	})
	fence.Parent = parent
end

local function buildPaths(parent: Instance, L: (x: number, y: number, z: number) -> CFrame)
	local f = Parts.folder(parent, "Paths")
	local function path(name: string, x: number, z: number, sx: number, sz: number, top: number)
		Parts.block(f, {
			name = name,
			size = Vector3.new(sx, 0.2, sz),
			cf = L(x, top - 0.1, z),
			color = C.path,
			material = Enum.Material.Ground,
			kind = "ground",
		})
	end
	local P = WorldLayout.PASTURE
	local front = P.z - P.sizeZ / 2 -- -20
	-- main path from the entrance to the pasture gate
	path("Main", 0, (-72 + front - 1) / 2, 8, (front - 1) - -72, 0.7)
	-- loop around the pasture
	path("LoopFront", 0, -36, 80, 4, 0.68)
	path("LoopBack", 0, 40, 80, 4, 0.685)
	path("LoopLeft", -38, 2, 4, 72, 0.675)
	path("LoopRight", 38, 2, 4, 72, 0.675)
end

local function buildHedge(parent: Instance, L: (x: number, y: number, z: number) -> CFrame)
	local f = Parts.folder(parent, "Hedge")
	local half = WorldLayout.PLOT_SIZE.x / 2
	local function hedge(name: string, x: number, z: number, sx: number, sz: number)
		Parts.block(f, {
			name = name,
			size = Vector3.new(sx, 2.6, sz),
			cf = L(x, 0.6 + 1.3, z),
			color = C.hedge,
			material = Enum.Material.LeafyGrass,
			kind = "solid",
			shadow = false,
		})
	end
	hedge("Left", -half + 1, 0, 2, half * 2)
	hedge("Right", half - 1, 0, 2, half * 2)
	hedge("Back", 0, half - 1, half * 2 - 4, 2)
	local gap = 8
	local seg = half - gap
	hedge("FrontLeft", -(gap + seg / 2), -half + 1, seg, 2)
	hedge("FrontRight", gap + seg / 2, -half + 1, seg, 2)
end

local function buildArch(parent: Instance, L: (x: number, y: number, z: number) -> CFrame, plotName: string)
	local m = Parts.model(nil, "Arch")
	local z = -WorldLayout.PLOT_SIZE.z / 2 + 1
	for i, side in { -1, 1 } do
		Parts.block(m, {
			name = "Footing" .. i,
			size = Vector3.new(2.2, 1, 2.2),
			cf = L(side * 6.6, 0.6 + 0.5, z),
			color = C.stone,
			material = Enum.Material.Slate,
			kind = "solid",
			shadow = false,
		})
		Parts.block(m, {
			name = "Post" .. i,
			size = Vector3.new(1.2, 11, 1.2),
			cf = L(side * 6.6, 1.6 + 5.5, z),
			color = C.woodDark,
			material = Enum.Material.Wood,
			kind = "solid",
		})
	end
	Parts.block(m, {
		name = "TopBeam",
		size = Vector3.new(17, 1.2, 1.8),
		cf = L(0, 12.9, z),
		color = C.woodDark,
		material = Enum.Material.Wood,
		shadow = true,
	})
	Parts.block(m, {
		name = "LowBeam",
		size = Vector3.new(14.4, 0.8, 0.9),
		cf = L(0, 10.4, z),
		color = C.wood,
		material = Enum.Material.Wood,
	})
	local plank = Parts.block(m, {
		name = "NamePlank",
		size = Vector3.new(10, 1.9, 0.3),
		cf = L(0, 11.65, z),
		color = C.washi,
		material = Enum.Material.Wood,
	})
	local style = { titleColor = C.sumi, background = C.washi, backgroundTransparency = 0 }
	Parts.surfaceText(plank, Enum.NormalId.Front, plotName, nil, style)
	Parts.surfaceText(plank, Enum.NormalId.Back, plotName, nil, style)
	-- lantern posts either side of the entrance
	for i, side in { -1, 1 } do
		local x = side * 10.5
		Parts.block(m, {
			name = "LanternBase" .. i,
			size = Vector3.new(1.6, 1, 1.6),
			cf = L(x, 0.6 + 0.5, z + 2.6),
			color = C.stone,
			material = Enum.Material.Slate,
			kind = "solid",
			shadow = false,
		})
		Parts.block(m, {
			name = "LanternPillar" .. i,
			size = Vector3.new(0.7, 3, 0.7),
			cf = L(x, 1.6 + 1.5, z + 2.6),
			color = C.stone,
			material = Enum.Material.Slate,
		})
		local box = Parts.block(m, {
			name = "LanternBox" .. i,
			size = Vector3.new(1.4, 1.4, 1.4),
			cf = L(x, 4.6 + 0.7, z + 2.6),
			color = C.paper,
		})
		Parts.glow(box)
		Parts.block(m, {
			name = "LanternCap" .. i,
			size = Vector3.new(2.1, 0.45, 2.1),
			cf = L(x, 6.0 + 0.22, z + 2.6) * CFrame.Angles(0, math.rad(45), 0),
			color = C.stoneDark,
			material = Enum.Material.Slate,
		})
	end
	m.Parent = parent
end

local function buildSign(parent: Instance, L: (x: number, y: number, z: number) -> CFrame, plotName: string): Part
	local m = Parts.model(nil, "Sign")
	local S = WorldLayout.SIGN
	for i, side in { -1, 1 } do
		Parts.block(m, {
			name = "Post" .. i,
			size = Vector3.new(0.6, 6.2, 0.6),
			cf = L(S.x + side * 4.6, 0.6 + 3.1, S.z),
			color = C.woodDark,
			material = Enum.Material.Wood,
			kind = "solid",
			shadow = false,
		})
	end
	local board = Parts.block(m, {
		name = "Board",
		size = Vector3.new(10, 4.2, 0.5),
		cf = L(S.x, 0.6 + 4.2, S.z),
		color = C.woodDark,
		material = Enum.Material.Wood,
		kind = "solid",
	})
	local style = { titleColor = C.washi, subColor = C.gold, titleSize = 0.5 }
	Parts.surfaceText(board, Enum.NormalId.Front, plotName .. " Ranch", Ranch.VACANT_TEXT, style)
	Parts.surfaceText(board, Enum.NormalId.Back, plotName .. " Ranch", Ranch.VACANT_TEXT, style)
	Parts.block(m, {
		name = "Cap",
		size = Vector3.new(11, 0.5, 1.3),
		cf = L(S.x, 0.6 + 6.55, S.z),
		color = C.roof,
		material = Enum.Material.Slate,
	})
	Parts.interact(board, "Social", "Visit & praise", plotName .. " Ranch")
	m.Parent = parent
	return board
end

local function buildDecor(parent: Instance, L: (x: number, y: number, z: number) -> CFrame, index: number)
	local f = Parts.folder(parent, "Decor")
	-- hay bales near the entrance (right side, clear of the spawn point)
	local bales = { { 24, 0.6 + 1.1, -64, 0 }, { 27.4, 0.6 + 1.1, -63.2, 0.3 }, { 25.7, 0.6 + 3.2, -63.6, 0.15 } }
	for i, b in bales do
		Parts.cylinder(f, {
			name = "HayBale" .. i,
			size = Vector3.new(3, 2.2, 2.2),
			cf = L(b[1], b[2], b[3]) * CFrame.Angles(0, b[4], 0),
			color = C.hay,
			material = Enum.Material.Fabric,
			kind = (if i < 3 then "solid" else "deco") :: Parts.Kind,
			shadow = false,
		})
	end
	-- mailbox beside the sign
	local S = WorldLayout.SIGN
	Parts.block(f, {
		name = "MailPost",
		size = Vector3.new(0.4, 3.2, 0.4),
		cf = L(S.x + 7.5, 0.6 + 1.6, S.z + 0.6),
		color = C.woodDark,
		material = Enum.Material.Wood,
	})
	Parts.block(f, {
		name = "Mailbox",
		size = Vector3.new(1.2, 1, 1.8),
		cf = L(S.x + 7.5, 0.6 + 3.6, S.z + 0.6),
		color = C.vermilion,
		material = Enum.Material.Metal,
	})
	-- two trees in the back corners (never over a pad)
	local half = WorldLayout.PLOT_SIZE.x / 2
	local seedRot = index * 0.7
	Nature.sakura(f, L(-half + 9, 0.6, half - 9).Position, 1.05, seedRot)
	Nature.pine(f, L(half - 9, 0.6, half - 9).Position, 1.15, seedRot + 1.3)
end

-- Builds plot `plot` (a WorldLayout.list entry) under `parent`. Returns the plot model.
function Ranch.build(parent: Instance, plot: any): Model
	local plotCF = Ranch.plotCFrame(plot)
	local function L(x: number, y: number, z: number): CFrame
		return plotCF * CFrame.new(x, y, z)
	end
	local m = Parts.model(nil, "Plot" .. plot.index)
	pcall(function()
		m.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	end)

	local size = WorldLayout.PLOT_SIZE
	local ground = Parts.block(m, {
		name = "Ground",
		size = Vector3.new(size.x, WorldLayout.PLOT_TOP_Y * 2, size.z),
		cf = plotCF,
		color = C.grassLight,
		material = Enum.Material.Grass,
		kind = "ground",
	})
	local P = WorldLayout.PASTURE
	local pasture = Parts.block(m, {
		name = "Pasture",
		size = Vector3.new(P.sizeX, 0.4, P.sizeZ),
		cf = L(P.x, P.topY - 0.2, P.z),
		color = C.pasture,
		material = Enum.Material.Grass,
		kind = "ground",
	})
	pasture:SetAttribute("SizeX", P.sizeX)
	pasture:SetAttribute("SizeZ", P.sizeZ)
	pasture:SetAttribute("TopY", P.topY)

	local pads = Parts.folder(m, "Pads")
	for _, pad in WorldLayout.PADS do
		local cf = Ranch.padCFrame(plot, pad)
		local part = Parts.block(pads, {
			name = pad.id,
			size = Vector3.new(pad.sizeX, 0.4, pad.sizeZ),
			cf = cf * CFrame.new(0, -0.2, 0),
			color = C.pad,
			material = Enum.Material.Pebble,
			kind = "ground",
		})
		part:SetAttribute("FacilityId", pad.id)
		part:SetAttribute("SizeX", pad.sizeX)
		part:SetAttribute("SizeZ", pad.sizeZ)
		part:SetAttribute("Yaw", pad.yaw)
		part:SetAttribute("TopY", WorldLayout.PAD_TOP_Y)
	end

	buildPaths(m, L)
	buildFence(m, L)
	buildHedge(m, L)
	buildArch(m, L, plot.name)
	buildSign(m, L, plot.name)
	buildDecor(m, L, plot.index)

	local anchors = Parts.folder(m, "Anchors")
	local top = WorldLayout.PLOT_TOP_Y
	-- arrival points face into the ranch (+Z local)
	anchor(anchors, "Spawn", L(WorldLayout.SPAWN.x, top, WorldLayout.SPAWN.z) * CFrame.Angles(0, math.pi, 0))
	anchor(anchors, "Visitor", L(WorldLayout.VISITOR.x, top, WorldLayout.VISITOR.z) * CFrame.Angles(0, math.pi, 0))
	anchor(anchors, "Gate", L(WorldLayout.GATE.x, P.topY, WorldLayout.GATE.z))

	m:SetAttribute("PlotIndex", plot.index)
	m:SetAttribute("PlotId", plot.id)
	m:SetAttribute("PlotName", plot.name)
	m:SetAttribute("OriginX", plot.x)
	m:SetAttribute("OriginY", plot.y)
	m:SetAttribute("OriginZ", plot.z)
	m:SetAttribute("Yaw", plot.yaw)
	m:SetAttribute("OwnerUserId", 0)
	m:SetAttribute("OwnerName", "")
	m:SetAttribute("Summary", "")
	m.PrimaryPart = ground
	m.Parent = parent
	return m
end

-- Updates the ranch sign for a new owner (nil = vacant).
function Ranch.setOwner(plotModel: Model, ownerName: string?)
	local sign = plotModel:FindFirstChild("Sign")
	local board = sign and sign:FindFirstChild("Board")
	if board and board:IsA("BasePart") then
		Parts.setText(board, nil, if ownerName and ownerName ~= "" then "Owner: " .. ownerName else Ranch.VACANT_TEXT)
	end
end

return Ranch
