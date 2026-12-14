--!strict
-- Town (G13a): the market town of Mizuho at the centre of the valley.
--
-- Layout (angles measured from +Z toward +X; every building faces the plaza):
--   plaza (r <= 34, free for client festival dressing inside r = 30), stone lantern ring at r = 38,
--   circular street to r = 58, eight road spokes at 0, 45, ..., 315 degrees with a torii over each
--   (the grand torii on the 0-degree spoke beside the town spawn), and eight building slots between spokes:
--     22.5 village request board + calf market stall   67.5 / 112.5 / 157.5 restaurant row
--     202.5 auction hall   247.5 festival stage   292.5 leaderboard boards   337.5 koi garden
-- Interactables follow the G13b convention: tag "WorldInteract" + attribute "OpenScreen".

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local WorldLayout = require(Shared:WaitForChild("Config"):WaitForChild("WorldLayout")) :: any
local Parts = require(script.Parent.Parts)
local Nature = require(script.Parent.Nature)

local C = Parts.C
local Town = {}

export type Board = { part: BasePart, title: TextLabel, rows: { TextLabel } }

Town.BOARD_ROWS = 8
Town.BOARD_IDS = { "valley", "earnings", "grades" }
Town.BOARD_TITLES = {
	valley = "Ranches of the Valley",
	earnings = "Top Earners",
	grades = "Finest Grades",
}

local boards: { [string]: Board } = {}

---------------------------------------------------------------------------------------------------------------
-- helpers
---------------------------------------------------------------------------------------------------------------

-- Frame at a town slot: origin on the ground at (angle, radius), front (-Z) facing the plaza centre.
local function slotCF(angleDeg: number, radius: number): CFrame
	local a = math.rad(angleDeg)
	local pos = Vector3.new(radius * math.sin(a), WorldLayout.GROUND_Y, radius * math.cos(a))
	return CFrame.lookAt(pos, Vector3.new(0, WorldLayout.GROUND_Y, 0))
end

type HouseOpts = {
	w: number,
	d: number,
	h: number,
	wall: Color3?,
	roof: Color3?,
	noren: Color3?,
	title: string,
	subtitle: string?,
	signY: number?,
	signW: number?,
}

