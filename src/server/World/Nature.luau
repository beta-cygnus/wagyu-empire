--!strict
-- Nature (G13a): the rolling green base, roads, trees, rocks, hills and the mountain ring.
-- Everything is placed deterministically (fixed seed) and kept clear of the town, roads, plots and pads.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local WorldLayout = require(Shared:WaitForChild("Config"):WaitForChild("WorldLayout")) :: any
local Parts = require(script.Parent.Parts)

local C = Parts.C
local Nature = {}

local SEED = 19131
local TAU = math.pi * 2

---------------------------------------------------------------------------------------------------------------
-- Clearance tests (top view, world X/Z)
---------------------------------------------------------------------------------------------------------------

local function insidePlot(x: number, z: number, margin: number): boolean
	local half = WorldLayout.PLOT_SIZE.x / 2 + margin
	for _, plot in WorldLayout.list do
		local r = math.rad(plot.yaw)
		local c, s = math.cos(r), math.sin(r)
		local dx, dz = x - plot.x, z - plot.z
		-- inverse of x' = x*c + z*s ; z' = -x*s + z*c
		local lx = dx * c - dz * s
		local lz = dx * s + dz * c
		if math.abs(lx) <= half and math.abs(lz) <= half then
			return true
		end
	end
	return false
end

local function nearSpoke(x: number, z: number, margin: number): boolean
	local width = WorldLayout.PATHS.spokeWidth / 2 + margin
	local inner = 50
	local outer = WorldLayout.PLOT_DISTANCE - WorldLayout.PLOT_SIZE.z / 2 + 2
	for _, plot in WorldLayout.list do
		local r = math.rad(plot.yaw)
		local dirX, dirZ = math.sin(r), math.cos(r)
		local along = x * dirX + z * dirZ
		if along >= inner - margin and along <= outer + margin then
			local across = math.abs(x * dirZ - z * dirX)
			if across <= width then
				return true
			end
		end
	end
	return false
end

-- True when (x, z) with the given radius keeps clear of town, roads and plots.
function Nature.isClear(x: number, z: number, radius: number): boolean
	local dist = math.sqrt(x * x + z * z)
	if dist < WorldLayout.TOWN.radius + radius + 4 then
		return false
	end
	local ring = WorldLayout.PATHS.ringRadius
	if math.abs(dist - ring) < WorldLayout.PATHS.ringWidth / 2 + radius + 3 then
		return false
	end
	if nearSpoke(x, z, radius + 3) then
		return false
	end
	if insidePlot(x, z, radius + 4) then
		return false
	end
	return true
end

---------------------------------------------------------------------------------------------------------------
-- Trees and rocks (shared with Town and Ranch)
---------------------------------------------------------------------------------------------------------------

-- Cherry tree: 7 parts. `base` is the ground point under the trunk.
function Nature.sakura(parent: Instance, base: Vector3, scale: number, rot: number): Model
	local m = Parts.model(nil, "Sakura")
	local s = scale
	local root = CFrame.new(base) * CFrame.Angles(0, rot, 0)
	Parts.block(m, {
		name = "Trunk",
		size = Vector3.new(1.3 * s, 8 * s, 1.3 * s),
		cf = root * CFrame.new(0, 4 * s, 0),
		color = C.trunk,
		material = Enum.Material.Wood,
		kind = "solid",
		shadow = false,
	})
	Parts.block(m, {
		name = "BranchL",
		size = Vector3.new(0.7 * s, 5 * s, 0.7 * s),
		cf = root * CFrame.new(-1.4 * s, 8.6 * s, 0) * CFrame.Angles(0, 0, math.rad(38)),
		color = C.trunk,
		material = Enum.Material.Wood,
	})
	Parts.block(m, {
		name = "BranchR",
		size = Vector3.new(0.7 * s, 4.6 * s, 0.7 * s),
		cf = root * CFrame.new(1.3 * s, 8.4 * s, 0.4 * s) * CFrame.Angles(math.rad(10), 0, math.rad(-34)),
		color = C.trunk,
		material = Enum.Material.Wood,
	})
	Parts.ball(m, {
		name = "Canopy",
		size = Vector3.one * 9.5 * s,
		cf = root * CFrame.new(0, 11 * s, 0),
		color = C.sakura,
		shadow = true,
	})
	Parts.ball(m, {
		name = "CanopyL",
		size = Vector3.one * 7 * s,
		cf = root * CFrame.new(-3.6 * s, 10.2 * s, -0.8 * s),
		color = C.sakuraLight,
	})
	Parts.ball(m, {
		name = "CanopyR",
		size = Vector3.one * 7.2 * s,
		cf = root * CFrame.new(3.4 * s, 10 * s, 1.2 * s),
		color = C.sakura,
	})
	Parts.ball(m, {
		name = "CanopyTop",
		size = Vector3.one * 6 * s,
		cf = root * CFrame.new(0.6 * s, 14 * s, -0.4 * s),
		color = C.sakuraLight,
	})
	m.Parent = parent
	return m
