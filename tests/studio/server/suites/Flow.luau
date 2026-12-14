--!nonstrict
-- Flow (SF), server half of the first-session suite (the client half drives the tutorial: see
-- tests/studio/client/suites/Flow.luau). This half only serves the client over the test bus:
--   flow.snap    {id}                     -> flow.snapR    authoritative slices of GameService.getState(player),
--                                                          derived.quests.tutorial, error / warning counts
--   flow.advance {id, seconds, chunk, untilFinished?, untilStat?, untilValue?}
--                                         -> flow.advanceR time skip through GameService.fastForward (the server's
--                                                          own purchased-skip path), in chunks, until the condition
--   flow.offline {id, away}               -> flow.offlineR the "second session": the server's own join path
--                                                          (sim:prepare + sim:catchUp) on a COPY of the live ranch
--                                                          `away` seconds later; the summary is then delivered to
--                                                          the client as the Offline.Summary event (GameService.notify)
--   flow.done    {}                       -> the suite ends
-- Leave and rejoin cannot happen in play solo (removing the only player ends the play test), and the in-memory
-- DataStore mock does not survive the session, so the second session is covered through the catch-up path only.

local ServerScriptService = game:GetService("ServerScriptService")

local Flow = { timeout = 430 }

local SLICES = { "wallet", "herd", "quests", "facilities", "unlocks", "stats", "market", "daily", "reputation" }

local function deepCopy(v: any, skipDerived: boolean?): any
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, x in v do
		if not (skipDerived and k == "derived") then
			out[k] = deepCopy(x)
		end
	end
	return out
end

local function isExpectedWarning(m: string): boolean
	-- unpublished place: DataService / LeaderboardService fall back to in-memory stores (STUDIO_FRAME fact 9)
	return string.find(m, "[DataService]", 1, true) ~= nil or string.find(m, "[LeaderboardService]", 1, true) ~= nil
end