-- Timber-framed plaster house with a gabled tile roof: 11 parts. Returns the model and its Door part.
local function house(parent: Instance, name: string, cf: CFrame, o: HouseOpts): (Model, BasePart)
	local m = Parts.model(nil, name)
	local w, d, h = o.w, o.d, o.h
	Parts.block(m, {
		name = "Foundation",
		size = Vector3.new(w + 1, 1, d + 1),
		cf = cf * CFrame.new(0, 0.5, 0),
		color = C.stoneDark,
		material = Enum.Material.Slate,
		kind = "solid",
		shadow = false,
	})
	Parts.block(m, {
		name = "Walls",
		size = Vector3.new(w, h, d),
		cf = cf * CFrame.new(0, 1 + h / 2, 0),
		color = o.wall or C.plaster,
		material = Enum.Material.Plaster,
		kind = "solid",
	})
	for i, p in { { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } } do
		Parts.block(m, {
			name = "Post" .. i,
			size = Vector3.new(0.9, h, 0.9),
			cf = cf * CFrame.new(p[1] * (w / 2), 1 + h / 2, p[2] * (d / 2)),
			color = C.woodDark,
			material = Enum.Material.Wood,
		})
	end
	Parts.block(m, {
		name = "Beam",
		size = Vector3.new(w + 0.4, 0.8, 0.5),
		cf = cf * CFrame.new(0, 1 + h * 0.74, -d / 2 - 0.1),
		color = C.woodDark,
		material = Enum.Material.Wood,
	})
	local ov = 2
	local roofH = math.max(4, d * 0.36)
	local hd = d / 2 + ov
	local roofY = 1 + h + roofH / 2
	Parts.wedge(m, {
		name = "RoofFront",
		size = Vector3.new(w + 2 * ov, roofH, hd),
		cf = cf * CFrame.new(0, roofY, -hd / 2),
		color = o.roof or C.roof,
		material = Enum.Material.Slate,
		kind = "solid",
	})
	Parts.wedge(m, {
		name = "RoofBack",
		size = Vector3.new(w + 2 * ov, roofH, hd),
		cf = cf * CFrame.new(0, roofY, hd / 2) * CFrame.Angles(0, math.pi, 0),
		color = o.roof or C.roof,
		material = Enum.Material.Slate,
		kind = "solid",
	})
	Parts.block(m, {
		name = "Ridge",
		size = Vector3.new(w + 2 * ov + 0.6, 0.7, 1.4),
		cf = cf * CFrame.new(0, 1 + h + roofH, 0),
		color = C.roofDark,
		material = Enum.Material.Slate,
	})
	local door = Parts.block(m, {
		name = "Door",
		size = Vector3.new(math.max(4, w * 0.26), h * 0.6, 0.3),
		cf = cf * CFrame.new(0, 1 + h * 0.3, -d / 2 - 0.12),
		color = C.woodDark,
		material = Enum.Material.Wood,
	})
	Parts.block(m, {
		name = "Noren",
		size = Vector3.new(math.max(4.4, w * 0.29), h * 0.2, 0.15),
		cf = cf * CFrame.new(0, 1 + h * 0.5, -d / 2 - 0.35),
		color = o.noren or C.indigo,
		material = Enum.Material.Fabric,
	})
	local signW = o.signW or w * 0.62
	local sign = Parts.block(m, {
		name = "Sign",
		size = Vector3.new(signW, math.max(1.8, h * 0.2), 0.4),
		cf = cf * CFrame.new(0, o.signY or (1 + h * 0.88), -d / 2 - 0.35),
		color = C.woodDark,
		material = Enum.Material.Wood,
	})
	Parts.surfaceText(sign, Enum.NormalId.Front, o.title, o.subtitle, {
		titleColor = C.washi,
		subColor = C.gold,
	})
	m.Parent = parent
	return m, door
end

-- Paper lantern (upright cylinder) that glows at night; optional real light.
local function paperLantern(parent: Instance, cf: CFrame, color: Color3, withLight: boolean)
	local p = Parts.disc(parent, "Lantern", cf, 1.7, 1.4, color, Enum.Material.SmoothPlastic, "deco")
	Parts.glow(p)
	if withLight then
		Parts.lamp(p, 14, 1.2)
	end
end

-- Stone toro lantern: 5 parts.
local function stoneLantern(parent: Instance, cf: CFrame, withLight: boolean)
	local m = Parts.model(nil, "StoneLantern")
	Parts.block(m, {
		name = "Base",
		size = Vector3.new(2, 0.8, 2),
		cf = cf * CFrame.new(0, 0.4, 0),
		color = C.stone,
		material = Enum.Material.Slate,
		kind = "solid",
		shadow = false,
	})
	Parts.block(m, {
		name = "Pillar",
		size = Vector3.new(0.9, 3, 0.9),
		cf = cf * CFrame.new(0, 2.3, 0),
		color = C.stone,
		material = Enum.Material.Slate,
		kind = "solid",
		shadow = false,
	})
	local box = Parts.block(m, {
		name = "Firebox",
		size = Vector3.new(1.7, 1.5, 1.7),
		cf = cf * CFrame.new(0, 4.55, 0),
		color = C.paper,
		material = Enum.Material.SmoothPlastic,
	})
	Parts.glow(box)
	if withLight then
		Parts.lamp(box, 16, 1.1)
	end
	Parts.block(m, {
		name = "Roof",
		size = Vector3.new(2.8, 0.7, 2.8),
		cf = cf * CFrame.new(0, 5.65, 0) * CFrame.Angles(0, math.rad(45), 0),
		color = C.stoneDark,
		material = Enum.Material.Slate,
	})
	Parts.block(m, {
		name = "Finial",
		size = Vector3.new(0.6, 0.7, 0.6),
		cf = cf * CFrame.new(0, 6.35, 0),
		color = C.stoneDark,
		material = Enum.Material.Slate,
	})
	m.Parent = parent
