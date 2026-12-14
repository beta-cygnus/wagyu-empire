--!strict
-- CowModels (G13b): charming low-part blocky cows built from code, pooled.
--   Look comes from Config.Breeds[].look (G2: coat / accent hex, pattern, horns), size from the growth fraction,
--   gold neon horns + shimmer for 5 stars, a sparkle while "finished".
--   Model faces -Z; its origin is on the ground under the body centre. Parts are grouped (body, head, 4 legs,
--   tail) so CowAnimator can articulate them with CFrames only.
-- Parts at detail 1: up to 18 visual + hitbox. Performance mode (detail 0.5): 8 visual + hitbox.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Cattle = require(Shared:WaitForChild("Core"):WaitForChild("Lib"):WaitForChild("Cattle"))
local WorldCore = require(script.Parent.WorldCore)
local WorldTuning = require(script.Parent.WorldTuning)
local WorldMath = require(script.Parent.WorldMath)

export type CowLook = {
	breedId: string,
	scale: number?, -- 0.40..1.15 (1 = finished adult of average frame). Default 1
	stars: number?, -- 1..5. Default 1
	finished: boolean?, -- finished sparkle
	sex: string?, -- "F" | "M" (bull: neck hump, longer horns)
	seed: number?, -- marking placement
	mood: string?, -- "content" | "stressed" | "sick" (animation only)
	coat: string?, -- hex override when the breed is unknown (from a plot Summary)
}

export type BreedLook = {
	coat: Color3,
	shade: Color3,
	accent: Color3,
	muzzle: Color3,
	pattern: string, -- solid | belt | patch | blaze | socks | brindle
	horns: string, -- none | nub | short | long
}

export type CowHandle = {
	model: Model,
	hitbox: BasePart,
	parts: { BasePart }, -- visual parts (hitbox excluded)
	group: { number }, -- group per part (CowModels.G_*)
	offs: { CFrame }, -- part CFrame relative to its group pivot
	rest: { CFrame }, -- part CFrame relative to the root at rest
	pivots: { CFrame }, -- group pivots relative to the root
	hitOffset: CFrame,
	look: CowLook,
	scale: number,
	detail: number,
	key: string, -- structure key (detail, pattern, horns, sex)
	shimmer: ParticleEmitter?,
	sparkle: ParticleEmitter?,
}

local CowModels = {}
CowModels.order = 11

CowModels.G_BODY = 1
CowModels.G_HEAD = 2
CowModels.G_FL = 3
CowModels.G_FR = 4
CowModels.G_BL = 5
CowModels.G_BR = 6
CowModels.G_TAIL = 7

local PIVOTS_1: { Vector3 } = {
	Vector3.new(0, 0, 0),
	Vector3.new(0, 3.2, -2.2),
	Vector3.new(-0.8, 1.5, -1.55),
	Vector3.new(0.8, 1.5, -1.55),
	Vector3.new(-0.8, 1.5, 1.55),
	Vector3.new(0.8, 1.5, 1.55),
	Vector3.new(0, 3.3, 2.3),
}

local BLACK = Color3.new(0, 0, 0)
local lookCache: { [string]: BreedLook } = {}
local pool: { [number]: { CowHandle } } = { [1] = {}, [0.5] = {} }

local function luminance(c: Color3): number
	return 0.299 * c.R + 0.587 * c.G + 0.114 * c.B
end

local function fromLookTable(t: any): BreedLook?
	if type(t) ~= "table" then
		return nil
	end
	local coat = WorldCore.tryColor(t.coat)
	if coat == nil then
		return nil
	end
	local accent = WorldCore.tryColor(t.accent) or coat:Lerp(Color3.new(1, 1, 1), 0.5)
	local pattern = if type(t.pattern) == "string" then t.pattern else "solid"
	local horns = if type(t.horns) == "string" then t.horns else "short"
	local muzzle = if luminance(coat) < 0.45
		then coat:Lerp(Color3.fromRGB(120, 104, 98), 0.55)
		else coat:Lerp(Color3.fromRGB(226, 160, 150), 0.6)
	return {
		coat = coat,
		shade = coat:Lerp(BLACK, 0.28),
		accent = accent,
		muzzle = muzzle,
		pattern = pattern,
		horns = horns,
	}
end

