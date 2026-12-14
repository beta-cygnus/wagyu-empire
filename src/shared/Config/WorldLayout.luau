--!strict
-- WorldLayout (G13a): the geometry of the Wagyu Empire world as plain numbers and strings.
--
-- Pure data (shared Config): no Roblox types. Server (WorldBuilder / PlotService) builds the world from it;
-- the client world (G13b) reads it to place buildings and cows without waiting for streamed instances.
--
-- Coordinate conventions (studs, degrees):
--   * World ground (the rolling green base) has its top face at Y = GROUND_Y.
--   * Plot frame: plotCF = CFrame.new(plot.x, plot.y, plot.z) * CFrame.Angles(0, math.rad(plot.yaw), 0).
--     Local -Z (the CFrame LookVector) points from the plot centre toward the town centre ("front").
--     Local +X is the plot's right-hand side when standing at the entrance looking into the ranch.
--     A local point (lx, ly, lz) lives at plotCF * CFrame.new(lx, ly, lz) — see WorldLayout.toWorld.
--   * Pad frame: padCF = plotCF * CFrame.new(pad.x, PAD_TOP_Y, pad.z) * CFrame.Angles(0, math.rad(pad.yaw), 0).
--     padCF is the centre of the pad's TOP face; the building's front faces padCF.LookVector (local -Z).
--     sizeX / sizeZ are the footprint along the pad frame's X / Z axes. Clear height above every pad >= 24.

export type Plot = {
	id: string, -- "plot1" .. "plot8"
	index: number, -- 1..8
	name: string, -- ranch name painted on the arch and sign
	x: number, -- plot centre (world); y = GROUND_Y so a local Y is a world height
	y: number,
	z: number,
	yaw: number, -- degrees; plot frame rotation about +Y
}

export type Pad = {
	id: string, -- facility id (GAME_FRAME section 12)
	name: string, -- display label used by the world (G5 config names win in UI)
	x: number, -- local to the plot frame
	z: number,
	yaw: number, -- degrees, relative to the plot frame; building front = pad LookVector
	sizeX: number,
	sizeZ: number,
}

export type Rect = { x: number, z: number, sizeX: number, sizeZ: number, topY: number }
export type Point = { x: number, z: number }

local WorldLayout = {}

WorldLayout.VERSION = 1

-- Ground and global sizes ------------------------------------------------------------------------------------
WorldLayout.GROUND_Y = 0 -- top of the green base
WorldLayout.BASE_SIZE = 1800 -- square base plate edge (single part, centred on the origin)
WorldLayout.PART_BUDGET = 6000 -- hard ceiling for the static world (WorldBuilder warns above WARN level)
WorldLayout.PART_WARN = 5800

-- Town -------------------------------------------------------------------------------------------------------
WorldLayout.TOWN = {
	x = 0,
	z = 0,
	radius = 96, -- everything in town sits inside this circle
	plazaRadius = 34, -- cobbled plaza disc
	plazaTopY = 0.4, -- plaza paving top
	freeRadius = 30, -- kept free of server props: client festival decorations live here (G13b R5)
	spawn = { x = 0, z = 44 }, -- town SpawnLocation (first spawn before a plot is assigned)
}

-- Paths: ring road plus one spoke per plot from the town edge to the plot entrance.
WorldLayout.PATHS = {
	ringRadius = 150,
	ringWidth = 10,
	ringSegments = 24,
	spokeWidth = 9,
	topY = 0.15,
}

-- Plots ------------------------------------------------------------------------------------------------------
WorldLayout.PLOT_COUNT = 8
WorldLayout.PLOT_DISTANCE = 270 -- town centre -> plot centre
WorldLayout.PLOT_SIZE = { x = 144, z = 144 }
WorldLayout.PLOT_TOP_Y = 0.6 -- plot slab top (world Y). The slab is 1.2 thick, centred on plot.y = GROUND_Y

WorldLayout.PLOT_NAMES = {
	"Asahi Hill",
	"Kirigaoka",
	"Momiji Vale",
	"Takane Ridge",
	"Sakuragawa",
	"Hoshizora Fields",
	"Tsukimi Meadow",
	"Kazahana Pass",
}

-- Pasture: flat, obstacle-free wander rectangle (local frame, axis aligned with the plot).
WorldLayout.PASTURE = { x = 0, z = 6, sizeX = 68, sizeZ = 52, topY = 0.7 } :: Rect

-- Local points of interest (all on the plot slab; Y = PLOT_TOP_Y unless stated).
WorldLayout.GATE = { x = 0, z = -16 } :: Point -- inside the pasture's front gate: animals arrive / leave here
WorldLayout.ENTRANCE = { x = 0, z = -72 } :: Point -- where the spoke path meets the plot edge (arch)
WorldLayout.SPAWN = { x = 10, z = -60 } :: Point -- owner's arrival point (faces into the ranch)
WorldLayout.VISITOR = { x = -10, z = -60 } :: Point -- visitor arrival point (faces into the ranch)
WorldLayout.SIGN = { x = -20, z = -66 } :: Point -- owner sign (faces the road)

-- Pads: one per facility id. Top face Y (world) = PAD_TOP_Y. Every pad is flat, empty and >= 20 x 20.
WorldLayout.PAD_TOP_Y = 0.8
WorldLayout.PAD_CLEAR_HEIGHT = 24