end

-- Torii gate spanning a road: 9 parts. `cf` is the ground centre, X across the road.
local function torii(parent: Instance, name: string, cf: CFrame, s: number)
	local m = Parts.model(nil, name)
	local half = 7 * s
	for i, side in { -1, 1 } do
		Parts.block(m, {
			name = "Footing" .. i,
			size = Vector3.new(2.4 * s, 1, 2.4 * s),
			cf = cf * CFrame.new(side * half, 0.5, 0),
			color = C.sumi,
			material = Enum.Material.Slate,
			kind = "solid",
			shadow = false,
		})
		Parts.disc(m, "Pillar" .. i, cf * CFrame.new(side * half, 1 + 6.8 * s, 0), 13.6 * s, 1.5 * s,
			C.vermilion, Enum.Material.SmoothPlastic, "solid")
	end
	Parts.block(m, {
		name = "Kasagi",
		size = Vector3.new(21 * s, 1.2 * s, 2.2 * s),
		cf = cf * CFrame.new(0, 1 + 14.6 * s, 0),
		color = C.sumi,
		material = Enum.Material.Wood,
		shadow = true,
	})
	Parts.block(m, {
		name = "Shimaki",
		size = Vector3.new(19 * s, 0.9 * s, 1.7 * s),
		cf = cf * CFrame.new(0, 1 + 13.6 * s, 0),
		color = C.vermilion,
		material = Enum.Material.SmoothPlastic,
	})
	Parts.block(m, {
		name = "Nuki",
		size = Vector3.new(17.5 * s, 0.9 * s, 1 * s),
		cf = cf * CFrame.new(0, 1 + 11.2 * s, 0),
		color = C.vermilion,
		material = Enum.Material.SmoothPlastic,
	})
	Parts.block(m, {
		name = "Strut",
		size = Vector3.new(0.8 * s, 1.6 * s, 0.8 * s),
		cf = cf * CFrame.new(0, 1 + 12.4 * s, 0),
		color = C.vermilion,
		material = Enum.Material.SmoothPlastic,
	})
	local plaque = Parts.block(m, {
		name = "Plaque",
		size = Vector3.new(2.6 * s, 1.6 * s, 0.3 * s),
		cf = cf * CFrame.new(0, 1 + 12.4 * s, -0.5 * s),
		color = C.sumi,
		material = Enum.Material.Wood,
	})
	if s >= 1 then
		Parts.surfaceText(plaque, Enum.NormalId.Front, "Mizuho", nil, { titleColor = C.gold })
	end
	m.Parent = parent
end