-- Resolved colours / pattern of a breed id (Config.Breeds look -> hashed fallback). coatHex overrides the coat.
function CowModels.lookOf(breedId: string, coatHex: string?): BreedLook
	local cacheKey = breedId .. "|" .. (coatHex or "")
	local cached = lookCache[cacheKey]
	if cached then
		return cached
	end
	local config = WorldCore.config()
	local entry = nil
	if config and config.Breeds and type(config.Breeds.byId) == "table" then
		entry = config.Breeds.byId[breedId]
	end
	local look = fromLookTable(if type(entry) == "table" then entry.look else nil)
	if look == nil then
		local fb = WorldTuning.FALLBACK_LOOKS[WorldMath.hash(breedId) % #WorldTuning.FALLBACK_LOOKS + 1]
		local t = table.clone(fb)
		if type(entry) == "table" and type(entry.horns) == "string" then
			t.horns = entry.horns
		end
		if coatHex then
			t.coat = coatHex
		end
		look = fromLookTable(t)
	end
	local result = look :: BreedLook
	lookCache[cacheKey] = result
	return result
end

local function hornColor(stars: number): (Color3, boolean)
	if stars >= 5 then
		return WorldCore.color("gold"), true
	elseif stars >= 4 then
		return WorldCore.color("paleGold"), false
	end
	return WorldCore.color("ivory"), false
end

type Spec = { name: string, group: number, size: Vector3, off: CFrame, color: Color3, neon: boolean? }

-- Part list of a look at scale 1 (offsets relative to group pivots). Deterministic for (look, detail).
local function specsOf(look: CowLook, detail: number, silhouette: boolean?): ({ Spec }, string)
	local b = CowModels.lookOf(look.breedId, look.coat)
	local stars = math.clamp(math.floor(look.stars or 1), 1, 5)
	local male = look.sex == "M"
	local full = detail >= 1
	local seed = look.seed or WorldMath.hash(look.breedId)
	local horn, hornNeon = hornColor(stars)
	local specs: { Spec } = {}
	local function add(name: string, group: number, size: Vector3, off: CFrame, color: Color3, neon: boolean?)
		table.insert(specs, { name = name, group = group, size = size, off = off, color = color, neon = neon })
	end
	local legColor = if b.pattern == "socks" then b.accent else b.shade
	add("Body", 1, Vector3.new(2.6, 2.4, 4.6), CFrame.new(0, 2.5, 0), b.coat)
	add("Head", 2, Vector3.new(1.8, 1.8, 1.8), CFrame.new(0, 0.1, -0.8), b.coat)
	add("Muzzle", 2, Vector3.new(1.3, 0.9, 0.6), CFrame.new(0, -0.35, -2.0), b.muzzle)
	add("LegFL", 3, Vector3.new(0.7, 1.5, 0.7), CFrame.new(0, -0.75, 0), legColor)
	add("LegFR", 4, Vector3.new(0.7, 1.5, 0.7), CFrame.new(0, -0.75, 0), legColor)
	add("LegBL", 5, Vector3.new(0.7, 1.5, 0.7), CFrame.new(0, -0.75, 0), legColor)
	add("LegBR", 6, Vector3.new(0.7, 1.5, 0.7), CFrame.new(0, -0.75, 0), legColor)
	local hornLen = if b.horns == "long" then 1.4 elseif b.horns == "short" then 0.9 elseif b.horns == "nub" then 0.45 else 0
	if male then
		hornLen *= 1.2
	end
	if hornLen > 0 then
		if full then
			local w = if b.horns == "nub" then 0.3 else 0.25
			local a = math.rad(35)
			local dx = math.sin(a) * hornLen / 2
			local dy = math.cos(a) * hornLen / 2
			add("HornL", 2, Vector3.new(w, hornLen, w), CFrame.new(-0.6 - dx, 1.0 + dy, -0.6) * CFrame.Angles(0, 0, a), horn, hornNeon)
			add("HornR", 2, Vector3.new(w, hornLen, w), CFrame.new(0.6 + dx, 1.0 + dy, -0.6) * CFrame.Angles(0, 0, -a), horn, hornNeon)
		else
			add("Horns", 2, Vector3.new(1.2 + hornLen, 0.25, 0.25), CFrame.new(0, 1.05, -0.6), horn, hornNeon)
		end
	end
	if full then
		local sumi = WorldCore.color("sumi")
		add("EyeL", 2, Vector3.new(0.28, 0.32, 0.1), CFrame.new(-0.5, 0.35, -1.73), sumi)
		add("EyeR", 2, Vector3.new(0.28, 0.32, 0.1), CFrame.new(0.5, 0.35, -1.73), sumi)
		add("EarL", 2, Vector3.new(0.7, 0.4, 0.2), CFrame.new(-1.2, 0.45, -0.7) * CFrame.Angles(0, 0, math.rad(15)), b.coat)
		add("EarR", 2, Vector3.new(0.7, 0.4, 0.2), CFrame.new(1.2, 0.45, -0.7) * CFrame.Angles(0, 0, math.rad(-15)), b.coat)
		add("Tail", 7, Vector3.new(0.2, 1.7, 0.2), CFrame.new(0, -0.85, 0.1), b.shade)
		add("Tuft", 7, Vector3.new(0.4, 0.4, 0.4), CFrame.new(0, -1.75, 0.1), if b.pattern == "solid" then sumi else b.accent)
		if male then
			add("Hump", 1, Vector3.new(1.6, 0.6, 1.4), CFrame.new(0, 3.85, -1.2), b.coat)
		end
		if b.pattern == "belt" then
			add("Mark1", 1, Vector3.new(2.7, 2.5, 1.1), CFrame.new(0, 2.5, 0.2), b.accent)
		elseif b.pattern == "patch" then
			local z1 = -1.3 + (seed % 5) * 0.2
			local z2 = 0.8 + ((seed // 5) % 5) * 0.15
			add("Mark1", 1, Vector3.new(2.66, 1.0, 1.3), CFrame.new(0, 2.95, z1), b.accent)
			add("Mark2", 1, Vector3.new(2.66, 0.9, 1.1), CFrame.new(0, 2.15, z2), b.accent)
		elseif b.pattern == "blaze" then
			add("Mark1", 2, Vector3.new(0.45, 1.3, 0.1), CFrame.new(0, 0.25, -1.74), b.accent)
		elseif b.pattern == "brindle" then
			add("Mark1", 1, Vector3.new(2.66, 2.3, 0.3), CFrame.new(0, 2.5, -0.9), b.accent)
			add("Mark2", 1, Vector3.new(2.66, 2.3, 0.3), CFrame.new(0, 2.5, 0.8), b.accent)
		end
	end
	if silhouette then
		local sumi = WorldCore.color("sumi")
		for _, s in specs do
			s.color = sumi
			s.neon = false
		end
	end
	local key = string.format("%s|%s|%s|%s|%s", tostring(detail), b.pattern, b.horns, if male then "M" else "F", if silhouette then "S" else "")
	return specs, key
end

local function clampScale(s: number?): number
	local v = if type(s) == "number" and s == s then s else 1
	return math.clamp(v, WorldTuning.COW_SCALE_MIN, WorldTuning.COW_SCALE_MAX)
end

local function scaled(cf: CFrame, s: number): CFrame
	return CFrame.new(cf.Position * s) * cf.Rotation
end

local function makeEmitters(h: CowHandle)
	local stars = h.look.stars or 1
	local wantShimmer = stars >= 5 and h.detail >= 1
	if wantShimmer and h.shimmer == nil then
		local e = Instance.new("ParticleEmitter")
		e.Name = "Shimmer"
		e.Color = ColorSequence.new(WorldCore.color("gold"), WorldCore.color("paleGold"))
		e.LightEmission = 0.7
		e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 0) })
		e.Transparency = NumberSequence.new(0.15, 1)
		e.Lifetime = NumberRange.new(0.8, 1.4)
		e.Rate = 4
		e.Speed = NumberRange.new(0.3, 0.8)
		e.SpreadAngle = Vector2.new(180, 180)
		e.Parent = h.hitbox
		h.shimmer = e
	elseif not wantShimmer and h.shimmer ~= nil then
		local old = h.shimmer :: ParticleEmitter
		old:Destroy()
		h.shimmer = nil
	end
	if h.look.finished and h.sparkle == nil then
		local e = Instance.new("ParticleEmitter")
		e.Name = "Sparkle"
		e.Color = ColorSequence.new(WorldCore.color("washi"), WorldCore.color("gold"))
		e.LightEmission = 0.8
		e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.4), NumberSequenceKeypoint.new(1, 0) })
		e.Transparency = NumberSequence.new(0.1, 1)
		e.Lifetime = NumberRange.new(0.8, 1.2)
		e.Rate = if h.detail >= 1 then 1.6 else 0.8
		e.Speed = NumberRange.new(1, 2)
		e.EmissionDirection = Enum.NormalId.Top
		e.SpreadAngle = Vector2.new(35, 35)
		e.Parent = h.hitbox
		h.sparkle = e
	elseif not h.look.finished and h.sparkle ~= nil then
		local old = h.sparkle :: ParticleEmitter
		old:Destroy()
		h.sparkle = nil
	end
