-- driver.template.luau (SR): the script Studio runs with -task RunScript (plugin-level, edit mode).
-- tools/studio/run.mjs replaces the CONFIG placeholder in the JSONDecode call below with a long-string literal holding the run's JSON config and writes
-- the result to build/run/<runId>/driver.luau (UTF-8, no byte-order mark: with one Studio silently runs nothing).
-- It waits for Studio to settle (a play test started in the first seconds ends at once), starts the play test for
-- the mode with the test args, prints "STUDIO-RESULT <json>" (or STUDIO-RESULT-PART i/n lines) and returns, so
-- -quitAfterExecution closes Studio.

local HttpService = game:GetService("HttpService")
local StudioTestService = game:GetService("StudioTestService")

local CONFIG = HttpService:JSONDecode(__CONFIG__)
local CHUNK = 900

local function say(text: string)
	print("STUDIO-DRIVER " .. text)
end

local function cutUtf8(s: string, n: number): string
	if #s <= n then
		return s
	end
	local i = n
	while i > 0 do
		local b = string.byte(s, i + 1)
		if b == nil or b < 0x80 or b >= 0xC0 then
			break
		end
		i -= 1
	end
	return string.sub(s, 1, i)
end

local function printChunked(tag: string, text: string)
	if #text <= CHUNK then
		print(tag .. " " .. text)
		return
	end
	local chunks = {}
	local rest = text
	while #rest > 0 do
		local piece = cutUtf8(rest, CHUNK)
		if #piece == 0 then
			piece = string.sub(rest, 1, CHUNK)
		end
		table.insert(chunks, piece)
		rest = string.sub(rest, #piece + 1)
	end
	for i, c in chunks do
		print(string.format("%s-PART %d/%d %s", tag, i, #chunks, c))
	end
end

say(string.format("start run=%s mode=%s suite=%s settle=%s", CONFIG.runId, CONFIG.mode, CONFIG.suite, tostring(CONFIG.settle)))
task.wait(CONFIG.settle)

local args = CONFIG.args
local t0 = os.clock()
local ok, value
say("play-start")
if CONFIG.mode == "run" then
	ok, value = pcall(function()
		return StudioTestService:ExecuteRunModeAsync(args)
	end)
elseif CONFIG.mode == "multi" then
	-- The signature is not documented; try the likely forms and report what the engine said for each.
	local players = tonumber(CONFIG.players) or 2
	local attempts = {
		{ "(players, args)", function()
			return StudioTestService:ExecuteMultiplayerTestAsync(players, args)
		end },
		{ "(args, players)", function()
			return (StudioTestService :: any):ExecuteMultiplayerTestAsync(args, players)
		end },
		{ "(args)", function()
			return (StudioTestService :: any):ExecuteMultiplayerTestAsync(args)
		end },
	}
	for _, a in attempts do
		local started = os.clock()
		ok, value = pcall(a[2])
		say(string.format("multi attempt %s ok=%s after %.1f s: %s", a[1], tostring(ok), os.clock() - started, if ok then typeof(value) else tostring(value)))
		if ok or os.clock() - started > 5 then
			break
		end
	end
else
	ok, value = pcall(function()
		return StudioTestService:ExecutePlayModeAsync(args)
	end)
end
local seconds = os.clock() - t0
say(string.format("play-end ok=%s seconds=%.1f type=%s", tostring(ok), seconds, typeof(value)))

local payload: { [string]: any } = { ok = ok, seconds = math.floor(seconds * 10 + 0.5) / 10, valueType = typeof(value) }
if not ok then
	payload.error = tostring(value)
elseif type(value) == "table" then
	payload.value = value
elseif type(value) == "string" then
	local okJ, decoded = pcall(function()
		return HttpService:JSONDecode(value)
	end)
	payload.value = if okJ then decoded else value
elseif value ~= nil then
	payload.value = tostring(value)
end
local okEnc, json = pcall(function()
	return HttpService:JSONEncode(payload)
end)
if not okEnc then
	json = HttpService:JSONEncode({ ok = ok, seconds = payload.seconds, error = "result not encodable: " .. tostring(json) })
end
printChunked("STUDIO-RESULT", json)
say("done")
return "done"