local function newBoardGui(part: BasePart, title: string): Board
	local gui = Instance.new("SurfaceGui")
	gui.Name = "BoardGui"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 32
	gui.LightInfluence = 0.3
	gui.MaxDistance = 200
	gui.ResetOnSpawn = false

	local bg = Instance.new("Frame")
	bg.Name = "Background"
	bg.Size = UDim2.fromScale(1, 1)
	bg.BorderSizePixel = 0
	bg.BackgroundColor3 = C.washi
	bg.Parent = gui

	local band = Instance.new("Frame")
	band.Name = "Band"
	band.Size = UDim2.fromScale(1, 0.18)
	band.BorderSizePixel = 0
	band.BackgroundColor3 = C.vermilion
	band.Parent = bg

	local titleLabel = Instance.new("TextLabel")
	titleLabel.Name = "Title"
	titleLabel.BackgroundTransparency = 1
	titleLabel.Size = UDim2.fromScale(0.94, 0.8)
	titleLabel.Position = UDim2.fromScale(0.03, 0.1)
	titleLabel.Font = Enum.Font.GothamBold
	titleLabel.TextScaled = true
	titleLabel.TextColor3 = C.washi
	titleLabel.Text = title
	titleLabel.Parent = band

	local list = Instance.new("Frame")
	list.Name = "Rows"
	list.BackgroundTransparency = 1
	list.Position = UDim2.fromScale(0.05, 0.21)
	list.Size = UDim2.fromScale(0.9, 0.76)
	list.Parent = bg

	local rows: { TextLabel } = {}
	for i = 1, Town.BOARD_ROWS do
		local row = Instance.new("TextLabel")
		row.Name = "Row" .. i
		row.BackgroundTransparency = 1
		row.Position = UDim2.fromScale(0, (i - 1) / Town.BOARD_ROWS)
		row.Size = UDim2.fromScale(1, 0.9 / Town.BOARD_ROWS)
		row.Font = if i == 1 then Enum.Font.GothamBold else Enum.Font.Gotham
		-- Rows from LeaderboardService are "<rank>. <name>  <value>" up to ~32 characters. The board face is
		-- 13 x 9 studs at 32 px/stud, so a row is ~374 x 24 px. Every row is capped at the same 20 px (a
		-- 32-character Gotham row fits at that size), so short and long rows read at one even size; anything
		-- longer scales down to 8 px instead of clipping, and only past that is it ellipsised.
		row.TextScaled = true
		row.TextWrapped = false
		row.TextTruncate = Enum.TextTruncate.AtEnd
		row.TextXAlignment = Enum.TextXAlignment.Left
		row.TextColor3 = C.sumi
		row.Text = ""
		local sizeCap = Instance.new("UITextSizeConstraint")
		sizeCap.MaxTextSize = 20
		sizeCap.MinTextSize = 8
		sizeCap.Parent = row
		row.Parent = list
		table.insert(rows, row)
	end
	gui.Parent = part
	return { part = part, title = titleLabel, rows = rows }
end

---------------------------------------------------------------------------------------------------------------
-- districts
---------------------------------------------------------------------------------------------------------------

local function buildGround(m: Instance)
	local T = WorldLayout.TOWN
	Parts.disc(m, "TownGround", CFrame.new(T.x, -0.2, T.z), 0.6, T.radius * 2, C.grassLight, Enum.Material.Grass,
		"ground")
	Parts.disc(m, "Street", CFrame.new(T.x, 0, T.z), 0.5, 116, C.path, Enum.Material.Ground, "ground")
	Parts.disc(m, "Plaza", CFrame.new(T.x, T.plazaTopY - 0.3, T.z), 0.6, T.plazaRadius * 2, C.cobble,
		Enum.Material.Cobblestone, "ground")
	Parts.disc(m, "PlazaRing", CFrame.new(T.x, T.plazaTopY - 0.295, T.z), 0.6, 26, C.stone, Enum.Material.Slate,
		"ground")
	Parts.disc(m, "PlazaCrest", CFrame.new(T.x, T.plazaTopY - 0.29, T.z), 0.6, 10, C.vermilion,
		Enum.Material.Slate, "ground")

	-- spawn: first arrival point before a ranch is assigned
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "TownSpawn"
	spawn.Anchored = true
	spawn.Size = Vector3.new(10, 0.4, 10)
	spawn.CFrame = CFrame.new(T.spawn.x, 0.2, T.spawn.z) * CFrame.Angles(0, math.pi, 0)
	spawn.Color = C.stone
	spawn.Material = Enum.Material.Slate
	spawn.TopSurface = Enum.SurfaceType.Smooth
	spawn.BottomSurface = Enum.SurfaceType.Smooth
	spawn.Neutral = true
	spawn.Enabled = true
	spawn.Duration = 0
	spawn.CastShadow = false
	spawn.Parent = m
	Parts.count += 1
end

local function buildLanterns(m: Instance)
	local folder = Parts.folder(m, "Lanterns")
	for i = 0, 15 do
		local a = math.rad(11.25 + i * 22.5)
		local pos = Vector3.new(38 * math.sin(a), WorldLayout.GROUND_Y + 0.25, 38 * math.cos(a))
		stoneLantern(folder, CFrame.lookAt(pos, Vector3.new(0, pos.Y, 0)), i % 2 == 0)
	end
end

