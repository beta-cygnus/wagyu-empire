--!strict
-- Sound (G9b): app.Sound (design/specs/G9b_App.md §7.4). One-shot effects through SoundGroup WE_Sfx, looping
-- music with a 1 s cross-fade through WE_Music. Ids come from App/SoundIds (all 0 = silent until filled in).
-- The same key plays at most once per 50 ms; at most 12 effects sound at once.

local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local SoundIds = require(script.Parent.SoundIds)

local Sound = {}

local SAME_KEY_GAP = 0.05
local MAX_CONCURRENT = 12
local MUSIC_FADE = 1

local function group(name: string): SoundGroup
	local existing = SoundService:FindFirstChild(name)
	if existing and existing:IsA("SoundGroup") then
		return existing
	end
	local g = Instance.new("SoundGroup")
	g.Name = name
	g.Volume = 1
	g.Parent = SoundService
	return g
end

function Sound.new(app: any): any
	local sfxGroup = group("WE_Sfx")
	local musicGroup = group("WE_Music")
	local lastPlayed: { [string]: number } = {}
	local warned: { [string]: boolean } = {}
	local active = 0
	local musicKey: string? = nil
	local musicSound: Sound? = nil
	local isStudio = RunService:IsStudio()

	local api = {}

	function api.has(key: string): boolean
		return type(key) == "string" and SoundIds[key] ~= nil
	end

	local function unknown(key: any)
		local k = tostring(key)
		if isStudio and not warned[k] then
			warned[k] = true
			warn(`[App] Sound key "{k}" is not in App/SoundIds (silent)`)
		end
	end

	function api.play(key: string, opts: { volume: number?, pitch: number? }?)
		local def = if type(key) == "string" then SoundIds[key] else nil
		if def == nil then
			unknown(key)
			return
		end
		if def.music then
			return -- music keys go through setMusic
		end
		local now = os.clock()
		local last = lastPlayed[key]
		if last and now - last < SAME_KEY_GAP then
			return
		end
		lastPlayed[key] = now
		if def.id == 0 or active >= MAX_CONCURRENT then
			return
		end
		local o = opts or {}
		local volume = def.volume * (if type(o.volume) == "number" then math.clamp(o.volume, 0, 4) else 1)
		local pitch = if type(o.pitch) == "number" then math.clamp(o.pitch, 0.25, 4) else 1
		local s = Instance.new("Sound")
		s.Name = "Sfx_" .. key
		s.SoundId = "rbxassetid://" .. tostring(def.id)
		s.Volume = volume
		s.PlaybackSpeed = pitch
		s.SoundGroup = sfxGroup
		s.Parent = SoundService
		active += 1
		local cleaned = false
		local function cleanup()
			if cleaned then
				return
			end
			cleaned = true
			active -= 1
			s:Destroy()
		end
		s.Ended:Once(cleanup)
		task.delay(20, cleanup)
		s:Play()
	end

	local function fadeOut(s: Sound)
		local tween = TweenService:Create(s, TweenInfo.new(MUSIC_FADE, Enum.EasingStyle.Sine), { Volume = 0 })
		tween.Completed:Once(function()
			s:Destroy()
		end)
		tween:Play()
	end

	function api.setMusic(key: string?)
		if key == musicKey then
			return
		end
		musicKey = key
		local old = musicSound
		musicSound = nil
		if old then
			fadeOut(old)
		end
		if key == nil then
			return
		end
		local def = SoundIds[key]
		if def == nil then
			unknown(key)
			return
		end
		if def.id == 0 then
			return
		end
		local s = Instance.new("Sound")
		s.Name = "Music_" .. key
		s.SoundId = "rbxassetid://" .. tostring(def.id)
		s.Looped = true
		s.Volume = 0
		s.SoundGroup = musicGroup
		s.Parent = SoundService
		s:Play()
		TweenService:Create(s, TweenInfo.new(MUSIC_FADE, Enum.EasingStyle.Sine), { Volume = def.volume }):Play()
		musicSound = s
	end

	-- One preview voice. When no music asset is configured, play a short pentatonic chime.
	local voice: Sound? = nil
	local generation, last = 0, -1
	local lastId = ""
	function api.stopPreview()
		generation += 1
		if voice then voice:Destroy() voice = nil end
		lastId = ""
	end
	function api.preview(id: string)
		if id == lastId and os.clock() - last < 0.18 then return end
		lastId, last = id, os.clock()
		generation += 1
		local token = generation
		if voice then voice:Destroy() voice = nil end
		local music = id == "musicVolume"
		if music and musicSound and musicSound.IsPlaying then return end
		local sample = Instance.new("Sound")
		sample.SoundGroup = if music then musicGroup else sfxGroup
		sample.Volume = 0.55
		local def = SoundIds[if music then "music.ranch" else "ui.click"]
		sample.SoundId = if def and def.id > 0 then "rbxassetid://" .. tostring(def.id)
			else "rbxasset://sounds/volume_slider.ogg"
		sample.Parent = SoundService
		voice = sample
		local notes = if music and def.id == 0 then { 0.75, 0.94, 1.125, 1.5 } else { 1 }
		task.spawn(function()
			for _, pitch in notes do
				if token ~= generation then return end
				sample.PlaybackSpeed = pitch
				sample.TimePosition = 0
				sample:Play()
				task.wait(0.21)
			end
			task.wait(if music then 2 else 0.3)
			if token == generation then sample:Destroy() voice = nil end
		end)
	end

	-- volumes follow the settings
	app.Settings.observe("sfxVolume", function(v: any)
		sfxGroup.Volume = if type(v) == "number" then math.clamp(v, 0, 1) else 0.8
	end)
	app.Settings.observe("musicVolume", function(v: any)
		musicGroup.Volume = if type(v) == "number" then math.clamp(v, 0, 1) else 0.5
	end)

	return api
end

return Sound
