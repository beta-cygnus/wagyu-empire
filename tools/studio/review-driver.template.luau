-- review-driver.template.luau (SO): the script Studio runs (-task RunScript, WITHOUT -quitAfterExecution) when
-- the owner opens a review session with tools/studio/review.mjs. Plugin level, edit mode.
-- review.mjs replaces the CONFIG placeholder in the JSONDecode call below with a long-string literal holding the
-- session's JSON config and writes the result to build/review/<stamp>/driver.luau (UTF-8, no byte-order mark).
-- The config holds the private place's ids only when saves are on; that file lives under build/ (git-ignored).
--
-- What it does:
--   1. saves on: game:SetPlaceId / game:SetUniverseId with the private place's ids (STUDIO_FRAME fact 20), so the
--      play sessions of this Studio use the place's REAL DataStores. saves off: nothing (in-memory store).
--   2. play on: waits `settle` seconds (a play test started in the first seconds ends at once), then starts a play
--      session with StudioTestService:ExecutePlayModeAsync and yields until that session ends (Stop button).
--   3. returns. Studio stays open in edit mode (no -quitAfterExecution); the owner presses Play / Stop as usual.
-- Every line it prints starts with "REVIEW-DRIVER " (node tools/studio/review.mjs --log shows them, masked).
--
-- Test hooks (used only by the tool's own verification, never by a normal review session):
--   probes            = { { name, class = "Script"|"LocalScript", parent = "ServerScriptService"|"StarterPlayerScripts", source } }
--   sessions          = number of play sessions started back to back when play is on (default 1)
--   sessionAttributes = { { [attr] = value } } set on workspace before session n (probes read them)
--   endFromEditAfter  = seconds: a thread of this driver calls StudioTestService:EndTest during the LAST session
--   after             = { heartbeat = s, count = n, playAt = s }: a thread that outlives the driver's return

local HttpService = game:GetService("HttpService")
local StudioTestService = game:GetService("StudioTestService")

local CONFIG = HttpService:JSONDecode(__CONFIG__)

local function say(text: string)
	print("REVIEW-DRIVER " .. text)
end

local function idsKept(): string
	if not CONFIG.saves then
		return if game.PlaceId == 0 then "unset" else "changed"
	end
	return tostring(game.PlaceId == CONFIG.placeId and game.GameId == CONFIG.universeId)
end

local function describe(v: any): string
	if v == nil then
		return "nil"
	end
	if type(v) == "table" then
		local ok, json = pcall(function()
			return HttpService:JSONEncode(v)
		end)
		return "table " .. (if ok then string.sub(json, 1, 200) else "?")
	end
	return typeof(v) .. " " .. string.sub(tostring(v), 1, 200)
end

local t00 = os.clock()
say(string.format("start stamp=%s saves=%s play=%s settle=%s", tostring(CONFIG.stamp), tostring(CONFIG.saves), tostring(CONFIG.play), tostring(CONFIG.settle)))

-- 1. the private place's ids
if CONFIG.saves then
	local okP, eP = pcall(function()
		game:SetPlaceId(CONFIG.placeId)
	end)
	local okU, eU = pcall(function()
		game:SetUniverseId(CONFIG.universeId)
	end)
	say(string.format("ids set place=%s universe=%s match=%s", if okP then "ok" else "FAILED " .. tostring(eP), if okU then "ok" else "FAILED " .. tostring(eU), idsKept()))
else
	say(string.format("ids not set (no saves): PlaceId=%d, the game uses its in-memory store", game.PlaceId))
end

-- test hook: probe scripts
local hasProbes = type(CONFIG.probes) == "table" and #CONFIG.probes > 0
if hasProbes then
	for _, p in CONFIG.probes do
		local inst = Instance.new(if p.class == "LocalScript" then "LocalScript" else "Script")
		inst.Name = p.name
		local okS, eS = pcall(function()
			(inst :: any).Source = p.source
		end)
		local parent = if p.parent == "StarterPlayerScripts" then game:GetService("StarterPlayer"):FindFirstChildOfClass("StarterPlayerScripts") else game:GetService("ServerScriptService")
		inst.Parent = parent
		say(string.format("probe %s %s -> %s source=%s", p.name, inst.ClassName, parent and parent.Name or "?", if okS then "ok" else tostring(eS)))
	end
end

local played = 0
local function playOnce()
	played += 1
	local n = played
	if hasProbes then
		workspace:SetAttribute("ReviewSession", n)
		local attrs = type(CONFIG.sessionAttributes) == "table" and CONFIG.sessionAttributes[n]
		if type(attrs) == "table" then
			for k, v in attrs do
				workspace:SetAttribute(k, v)
			end
		end
	end
	-- nil is refused by the engine ("Argument 1 missing or nil", measured): an empty table is the closest to the
	-- Play button. The plain game never reads GetTestArgs().
	local args = if CONFIG.testArgs ~= nil then CONFIG.testArgs else {}
	say(string.format("play-start n=%d args=%s t=%.1f", n, describe(args), os.clock() - t00))
	local t0 = os.clock()
	local ok, value = pcall(function()
		return StudioTestService:ExecutePlayModeAsync(args)
	end)
	say(string.format("play-end n=%d ok=%s seconds=%.1f value=%s idsKept=%s", n, tostring(ok), os.clock() - t0, describe(value), idsKept()))
	return ok
end

-- test hook: end the last session from this (edit) context, the way a plugin would
local function armEndFromEdit()
	if type(CONFIG.endFromEditAfter) ~= "number" then
		return
	end
	task.spawn(function()
		task.wait(CONFIG.endFromEditAfter)
		local ok, err = pcall(function()
			StudioTestService:EndTest("ended-from-edit")
		end)
		say(string.format("edit EndTest ok=%s err=%s", tostring(ok), tostring(err)))
	end)
end

-- 2. play
if CONFIG.play then
	task.wait(tonumber(CONFIG.settle) or 10)
	local sessions = tonumber(CONFIG.sessions) or 1
	for n = 1, sessions do
		if n == sessions then
			armEndFromEdit()
		end
		playOnce()
		if n < sessions then
			task.wait(tonumber(CONFIG.gap) or 5)
		end
	end
end

-- test hook: a thread that outlives the return below
if type(CONFIG.after) == "table" then
	local a = CONFIG.after
	task.spawn(function()
		local t0 = os.clock()
		local playedAfter = false
		for i = 1, tonumber(a.count) or 6 do
			task.wait(tonumber(a.heartbeat) or 5)
			say(string.format("alive i=%d t=%.1f idsKept=%s", i, os.clock() - t0, idsKept()))
			if not playedAfter and type(a.playAt) == "number" and os.clock() - t0 >= a.playAt then
				playedAfter = true
				playOnce()
			end
		end
		say("alive-thread end")
	end)
end

-- 3. return: Studio stays open in edit mode
say(string.format("return t=%.1f idsKept=%s", os.clock() - t00, idsKept()))
return "review driver done"