local function buildToriis(m: Instance)
	local folder = Parts.folder(m, "Torii")
	for i = 0, 7 do
		local a = math.rad(i * 45)
		local r = if i == 0 then 90 else 93
		local pos = Vector3.new(r * math.sin(a), WorldLayout.GROUND_Y, r * math.cos(a))
		-- X across the road: look along the road direction
		local cf = CFrame.lookAt(pos, Vector3.new(0, pos.Y, 0))
		torii(folder, if i == 0 then "GrandTorii" else "Torii" .. (i + 1), cf, if i == 0 then 1 else 0.78)
	end
end

local function buildAuctionHall(m: Instance)
	local cf = slotCF(202.5, 76)
	local hall, door = house(m, "AuctionHall", cf, {
		w = 40,
		d = 24,
		h = 14,
		roof = C.roofDark,
		noren = C.vermilion,
		title = "Auction Hall",
		subtitle = "Wagyu sold daily",
		signY = 13.4,
		signW = 22,
	})
	-- porch with vermilion pillars and a canopy
	for i, x in { -15, -5, 5, 15 } do
		Parts.disc(hall, "PorchPillar" .. i, cf * CFrame.new(x, 1 + 4.5, -12 - 5.5), 9, 1.2, C.vermilion,
			Enum.Material.SmoothPlastic, "solid")
	end
	Parts.wedge(hall, {
		name = "PorchRoof",
		size = Vector3.new(34, 2.2, 7),
		cf = cf * CFrame.new(0, 10 + 1.1, -12 - 3.5),
		color = C.roof,
		material = Enum.Material.Slate,
		kind = "solid",
	})
	Parts.block(hall, {
		name = "PorchFloor",
		size = Vector3.new(34, 0.8, 7),
		cf = cf * CFrame.new(0, 0.4, -12 - 3.5),
		color = C.woodLight,
		material = Enum.Material.WoodPlanks,
		kind = "ground",
	})
	for i, x in { -21.4, 21.4 } do
		Parts.block(hall, {
			name = "RidgeOrnament" .. i,
			size = Vector3.new(1.2, 2, 1.2),
			cf = cf * CFrame.new(x, 1 + 14 + 8.64 + 1, 0),
			color = C.gold,
			material = Enum.Material.Metal,
		})
	end
	Parts.interact(door, "Market", "Open auction", "Auction Hall")
end

local RESTAURANTS = {
	{ angle = 67.5, name = "Yakiniku Hoshi", noren = C.indigo, roof = C.roof },
	{ angle = 112.5, name = "Sukiyaki Tsuru", noren = C.vermilion, roof = C.roofDark },
	{ angle = 157.5, name = "Teppan Kaze", noren = C.sumi, roof = C.roof },
}

local function buildRestaurants(m: Instance)
	local row = Parts.folder(m, "RestaurantRow")
	for i, r in RESTAURANTS do
		local cf = slotCF(r.angle, 74)
		local model, door = house(row, "Restaurant" .. i, cf, {
			w = 22,
			d = 16,
			h = 9,
			roof = r.roof,
			noren = r.noren,
			title = r.name,
			subtitle = "Restaurant contracts",
		})
		paperLantern(model, cf * CFrame.new(5.2, 1 + 6.2, -8.9), C.vermilion, true)
		paperLantern(model, cf * CFrame.new(-5.2, 1 + 6.2, -8.9), C.paper, false)
		Parts.interact(door, "Contracts", "Contracts", r.name)
	end
end

