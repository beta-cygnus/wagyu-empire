--!nonstrict
-- M3b Lighting and its effects as validated property bags (type checked, ranges clamped like the Studio
-- property widgets), ClockTime <-> TimeOfDay coupling, minutes-after-midnight helpers, sun / moon
-- direction, LightingChanged. Also Atmosphere, Sky, Clouds, Bloom / Blur / ColorCorrection / SunRays /
-- DepthOfField effects and Point / Spot / Surface lights.
return function(world, Instance, D, Enum)
	local m3b = world.m3b or {}
	world.m3b = m3b
	if m3b.Lighting then
		return m3b.Lighting
	end
	local Parts = require("./Parts")(world, Instance, D, Enum)
	local U = Parts.util
	local lib = Instance
	local M = {}
	m3b.Lighting = M
	local C3, V3 = D.Color3, D.Vector3
	local WHITE = C3.new(1, 1, 1)

	local function timeString(h)
		local total = math.floor(h * 3600 + 0.5) % 86400
		return string.format("%02d:%02d:%02d", total // 3600, (total % 3600) // 60, total % 60)
	end
	local function parseTime(s)
		local hh, mm, ss = string.match(s, "^%s*(%-?%d+):?(%d*):?(%d*)%s*$")
		if hh == nil then
			return nil
		end
		return ((tonumber(hh) or 0) + (tonumber(mm) or 0) / 60 + (tonumber(ss) or 0) / 3600) % 24
	end
	M.timeString, M.parseTime = timeString, parseTime

	local function changed(self)
		lib.fire(self, "LightingChanged", false)
	end
	U.defineProps("Lighting", {
		ClockTime = {
			"number",
			14,
			set = function(self, v)
				local h = v % 24
				lib.rawSet(self, "TimeOfDay", timeString(h))
				return h
			end,
		},
		TimeOfDay = {
			"string",
			"14:00:00",
			set = function(self, s)
				local h = parseTime(s)
				if h == nil then
					return timeString(U.P(self, "ClockTime", 14))
				end
				lib.rawSet(self, "ClockTime", h)
				return timeString(h)
			end,
		},
		Brightness = { "number", 2, min = 0, max = 10 },
		Ambient = { "Color3", C3.fromRGB(70, 70, 70) },
		OutdoorAmbient = { "Color3", C3.fromRGB(70, 70, 70) },
		ColorShift_Top = { "Color3", C3.new(0, 0, 0) },
		ColorShift_Bottom = { "Color3", C3.new(0, 0, 0) },
		EnvironmentDiffuseScale = { "number", 0, min = 0, max = 1 },
		EnvironmentSpecularScale = { "number", 0, min = 0, max = 1 },
		ExposureCompensation = { "number", 0, min = -5, max = 5 },
		FogColor = { "Color3", C3.fromRGB(192, 192, 192) },
		FogEnd = { "number", 100000, min = 0 },
		FogStart = { "number", 0, min = 0 },
		GeographicLatitude = { "number", 41.733 },
		GlobalShadows = { "boolean", true },
		ShadowSoftness = { "number", 0.2, min = 0, max = 1 },
		Technology = { "Enum.Technology", Enum.Technology.Future },
		LightingStyle = { "Enum.LightingStyle" }, -- no default: enum absent from the class database
		PrioritizeLightingQuality = { "boolean", true },
	}, changed)

	local function lighting()
		return world.game:GetService("Lighting")
	end
	local function sunDir(self)
		local h = U.P(self, "ClockTime", 14)
		local a = (h - 6) / 12 * math.pi
		return V3.new(math.cos(a), math.sin(a), 0).Unit
	end
	lib.registerMethods("Lighting", {
		GetMinutesAfterMidnight = function(self)
			return U.P(self, "ClockTime", 14) * 60
		end,
		SetMinutesAfterMidnight = function(self, minutes)
			self.ClockTime = (tonumber(minutes) or 0) / 60
		end,
		GetSunDirection = function(self)
			return sunDir(self)
		end,
		GetMoonDirection = function(self)
			return -sunDir(self)
		end,
		GetMoonPhase = function()
			return 0.75
		end,
	})

	U.defineProps("Atmosphere", {
		Density = { "number", 0.395, min = 0, max = 1 },
		Offset = { "number", 0, min = 0, max = 1 },
		Color = { "Color3", C3.fromRGB(199, 170, 107) },
		Decay = { "Color3", C3.fromRGB(92, 60, 13) },
		Glare = { "number", 0, min = 0, max = 10 },
		Haze = { "number", 0, min = 0, max = 10 },
	})
	local skySpec = {
		SunAngularSize = { "number", 21, min = 0, max = 60 },
		MoonAngularSize = { "number", 11, min = 0, max = 60 },
		StarCount = { "number", 3000, min = 0, max = 5000 },
		CelestialBodiesShown = { "boolean", true },
		SkyboxOrientation = { "Vector3", V3.zero },
	}
	for _, f in ipairs({ "SkyboxBk", "SkyboxDn", "SkyboxFt", "SkyboxLf", "SkyboxRt", "SkyboxUp", "SunTextureId", "MoonTextureId" }) do
		skySpec[f] = { "string", "" }
	end
	U.defineProps("Sky", skySpec)
	U.defineProps("Clouds", {
		Enabled = { "boolean", true },
		Cover = { "number", 0.5, min = 0, max = 1 },
		Density = { "number", 0.7, min = 0, max = 1 },
		Color = { "Color3", WHITE },
	})
	U.defineProps("PostEffect", { Enabled = { "boolean", true } })
	U.defineProps("BloomEffect", {
		Intensity = { "number", 1, min = 0 },
		Size = { "number", 24, min = 0, max = 56 },
		Threshold = { "number", 2, min = 0, max = 4 },
	})
	U.defineProps("BlurEffect", { Size = { "number", 24, min = 0, max = 56 } })
	U.defineProps("ColorCorrectionEffect", {
		Brightness = { "number", 0, min = -1, max = 1 },
		Contrast = { "number", 0, min = -1, max = 1 },
		Saturation = { "number", 0, min = -1, max = 1 },
		TintColor = { "Color3", WHITE },
	})
	U.defineProps("SunRaysEffect", {
		Intensity = { "number", 0.25, min = 0, max = 1 },
		Spread = { "number", 1, min = 0, max = 1 },
	})
	U.defineProps("DepthOfFieldEffect", {
		FarIntensity = { "number", 0.75, min = 0, max = 1 },
		FocusDistance = { "number", 0.05, min = 0, max = 200 },
		InFocusRadius = { "number", 10, min = 0, max = 50 },
		NearIntensity = { "number", 0.75, min = 0, max = 1 },
	})
	U.defineProps("Light", {
		Enabled = { "boolean", true },
		Brightness = { "number", 1, min = 0 },
		Color = { "Color3", WHITE },
		Shadows = { "boolean", false },
	})
	U.defineProps("PointLight", { Range = { "number", 8, min = 0, max = 60 } })
	U.defineProps("SpotLight", {
		Range = { "number", 16, min = 0, max = 60 },
		Angle = { "number", 90, min = 0, max = 180 },
		Face = { "Enum.NormalId", Enum.NormalId.Front },
	})
	U.defineProps("SurfaceLight", {
		Range = { "number", 16, min = 0, max = 60 },
		Angle = { "number", 90, min = 0, max = 180 },
		Face = { "Enum.NormalId", Enum.NormalId.Front },
	})

	M.lighting = lighting
	U.retrofit()
	return M
end
