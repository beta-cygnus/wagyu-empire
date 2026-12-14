--!nonstrict
-- M3b SoundService + Sound (no audio): Play / Stop / Pause / Resume, Playing, IsPlaying, IsPaused,
-- TimePosition and TimeLength on the virtual clock (step hook), Looped with DidLoop, Ended, Played,
-- Stopped, Paused, Resumed. Lengths: world.sounds.setLength(soundId, seconds); unknown non-empty ids last
-- world.sounds.defaultLength (2 s), an empty SoundId lasts 0 (Ended on the next step).
-- Every Play is logged in world.sounds.log = { { soundId, name, realm, at } }.
return function(world, Instance, D, Enum)
	local m3b = world.m3b or {}
	world.m3b = m3b
	if m3b.SoundService then
		return m3b.SoundService
	end
	local Parts = require("./Parts")(world, Instance, D, Enum)
	local U = Parts.util
	local lib = Instance
	local M = { lengths = {}, log = {}, defaultLength = 2 }
	m3b.SoundService = M
	local sched = world.scheduler
	local playing = {} -- ordered list of sounds advancing

	function M.setLength(soundId, seconds)
		M.lengths[tostring(soundId)] = tonumber(seconds) or 0
	end

	local function st(sound)
		local i = lib.rec(sound).internal
		if i.snd == nil then
			i.snd = { playing = false, paused = false, t = 0, loops = 0 }
		end
		return i.snd
	end
	local function idOf(sound)
		return U.P(sound, "SoundId", "")
	end
	local function lengthOf(sound)
		local id = idOf(sound)
		if id == "" then
			return 0
		end
		local l = M.lengths[id]
		if l == nil then
			l = M.defaultLength
		end
		return l
	end
	local function addPlaying(sound)
		if not table.find(playing, sound) then
			table.insert(playing, sound)
		end
	end
	local function removePlaying(sound)
		local i = table.find(playing, sound)
		if i then
			table.remove(playing, i)
		end
	end
	local function notifyPlaying(sound)
		U.notify(sound, "Playing")
		U.notify(sound, "IsPlaying")
	end

	local function play(sound)
		local s = st(sound)
		s.t = s.scriptTime or 0
		s.scriptTime = nil
		s.loops = 0
		local was = s.playing
		s.playing, s.paused = true, false
		addPlaying(sound)
		table.insert(M.log, { soundId = idOf(sound), name = lib.rec(sound).name, realm = sched:currentRealm(), at = sched:elapsed() })
		if not was then
			notifyPlaying(sound)
		end
		lib.fire(sound, "Played", idOf(sound))
	end
	local function stop(sound)
		local s = st(sound)
		local was = s.playing or s.paused
		s.playing, s.paused, s.t = false, false, 0
		removePlaying(sound)
		if was then
			notifyPlaying(sound)
			lib.fire(sound, "Stopped", idOf(sound))
		end
	end
	local function pause(sound)
		local s = st(sound)
		if s.playing then
			s.playing, s.paused = false, true
			removePlaying(sound)
			notifyPlaying(sound)
			lib.fire(sound, "Paused", idOf(sound))
		end
	end
	local function resume(sound)
		local s = st(sound)
		if not s.playing then
			s.playing, s.paused = true, false
			addPlaying(sound)
			notifyPlaying(sound)
			lib.fire(sound, "Resumed", idOf(sound))
		end
	end
	M.play, M.stop = play, stop

	function M.step(dt)
		if #playing == 0 then
			return
		end
		for _, sound in ipairs(table.clone(playing)) do
			if not U.isLive(sound) then
				removePlaying(sound)
			else
				local s = st(sound)
				local len = lengthOf(sound)
				s.t = s.t + dt * math.max(0, U.P(sound, "PlaybackSpeed", 1))
				if s.t >= len then
					if U.P(sound, "Looped", false) and len > 0 then
						s.t = s.t % len
						s.loops = s.loops + 1
						lib.fire(sound, "DidLoop", idOf(sound), s.loops)
					else
						s.playing, s.paused, s.t = false, false, 0
						removePlaying(sound)
						notifyPlaying(sound)
						lib.fire(sound, "Ended", idOf(sound))
					end
				end
			end
		end
	end
	world:addStepHook(M.step)

	lib.registerMethods("Sound", {
		Play = function(self)
			play(self)
		end,
		Stop = function(self)
			stop(self)
		end,
		Pause = function(self)
			pause(self)
		end,
		Resume = function(self)
			resume(self)
		end,
	})
	lib.registerGetters("Sound", {
		Playing = function(self)
			return st(self).playing
		end,
		TimePosition = function(self)
			return st(self).t
		end,
	})
	lib.registerSetters("Sound", {
		Playing = function(self, v)
			if type(v) ~= "boolean" then
				U.typeError("Playing", "boolean", v)
			end
			if v then
				if st(self).paused then
					resume(self)
				else
					play(self)
				end
			else
				pause(self)
			end
		end,
		TimePosition = function(self, v)
			local ok, n = U.coerce(v, "number")
			if not ok then
				U.typeError("TimePosition", "number", v)
			end
			local s = st(self)
			s.t = math.clamp(n, 0, math.max(0, lengthOf(self)))
			s.scriptTime = s.t
			U.notify(self, "TimePosition")
		end,
	})
	U.readonly("Sound", {
		IsPlaying = function(self)
			return st(self).playing
		end,
		IsPaused = function(self)
			return st(self).paused or not st(self).playing
		end,
		IsLoaded = function()
			return true
		end,
		TimeLength = function(self)
			return lengthOf(self)
		end,
		PlaybackLoudness = function()
			return 0
		end,
	})
	U.defineProps("Sound", {
		SoundId = { "string", "" },
		Volume = { "number", 0.5, min = 0, max = 10 },
		PlaybackSpeed = { "number", 1, min = 0 },
		Looped = { "boolean", false },
		PlayOnRemove = { "boolean", false },
		RollOffMaxDistance = { "number", 10000, min = 0 },
		RollOffMinDistance = { "number", 10, min = 0 },
		RollOffMode = { "Enum.RollOffMode", Enum.RollOffMode.Inverse },
		SoundGroup = { "Instance" },
		PlaybackRegionsEnabled = { "boolean", false },
	})
	U.defineProps("SoundGroup", { Volume = { "number", 0.5, min = 0, max = 10 } })
	table.insert(lib.destroyHooks, function(inst)
		if lib.rec(inst).class == "Sound" then
			if U.P(inst, "PlayOnRemove", false) then
				table.insert(M.log, { soundId = idOf(inst), name = lib.rec(inst).name, realm = sched:currentRealm(), at = sched:elapsed(), onRemove = true })
			end
			removePlaying(inst)
		end
	end)

	lib.registerMethods("SoundService", {
		PlayLocalSound = function(_self, sound)
			if not (lib.is(sound) and lib.rec(sound).class == "Sound") then
				error("invalid argument #1 to 'PlayLocalSound' (Sound expected)", 2)
			end
			play(sound)
		end,
		GetListener = function(self)
			local i = lib.rec(self).internal
			return i.listenerType or Enum.ListenerType.Camera, i.listener
		end,
		SetListener = function(self, t, obj)
			local i = lib.rec(self).internal
			i.listenerType, i.listener = t, obj
		end,
	})
	U.defineProps("SoundService", {
		AmbientReverb = { "Enum.ReverbType" }, -- no default: enum absent from the class database
		DistanceFactor = { "number", 3.33 },
		DopplerScale = { "number", 1 },
		RolloffScale = { "number", 1 },
		RespectFilteringEnabled = { "boolean", true },
	})

	world.sounds = M
	U.retrofit()
	return M
end