local function buildBoards(m: Instance)
	local folder = Parts.folder(m, "Leaderboards")
	local cf = slotCF(292.5, 72)
	for i, id in Town.BOARD_IDS do
		local x = (i - 2) * 15
		local bcf = cf * CFrame.new(x, 0, math.abs(x) * 0.18)
		local bm = Parts.model(nil, "Board_" .. id)
		for j, side in { -1, 1 } do
			Parts.block(bm, {
				name = "Post" .. j,
				size = Vector3.new(0.8, 13, 0.8),
				cf = bcf * CFrame.new(side * 6.8, 6.5, 0.2),
				color = C.woodDark,
				material = Enum.Material.Wood,
				kind = "solid",
				shadow = false,
			})
		end
		local board = Parts.block(bm, {
			name = "Board",
			size = Vector3.new(13, 9, 0.5),
			cf = bcf * CFrame.new(0, 7.6, 0),
			color = C.woodDark,
			material = Enum.Material.Wood,
			kind = "solid",
		})
		board:SetAttribute("BoardId", id)
		Parts.block(bm, {
			name = "Cap",
			size = Vector3.new(14.6, 0.8, 2),
			cf = bcf * CFrame.new(0, 12.6, 0.2),
			color = C.roof,
			material = Enum.Material.Slate,
		})
		local b = newBoardGui(board, Town.BOARD_TITLES[id] or id)
		boards[id] = b
		if id ~= "valley" then
			b.rows[1].Text = "🏆 Tap to see the rankings"
		end
		Parts.interact(board, "Leaderboard", "Leaderboards", Town.BOARD_TITLES[id] or id)
		bm.Parent = folder
	end
end

local function buildStage(m: Instance)
	local cf = slotCF(247.5, 74)
	local s = Parts.model(nil, "FestivalStage")
	Parts.block(s, {
		name = "Platform",
		size = Vector3.new(24, 3, 14),
		cf = cf * CFrame.new(0, 1.5, 0),
		color = C.woodLight,
		material = Enum.Material.WoodPlanks,
		kind = "solid",
	})
	local steps = Parts.wedge(s, {
		name = "Steps",
		size = Vector3.new(10, 3, 4),
		cf = cf * CFrame.new(0, 1.5, -9),
		color = C.wood,
		material = Enum.Material.WoodPlanks,
		kind = "solid",
		shadow = false,
	})
	for i, p in { { -11.4, -6.4 }, { 11.4, -6.4 }, { -11.4, 6.4 }, { 11.4, 6.4 } } do
		Parts.disc(s, "Pillar" .. i, cf * CFrame.new(p[1], 3 + 6, p[2]), 12, 1, C.vermilion,
			Enum.Material.SmoothPlastic, "solid")
	end
	Parts.wedge(s, {
		name = "RoofFront",
		size = Vector3.new(28, 3.4, 9),
		cf = cf * CFrame.new(0, 15 + 1.7, -4.5),
		color = C.roofDark,
		material = Enum.Material.Slate,
		kind = "solid",
	})
	Parts.wedge(s, {
		name = "RoofBack",
		size = Vector3.new(28, 3.4, 9),
		cf = cf * CFrame.new(0, 15 + 1.7, 4.5) * CFrame.Angles(0, math.pi, 0),
		color = C.roofDark,
		material = Enum.Material.Slate,
		kind = "solid",
	})
	Parts.block(s, {
		name = "Ridge",
		size = Vector3.new(28.6, 0.6, 1.2),
		cf = cf * CFrame.new(0, 15 + 3.4, 0),
		color = C.gold,
		material = Enum.Material.Metal,
	})
	for i = 1, 6 do
		Parts.block(s, {
			name = "Curtain" .. i,
			size = Vector3.new(4, 9, 0.4),
			cf = cf * CFrame.new(-10 + (i - 1) * 4, 3 + 4.5, 6.6),
			color = if i % 2 == 1 then C.vermilion else C.washi,
			material = Enum.Material.Fabric,
		})
	end
	Parts.block(s, {
		name = "DrumStand",
		size = Vector3.new(3.2, 1.4, 2.4),
		cf = cf * CFrame.new(6, 3 + 0.7, 2.5),
		color = C.woodDark,
		material = Enum.Material.Wood,
	})
	Parts.cylinder(s, {
		name = "Taiko",
		size = Vector3.new(2.6, 4, 4),
		cf = cf * CFrame.new(6, 3 + 1.4 + 2, 2.5) * CFrame.Angles(0, math.rad(90), 0),
		color = C.woodLight,
		material = Enum.Material.Wood,
		shadow = true,
	})
	local banner = Parts.block(s, {
		name = "Banner",
		size = Vector3.new(14, 2.2, 0.4),
		cf = cf * CFrame.new(0, 13.6, -6.9),
		color = C.sumi,
		material = Enum.Material.Wood,
	})
	Parts.surfaceText(banner, Enum.NormalId.Front, "Harvest Festival", nil, { titleColor = C.gold })
	for i = 1, 5 do
		paperLantern(s, cf * CFrame.new(-8 + (i - 1) * 4, 11.6, -6.9), if i % 2 == 1 then C.vermilion else C.paper,
			i == 3)
	end
	Parts.interact(steps, "Daily", "Festival rewards", "Festival Stage")
	s.Parent = m