WorldLayout.PADS = {
	-- left column (x = -53): shop faces the road, the rest face the pasture (+X)
	{ id = "farm_shop", name = "Farm Shop", x = -53, z = -50, yaw = 0, sizeX = 22, sizeZ = 22 },
	{ id = "pens", name = "Pens", x = -53, z = -22, yaw = -90, sizeX = 22, sizeZ = 22 },
	{ id = "barn", name = "Barn", x = -53, z = 6, yaw = -90, sizeX = 22, sizeZ = 22 },
	{ id = "feed_mill", name = "Feed Mill", x = -53, z = 34, yaw = -90, sizeX = 22, sizeZ = 22 },
	-- right column (x = 53): office faces the road, the rest face the pasture (-X)
	{ id = "sales_office", name = "Sales Office", x = 53, z = -50, yaw = 0, sizeX = 22, sizeZ = 22 },
	{ id = "butchery", name = "Butchery", x = 53, z = -22, yaw = 90, sizeX = 22, sizeZ = 22 },
	{ id = "cold_storage", name = "Cold Storage", x = 53, z = 6, yaw = 90, sizeX = 22, sizeZ = 22 },
	{ id = "bunkhouse", name = "Bunkhouse", x = 53, z = 34, yaw = 90, sizeX = 22, sizeZ = 22 },
	-- back row (z = 58): faces the pasture and the town (-Z)
	{ id = "genetics_lab", name = "Genetics Lab", x = -26, z = 58, yaw = 0, sizeX = 20, sizeZ = 20 },
	{ id = "ranch_house", name = "Ranch House", x = 0, z = 58, yaw = 0, sizeX = 20, sizeZ = 20 },
	{ id = "research_institute", name = "Research Institute", x = 26, z = 58, yaw = 0, sizeX = 20, sizeZ = 20 },
} :: { Pad }

WorldLayout.PADS_BY_ID = {} :: { [string]: Pad }
WorldLayout.FACILITY_IDS = {} :: { string }
for _, pad in WorldLayout.PADS do
	WorldLayout.PADS_BY_ID[pad.id] = pad
	table.insert(WorldLayout.FACILITY_IDS, pad.id)
end

-- Summary publishing (PlotService / PlotSummary) -------------------------------------------------------------
WorldLayout.SUMMARY_MAX_COWS = 40 -- cows listed in a plot Summary (highest stars first)
WorldLayout.SUMMARY_MIN_INTERVAL = 2 -- seconds between Summary rebuilds per plot
WorldLayout.BOARD_REFRESH = 5 -- seconds between "Ranches of the Valley" board refreshes

-- Atmosphere -------------------------------------------------------------------------------------------------
WorldLayout.DAY_CYCLE_SECONDS = 1200 -- one full day, synced to server time (same on every server)
-- Keyframes: phase (0..1 of the cycle) -> clock hours. Hours above 24 wrap (night passes quickly).
WorldLayout.DAY_KEYS = {
	{ phase = 0.00, hour = 7.0 },
	{ phase = 0.28, hour = 12.5 },
	{ phase = 0.55, hour = 16.6 }, -- long, warm late afternoon
	{ phase = 0.72, hour = 18.1 },
	{ phase = 0.80, hour = 19.2 }, -- dusk, lanterns glowing
	{ phase = 0.88, hour = 29.0 }, -- quick night, back to 05:00
	{ phase = 1.00, hour = 31.0 }, -- 07:00 next day
}
WorldLayout.NIGHT_FROM = 17.9 -- lantern lights on from this clock hour ...
WorldLayout.NIGHT_TO = 6.3 -- ... until this clock hour

-- Plots list (Config convention: list + byId) ------------------------------------------------------------------
local function round3(v: number): number
	return math.floor(v * 1000 + 0.5) / 1000
end

WorldLayout.list = {} :: { Plot }
WorldLayout.byId = {} :: { [string]: Plot }
for i = 1, WorldLayout.PLOT_COUNT do
	local yaw = (i - 1) * 360 / WorldLayout.PLOT_COUNT
	local r = math.rad(yaw)
	local plot: Plot = {
		id = "plot" .. tostring(i),
		index = i,
		name = WorldLayout.PLOT_NAMES[i],
		x = round3(WorldLayout.PLOT_DISTANCE * math.sin(r)),
		y = WorldLayout.GROUND_Y,
		z = round3(WorldLayout.PLOT_DISTANCE * math.cos(r)),
		yaw = yaw,
	}
	table.insert(WorldLayout.list, plot)
	WorldLayout.byId[plot.id] = plot
end

-- Pure helpers ---------------------------------------------------------------------------------------------------

-- World X, Z of a local plot point (lx, lz). Nil for an unknown plot index.
function WorldLayout.toWorld(plotIndex: number, lx: number, lz: number): (number?, number?)
	local plot = WorldLayout.list[plotIndex]
	if plot == nil then
		return nil, nil
	end
	local r = math.rad(plot.yaw)
	local c, s = math.cos(r), math.sin(r)
	-- Rotation about +Y by yaw: x' = x*cos + z*sin ; z' = -x*sin + z*cos
	return plot.x + lx * c + lz * s, plot.z - lx * s + lz * c
end

-- World yaw (degrees) of a direction given as a yaw relative to the plot frame.
function WorldLayout.worldYaw(plotIndex: number, localYaw: number): number?
	local plot = WorldLayout.list[plotIndex]
	if plot == nil then
		return nil
	end
	return (plot.yaw + localYaw) % 360
end

return WorldLayout