end

local function newHandle(): CowHandle
	local model = Instance.new("Model")
	model.Name = "Cow"
	local hitbox = WorldCore.part(Vector3.new(3, 4.4, 6.6), CFrame.new(), BLACK, { name = "Hitbox", transparency = 1 })
	hitbox.Parent = model
	model.PrimaryPart = hitbox
	return {
		model = model,
		hitbox = hitbox,
		parts = {},
		group = {},
		offs = {},
		rest = {},
		pivots = {},
		hitOffset = CFrame.new(0, 2.2, -0.4),
		look = { breedId = "" },
		scale = 1,
		detail = 1,
		key = "",
		shimmer = nil,
		sparkle = nil,
	}
end

-- Re-skin a handle in place (reuses parts when the structure is unchanged).
function CowModels.apply(h: CowHandle, look: CowLook, detail: number?, silhouette: boolean?)
	local d = detail or h.detail
	local s = clampScale(look.scale)
	local specs, key = specsOf(look, d, silhouette)
	if key ~= h.key or #specs ~= #h.parts then
		for _, p in h.parts do
			p:Destroy()
		end
		table.clear(h.parts)
		for _, sp in specs do
			local p = WorldCore.part(sp.size * s, CFrame.new(), sp.color, {
				name = sp.name,
				material = if sp.neon then Enum.Material.Neon else Enum.Material.SmoothPlastic,
				shadow = sp.name == "Body" and d >= 1,
			})
			p.Parent = h.model
			table.insert(h.parts, p)
		end
		h.key = key
	else
		for i, sp in specs do
			local p = h.parts[i]
			if h.scale ~= s then
				p.Size = sp.size * s
			end
			p.Color = sp.color
			p.Material = if sp.neon then Enum.Material.Neon else Enum.Material.SmoothPlastic
		end
	end
	table.clear(h.group)
	table.clear(h.offs)
	table.clear(h.rest)
	table.clear(h.pivots)
	for g, v in PIVOTS_1 do
		h.pivots[g] = CFrame.new(v * s)
	end
	for i, sp in specs do
		h.group[i] = sp.group
		local off = scaled(sp.off, s)
		h.offs[i] = off
		h.rest[i] = h.pivots[sp.group] * off
	end
	h.hitbox.Size = Vector3.new(3, 4.4, 6.6) * s
	h.hitOffset = CFrame.new(Vector3.new(0, 2.2, -0.4) * s)
	h.scale = s
	h.detail = d
	h.look = table.clone(look)
	h.model:SetAttribute("BreedId", look.breedId)
	h.model:SetAttribute("Stars", look.stars or 1)
	h.model:SetAttribute("Finished", look.finished == true)
	if not silhouette then
		makeEmitters(h)
	end