end

local function buildRequestsAndStall(m: Instance)
	local cf = slotCF(22.5, 72)
	local q = Parts.model(nil, "RequestBoard")
	local qcf = cf * CFrame.new(-10, 0, 0)
	for j, side in { -1, 1 } do
		Parts.block(q, {
			name = "Post" .. j,
			size = Vector3.new(0.7, 8, 0.7),
			cf = qcf * CFrame.new(side * 4.6, 4, 0.2),
			color = C.woodDark,
			material = Enum.Material.Wood,
			kind = "solid",
			shadow = false,
		})
	end
	local board = Parts.block(q, {
		name = "Board",
		size = Vector3.new(8.6, 5, 0.4),
		cf = qcf * CFrame.new(0, 4.6, 0),
		color = C.woodLight,
		material = Enum.Material.Wood,
		kind = "solid",
	})
	Parts.surfaceText(board, Enum.NormalId.Front, "Village Requests", "Quests & daily tasks", {
		background = C.washi,
		backgroundTransparency = 0,
		titleColor = C.sumi,
		subColor = C.vermilion,
	})
	Parts.block(q, {
		name = "Cap",
		size = Vector3.new(10.4, 0.6, 1.6),
		cf = qcf * CFrame.new(0, 8.3, 0.2),
		color = C.roof,
		material = Enum.Material.Slate,
	})
	Parts.interact(board, "Quests", "Requests", "Village Requests")
	q.Parent = m

	local st = Parts.model(nil, "CalfStall")
	local scf = cf * CFrame.new(10, 0, 0)
	local counter = Parts.block(st, {
		name = "Counter",
		size = Vector3.new(9, 3, 4),
		cf = scf * CFrame.new(0, 1.5, 0),
		color = C.wood,
		material = Enum.Material.WoodPlanks,
		kind = "solid",
	})
	for i, p in { { -4.3, -1.8 }, { 4.3, -1.8 }, { -4.3, 1.8 }, { 4.3, 1.8 } } do
		Parts.block(st, {
			name = "Pole" .. i,
			size = Vector3.new(0.4, if p[2] < 0 then 7 else 8.2, 0.4),
			cf = scf * CFrame.new(p[1], if p[2] < 0 then 3.5 else 4.1, p[2]),
			color = C.woodDark,
			material = Enum.Material.Wood,
		})
	end
	Parts.wedge(st, {
		name = "Awning",
		size = Vector3.new(10, 1.4, 5),
		cf = scf * CFrame.new(0, 7.6, 0),
		color = C.vermilion,
		material = Enum.Material.Fabric,
		shadow = true,
	})
	local sign = Parts.block(st, {
		name = "Sign",
		size = Vector3.new(7, 1.4, 0.3),
		cf = scf * CFrame.new(0, 6.2, -2.6),
		color = C.washi,
		material = Enum.Material.Wood,
	})
	Parts.surfaceText(sign, Enum.NormalId.Front, "Calf Market", nil, { titleColor = C.sumi })
	for i, x in { -2.4, 2.2 } do
		Parts.block(st, {
			name = "Crate" .. i,
			size = Vector3.new(2, 1.6, 1.8),
			cf = scf * CFrame.new(x, 3.8, 0.4) * CFrame.Angles(0, math.rad(i * 9), 0),
			color = C.hay,
			material = Enum.Material.WoodPlanks,
		})
	end
	Parts.interact(counter, "CalfShop", "Buy calves", "Calf Market")
	st.Parent = m
