--!strict
-- Atmosphere (G13a): warm late-afternoon lighting, haze, gentle bloom and grading, and a slow day cycle.
--
-- The clock is a pure function of server time (workspace:GetServerTimeNow()), so every server shows the
-- same hour. Most of the cycle is spent in a long golden afternoon; dusk lights the lanterns; night passes
-- quickly. Lighting properties replicate to clients, so clients need no code for this.

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local WorldLayout = require(Shared:WaitForChild("Config"):WaitForChild("WorldLayout")) :: any
local Parts = require(script.Parent.Parts)

local Atmosphere = {}

local UPDATE_INTERVAL = 0.5

local started = false
local nightState: boolean? = nil
local atmo: Atmosphere? = nil
local grade: ColorCorrectionEffect? = nil

local DAY = {
	ambient = Color3.fromRGB(84, 74, 66),
	outdoor = Color3.fromRGB(156, 140, 122),
	shiftTop = Color3.fromRGB(255, 232, 196),
	atmoColor = Color3.fromRGB(214, 190, 160),
	atmoDecay = Color3.fromRGB(110, 120, 140),
	tint = Color3.fromRGB(255, 244, 230),
	brightness = 2.6,
}
local GOLDEN = {
	outdoor = Color3.fromRGB(170, 136, 108),
	shiftTop = Color3.fromRGB(255, 196, 140),
	atmoColor = Color3.fromRGB(232, 176, 130),
	tint = Color3.fromRGB(255, 232, 208),
}
local NIGHT = {
	ambient = Color3.fromRGB(46, 48, 70),
	outdoor = Color3.fromRGB(74, 82, 118),
	shiftTop = Color3.fromRGB(150, 160, 210),
	atmoColor = Color3.fromRGB(70, 80, 112),
	atmoDecay = Color3.fromRGB(40, 44, 70),
	tint = Color3.fromRGB(220, 226, 255),
	brightness = 0.9,
}

local function findOrCreate(className: string, name: string): Instance
	local existing = Lighting:FindFirstChild(name)
	if existing and existing.ClassName == className then
		return existing
	end
	local inst = Instance.new(className)
	inst.Name = name
	inst.Parent = Lighting
	return inst
end

local function smooth(t: number): number
	local x = math.clamp(t, 0, 1)
	return x * x * (3 - 2 * x)
end

-- Clock hour (0..24) at server time `t` (seconds). Pure.
function Atmosphere.clockAt(t: number): number
	local period = WorldLayout.DAY_CYCLE_SECONDS
	local phase = (t % period) / period
	local keys = WorldLayout.DAY_KEYS
	for i = 1, #keys - 1 do
		local a, b = keys[i], keys[i + 1]
		if phase >= a.phase and phase <= b.phase then
			local span = b.phase - a.phase
			local f = if span > 0 then (phase - a.phase) / span else 0
			return (a.hour + (b.hour - a.hour) * f) % 24
		end
	end
	return keys[1].hour % 24
end

-- 1 in full daylight, 0 at night, smooth through dawn (5.2..7.4) and dusk (17.6..19.4).
function Atmosphere.daylight(hour: number): number
	if hour >= 7.4 and hour <= 17.6 then
		return 1
	elseif hour > 17.6 and hour < 19.4 then
		return 1 - smooth((hour - 17.6) / 1.8)
	elseif hour > 5.2 and hour < 7.4 then
		return smooth((hour - 5.2) / 2.2)
	end
	return 0
end

-- How "golden" the light is: peaks at 17.8, fades in from 15.0.
function Atmosphere.golden(hour: number): number
	if hour >= 15 and hour <= 17.8 then
		return smooth((hour - 15) / 2.8)
	elseif hour > 17.8 and hour < 19.4 then
		return 1 - smooth((hour - 17.8) / 1.6)
	end
	return 0
end

local function isNight(hour: number): boolean
	return hour >= WorldLayout.NIGHT_FROM or hour < WorldLayout.NIGHT_TO
end

local function setNight(night: boolean)
	if nightState == night then
		return
	end
	nightState = night
	for _, light in Parts.nightLights do
		if light.Parent then
			light.Enabled = night
		end
	end
	for _, part in Parts.nightGlows do
		if part.Parent then
			part.Material = if night then Enum.Material.Neon else Enum.Material.SmoothPlastic
		end
	end
end

local function applyHour(hour: number)
	local d = Atmosphere.daylight(hour)
	local g = Atmosphere.golden(hour)
	Lighting.ClockTime = hour
	Lighting.Brightness = NIGHT.brightness + (DAY.brightness - NIGHT.brightness) * d
	Lighting.Ambient = NIGHT.ambient:Lerp(DAY.ambient, d)
	Lighting.OutdoorAmbient = NIGHT.outdoor:Lerp(DAY.outdoor:Lerp(GOLDEN.outdoor, g), d)
	Lighting.ColorShift_Top = NIGHT.shiftTop:Lerp(DAY.shiftTop:Lerp(GOLDEN.shiftTop, g), d)
	local a = atmo
	if a and a.Parent then
		a.Color = NIGHT.atmoColor:Lerp(DAY.atmoColor:Lerp(GOLDEN.atmoColor, g), d)
		a.Decay = NIGHT.atmoDecay:Lerp(DAY.atmoDecay, d)
	end
	local cc = grade
	if cc and cc.Parent then
		cc.TintColor = NIGHT.tint:Lerp(DAY.tint:Lerp(GOLDEN.tint, g), d)
	end
	setNight(isNight(hour))
end

-- Sets lighting, atmosphere and post effects once. Safe to call again.
function Atmosphere.apply()
	Lighting.GlobalShadows = true
	Lighting.ShadowSoftness = 0.3
	Lighting.GeographicLatitude = 35
	Lighting.EnvironmentDiffuseScale = 0.55
	Lighting.EnvironmentSpecularScale = 0.35
	Lighting.ExposureCompensation = 0.1
	Lighting.ColorShift_Bottom = Color3.fromRGB(36, 28, 22)

	local existingAtmo = Lighting:FindFirstChildOfClass("Atmosphere")
	local a = (existingAtmo or findOrCreate("Atmosphere", "WorldAtmosphere")) :: Atmosphere
	a.Density = 0.3
	a.Offset = 0.12
	a.Glare = 0.35
	a.Haze = 1.3
	a.Color = DAY.atmoColor
	a.Decay = DAY.atmoDecay
	atmo = a

	local bloom = findOrCreate("BloomEffect", "WorldBloom") :: BloomEffect
	bloom.Intensity = 0.45
	bloom.Size = 26
	bloom.Threshold = 1.7

	local cc = findOrCreate("ColorCorrectionEffect", "WorldGrade") :: ColorCorrectionEffect
	cc.Brightness = 0.02
	cc.Contrast = 0.08
	cc.Saturation = 0.1
	cc.TintColor = DAY.tint
	grade = cc

	local rays = findOrCreate("SunRaysEffect", "WorldSunRays") :: SunRaysEffect
	rays.Intensity = 0.05
	rays.Spread = 0.55

	applyHour(Atmosphere.clockAt(workspace:GetServerTimeNow()))
end

-- Starts the slow day cycle (once).
function Atmosphere.startDayCycle()
	if started then
		return
	end
	started = true
	task.spawn(function()
		while true do
			local ok, err = pcall(function()
				applyHour(Atmosphere.clockAt(workspace:GetServerTimeNow()))
			end)
			if not ok then
				warn("[Atmosphere] day cycle update failed: " .. tostring(err))
				task.wait(10)
			end
			task.wait(UPDATE_INTERVAL)
		end
	end)
end

return Atmosphere