end

-- Place every part at rest around `root` (no animation). Used for previews and frozen cows.
function CowModels.placeRest(h: CowHandle, root: CFrame)
	h.hitbox.CFrame = root * h.hitOffset
	for i, p in h.parts do
		p.CFrame = root * h.rest[i]
	end
end

function CowModels.acquire(look: CowLook, detail: number): CowHandle
	local list = pool[detail]
	local h: CowHandle
	if list and #list > 0 then
		h = table.remove(list) :: CowHandle
	else
		h = newHandle()
	end
	CowModels.apply(h, look, detail)
	return h
end

function CowModels.release(h: CowHandle)
	h.model.Parent = nil
	h.hitbox.CanQuery = false
	h.hitbox:SetAttribute("CowId", nil)
	h.model:SetAttribute("CowId", nil)
	h.model:SetAttribute("CowKey", nil)
	if h.sparkle then
		h.sparkle:Destroy()
		h.sparkle = nil
	end
	if h.shimmer then
		h.shimmer:Destroy()
		h.shimmer = nil
	end
	for _, child in h.hitbox:GetChildren() do
		if child:IsA("ProximityPrompt") or child:IsA("Attachment") then
			child.Parent = nil
		end
	end
	local list = pool[h.detail]
	if list and #list < WorldTuning.POOL_SPARE_MAX then
		h.look.finished = false
		table.insert(list, h)
	else
		h.model:Destroy()
	end