end

local function buildGarden(m: Instance)
	local cf = slotCF(337.5, 72)
	local g = Parts.model(nil, "KoiGarden")
	Parts.disc(g, "PondRim", cf * CFrame.new(0, 0.1, 2), 0.6, 19, C.stoneDark, Enum.Material.Slate, "ground")
	Parts.disc(g, "Pond", cf * CFrame.new(0, 0.14, 2), 0.62, 16, C.water, Enum.Material.Glass, "deco")
	for i, p in { { -3, 0.5 }, { 2.5, 3.5 }, { 0.5, -1.5 } } do
		Parts.block(g, {
			name = "Koi" .. i,
			size = Vector3.new(0.5, 0.2, 1.4),
			cf = cf * CFrame.new(p[1], 0.47, 2 + p[2]) * CFrame.Angles(0, math.rad(i * 70), 0),
			color = if i == 2 then C.washi else Color3.fromHex("E8732C"),
		})
	end
	for i, p in { { -6, -10 }, { 0, -11 }, { 6, -10 } } do
		Parts.disc(g, "SteppingStone" .. i, cf * CFrame.new(p[1], 0.15, p[2]), 0.5, 3, C.stone, Enum.Material.Slate,
			"ground")
	end
	Nature.sakura(g, (cf * CFrame.new(-13, 0, 3)).Position, 1.05, 0.4)
	Nature.sakura(g, (cf * CFrame.new(13, 0, 5)).Position, 0.95, 2.1)
	Nature.pine(g, (cf * CFrame.new(0, 0, 15)).Position, 1.1, 0.8)
	-- stone bench facing the pond
	for i, x in { -2.2, 2.2 } do
		Parts.block(g, {
			name = "BenchLeg" .. i,
			size = Vector3.new(0.8, 1.4, 1.4),
			cf = cf * CFrame.new(x, 0.7, -5.5),
			color = C.stoneDark,
			material = Enum.Material.Slate,
		})
	end
	Parts.block(g, {
		name = "BenchSeat",
		size = Vector3.new(6, 0.6, 1.8),
		cf = cf * CFrame.new(0, 1.7, -5.5),
		color = C.stone,
		material = Enum.Material.Slate,
		kind = "solid",
		shadow = false,
	})
	g.Parent = m
end

---------------------------------------------------------------------------------------------------------------
-- public
---------------------------------------------------------------------------------------------------------------

-- Builds the town model under `parent` and returns it.
function Town.build(parent: Instance): Model
	local T = WorldLayout.TOWN
	local m = Parts.model(nil, "Town")
	pcall(function()
		m.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	end)
	m:SetAttribute("PlazaX", T.x)
	m:SetAttribute("PlazaY", T.plazaTopY)
	m:SetAttribute("PlazaZ", T.z)
	m:SetAttribute("PlazaRadius", T.freeRadius)
	m:SetAttribute("Radius", T.radius)
	buildGround(m)
	buildLanterns(m)
	buildToriis(m)
	buildAuctionHall(m)
	buildRestaurants(m)
	buildBoards(m)
	buildStage(m)
	buildRequestsAndStall(m)
	buildGarden(m)
	local plaza = m:FindFirstChild("Plaza")
	if plaza and plaza:IsA("BasePart") then
		m.PrimaryPart = plaza
	end
	m.Parent = parent
	return m
end

-- Writes rows onto a town leaderboard. Rows beyond BOARD_ROWS are ignored; missing rows are blanked.
function Town.setBoard(boardId: string, rows: { string }, title: string?): boolean
	local b = boards[boardId]
	if b == nil or b.part.Parent == nil then
		return false
	end
	if title then
		b.title.Text = title
	end
	for i, label in b.rows do
		local text = rows[i]
		label.Text = if type(text) == "string" then text else ""
	end
	return true
end

return Town