end

-- Tiered pine: 5 parts.
function Nature.pine(parent: Instance, base: Vector3, scale: number, rot: number): Model
	local m = Parts.model(nil, "Pine")
	local s = scale
	local root = CFrame.new(base) * CFrame.Angles(0, rot, 0)
	Parts.block(m, {
		name = "Trunk",
		size = Vector3.new(1.2 * s, 7 * s, 1.2 * s),
		cf = root * CFrame.new(0, 3.5 * s, 0),
		color = C.trunk,
		material = Enum.Material.Wood,
		kind = "solid",
		shadow = false,
	})
	local tiers = {
		{ w = 10, h = 2.4, y = 5.6, a = 45, color = C.pine, shadow = true },
		{ w = 7.8, h = 2.2, y = 8.2, a = 0, color = C.pineLight, shadow = false },
		{ w = 5.6, h = 2.2, y = 10.5, a = 45, color = C.pine, shadow = false },
		{ w = 3, h = 2.4, y = 12.6, a = 0, color = C.pineLight, shadow = false },
	}
	for i, t in tiers do
		Parts.block(m, {
			name = "Tier" .. i,
			size = Vector3.new(t.w * s, t.h * s, t.w * s),
			cf = root * CFrame.new(0, t.y * s, 0) * CFrame.Angles(0, math.rad(t.a), 0),
			color = t.color,
			material = Enum.Material.LeafyGrass,
			shadow = t.shadow,
		})
	end
	m.Parent = parent
	return m
end

-- Two tumbled stones: 2 parts.
function Nature.rock(parent: Instance, base: Vector3, scale: number, rng: Random)
	local s = scale
	Parts.block(parent, {
		name = "Rock",
		size = Vector3.new(4 * s, 2.6 * s, 3.2 * s),
		cf = CFrame.new(base + Vector3.new(0, 0.9 * s, 0))
			* CFrame.Angles(rng:NextNumber(-0.3, 0.3), rng:NextNumber(0, TAU), rng:NextNumber(-0.25, 0.25)),
		color = C.rock,
		material = Enum.Material.Slate,
		kind = "solid",
		shadow = false,
	})
	Parts.block(parent, {
		name = "Pebble",
		size = Vector3.new(2 * s, 1.4 * s, 1.8 * s),
		cf = CFrame.new(base + Vector3.new(2.6 * s, 0.4 * s, 1.2 * s))
			* CFrame.Angles(rng:NextNumber(-0.4, 0.4), rng:NextNumber(0, TAU), 0),
		color = C.stoneDark,
		material = Enum.Material.Slate,
	})
end

---------------------------------------------------------------------------------------------------------------
-- Ground, roads, hills, mountains
---------------------------------------------------------------------------------------------------------------

function Nature.ground(parent: Instance)
	local size = WorldLayout.BASE_SIZE
	Parts.block(parent, {
		name = "Base",
		size = Vector3.new(size, 4, size),
		cf = CFrame.new(0, WorldLayout.GROUND_Y - 2, 0),
		color = C.grass,
		material = Enum.Material.Grass,
		kind = "ground",
	})
end

function Nature.roads(parent: Instance)
	local folder = Parts.folder(parent, "Paths")
	local P = WorldLayout.PATHS
	local n = P.ringSegments
	local r = P.ringRadius
	local segLen = 2 * r * math.sin(math.pi / n) + 1.2
	for i = 0, n - 1 do
		local a = (i + 0.5) * TAU / n
		local x, z = r * math.cos(math.pi / n) * math.sin(a), r * math.cos(math.pi / n) * math.cos(a)
		local top = P.topY + (if i % 2 == 0 then 0 else 0.01)
		Parts.block(folder, {
			name = "Ring" .. (i + 1),
			size = Vector3.new(segLen, 0.3, P.ringWidth),
			cf = CFrame.new(x, top - 0.15, z) * CFrame.Angles(0, a, 0), -- local X = ring tangent
			color = C.path,
			material = Enum.Material.Ground,
			kind = "ground",
		})
	end
	local inner = 54
	local outer = WorldLayout.PLOT_DISTANCE - WorldLayout.PLOT_SIZE.z / 2 + 1
	for _, plot in WorldLayout.list do
		local yr = math.rad(plot.yaw)
		local dx, dz = math.sin(yr), math.cos(yr)
		local top = P.topY + 0.02
		Parts.between(
			folder,
			"Spoke" .. plot.index,
			Vector3.new(dx * inner, top - 0.17, dz * inner),
			Vector3.new(dx * outer, top - 0.17, dz * outer),
			P.spokeWidth,
			0.34,
			C.path,
			Enum.Material.Ground,
			"ground"
		)
	end
