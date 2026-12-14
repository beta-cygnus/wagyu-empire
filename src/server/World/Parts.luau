--!strict
-- Parts (G13a): the part factory every world builder uses.
--
-- Physics policy (keeps the static world cheap):
--   "solid"  : walls, posts, platforms people should bump into. CanCollide, CanQuery. Shadow on (default).
--   "ground" : walkable surfaces (base, plot slabs, paths, pads). CanCollide, CanQuery. Never casts shadows.
--   "deco"   : trims, leaves, lanterns, signs' faces. No collision, no query. Shadow off unless asked.
--   "anchor" : invisible markers. No collision, no query, no shadow, fully transparent.
-- Every part is Anchored, CanTouch = false, smooth surfaces; Parent is set last.

local CollectionService = game:GetService("CollectionService")

export type Kind = "solid" | "ground" | "deco" | "anchor"
export type Spec = {
	name: string?,
	size: Vector3,
	cf: CFrame,
	color: Color3?,
	material: Enum.Material?,
	kind: Kind?,
	shadow: boolean?,
	transparency: number?,
	reflectance: number?,
}

local Parts = {}

Parts.count = 0 -- parts created by this module (the static world budget counter)
Parts.nightLights = {} :: { PointLight } -- enabled at night by Atmosphere
Parts.nightGlows = {} :: { BasePart } -- switched to Neon at night by Atmosphere

-- Palette (GAME_FRAME section 11 plus world materials)
Parts.C = {
	washi = Color3.fromHex("F5EEDC"),
	sumi = Color3.fromHex("1F1B18"),
	vermilion = Color3.fromHex("C8372D"),
	gold = Color3.fromHex("D4A537"),
	indigo = Color3.fromHex("2B4162"),
	pasture = Color3.fromHex("6A994E"),
	grass = Color3.fromHex("7AA25A"),
	grassDark = Color3.fromHex("5F8C45"),
	grassLight = Color3.fromHex("8DB46A"),
	hedge = Color3.fromHex("4E7A3A"),
	woodLight = Color3.fromHex("B08A5A"),
	wood = Color3.fromHex("8A6440"),
	woodDark = Color3.fromHex("5E4129"),
	plaster = Color3.fromHex("EFE7D6"),
	roof = Color3.fromHex("3F4A5A"),
	roofDark = Color3.fromHex("2F3845"),
	stone = Color3.fromHex("BDB6A6"),
	stoneDark = Color3.fromHex("8E877A"),
	path = Color3.fromHex("C9B184"),
	cobble = Color3.fromHex("B7AC97"),
	pad = Color3.fromHex("A89F8A"),
	sakura = Color3.fromHex("F2B5C4"),
	sakuraLight = Color3.fromHex("F8D3DC"),
	pine = Color3.fromHex("2F5E3C"),
	pineLight = Color3.fromHex("3F7349"),
	trunk = Color3.fromHex("5A3F2B"),
	water = Color3.fromHex("5FA8C8"),
	rock = Color3.fromHex("8F8C85"),
	snow = Color3.fromHex("F4F4F2"),
	mountain = Color3.fromHex("6F8A78"),
	paper = Color3.fromHex("FFF1D6"),
	hay = Color3.fromHex("D9B860"),
}

local function apply(p: BasePart, spec: Spec)
	local kind: Kind = spec.kind or "deco"
	p.Name = spec.name or "Part"
	p.Anchored = true
	p.Size = spec.size
	p.CFrame = spec.cf
	p.Color = spec.color or Parts.C.stone
	p.Material = spec.material or Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanTouch = false
	if kind == "solid" then
		p.CanCollide = true
		p.CanQuery = true
		p.CastShadow = if spec.shadow == nil then true else spec.shadow
	elseif kind == "ground" then
		p.CanCollide = true
		p.CanQuery = true
		p.CastShadow = false
	elseif kind == "anchor" then
		p.CanCollide = false
		p.CanQuery = false
		p.CastShadow = false
		p.Transparency = 1
	else
		p.CanCollide = false
		p.CanQuery = false
		p.CastShadow = spec.shadow == true
	end
	if spec.transparency ~= nil and kind ~= "anchor" then
		p.Transparency = spec.transparency
	end
	if spec.reflectance ~= nil then
		p.Reflectance = spec.reflectance
	end
	Parts.count += 1
end

function Parts.block(parent: Instance, spec: Spec): Part
	local p = Instance.new("Part")
	apply(p, spec)
	p.Parent = parent
	return p
end

-- WedgePart: slope rises from the -Z (front, low) edge to the +Z (back, high) edge, along +Y.
function Parts.wedge(parent: Instance, spec: Spec): WedgePart
	local p = Instance.new("WedgePart")
	apply(p, spec)
	p.Parent = parent
	return p
end

-- Cylinder part: the round axis is the part's local X. Use Parts.upright(cf) for a vertical cylinder.
function Parts.cylinder(parent: Instance, spec: Spec): Part
	local p = Instance.new("Part")
	p.Shape = Enum.PartType.Cylinder
	apply(p, spec)
	p.Parent = parent
	return p
end

function Parts.ball(parent: Instance, spec: Spec): Part
	local p = Instance.new("Part")
	p.Shape = Enum.PartType.Ball
	apply(p, spec)
	p.Parent = parent
	return p
end

-- Rotates a CFrame so a cylinder's X axis points up.
function Parts.upright(cf: CFrame): CFrame
	return cf * CFrame.Angles(0, 0, math.rad(90))
end

-- Vertical cylinder of given height and diameter centred at cf.
function Parts.disc(parent: Instance, name: string, cf: CFrame, height: number, diameter: number, color: Color3,
	material: Enum.Material?, kind: Kind?): Part
	return Parts.cylinder(parent, {
		name = name,
		size = Vector3.new(height, diameter, diameter),
		cf = Parts.upright(cf),
		color = color,
		material = material,
		kind = kind,
	})
