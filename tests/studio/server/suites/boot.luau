--!nonstrict
-- boot (SR), server half: the game boots on the real engine, the client becomes ready, the session stays up for
-- the hold time without script errors. Measures server Heartbeat per second during the hold.
-- Test args: hold (s), selfCheckFail (adds one deliberate failing check), selfCheckHang (never returns; for the
-- runner's timeout test).

local LogService = game:GetService("LogService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local boot = { timeout = 180 }

function boot.run(ctx)
	if ctx.args.selfCheckHang then
		ctx.note("selfCheckHang: this suite never returns")
		while true do
			task.wait(1)
		end
	end

	if ctx.mode ~= "run" then
		local players = ctx.waitForPlayers(nil, 60)
		ctx.check("players joined", #players >= ctx.expectedPlayers, string.format("%d of %d", #players, ctx.expectedPlayers))
		local allReady, infos = ctx.waitClientReady(100)
		local reasons, seconds = {}, {}
		for _, info in infos do
			table.insert(seconds, tostring(info.seconds))
			if not info.ready then
				table.insert(reasons, tostring(info.reason))
			end
		end
		ctx.check("game client ready (loading screen gone, HUD present)", allReady,
			if #infos == 0 then "no client reported" else table.concat(reasons, " | "))
		ctx.metric("clientReadySeconds", table.concat(seconds, ","))
		if infos[1] then
			ctx.metric("clientStateFullSeen", infos[1].stateFull)
			ctx.metric("clientStatePatchSeen", infos[1].statePatch)
		end
	end

	-- server boot lines of src/server/Main.server.luau: "[Main] <step> ok (n ms)" / "[Main] <step> FAILED: ..."
	-- (the test scripts start in parallel with Main: wait until its last step, GameService.start, reported)
	local okLines, failedLines, lastSeen = 0, {}, false
	local waitUntil = os.clock() + 30
	repeat
		okLines, failedLines, lastSeen = 0, {}, false
		local okHist, history = pcall(function()
			return LogService:GetLogHistory()
		end)
		if okHist then
			for _, h in history do
				local m = tostring(h.message)
				if string.find(m, "^%[Main%] .- ok %(") then
					okLines += 1
				elseif string.find(m, "^%[Main%] .- FAILED") then
					table.insert(failedLines, m)
				end
				if string.find(m, "^%[Main%] GameService%.start") then
					lastSeen = true
				end
			end
		end
		if not lastSeen then
			task.wait(0.25)
		end
	until lastSeen or os.clock() > waitUntil
	ctx.check("server boot: every [Main] step ok", lastSeen and okLines > 0 and #failedLines == 0,
		string.format("%d ok, %d failed, GameService.start line %s: %s", okLines, #failedLines, if lastSeen then "seen" else "missing", table.concat(failedLines, " | ")))
	ctx.metric("serverBootStepsOk", okLines)

	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local missing = {}
	for _, name in { "Command", "State", "Events", "Ready", "Global" } do
		if remotes == nil or remotes:FindFirstChild(name) == nil then
			table.insert(missing, name)
		end
	end
	ctx.check("Remotes folder has the five remotes", #missing == 0, "missing: " .. table.concat(missing, ", "))

	-- hold: the session keeps running; count server Heartbeat
	local beats = 0
	local conn = RunService.Heartbeat:Connect(function()
		beats += 1
	end)
	local start = os.clock()
	task.wait(ctx.hold)
	conn:Disconnect()
	local hz = beats / math.max(0.001, os.clock() - start)
	ctx.metric("serverHeartbeatHz", math.floor(hz * 10 + 0.5) / 10)
	ctx.note(string.format("server Heartbeat %.1f/s over %.1f s hold", hz, os.clock() - start))

	if ctx.args.selfCheckFail then
		ctx.check("self check (selfCheckFail requested)", false, "deliberate failure requested with --args selfCheckFail")
	end
end

-- after the client half reported: the whole boot must be free of script errors
function boot.finish(ctx)
	ctx.check("no errors during boot and hold", ctx.errorCount() == 0,
		string.format("%d errors: %s", ctx.errorCount(), ctx.errorSummary(3)))
end

return boot