end

-- Terraced grassy mound: 3 stacked discs.
local function mound(parent: Instance, x: number, z: number, diameter: number, rng: Random)
	local m = Parts.model(nil, "Hill")
	local greens = { C.grass, C.grassLight, C.grassDark }
	local y = WorldLayout.GROUND_Y
	local d = diameter
	for i = 1, 3 do
		local h = 3.2 - (i - 1) * 0.5
		Parts.disc(
			m,
			"Terrace" .. i,
			CFrame.new(x + rng:NextNumber(-2, 2), y + h / 2 - 0.4, z + rng:NextNumber(-2, 2)),
			h,
			d,
			greens[(i % 3) + 1],
			Enum.Material.Grass,
			"ground"
		)
		y += h - 0.4
		d *= 0.68
	end
	m.Parent = parent
end

-- Stepped mountain with a snow cap: 5 stacked discs.
local function mountain(parent: Instance, x: number, z: number, diameter: number, height: number)
	local m = Parts.model(nil, "Mountain")
	local layers = 5
	local y = WorldLayout.GROUND_Y - 2
	for i = 1, layers do
		local f = (i - 1) / layers
		local d = diameter * (1 - f * 0.82)
		local h = height / layers + 1
		local snow = i == layers
		Parts.disc(
			m,
			"Layer" .. i,
			CFrame.new(x, y + h / 2, z),
			h,
			d,
			if snow then C.snow else C.mountain:Lerp(C.rock, f * 0.8),
			if snow then Enum.Material.Snow else Enum.Material.Grass,
			"ground" -- collidable, never casts shadows: the valley wall
		)
		y += h - 1
	end
	m.Parent = parent
end

-- Scatters hills, trees and rocks over the free land, then rings the valley with mountains.
function Nature.scatter(parent: Instance)
	local rng = Random.new(SEED)
	local hills = Parts.folder(parent, "Hills")
	local trees = Parts.folder(parent, "Trees")
	local rocks = Parts.folder(parent, "Rocks")
	local mountains = Parts.folder(parent, "Mountains")
	local half = WorldLayout.BASE_SIZE / 2

	-- hills: between the plots and around the outside
	local placedHills = 0
	local tries = 0
	while placedHills < 30 and tries < 800 do
		tries += 1
		local dist = rng:NextNumber(160, half - 90)
		local a = rng:NextNumber(0, TAU)
		local x, z = dist * math.sin(a), dist * math.cos(a)
		local d = rng:NextNumber(40, 110)
		if Nature.isClear(x, z, d / 2) then
			mound(hills, x, z, d, rng)
			placedHills += 1
		end
	end

	-- trees: denser near the ranches, mixed sakura and pine
	local placedTrees = 0
	tries = 0
	while placedTrees < 110 and tries < 3000 do
		tries += 1
		local dist = rng:NextNumber(105, half - 60)
		local a = rng:NextNumber(0, TAU)
		local x, z = dist * math.sin(a), dist * math.cos(a)
		if Nature.isClear(x, z, 6) then
			local base = Vector3.new(x, WorldLayout.GROUND_Y, z)
			local scale = rng:NextNumber(0.85, 1.35)
			if rng:NextNumber() < 0.45 then
				Nature.sakura(trees, base, scale, rng:NextNumber(0, TAU))
			else
				Nature.pine(trees, base, scale * 1.1, rng:NextNumber(0, TAU))
			end
			placedTrees += 1
		end
	end

	-- rocks
	local placedRocks = 0
	tries = 0
	while placedRocks < 22 and tries < 800 do
		tries += 1
		local dist = rng:NextNumber(110, half - 40)
		local a = rng:NextNumber(0, TAU)
		local x, z = dist * math.sin(a), dist * math.cos(a)
		if Nature.isClear(x, z, 4) then
			Nature.rock(rocks, Vector3.new(x, WorldLayout.GROUND_Y, z), rng:NextNumber(0.7, 1.6), rng)
			placedRocks += 1
		end
	end

	-- mountain ring framing the horizon at the edge of the base
	local count = 14
	for i = 1, count do
		local a = (i - 1) * TAU / count + rng:NextNumber(-0.12, 0.12)
		local dist = half - 20 + rng:NextNumber(-30, 60)
		mountain(
			mountains,
			dist * math.sin(a),
			dist * math.cos(a),
			rng:NextNumber(300, 420),
			rng:NextNumber(120, 210)
		)
	end
end

return Nature