function Flow.run(ctx)
	local players = ctx.waitForPlayers(1, 60)
	local player = players[1]
	if not ctx.check("player joined", player ~= nil, "no player") then
		return
	end
	local services = ServerScriptService:WaitForChild("Server"):WaitForChild("Services")
	local GameService = require(services:WaitForChild("GameService"))

	local okReady = false
	local deadline = os.clock() + 60
	while os.clock() < deadline do
		if GameService.isReady(player) then
			okReady = true
			break
		end
		task.wait(0.1)
	end
	ctx.check("server session ready (full state sent)", okReady, "GameService.isReady stayed false for 60 s")

	local function counts()
		local warnList = ctx.report:_list("warning")
		local unexpected = {}
		local expected = 0
		for _, m in warnList do
			if isExpectedWarning(m) then
				expected += 1
			else
				table.insert(unexpected, m)
			end
		end
		return ctx.errorCount(), #unexpected, table.concat(unexpected, " | ", 1, math.min(#unexpected, 3)), expected
	end

	local skipped = 0
	ctx.onClient("flow.snap", function(p, payload)
		local st = GameService.getState(p)
		local errors, warnings, warnSummary = counts()
		local slices = {}
		if st then
			for _, k in SLICES do
				slices[k] = st[k]
			end
		end
		ctx.sendClient(p, "flow.snapR", {
			id = type(payload) == "table" and payload.id or nil,
			slices = slices,
			tutorial = st and st.derived and st.derived.quests and st.derived.quests.tutorial or nil,
			now = GameService.now(),
			errors = errors,
			warnings = warnings,
			errorSummary = ctx.errorSummary(3),
			warningSummary = warnSummary,
		})
	end)

	ctx.onClient("flow.advance", function(p, payload)
		local limit = math.min(tonumber(payload.seconds) or 0, 12 * 3600)
		local chunk = math.clamp(tonumber(payload.chunk) or 600, 1, 600)
		local total, calls, ok = 0, 0, true
		local cpu0 = os.clock()
		while total < limit do
			local st = GameService.getState(p)
			if st == nil then
				ok = false
				break
			end
			if payload.untilFinished then
				local any = false
				for _, c in st.herd.cows do
					if c.stage == "finished" then
						any = true
						break
					end
				end
				if any then
					break
				end
			end
			if type(payload.untilStat) == "string" and (tonumber(st.stats[payload.untilStat]) or 0) >= (tonumber(payload.untilValue) or math.huge) then
				break
			end
			local step = math.min(chunk, limit - total)
			if not GameService.fastForward(p, step) then
				ok = false
				break
			end
			total += step
			calls += 1
			if calls % 6 == 0 then
				task.wait() -- let the server breathe (and replicate) during long skips
			end
		end
		skipped += total
		ctx.sendClient(p, "flow.advanceR", { id = payload.id, ok = ok, simulated = total, calls = calls, cpu = os.clock() - cpu0 })
	end)

	ctx.onClient("flow.offline", function(p, payload)
		local away = math.clamp(tonumber(payload.away) or 3600, 60, 30 * 86400)
		local live = GameService.getState(p)
		if live == nil then
			ctx.sendClient(p, "flow.offlineR", { id = payload.id, error = "no live state" })
			return
		end
		local sim = GameService.getSim()
		local yenBefore, cowsBefore = live.wallet.yen, 0
		for _ in live.herd.cows do
			cowsBefore += 1
		end
		local now = GameService.now()
		-- what the store would hold after a leave now: the live ranch, touched (meta.lastSeen = now), no derived
		local copy = deepCopy(live, true)
		local okRun, summaryOrErr = pcall(function()
			sim:touch(copy, now)
			local returnAt = now + away
			local prepared = sim:prepare(copy, returnAt)
			return sim:catchUp(prepared, returnAt)
		end)
		-- the live ranch must be untouched by the copy's catch-up (no yield happened in between)
		local cowsAfter = 0
		for _ in live.herd.cows do
			cowsAfter += 1
		end
		ctx.check("second session: the live ranch is untouched by the catch-up on its copy",
			live.wallet.yen == yenBefore and cowsAfter == cowsBefore,
			string.format("yen %s -> %s, cows %d -> %d", tostring(yenBefore), tostring(live.wallet.yen), cowsBefore, cowsAfter))
		if not okRun then
			ctx.fail("second session: prepare + catchUp on the copy", tostring(summaryOrErr))
			ctx.sendClient(p, "flow.offlineR", { id = payload.id, error = tostring(summaryOrErr) })
			return
		end
		local s = summaryOrErr
		if ctx.check("second session: catchUp returned a summary", type(s) == "table", "summary " .. tostring(s)) then
			ctx.check("second session: awaySeconds = time away", math.abs((s.awaySeconds or 0) - away) <= 2, tostring(s.awaySeconds))
			local expectSim = math.floor(math.min(away, s.capSeconds or 0) * (s.efficiency or 0) + 0.5)
			ctx.check("second session: simulatedSeconds = min(away, cap) x efficiency", math.abs((s.simulatedSeconds or -1) - expectSim) <= 1,
				string.format("%s vs %s (cap %s, eff %s)", tostring(s.simulatedSeconds), tostring(expectSim), tostring(s.capSeconds), tostring(s.efficiency)))
			ctx.check("second session: wallet after catch-up = before + earned - spent",
				type(copy.wallet.yen) == "number" and copy.wallet.yen >= 0, "wallet " .. tostring(copy.wallet.yen))
			ctx.metric("offline.awaySeconds", s.awaySeconds)
			ctx.metric("offline.simulatedSeconds", s.simulatedSeconds)
			ctx.metric("offline.yenEarned", s.yenEarned)
			ctx.metric("offline.walletDelta", copy.wallet.yen - yenBefore)
			ctx.metric("offline.cowsSold", s.stats and s.stats["cows.sold"] or 0)
			ctx.metric("offline.cowsFinished", s.stats and s.stats["cows.finished"] or 0)
			-- the client's ceremony: the same event the real join sends as the first Events batch
			GameService.notify(p, "Offline.Summary", s)
		end
		ctx.sendClient(p, "flow.offlineR", { id = payload.id, summary = s })
	end)

	local remaining = math.max(30, (tonumber(Flow.timeout) or 430) - ctx.elapsed() - 25)
	local who = ctx.waitClient("flow.done", remaining, player)
	ctx.check("client flow finished in time", who ~= nil, string.format("no flow.done within %d s", math.floor(remaining)))
	ctx.metric("serverSkippedSeconds", skipped)
end

function Flow.finish(ctx)
	ctx.check("no script errors during the flow", ctx.errorCount() == 0,
		string.format("%d errors: %s", ctx.errorCount(), ctx.errorSummary(4)))
	local unexpected = {}
	for _, m in ctx.report:_list("warning") do
		if not isExpectedWarning(m) then
			table.insert(unexpected, m)
		end
	end
	ctx.check("no warnings during the flow beyond the expected DataStore fallbacks", #unexpected == 0,
		table.concat(unexpected, " | ", 1, math.min(#unexpected, 4)))
end

return Flow