end

function Parts.model(parent: Instance?, name: string): Model
	local m = Instance.new("Model")
	m.Name = name
	if parent then
		m.Parent = parent
	end
	return m
end

function Parts.folder(parent: Instance?, name: string): Folder
	local f = Instance.new("Folder")
	f.Name = name
	if parent then
		f.Parent = parent
	end
	return f
end

-- A PointLight that Atmosphere switches on at dusk.
function Parts.lamp(part: BasePart, range: number, brightness: number, color: Color3?): PointLight
	local light = Instance.new("PointLight")
	light.Range = range
	light.Brightness = brightness
	light.Color = color or Color3.fromRGB(255, 196, 120)
	light.Shadows = false
	light.Enabled = false
	light.Parent = part
	table.insert(Parts.nightLights, light)
	return light
end

-- A part that glows (Neon) at night and is plain SmoothPlastic by day.
function Parts.glow(part: BasePart)
	table.insert(Parts.nightGlows, part)
end

-- Marks a part as a world interactable (G13b convention: tag "WorldInteract" + attributes).
function Parts.interact(part: BasePart, openScreen: string, promptText: string?, promptObject: string?,
	ownerOnly: boolean?)
	part:SetAttribute("OpenScreen", openScreen)
	if promptText then
		part:SetAttribute("PromptText", promptText)
	end
	if promptObject then
		part:SetAttribute("PromptObject", promptObject)
	end
	if ownerOnly ~= nil then
		part:SetAttribute("OwnerOnly", ownerOnly)
	end
	part.CanQuery = true
	CollectionService:AddTag(part, "WorldInteract")
end

export type TextStyle = {
	titleSize: number?, -- fraction of the surface height used by the title (default 0.55)
	titleColor: Color3?,
	subColor: Color3?,
	background: Color3?,
	backgroundTransparency: number?,
	font: Enum.Font?,
	pixelsPerStud: number?,
}

-- Writes a title (and optional subtitle) on one face of a part. Returns the SurfaceGui with children
-- "Title" and "Subtitle" (TextLabels) so callers can change the text later.
function Parts.surfaceText(part: BasePart, face: Enum.NormalId, title: string, subtitle: string?,
	style: TextStyle?): SurfaceGui
	local s: TextStyle = style or {}
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Text" .. face.Name
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = s.pixelsPerStud or 40
	gui.LightInfluence = 0.4
	gui.MaxDistance = 260
	gui.ResetOnSpawn = false

	local bg = Instance.new("Frame")
	bg.Name = "Background"
	bg.Size = UDim2.fromScale(1, 1)
	bg.BorderSizePixel = 0
	bg.BackgroundColor3 = s.background or Parts.C.washi
	bg.BackgroundTransparency = if s.backgroundTransparency ~= nil then s.backgroundTransparency else 1
	bg.Parent = gui

	local titleH = s.titleSize or (if subtitle then 0.58 else 0.86)
	local titleLabel = Instance.new("TextLabel")
	titleLabel.Name = "Title"
	titleLabel.BackgroundTransparency = 1
	titleLabel.AnchorPoint = Vector2.new(0.5, 0)
	titleLabel.Position = UDim2.fromScale(0.5, if subtitle then 0.06 else 0.07)
	titleLabel.Size = UDim2.fromScale(0.92, titleH)
	titleLabel.Font = s.font or Enum.Font.GothamBold
	titleLabel.TextScaled = true
	titleLabel.TextColor3 = s.titleColor or Parts.C.sumi
	titleLabel.Text = title
	titleLabel.Parent = bg

	local sub = Instance.new("TextLabel")
	sub.Name = "Subtitle"
	sub.BackgroundTransparency = 1
	sub.AnchorPoint = Vector2.new(0.5, 0)
	sub.Position = UDim2.fromScale(0.5, 0.06 + titleH + 0.03)
	sub.Size = UDim2.fromScale(0.86, math.max(0.1, 0.94 - (0.06 + titleH + 0.03)))
	sub.Font = Enum.Font.Gotham
	sub.TextScaled = true
	sub.TextColor3 = s.subColor or s.titleColor or Parts.C.sumi
	sub.Text = subtitle or ""
	sub.Visible = subtitle ~= nil
	sub.Parent = bg

	gui.Parent = part
	return gui
end

-- Updates both text faces created by surfaceText on a part (any face).
function Parts.setText(part: BasePart, title: string?, subtitle: string?)
	for _, child in part:GetChildren() do
		if child:IsA("SurfaceGui") then
			local bg = child:FindFirstChild("Background")
			if bg then
				local t = bg:FindFirstChild("Title")
				local s = bg:FindFirstChild("Subtitle")
				if title and t and t:IsA("TextLabel") then
					t.Text = title
				end
				if subtitle ~= nil and s and s:IsA("TextLabel") then
					s.Text = subtitle
					s.Visible = subtitle ~= ""
				end
			end
		end
	end
end

-- A straight beam between two points (used for paths, rails, ropes). Width along X, thickness along Y.
function Parts.between(parent: Instance, name: string, a: Vector3, b: Vector3, width: number, thickness: number,
	color: Color3, material: Enum.Material?, kind: Kind?): Part
	local mid = (a + b) / 2
	local len = (b - a).Magnitude
	local cf = CFrame.lookAt(mid, b)
	return Parts.block(parent, {
		name = name,
		size = Vector3.new(width, thickness, len),
		cf = cf,
		color = color,
		material = material,
		kind = kind,
	})
end

return Parts