end

function CowModels.poolSize(): number
	return #pool[1] + #pool[0.5]
end

-- Fresh, unpooled model at rest around the origin (for ViewportFrame previews). pose: "stand" | "graze"
function CowModels.buildStatic(look: CowLook, opts: { pose: string?, silhouette: boolean? }?): Model
	local o = opts or {}
	local h = newHandle()
	CowModels.apply(h, look, 1, o.silhouette)
	if h.shimmer then
		h.shimmer:Destroy()
	end
	if h.sparkle then
		h.sparkle:Destroy()
	end
	h.hitbox.CFrame = h.hitOffset
	local headTurn = if o.pose == "graze" then CFrame.Angles(math.rad(-40), 0, 0) else CFrame.identity
	for i, p in h.parts do
		if h.group[i] == CowModels.G_HEAD then
			p.CFrame = h.pivots[CowModels.G_HEAD] * headTurn * h.offs[i]
		else
			p.CFrame = h.rest[i]
		end
	end
	h.model.Name = "CowPreview"
	return h.model
end

-- CowLook of a replicated state Cow (GAME_FRAME section 4 + G1 fields)
function CowModels.lookFromCow(cow: any, config: any): CowLook
	if type(cow) ~= "table" then
		return { breedId = "" }
	end
	local g = 1
	local okT, target = pcall(Cattle.targetWeight, cow, config)
	if okT and type(target) == "number" then
		g = WorldMath.growthFraction(cow.weight, target)
	end
	if cow.stage == "finished" then
		g = math.max(g, 0.95)
	end
	local frame = if type(cow.genes) == "table" then cow.genes.frame else nil
	return {
		breedId = if type(cow.breedId) == "string" then cow.breedId else "",
		scale = WorldMath.cowScale(g, frame, WorldTuning.COW_SCALE_MIN, WorldTuning.COW_SCALE_MAX, WorldTuning.COW_SCALE_STEP),
		stars = if type(cow.stars) == "number" then math.clamp(math.floor(cow.stars), 1, 5) else 1,
		finished = cow.stage == "finished",
		sex = if cow.sex == "M" then "M" else "F",
		seed = WorldMath.hash(if type(cow.id) == "string" then cow.id else ""),
		mood = WorldMath.moodOf(cow.stress, cow.health, WorldTuning.MOOD_STRESSED, WorldTuning.MOOD_SICK),
	}
end

-- CowLook of a PlotSummary cow entry (other players' ranches)
function CowModels.lookFromSummary(entry: any): CowLook
	if type(entry) ~= "table" then
		return { breedId = "" }
	end
	return {
		breedId = if type(entry.breedId) == "string" then entry.breedId else "",
		scale = WorldMath.cowScale(entry.size, nil, WorldTuning.COW_SCALE_MIN, WorldTuning.COW_SCALE_MAX, WorldTuning.COW_SCALE_STEP),
		stars = if type(entry.stars) == "number" then math.clamp(math.floor(entry.stars), 1, 5) else 1,
		finished = entry.finished == true,
		sex = if entry.sex == "M" then "M" else "F",
		seed = WorldMath.hash(if type(entry.id) == "string" then entry.id else ""),
		mood = "content",
		coat = if type(entry.coat) == "string" then entry.coat else nil,
	}
end

-- A finished adult of a breed (for previews)
function CowModels.breedLook(breedId: string, stars: number?): CowLook
	return { breedId = breedId, scale = 1, stars = stars or 1, finished = false, sex = "F", seed = WorldMath.hash(breedId) }
end

-- True when two looks need a re-skin
function CowModels.differs(a: CowLook, b: CowLook): boolean
	return a.breedId ~= b.breedId
		or a.scale ~= b.scale
		or (a.stars or 1) ~= (b.stars or 1)
		or (a.finished == true) ~= (b.finished == true)
		or a.sex ~= b.sex
		or a.coat ~= b.coat
end

function CowModels.init(app: any)
	WorldCore.init(app)
end

return CowModels
