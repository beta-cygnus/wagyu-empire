--!strict
-- BuildingKit (G13b): every facility as a part-built building with five visual tiers.
--   build(facilityId, tier 0..5, padCF, padSize, opts) -> Model
--   Recipes are authored for a 20 x 20 stud footprint (x right, y up from the pad top, front = -Z) and scaled
--   uniformly by k = clamp(min(pad) / 20, 0.6, 1.6). Each tier adds a signature element; tier 5 carries gold.
--   Parts are "core" (always built) or "decor" (skipped in performance mode and beyond the tier's part cap).
--   Model: PrimaryPart "Hitbox" (invisible footprint box; CanQuery only on the local plot), "Solid" parts collide.

local WorldCore = require(script.Parent.WorldCore)
local WorldTuning = require(script.Parent.WorldTuning)
local Pins = require(script.Parent.Parent.App.RanchPins)
local SIGN_PINS: {[string]:string} = {
	pens = "Herd", barn = "Facilities", feed_mill = "Processing", butchery = "Butcher",
	sales_office = "Market", genetics_lab = "Breeding", research_institute = "Research",
	farm_shop = "Store", ranch_house = "Quests",
}

export type BuildOpts = { detail: number?, own: boolean?, label: string?, icon: string? }

type Builder = {
	model: Model,
	base: CFrame,
	k: number,
	detail: number,
	count: number,
	cap: number,
	solids: number,
	top: number,
	label: string,
	icon: string,
}

type PO = {
	decor: boolean?,
	solid: boolean?,
	shape: string?,
	mat: Enum.Material?,
	neon: boolean?,
	alpha: number?,
	shadow: boolean?,
	name: string?,
}

local BuildingKit = {}
BuildingKit.order = 12

local M = Enum.Material
local NONE: PO = {}

local function put(b: Builder, size: Vector3, cf: CFrame, col: string, o: PO?): BasePart?
	local opt = o or NONE
	if opt.decor then
		if b.detail < 1 or b.count >= b.cap then
			return nil
		end
	end
	local solid = opt.solid == true and b.solids < 6
	if solid then
		b.solids += 1
	end
	local world = b.base * CFrame.new(cf.Position * b.k) * cf.Rotation
	local p = WorldCore.part(size * b.k, world, WorldCore.color(col), {
		shape = opt.shape,
		material = if opt.neon then M.Neon else (opt.mat or M.SmoothPlastic),
		transparency = opt.alpha,
		solid = solid,
		shadow = (opt.shadow == true or solid) and b.detail >= 1,
		name = opt.name or (if solid then "Solid" else "Part"),
	})
	p.Parent = b.model
	b.count += 1
	local topY = cf.Position.Y + size.Y / 2
	if topY > b.top then
		b.top = topY
	end
	return p
end

-- Box with its BOTTOM at y
local function blk(b: Builder, x: number, y: number, z: number, sx: number, sy: number, sz: number, col: string, o: PO?): BasePart?
	return put(b, Vector3.new(sx, sy, sz), CFrame.new(x, y + sy / 2, z), col, o)
end

-- Rotated box (centre coordinates, yaw/roll/pitch in degrees)
local function rot(b: Builder, x: number, y: number, z: number, sx: number, sy: number, sz: number, rx: number, ry: number, rz: number, col: string, o: PO?): BasePart?
	return put(b, Vector3.new(sx, sy, sz), CFrame.new(x, y, z) * CFrame.Angles(math.rad(rx), math.rad(ry), math.rad(rz)), col, o)
end

-- Vertical cylinder, bottom at y
local function cyl(b: Builder, x: number, y: number, z: number, h: number, dia: number, col: string, o: PO?): BasePart?
	local opt: PO = table.clone(o or NONE)
	opt.shape = "Cylinder"
	return put(b, Vector3.new(h, dia, dia), CFrame.new(x, y + h / 2, z) * CFrame.Angles(0, 0, math.rad(90)), col, opt)
end

-- Horizontal cylinder along X (axis), centre coordinates; yaw rotates it in the ground plane
local function hcyl(b: Builder, x: number, y: number, z: number, len: number, dia: number, yaw: number, col: string, o: PO?): BasePart?
	local opt: PO = table.clone(o or NONE)
	opt.shape = "Cylinder"
	return put(b, Vector3.new(len, dia, dia), CFrame.new(x, y, z) * CFrame.Angles(0, math.rad(yaw), 0), col, opt)
end

local function ball(b: Builder, x: number, y: number, z: number, dia: number, col: string, o: PO?): BasePart?
	local opt: PO = table.clone(o or NONE)
	opt.shape = "Ball"
	return put(b, Vector3.new(dia, dia, dia), CFrame.new(x, y, z), col, opt)
end

-- Gable roof, ridge along X, eaves at height y, spanning w (X) by d (Z), rise h
local function roof(b: Builder, x: number, y: number, z: number, w: number, d: number, h: number, col: string, o: PO?)
	local opt: PO = table.clone(o or NONE)
	opt.shape = "Wedge"
	opt.mat = opt.mat or M.Slate
	put(b, Vector3.new(w, h, d / 2), CFrame.new(x, y + h / 2, z - d / 4), col, opt)
	put(b, Vector3.new(w, h, d / 2), CFrame.new(x, y + h / 2, z + d / 4) * CFrame.Angles(0, math.pi, 0), col, opt)
end

-- Gable roof with the ridge along Z (gable faces front)
local function roofZ(b: Builder, x: number, y: number, z: number, w: number, d: number, h: number, col: string, o: PO?)
	local opt: PO = table.clone(o or NONE)
	opt.shape = "Wedge"
	opt.mat = opt.mat or M.Slate
	-- a wedge's tall face is its +Z side: turn each half so that face meets the ridge at x
	put(b, Vector3.new(d, h, w / 2), CFrame.new(x - w / 4, y + h / 2, z) * CFrame.Angles(0, math.rad(90), 0), col, opt)
	put(b, Vector3.new(d, h, w / 2), CFrame.new(x + w / 4, y + h / 2, z) * CFrame.Angles(0, math.rad(-90), 0), col, opt)
end

-- Walls + gable roof + door + windows. Returns the eave height.
local function house(b: Builder, x: number, z: number, w: number, d: number, h: number, wall: string, roofCol: string, rise: number, opt: { mat: Enum.Material?, door: string?, windows: number?, roofZ: boolean?, base: number? }?): number
	local o = opt or {}
	local y0 = o.base or 0
	blk(b, x, y0, z, w, h, d, wall, { solid = true, mat = o.mat or M.WoodPlanks })
	if o.roofZ then
		roofZ(b, x, y0 + h, z, w + 1.2, d + 1.2, rise, roofCol)
	else
		roof(b, x, y0 + h, z, w + 1.2, d + 1.2, rise, roofCol)
	end
	if o.door ~= "none" then
		local dw = math.min(2.4, w * 0.35)
		blk(b, x, y0, z - d / 2 - 0.08, dw, math.min(3.4, h * 0.7), 0.2, o.door or "darkWood", { decor = true })
	end
	local n = o.windows or 0
	if n > 0 then
		local span = w * 0.8
		for i = 1, n do
			local wx = x - span / 2 + span * (i - 0.5) / n
			if math.abs(wx - x) > 1.6 then
				blk(b, wx, y0 + h * 0.45, z - d / 2 - 0.08, 1.2, 1.2, 0.15, "glass", { decor = true, mat = M.Glass, alpha = 0.2 })
			end
		end
	end
	return y0 + h
end

local function lantern(b: Builder, x: number, z: number, h: number, col: string)
	blk(b, x, 0, z, 0.3, h, 0.3, "darkWood", { decor = true })
	blk(b, x, h, z, 0.8, 0.9, 0.8, col, { decor = true, neon = true })
end

local function flag(b: Builder, x: number, z: number, h: number, col: string)
	blk(b, x, 0, z, 0.25, h, 0.25, "steel", { decor = true, mat = M.Metal })
	blk(b, x + 1.1, h - 1.4, z, 2, 1.2, 0.1, col, { decor = true, mat = M.Fabric })
end

local function hay(b: Builder, x: number, y: number, z: number)
	blk(b, x, y, z, 1.6, 1.1, 1.1, "hay", { decor = true, mat = M.Fabric })
end

local function crate(b: Builder, x: number, y: number, z: number)
	blk(b, x, y, z, 1.2, 1.0, 1.2, "cedar", { decor = true, mat = M.WoodPlanks })
end

local function tree(b: Builder, x: number, z: number, s: number)
	blk(b, x, 0, z, 0.5 * s, 2.2 * s, 0.5 * s, "darkWood", { decor = true })
	ball(b, x, 2.8 * s, z, 2.6 * s, "leaf", { decor = true, mat = M.Grass })
end

-- Fence segment (two rails between two posts)
local function fence(b: Builder, x1: number, z1: number, x2: number, z2: number, col: string, rails: number)
	local dx, dz = x2 - x1, z2 - z1
	local len = math.sqrt(dx * dx + dz * dz)
	local yaw = math.deg(math.atan2(-dz, dx))
	blk(b, x1, 0, z1, 0.35, 1.6, 0.35, col, { decor = true })
	for r = 1, rails do
		rot(b, (x1 + x2) / 2, 0.5 + r * 0.45, (z1 + z2) / 2, len, 0.18, 0.18, 0, yaw, 0, col, { decor = true })
	end
end

local function enclosure(b: Builder, half: number, col: string, rails: number)
	fence(b, -half, -half, half, -half, col, rails)
	fence(b, half, -half, half, half, col, rails)
	fence(b, half, half, -half, half, col, rails)
	fence(b, -half, half, -half, -half, col, rails)
end

-- Signboard with text on its front (SurfaceGui; normal detail only)
local function sign(b: Builder, x: number, y: number, z: number, w: number, h: number, bg: string, fg: string, text: string)
	local p = blk(b, x, y, z, w, h, 0.25, bg, { decor = true })
	if p == nil or b.detail < 1 then
		return
	end
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 52
	gui.LightInfluence = 0.16
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.GothamBold
	label.TextScaled = true
	label.TextColor3 = WorldCore.color(fg)
	label.Text = WorldCore.safeText(text, 28)
	label.TextStrokeTransparency = 0.4
	label.Size = UDim2.fromScale(0.93, 0.88)
	label.Position = UDim2.fromScale(0.035, 0.06)
	local depth = label:Clone()
	depth.TextColor3 = Color3.fromRGB(49,29,23)
	depth.Position = UDim2.fromScale(0.043, 0.115)
	depth.Parent = gui
	label.ZIndex = 2
	label.Parent = gui
	gui.Parent = p
	if w >= 3 then
		for _, side in { -1, 1 } do
			blk(b, x, y + (if side == 1 then h else -0.14), z, w+0.4, 0.14, 0.42, "cedar", { decor = true })
			blk(b, x+side*(w/2+0.08), y, z, 0.16, h, 0.42, "darkWood", { decor = true })
		end
	end
end

local function goldCrest(b: Builder, x: number, y: number, z: number)
	ball(b, x, y, z, 1.2, "gold", { decor = true, neon = true })
end

------------------------------------------------------------------------------------------------ recipes
type Recipe = (b: Builder, t: number) -> ()

local R: { [string]: Recipe } = {}

R.pens = function(b, t)
	local half = 4.5 + t * 1.1
	local col = if t >= 4 then "darkStone" elseif t >= 2 then "wood" else "cedar"
	if t >= 4 then
		blk(b, 0, 0, -half, half * 2, 1.2, 0.6, "stone", { solid = true, mat = M.Cobblestone })
		blk(b, -half, 0, 0, 0.6, 1.2, half * 2, "stone", { solid = true, mat = M.Cobblestone })
		blk(b, half, 0, 0, 0.6, 1.2, half * 2, "stone", { solid = true, mat = M.Cobblestone })
	end
	enclosure(b, half, col, if t >= 2 then 2 else 1)
	blk(b, half - 2.4, 0, -half + 1.6, 2.6, 0.7, 1, "darkWood") -- trough
	blk(b, half - 2.4, 0.5, -half + 1.6, 2.2, 0.15, 0.7, "water", { decor = true })
	hay(b, -half + 1.4, 0, half - 1.4)
	if t >= 2 then
		hay(b, -half + 3.2, 0, half - 1.4)
		blk(b, 0, 0, 0, 0.25, 1.4, half * 1.6, "wood", { decor = true }) -- divider
	end
	if t >= 3 then
		for _, sx in { -1, 1 } do
			blk(b, sx * (half - 0.5), 0, half - 0.5, 0.4, 4.5, 0.4, "darkWood")
			blk(b, sx * (half - 0.5), 0, half - 4, 0.4, 4.5, 0.4, "darkWood")
		end
		rot(b, 0, 4.9, half - 2.2, half * 2 + 0.6, 0.3, 4.6, -12, 0, 0, "roof", { mat = M.Slate })
	end
	if t >= 4 then
		lantern(b, -2.2, -half - 0.6, 2.6, "vermilion")
		lantern(b, 2.2, -half - 0.6, 2.6, "vermilion")
		rot(b, 0, 3.4, -half - 0.6, 5.4, 0.4, 0.5, 0, 0, 0, "vermilion", { decor = true })
	end
	if t >= 5 then
		tree(b, -half + 1.5, -half + 1.5, 1)
		tree(b, half - 1.5, half - 1.5, 1)
		goldCrest(b, 0, 3.9, -half - 0.6)
		flag(b, -half, -half, 6, "gold")
		flag(b, half, -half, 6, "vermilion")
	end
end

R.barn = function(b, t)
	if t == 1 then
		for _, p in { { -3, -2 }, { 3, -2 }, { -3, 3 }, { 3, 3 } } do
			blk(b, p[1], 0, p[2], 0.4, if p[2] < 0 then 4 else 3, 0.4, "darkWood", { solid = p[2] > 0 })
		end
		rot(b, 0, 3.7, 0.5, 7.4, 0.3, 6.4, 9, 0, 0, "roof", { mat = M.Slate })
		hay(b, -1.5, 0, 1.5)
		hay(b, 1, 0, 1.5)
		hay(b, -0.3, 1.1, 1.5)
		return
	end
	local w = ({ 0, 8, 10, 14, 17 })[t]
	local d = ({ 0, 7, 9, 10, 12 })[t]
	local h = ({ 0, 4.5, 5.5, 6.5, 7.5 })[t]
	local wall = if t >= 5 then "cedar" else "roofRed"
	local eave = house(b, 0, 0, w, d, h, wall, "roof", 2.4 + t * 0.4, { door = "washi", windows = if t >= 3 then 4 else 0 })
	-- sliding door frame (white X brace)
	rot(b, 0, 1.7, -d / 2 - 0.15, 0.25, 3.9, 0.12, 0, 0, 38, "washi", { decor = true })
	rot(b, 0, 1.7, -d / 2 - 0.15, 0.25, 3.9, 0.12, 0, 0, -38, "washi", { decor = true })
	if t >= 3 then
		blk(b, 0, eave - 1.6, -d / 2 - 0.1, 1.6, 1.3, 0.15, "darkWood", { decor = true }) -- hay loft door
		blk(b, w / 2 + 0.9, 0, -1, 1, 0.8, 3, "darkWood") -- water trough
		blk(b, w / 2 + 0.9, 0.6, -1, 0.7, 0.15, 2.6, "water", { decor = true })
		hay(b, -w / 2 - 1, 0, -2)
	end
	if t >= 4 then
		blk(b, 0, eave + 2.6, 0, w * 0.5, 1.4, 2.4, wall) -- clerestory
		roof(b, 0, eave + 4, 0, w * 0.55, 3, 1, "roof")
		lantern(b, -w / 2 + 1, -d / 2 - 1.2, 2.8, "vermilion")
		lantern(b, w / 2 - 1, -d / 2 - 1.2, 2.8, "vermilion")
	end
	if t >= 5 then
		blk(b, 0, eave + 5, 0, w * 0.55, 0.35, 0.35, "gold", { neon = true }) -- gold ridge ornament
		goldCrest(b, 0, eave + 1.6, -d / 2 - 0.2)
		flag(b, -w / 2 - 1.2, -d / 2, 8, "vermilion")
		flag(b, w / 2 + 1.2, -d / 2, 8, "gold")
	end
end

R.feed_mill = function(b, t)
	blk(b, -3, 0, -3, 3.4, 0.8, 1.2, "darkWood") -- trough
	blk(b, -3, 0.55, -3, 3, 0.15, 0.9, "hay", { decor = true })
	for i = 0, if t >= 2 then 3 else 2 do
		blk(b, 1 + i * 1.1, 0, -4, 1, 1.2, 0.8, "washi", { decor = true, mat = M.Fabric }) -- feed sacks
	end
	if t >= 2 then
		house(b, -3, 3, 5, 5, 3.5, "wood", "roof", 1.8, { door = "darkWood" })
		rot(b, -3, 7, 3, 2.6, 2.6, 2.6, 0, 45, 0, "steel", { mat = M.Metal }) -- hopper
	end
	if t >= 3 then
		cyl(b, 4, 0, 3, 8 + (t - 3) * 2, 4, "steel", { solid = true, mat = M.Metal })
		ball(b, 4, 8 + (t - 3) * 2, 3, 4, "steel", { mat = M.Metal })
	end
	if t >= 4 then
		cyl(b, 7.5, 0, 0, 9, 3.4, "steel", { solid = true, mat = M.Metal })
		ball(b, 7.5, 9, 0, 3.4, "steel", { mat = M.Metal })
		rot(b, 0.5, 6.5, 3, 8, 0.6, 1, 0, 0, 30, "darkSteel", { mat = M.Metal }) -- conveyor
	end
	if t >= 5 then
		blk(b, -6.5, 0, -1, 4, 13, 4, "plaster", { solid = true, mat = M.Brick }) -- mill tower
		roof(b, -6.5, 13, -1, 5, 5, 2.4, "roof")
		hcyl(b, -9, 3.5, -1, 0.8, 6, 0, "darkWood") -- waterwheel
		blk(b, -9.2, 0, -1, 1.5, 0.4, 7, "water", { decor = true })
		cyl(b, 4, 0, 7.5, 10, 3, "steel", { mat = M.Metal })
		ball(b, 4, 10, 7.5, 3, "gold", { neon = true })
	end
end

R.butchery = function(b, t)
	if t == 1 then
		blk(b, 0, 1, 0, 4.5, 1.2, 2.6, "cedar", { solid = true, mat = M.WoodPlanks }) -- cart bed
		hcyl(b, -1.6, 1, 1.5, 0.3, 1.8, 90, "darkWood")
		hcyl(b, -1.6, 1, -1.5, 0.3, 1.8, 90, "darkWood")
		crate(b, -1, 2.2, 0)
		crate(b, 0.6, 2.2, 0)
		crate(b, -0.2, 3.2, 0)
		rot(b, 0, 4.6, 0, 5.4, 0.15, 3.4, 0, 0, 0, "vermilion", { decor = true, mat = M.Fabric })
		blk(b, -2.4, 1, -1.2, 0.2, 3.6, 0.2, "darkWood", { decor = true })
		blk(b, 2.4, 1, 1.2, 0.2, 3.6, 0.2, "darkWood", { decor = true })
		return
	end
	local w = ({ 0, 8, 11, 13, 15 })[t]
	local d = ({ 0, 7, 8, 9, 10 })[t]
	local eave = house(b, 0, 1, w, d, 4.5 + t * 0.5, "plaster", "roof", 2.6, { mat = M.Concrete, door = "darkWood", windows = 3 })
	for i = -2, 2 do -- noren curtain
		blk(b, i * 0.55, 2.1, 1 - d / 2 - 0.25, 0.5, 1.4, 0.06, "indigo", { decor = true, mat = M.Fabric })
	end
	sign(b, 0, eave - 1.4, 1 - d / 2 - 0.2, 4.4, 1, "darkWood", "washi", b.icon .. " " .. b.label)
	if t >= 3 then
		for i = 0, 2 do
			crate(b, w / 2 + 1, i * 1.0, -2)
			crate(b, w / 2 + 1, 0, 0 + i * 1.3)
		end
	end
	if t >= 4 then
		blk(b, -w / 2 - 3, 0.9, -2, 3, 2.8, 5.5, "white", { solid = true }) -- chilled van body
		blk(b, -w / 2 - 3, 0.9, -5.2, 2.8, 2, 1.6, "indigo") -- cab
		blk(b, -w / 2 - 3, 2.2, -6.05, 2.4, 0.8, 0.1, "glass", { decor = true, mat = M.Glass })
		for _, zz in { -4.4, 0 } do
			hcyl(b, -w / 2 - 3, 0.6, zz, 3.1, 1.2, 0, "sumi", { decor = true })
		end
		blk(b, -w / 2 - 3, 2.6, -2, 3.05, 0.5, 2, "ice", { decor = true })
	end
	if t >= 5 then
		blk(b, w / 2 - 2, 0, 3, 3, eave + 5, 3, "plaster", { solid = true, mat = M.Concrete }) -- tower
		sign(b, w / 2 - 2, eave + 1.5, 1.4, 2.6, 3, "vermilion", "gold", b.icon)
		goldCrest(b, w / 2 - 2, eave + 5.8, 3)
		goldCrest(b, 0, eave + 2, 1 - d / 2 - 0.3)
	end
end

local function landmark(b: Builder, cold: boolean, y: number, z: number)
	-- Raised roof emblems keep their shape even before the sign is readable.
	local crest = y + 2.92
	local front = z - 0.39
	if cold then
		blk(b,0,y+1.56,z,8.55,0.25,0.87,"ice",{decor=true})
		for _,angle in {0,60,-60} do
			rot(b,0,crest,front,0.24,3.06,0.26,0,0,angle,"ice",{decor=true,neon=true})
		end
		rot(b,0,crest,front-0.11,0.76,0.76,0.32,0,0,45,"white",{decor=true,neon=true})
		for _,side in {-1,1} do
			for i=1,3 do
				local length = if i==2 then 0.65 else 0.36
				blk(b,side*(1.4+i*0.54),y+1.8,z,0.28,length,0.34,"ice",{decor=true,neon=true})
			end
		end
	else
		for _,side in {-1,1} do
			rot(b,side*2.05,y+2.28,z,4.64,0.42,1.24,0,0,-side*19,"darkWood",{decor=true})
			rot(b,side*2.05,y+2.54,z,4.87,0.17,1.36,0,0,-side*19,"vermilion",{decor=true})
		end
		blk(b,0,y+1.6,z,0.23,1.2,0.32,"cedar",{decor=true})
		blk(b,0,y+1.71,front,0.93,0.94,0.85,"gold",{decor=true,neon=true})
		for _,dy in {1.63,2.58} do
			blk(b,0,y+dy,front,1.06,0.14,0.96,"darkWood",{decor=true})
		end
	end
	sign(b, 0, y, z, 7.2, 1.5, if cold then "indigo" else "darkWood", if cold then "washi" else "gold",
		if cold then "❄ COLD STORAGE" else "🏮 BUNK HOUSE")
	for _, side in { -1, 1 } do
		blk(b, side*3.9, 0, z, 0.3, y+1.9, 0.4, "cedar", { decor = true })
		local lamp = blk(b, side*3.9, y+1.55, z, 0.62, 0.74, 0.62, if cold then "ice" else "gold", { neon = true, decor = true })
		if lamp and b.detail >= 1 then
			local light = Instance.new("PointLight")
			light.Color = if cold then Color3.fromRGB(101,218,255) else Color3.fromRGB(255,173,73)
			light.Range, light.Brightness, light.Parent = 11, 1.8, lamp
			if not cold then
				for _,dy in {1.48,2.27} do
					blk(b,side*3.9,y+dy,z,0.83,0.12,0.83,"darkWood",{decor=true})
				end
			end
		end
	end
end

R.cold_storage = function(b, t)
	landmark(b, true, if t <= 2 then 3.55 else 4.5, -({ 1.7, 4, 4.5, 5.5, 6 })[t])
	if t == 1 then
		for i = 0, 3 do
			local x = -2 + (i % 2) * 2.4
			local y = (i // 2) * 1.5
			blk(b, x, y, 0, 2.2, 1.4, 1.6, "white", { solid = i == 0 })
			blk(b, x, y + 1.4, 0, 2.3, 0.12, 1.7, "water", { decor = true })
		end
		blk(b, 2.8, 0, -0.5, 1.2, 1.2, 1.2, "ice", { decor = true, mat = M.Ice })
		return
	end
	local w = ({ 0, 8, 10, 14, 16 })[t]
	local d = ({ 0, 7, 8, 10, 11 })[t]
	local h = ({ 0, 4.5, 5, 6, 7 })[t]
	blk(b, 0, 0, 0, w, h, d, "white", { solid = true, mat = M.Concrete })
	blk(b, 0, h, 0, w + 0.6, 0.5, d + 0.6, "steel", { mat = M.Metal })
	blk(b, 0, 0, -d / 2 - 0.08, 2.4, 3.4, 0.2, "steel", { decor = true, mat = M.Metal }) -- insulated door
	blk(b, 0, 3.6, -d / 2 - 0.1, 2.8, 0.25, 0.2, "water", { decor = true, neon = true })
	if t >= 3 then
		blk(b, w / 2 + 1, 0, 1, 1.8, 2.2, 2.4, "darkSteel", { mat = M.Metal }) -- compressor
		hcyl(b, w / 2 + 1, 1.1, -0.25, 0.2, 1.6, 90, "steel", { decor = true, mat = M.Metal })
	end
	if t >= 4 then
		blk(b, -w / 2 + 3, 0, -d / 2 - 2, 5.5, 1.2, 3.2, "darkStone", { solid = true, mat = M.Concrete }) -- loading dock
		blk(b, -w / 2 + 3, 1.2, -d / 2 - 0.1, 4, 3.5, 0.15, "darkSteel", { decor = true, mat = M.Metal })
		crate(b, -w / 2 + 2, 1.2, -d / 2 - 2)
	end
	if t >= 5 then
		blk(b, 2.5, 0.6, -d / 2 - 0.1, 6, 3.2, 0.2, "glass", { mat = M.Glass, alpha = 0.3 }) -- dry-aging gallery
		for i = 0, 2 do
			blk(b, 0.8 + i * 1.7, 1.2, -d / 2 + 0.4, 1.1, 1.8, 0.4, "roofRed", { decor = true })
		end
		blk(b, 2.5, 3.9, -d / 2 - 0.12, 6.2, 0.2, 0.2, "gold", { neon = true })
		goldCrest(b, 0, h + 1.2, -d / 2)
	end
end

R.sales_office = function(b, t)
	if t == 1 then
		blk(b, 0, 0, 0, 3, 1.6, 1.6, "cedar", { solid = true, mat = M.WoodPlanks })
		blk(b, 2.6, 0, -0.5, 0.3, 1.4, 0.3, "darkWood", { decor = true })
		blk(b, 2.6, 1.4, -0.5, 0.9, 0.7, 0.6, "vermilion", { decor = true }) -- mailbox
		blk(b, -1, 0, 0, 0.2, 4.2, 0.2, "darkWood")
		cyl(b, -1, 4.1, 0, 0.3, 5, "indigo", { mat = M.Fabric }) -- umbrella
		blk(b, 0, 0, 1.6, 1, 1.1, 1, "darkWood", { decor = true }) -- stool
		return
	end
	local w = ({ 0, 7, 9, 10, 13 })[t]
	local d = ({ 0, 6, 7, 8, 9 })[t]
	local h = if t >= 4 then 8 else 4.5
	local eave = house(b, 0, 0, w, d, h, "washi", "indigo", 2.2, { mat = M.Concrete, door = "indigo", windows = 4 })
	sign(b, 0, math.min(eave - 1.3, 3.8), -d / 2 - 0.2, 3.6, 0.9, "indigo", "washi", b.icon .. " " .. b.label)
	if t >= 3 then
		flag(b, -w / 2 - 1.5, -d / 2 - 1, 7.5, "vermilion")
	end
	if t >= 4 then
		blk(b, 0, 4.4, -d / 2 - 0.1, w - 1, 0.3, 0.3, "darkWood", { decor = true }) -- floor band
		blk(b, w / 2 - 2, 5.4, -d / 2 - 0.12, 2.2, 1.6, 0.15, "glass", { mat = M.Glass, alpha = 0.2 })
		ball(b, w / 2 - 2, 6.2, -d / 2 - 0.2, 0.8, "gold", { decor = true, neon = true }) -- trophy
	end
	if t >= 5 then
		flag(b, w / 2 + 1.5, -d / 2 - 1, 9, "gold")
		goldCrest(b, 0, eave + 1.2, -d / 2 - 0.4)
		blk(b, 0, 0, -d / 2 - 2.2, 6, 0.3, 2.4, "stone", { mat = M.Slate }) -- plaza step
	end
end

R.bunkhouse = function(b, t)
	landmark(b, false, if t < 4 then 3.6 else 5.2, -({ 3, 3.6, 5, 4.2, 4.6 })[t])
	if t == 1 then
		roof(b, 0, 0, 1, 5, 5, 3.4, "washi", { mat = M.Fabric }) -- tent
		for i = 0, 5 do
			local a = i * math.pi / 3
			blk(b, -1 + math.cos(a) * 1.2, 0, -3.5 + math.sin(a) * 1.2, 0.5, 0.4, 0.5, "stone", { decor = true })
		end
		blk(b, -1, 0, -3.5, 0.6, 0.5, 0.6, "vermilion", { neon = true }) -- fire
		return
	end
	local w = ({ 0, 8, 7, 12, 14 })[t]
	local d = ({ 0, 6, 6, 7, 8 })[t]
	local h = if t >= 4 then 7.5 else 4
	house(b, if t == 3 then -3.5 else 0, 0, w, d, h, "wood", "roof", 2, { door = "darkWood", windows = 3 })
	if t == 3 then
		house(b, 5, 1, 6, 5, 3.6, "cedar", "roof", 1.8, { door = "darkWood" })
		blk(b, -1, 0, -6, 0.2, 2.6, 0.2, "darkWood", { decor = true })
		blk(b, 5, 0, -6, 0.2, 2.6, 0.2, "darkWood", { decor = true })
		rot(b, 2, 2.5, -6, 6, 0.06, 0.06, 0, 0, 0, "washi", { decor = true }) -- laundry line
		blk(b, 1, 1.7, -6, 0.9, 0.8, 0.05, "indigo", { decor = true, mat = M.Fabric })
		blk(b, 3, 1.7, -6, 0.9, 0.8, 0.05, "vermilion", { decor = true, mat = M.Fabric })
	end
	if t >= 4 then
		blk(b, 0, 0, -d / 2 - 1.2, w, 0.4, 2.2, "cedar", { mat = M.WoodPlanks }) -- veranda deck
		for _, x in { -w / 2 + 0.3, 0, w / 2 - 0.3 } do
			blk(b, x, 0.4, -d / 2 - 2.1, 0.3, 3.4, 0.3, "darkWood", { decor = true })
		end
		rot(b, 0, 3.9, -d / 2 - 1.2, w + 0.4, 0.25, 2.6, -8, 0, 0, "roof", { mat = M.Slate })
	end
	if t >= 5 then
		blk(b, -6, 0, -7, 4.5, 0.25, 3, "water", { mat = M.Glass, alpha = 0.15 }) -- koi pond
		blk(b, -6.5, 0.25, -7, 0.6, 0.15, 0.3, "vermilion", { decor = true, neon = true })
		blk(b, -5.2, 0.25, -6.5, 0.6, 0.15, 0.3, "gold", { decor = true, neon = true })
		tree(b, 7, -6.5, 1.1)
		lantern(b, -3, -8.5, 2.4, "gold")
		goldCrest(b, 0, h + 2.4, -d / 2 - 0.5)
	end
end

R.genetics_lab = function(b, t)
	if t == 1 then
		roof(b, 0, 0, 1.5, 6, 5, 3.6, "washi", { mat = M.Fabric })
		blk(b, 0, 0, -3, 3, 1.2, 1.4, "white", { solid = true })
		cyl(b, -0.6, 1.2, -3, 0.9, 0.35, "darkSteel", { decor = true, mat = M.Metal }) -- microscope
		ball(b, 0.8, 1.45, -3, 0.5, "glass", { decor = true, mat = M.Glass, alpha = 0.3 })
		return
	end
	local w = ({ 0, 7, 9, 10, 12 })[t]
	local d = ({ 0, 6, 7, 8, 9 })[t]
	local h = if t >= 4 then 8 else 4.5
	local eave = house(b, -1, 0, w, d, h, "white", "indigo", 1.6, { mat = M.Concrete, door = "glass", windows = 4 })
	blk(b, -1, h * 0.85, -d / 2 - 0.1, w, 0.3, 0.15, "green", { decor = true, neon = true }) -- lab stripe
	if t >= 3 then
		blk(b, w / 2 + 2, 0, 1, 4.5, 3.8, 5.5, "glass", { solid = true, mat = M.Glass, alpha = 0.35 }) -- greenhouse
		roof(b, w / 2 + 2, 3.8, 1, 4.9, 5.9, 1.4, "glass", { mat = M.Glass, alpha = 0.35 })
		for i = 0, 2 do
			ball(b, w / 2 + 1 + i * 1, 0.8, 1, 0.9, "leaf", { decor = true, mat = M.Grass })
		end
	end
	if t >= 4 then
		ball(b, -1, eave + 1.4, 0, 4.2, "steel", { mat = M.Metal }) -- dome
	end
	if t >= 5 then
		for i = 0, 7 do -- double helix
			local a = i * math.pi / 4
			ball(b, -w / 2 - 2 + math.cos(a) * 0.9, 0.8 + i * 0.75, -d / 2 - 2 + math.sin(a) * 0.9, 0.6, "gold", { decor = true, neon = true })
			ball(b, -w / 2 - 2 - math.cos(a) * 0.9, 0.8 + i * 0.75, -d / 2 - 2 - math.sin(a) * 0.9, 0.6, "water", { decor = true, neon = true })
		end
		blk(b, -w / 2 - 2, 0, -d / 2 - 2, 1.6, 0.5, 1.6, "stone", { mat = M.Marble })
		goldCrest(b, -1, eave + 3.7, 0)
	end
end

R.research_institute = function(b, t)
	if t == 1 then
		blk(b, 0, 0, 1, 4, 3, 1, "darkWood", { solid = true, mat = M.WoodPlanks }) -- bookshelf
		for i = 0, 3 do
			blk(b, -1.4 + i * 0.9, 0.3 + (i % 2) * 1.3, 0.45, 0.6, 1, 0.1, if i % 2 == 0 then "vermilion" else "indigo", { decor = true })
		end
		rot(b, 0, 3.6, -0.2, 5, 0.2, 3.4, -10, 0, 0, "indigo", { mat = M.Fabric }) -- awning
		blk(b, 0, 0, -1.8, 1.8, 0.9, 1.2, "cedar", { decor = true }) -- reading desk
		return
	end
	local w = ({ 0, 7, 11, 12, 13 })[t]
	local d = ({ 0, 6, 8, 9, 9 })[t]
	local h = ({ 0, 4.2, 5.5, 6.5, 6.5 })[t]
	blk(b, 0, 0, 0, w + 1, 0.6, d + 1, "stone", { mat = M.Marble }) -- plinth
	local eave = house(b, 0, 0, w, d, h, "plaster", "roof", 2.2, { base = 0.6, mat = M.Brick, door = "darkWood", windows = 4 })
	if t >= 3 then
		for i = 0, 3 do -- columns
			cyl(b, -w / 2 + 1 + i * (w - 2) / 3, 0.6, -d / 2 - 0.9, h, 0.7, "washi", { decor = true, mat = M.Marble })
		end
	end
	if t >= 4 then
		cyl(b, w / 2 - 1.5, eave, 1.5, 2, 3.4, "plaster", { mat = M.Brick })
		ball(b, w / 2 - 1.5, eave + 2, 1.5, 3.4, "steel", { mat = M.Metal }) -- observatory
		rot(b, w / 2 - 1.5, eave + 3, 0.6, 0.5, 0.5, 2.4, 40, 0, 0, "darkSteel", { decor = true, mat = M.Metal })
	end
	if t >= 5 then
		for i = 1, 3 do -- pagoda tiers
			local s = 6 - i * 1.4
			blk(b, -2, eave + 1.2 + (i - 1) * 2, 0, s * 0.7, 1.4, s * 0.7, "roofRed")
			rot(b, -2, eave + 2.75 + (i - 1) * 2, 0, s + 1, 0.35, s + 1, 0, 45, 0, "roof", { mat = M.Slate })
		end
		cyl(b, -2, eave + 7.3, 0, 1.6, 0.3, "gold", { neon = true })
	end
end

R.farm_shop = function(b, t)
	if t == 1 then
		blk(b, 0, 0, 0, 4.5, 1.4, 1.6, "cedar", { solid = true, mat = M.WoodPlanks }) -- counter
		for i = 0, 3 do
			blk(b, -1.6 + i * 1.1, 1.4, 0, 0.8, 0.35, 0.8, if i % 2 == 0 then "roofRed" else "washi", { decor = true })
		end
		for _, x in { -2.2, 2.2 } do
			blk(b, x, 0, 0.8, 0.2, 3.4, 0.2, "darkWood")
		end
		for i = 0, 3 do -- striped awning
			rot(b, -1.7 + i * 1.15, 3.3, 0, 1.15, 0.15, 2.4, -12, 0, 0, if i % 2 == 0 then "vermilion" else "washi", { mat = M.Fabric })
		end
		return
	end
	local w = ({ 0, 8, 10, 13, 16 })[t]
	local d = ({ 0, 6, 7, 8, 9 })[t]
	local h = ({ 0, 4, 4.5, 5.5, 6.5 })[t]
	local eave = house(b, 0, 2, w, d, h, if t >= 4 then "darkWood" else "plaster", "roof", 2.2, { door = "darkWood", windows = 4 })
	for i = 0, math.min(6, t + 2) do -- awning
		rot(b, -w / 2 + 0.6 + i * ((w - 1.2) / math.min(6, t + 2)), h - 0.6, 2 - d / 2 - 1, 1.1, 0.15, 2.2, -14, 0, 0, if i % 2 == 0 then "vermilion" else "washi", { decor = true, mat = M.Fabric })
	end
	sign(b, 0, eave - 0.2, 2 - d / 2 - 0.15, 4.6, 1, "darkWood", "gold", b.icon .. " " .. b.label)
	if t >= 3 then
		for _, x in { -4, 0.5 } do -- terrace tables
			cyl(b, x, 0, -6.5, 1, 1.4, "washi", { decor = true })
			blk(b, x, 0, -6.5, 0.15, 2.8, 0.15, "darkWood", { decor = true })
			cyl(b, x, 2.8, -6.5, 0.2, 2.6, "vermilion", { decor = true, mat = M.Fabric })
		end
	end
	if t >= 4 then
		for i = 0, 3 do
			lantern(b, -w / 2 + 1 + i * (w - 2) / 3, 2 - d / 2 - 2.4, 2.4, "vermilion")
		end
	end
	if t >= 5 then
		for i = 1, 2 do
			rot(b, w / 2 - 2, eave + 1 + i * 1.6, 2, 4 - i, 0.35, 4 - i, 0, 45, 0, "roofRed", { mat = M.Slate })
		end
		sign(b, w / 2 - 2, eave + 4.5, 0.6, 2.2, 1.8, "vermilion", "gold", "🥩")
		lantern(b, -w / 2 - 1, 2 - d / 2 - 2.4, 3, "gold")
		goldCrest(b, 0, eave + 2.2, 2 - d / 2 - 0.5)
	end
end

R.ranch_house = function(b, t)
	local w = ({ 5, 8, 9, 11, 13 })[t]
	local d = ({ 4.5, 6, 7, 8, 9 })[t]
	local h = ({ 3.2, 4, 4.5, 7, 7.5 })[t]
	local eave = house(b, 0, 1, w, d, h, if t >= 4 then "washi" else "wood", if t >= 3 then "roof" else "darkWood", if t >= 4 then 3.4 else 2.2, { mat = if t >= 4 then M.Concrete else M.WoodPlanks, door = "darkWood", windows = if t >= 2 then 4 else 0 })
	blk(b, 0, 0, 1 - d / 2 - 0.9, 1.6, 0.3, 1, "stone", { decor = true, mat = M.Slate }) -- step stone
	if t >= 2 then
		blk(b, 0, 0, 1 - d / 2 - 1.1, w * 0.7, 0.4, 1.6, "cedar", { mat = M.WoodPlanks }) -- porch
		rot(b, 0, 3.4, 1 - d / 2 - 1.1, w * 0.75, 0.2, 2, -10, 0, 0, "roof", { mat = M.Slate })
	end
	if t >= 3 then
		for i = 0, 2 do
			ball(b, -w / 2 - 1.2, 0.6, -2 + i * 1.6, 1.2, "leaf", { decor = true, mat = M.Grass }) -- garden
		end
		blk(b, w / 2 + 1.4, 0, -2, 1, 1.4, 1, "darkWood", { decor = true }) -- rain barrel
	end
	if t >= 4 then
		blk(b, 0, 3.6, 1 - d / 2 - 0.15, w, 0.3, 0.3, "darkWood", { decor = true }) -- engawa beam
		blk(b, 0, eave + 2.8, 1, 0.6, 2, 0.6, "darkStone", { decor = true, mat = M.Brick }) -- chimney
	end
	if t >= 5 then
		tree(b, -w / 2 - 2, -5, 1.3)
		tree(b, w / 2 + 2, -5, 1.3)
		goldCrest(b, 0, eave + 1.6, 1 - d / 2 - 0.4) -- family crest
		blk(b, 4.5, 0, -7, 3.6, 0.25, 2.4, "water", { mat = M.Glass, alpha = 0.15 })
		lantern(b, 2, -7.5, 2.2, "gold")
	end
end

R.generic = function(b, t)
	if t == 1 then
		blk(b, 0, 0, 0, 3.6, 1.2, 1.8, "cedar", { solid = true })
		rot(b, 0, 3.2, 0, 5, 0.12, 3.6, -8, 0, 0, "indigo", { mat = M.Fabric })
		for _, x in { -2.2, 2.2 } do
			blk(b, x, 0, 1.2, 0.2, 3.2, 0.2, "darkWood", { decor = true })
		end
		return
	end
	local w = ({ 0, 6, 9, 12, 14 })[t]
	local d = ({ 0, 5, 7, 8, 9 })[t]
	local eave = house(b, 0, 0, w, d, 3.5 + t, "wood", "roof", 2, { door = "darkWood", windows = 3 })
	sign(b, 0, eave - 1.2, -d / 2 - 0.2, 3.8, 0.9, "darkWood", "washi", b.icon .. " " .. b.label)
	if t >= 4 then
		blk(b, w / 2 - 1.5, eave, 1, 0.9, 3.5, 0.9, "darkStone", { mat = M.Brick })
	end
	if t >= 5 then
		blk(b, -w / 2 + 1.5, 0, 1, 2.6, eave + 5, 2.6, "plaster", { solid = true })
		roof(b, -w / 2 + 1.5, eave + 5, 1, 3.4, 3.4, 1.6, "roofRed")
		flag(b, -w / 2 - 1, -d / 2 - 1, 7, "gold")
		goldCrest(b, 0, eave + 1, -d / 2 - 0.3)
	end
end

------------------------------------------------------------------------------------------------ public
BuildingKit.RECIPES = R

-- Recipe used for a facility id (unknown ids get the generic hall)
function BuildingKit.archetypeOf(facilityId: string): string
	if R[facilityId] then
		return facilityId
	end
	return "generic"
end

-- Height (studs, unscaled authoring units) of the tallest part of a built model, stored as attribute "Height"
function BuildingKit.heightOf(model: Model): number
	local h = model:GetAttribute("Height")
	return if type(h) == "number" then h else 8
end

local function newModel(name: string): Model
	local m = Instance.new("Model")
	m.Name = name
	return m
end

-- Empty-lot sign for an unbuilt local facility (5 parts)
local function emptyLot(b: Builder)
	blk(b, -3, 0, -3, 0.3, 1.2, 0.3, "cedar")
	blk(b, 3, 0, -3, 0.3, 1.2, 0.3, "cedar")
	rot(b, 0, 1.0, -3, 6, 0.1, 0.1, 0, 0, 0, "vermilion")
	blk(b, 0, 0, 0, 0.35, 2.6, 0.35, "wood")
	local board = blk(b, 0, 2.2, -0.25, 3.6, 1.4, 0.2, "washi")
	if board and b.detail >= 1 then
		local gui = Instance.new("SurfaceGui")
		gui.Face = Enum.NormalId.Front
		gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		gui.PixelsPerStud = 40
		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.Size = UDim2.fromScale(1, 1)
		label.Font = Enum.Font.GothamBold
		label.TextScaled = true
		label.TextColor3 = WorldCore.color("sumi")
		label.Text = WorldCore.safeText("🔨 " .. b.label, 28)
		label.Parent = gui
		gui.Parent = board
	end
end

-- Build a facility model at tier 0..5 on a pad. Tier 0 builds the empty-lot sign.
function BuildingKit.build(facilityId: string, tier: number, padCF: CFrame, padSize: Vector2, opts: BuildOpts?): Model
	local o = opts or {}
	local detail = o.detail or 1
	local t = math.clamp(math.floor(tier), 0, 5)
	local k = math.clamp(math.min(padSize.X, padSize.Y) / 20, 0.6, 1.6)
	local capBase = if t >= 1 then WorldTuning.BUILDING_PARTS_MAX[t] else 6
	if t > 0 and (facilityId == "cold_storage" or facilityId == "bunkhouse") then capBase += 22 end
	local model = newModel(facilityId)
	local b: Builder = {
		model = model,
		base = padCF,
		k = k,
		detail = detail,
		count = 0,
		cap = if detail >= 1 then capBase else math.ceil(capBase / 2),
		solids = 0,
		top = 0,
		label = o.label or facilityId,
		icon = o.icon or "🏠",
	}
	if t == 0 then
		emptyLot(b)
	else
		local recipe = R[BuildingKit.archetypeOf(facilityId)]
		local ok, err = pcall(recipe, b, t)
		if not ok then
			warn("[World] building recipe failed for " .. facilityId .. ": " .. tostring(err))
		end
	end
	-- The same emblems mark destinations and their matching menu actions.
	local pin = SIGN_PINS[facilityId]
	if pin and t > 0 and b.detail >= 1 then
		b.cap += 3
		local y = 3.7 + t*0.44
		blk(b,-7.6,0,-8.3,0.26,y+1.6,0.26,"darkWood",{decor=true})
		blk(b,-7.6,y+1.48,-8.3,2.95,0.21,0.7,"cedar",{decor=true})
		local board = blk(b,-7.6,y-1.15,-8.3,2.62,2.62,0.32,"washi",{decor=true})
		if board then
			board.Color = Pins.color(pin):Lerp(Color3.fromRGB(255,250,210),0.44)
			local signFace = Instance.new("SurfaceGui")
			signFace.Face = Enum.NormalId.Front
			signFace.CanvasSize = Vector2.new(160,160)
			signFace.LightInfluence = 0.1
			signFace.MaxDistance = 120
			local badge = Instance.new("Frame")
			badge.Size = UDim2.fromScale(1,1)
			badge.BackgroundTransparency = 1
			badge.Parent = signFace
			Pins.draw(badge,pin)
			signFace.Parent = board
		end
	end
	local height = math.max(3, b.top)
	local hitbox = WorldCore.part(
		Vector3.new(padSize.X, height * k, padSize.Y),
		padCF * CFrame.new(0, height * k / 2, 0),
		Color3.new(0, 0, 0),
		{ name = "Hitbox", transparency = 1, query = o.own == true }
	)
	hitbox.Parent = model
	model.PrimaryPart = hitbox
	model:SetAttribute("FacilityId", facilityId)
	model:SetAttribute("Tier", t)
	model:SetAttribute("Archetype", BuildingKit.archetypeOf(facilityId))
	model:SetAttribute("Own", o.own == true)
	model:SetAttribute("Height", height * k)
	return model
end

function BuildingKit.init(app: any)
	WorldCore.init(app)
end

return BuildingKit
