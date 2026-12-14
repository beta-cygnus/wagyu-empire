--!nonstrict
-- multi (SM), server half: several real players on one real server (StudioTestService:ExecuteMultiplayerTestAsync,
-- one Studio process per client).   node tools/studio/run.mjs --suite multi --mode multi --players 3
--
-- 1. every player joins, gets a plot (attributes, sign) and a living character standing on its own ranch; join
--    time per player (server PlayerAdded, server session ready, client ready)
-- 2. every client sees every other player's ranch headline (plot Owner/Summary attributes, its client world plot,
--    the Social list through Server.GetSocial)                                  [client half]
-- 3. server Heartbeat (and each client's Heartbeat / RenderStepped) with all players connected
-- 4. the LAST player to join buys the starter calf through the real Command remote; the server state, the plot
--    Summary and every other client's headline follow                           [client half]
-- 5. a server-wide announcement (GameService.broadcast, Global "Milestone") reaches every client exactly once and
--    shows once in its HUD ticker                                              [client half]
-- 6. the buyer leaves (its client reports first, then the server kicks it): PlayerRemoving, session gone, plot
--    vacant on the server (attributes, sign, valley board) and on every remaining client
-- 7. finish: errors and warnings per process (server, client, client2, client3); no errors anywhere
-- Test args: hold (s, measurement window, clamped 5..20), noLeave (skip step 6).
-- Protocol (bus topics): server -> client "multi.roster", "multi.do" { kind = measure|buy|watch|arm|leave|
-- watchLeave|end, ... }; client -> server "multi.seen", "multi.measured", "multi.bought", "multi.watched",
-- "multi.armed", "multi.globalSeen", "multi.leaving", "multi.leaveSeen".

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local multi = { timeout = 330 }

local function r1(x: number): number
	return math.floor(x * 10 + 0.5) / 10
end

local function waitUntil(timeout: number, pred: () -> any): boolean
	local deadline = os.clock() + timeout
	repeat
		local ok, v = pcall(pred)
		if ok and v then
			return true
		end
		task.wait(0.1)
	until os.clock() > deadline
	local ok, v = pcall(pred)
	return ok and v and true or false
end

local function plotModel(i: any): Model?
	local world = workspace:FindFirstChild("World")
	local plots = world and world:FindFirstChild("Plots")
	return plots and plots:FindFirstChild("Plot" .. tostring(i)) or nil
end

local function decodeSummary(model: Instance?): any?
	local raw = model and model:GetAttribute("Summary")
	if type(raw) ~= "string" or raw == "" then
		return nil
	end
	local ok, v = pcall(function()
		return HttpService:JSONDecode(raw)
	end)
	return if ok and type(v) == "table" then v else nil
end

local function texts(inst: Instance?): string
	local out = {}
	if inst then
		for _, d in inst:GetDescendants() do
			if (d:IsA("TextLabel") or d:IsA("TextButton")) and d.Text ~= "" then
				table.insert(out, d.Text)
			end
		end
	end
	return table.concat(out, " | ")
end

local function countKeys(t: any): number
	local n = 0
	if type(t) == "table" then
		for _ in t do
			n += 1
		end
	end
	return n
end

-- waits for one message on topic from each player in list; returns { [player] = payload }
local function collect(ctx, topic: string, list: { Player }, timeout: number): ({ [Player]: any }, number)
	local got, n = {}, 0
	local deadline = os.clock() + timeout
	for _, p in list do
		local remaining = deadline - os.clock()
		if remaining > 0 then
			local from, payload = ctx.waitClient(topic, remaining, p)
			if from then
				got[p] = if payload == nil then true else payload
				n += 1
			end
		end
	end
	return got, n
end

local function missingNames(got: { [Player]: any }, list: { Player }): string
	local out = {}
	for _, p in list do
		if got[p] == nil then
			table.insert(out, p.Name)
		end
	end
	return if #out == 0 then "none" else table.concat(out, ", ")
end

function multi.run(ctx)
	local want = math.max(1, ctx.expectedPlayers)
	local GameService = require(ServerScriptService:WaitForChild("Server"):WaitForChild("Services"):WaitForChild("GameService"))

	-- join timing (the test script starts with the server, before any player joins)
	local join: { [Player]: any } = {}
	local function track(p: Player)
		if join[p] then
			return
		end
		local info = { added = ctx.elapsed() }
		join[p] = info
		task.spawn(function()
			local deadline = os.clock() + 180
			while os.clock() < deadline and p.Parent ~= nil do
				if GameService.isReady(p) then
					info.ready = ctx.elapsed()
					return
				end
				task.wait(0.05)
			end
		end)
	end
	local addConn = Players.PlayerAdded:Connect(track)
	for _, p in Players:GetPlayers() do
		track(p)
	end

	---------------------------------------------------------------------------------- 1. join, plot, character
	local players = ctx.waitForPlayers(want, 150)
	ctx.check(string.format("%d players joined", want), #players >= want, string.format("%d of %d after 150 s", #players, want))
	local allReady, infos = ctx.waitClientReady(150, want)
	local reasons = {}
	for _, info in infos do
		if not info.ready then
			table.insert(reasons, tostring(info.reason))
		end
	end
	ctx.check("every game client ready (loading screen gone, HUD present)", allReady,
		if #infos == 0 then "no client reported" else string.format("%d reported: %s", #infos, table.concat(reasons, " | ")))
	players = Players:GetPlayers()
	for _, p in players do
		track(p)
	end
	local sessionsReady = waitUntil(30, function()
		for _, p in players do
			if not GameService.isReady(p) then
				return false
			end
		end
		return true
	end)
	ctx.check("every player has a ready game session (full state sent)", sessionsReady, "GameService.isReady false for some player after 30 s")
	addConn:Disconnect()

	table.sort(players, function(a, b)
		return (join[a] and join[a].added or 0) < (join[b] and join[b].added or 0)
	end)
	for i, p in players do
		local j = join[p] or {}
		local ci = ctx.clientReady(p) or {}
		ctx.metric(string.format("join%d.%s", i, p.Name), string.format("PlayerAdded %.1fs, session ready %ss, client ready %ss after its script (client time %ss)",
			j.added or -1, if j.ready then tostring(r1(j.ready)) else "never", tostring(ci.seconds), tostring(ci.sinceJoin)))
	end

	-- client process names used by the framework ("client", "client2", ...) in order of sys.hello
	local sideOf = {}
	local nHello = 0
	for _, m in ctx.bus.all("sys.hello") do
		if m.player and sideOf[m.player] == nil then
			nHello += 1
			sideOf[m.player] = if nHello == 1 then "client" else "client" .. nHello
		end
	end
	local sides = {}
	for _, p in players do
		table.insert(sides, string.format("%s=%s", tostring(sideOf[p]), p.Name))
	end
	ctx.note("client processes: " .. table.concat(sides, ", "))

	local usedPlots = {}
	local roster = {}
	for _, p in players do
		local idx = p:GetAttribute("PlotIndex")
		local okPlot = type(idx) == "number" and idx == GameService.getPlot(p) and not usedPlots[idx]
		ctx.check(p.Name .. ": owns a plot of its own", okPlot,
			string.format("PlotIndex=%s GameService.getPlot=%s taken before=%s", tostring(idx), tostring(GameService.getPlot(p)), tostring(idx and usedPlots[idx])))
		if type(idx) == "number" then
			usedPlots[idx] = p.Name
		end
		local model = plotModel(idx)
		ctx.check(p.Name .. ": plot attributes name the owner",
			model ~= nil and model:GetAttribute("OwnerUserId") == p.UserId and model:GetAttribute("OwnerName") == p.DisplayName,
			string.format("Plot%s OwnerUserId=%s OwnerName=%s", tostring(idx), tostring(model and model:GetAttribute("OwnerUserId")), tostring(model and model:GetAttribute("OwnerName"))))
		local sign = model and model:FindFirstChild("Sign")
		ctx.check(p.Name .. ": ranch sign shows the owner", string.find(texts(sign), p.DisplayName, 1, true) ~= nil, "sign texts: " .. texts(sign))
		local okChar = waitUntil(20, function()
			local c = p.Character
			local hum = c and c:FindFirstChildOfClass("Humanoid")
			return c ~= nil and c:FindFirstChild("HumanoidRootPart") ~= nil and hum ~= nil and hum.Health > 0
		end)
		ctx.check(p.Name .. ": has a living character", okChar, "no Character with HumanoidRootPart and a living Humanoid after 20 s")
		local anchors = model and model:FindFirstChild("Anchors")
		local spawnPart = anchors and anchors:FindFirstChild("Spawn")
		local dist = math.huge
		waitUntil(10, function()
			local hrp = p.Character and p.Character:FindFirstChild("HumanoidRootPart")
			if hrp and spawnPart then
				local d = hrp.Position - spawnPart.Position
				dist = Vector3.new(d.X, 0, d.Z).Magnitude
			end
			return dist < 15
		end)
		ctx.check(p.Name .. ": character stands on its own ranch", dist < 15, string.format("%.1f studs from Plot%s.Anchors.Spawn", dist, tostring(idx)))
		local summary = nil
		waitUntil(10, function()
			summary = decodeSummary(model)
			return summary ~= nil
		end)
		ctx.check(p.Name .. ": ranch headline (Summary) published", summary ~= nil, "Summary attribute empty after 10 s")
		table.insert(roster, {
			userId = p.UserId,
			name = p.Name,
			displayName = p.DisplayName,
			plot = idx,
			cowCount = summary and summary.cowCount or 0,
		})
	end

	---------------------------------------------------------------------------------- 2. headlines seen by everyone
	ctx.sendClient(nil, "multi.roster", roster)
	local seen, nSeen = collect(ctx, "multi.seen", players, 60)
	ctx.check("every client checked the other ranches", nSeen == #players, "no answer from: " .. missingNames(seen, players))

	---------------------------------------------------------------------------------- 3. Heartbeat with all players
	local window = math.clamp(tonumber(ctx.hold) or 10, 5, 20)
	ctx.sendClient(nil, "multi.do", { kind = "measure", seconds = window })
	local beats = 0
	local hb = RunService.Heartbeat:Connect(function()
		beats += 1
	end)
	local start = os.clock()
	task.wait(window)
	hb:Disconnect()
	local hz = beats / math.max(0.001, os.clock() - start)
	ctx.metric(string.format("serverHeartbeatHz.%dplayers", #Players:GetPlayers()), r1(hz))
	ctx.note(string.format("server Heartbeat %.1f/s over %.1f s with %d players", hz, os.clock() - start, #Players:GetPlayers()))
	ctx.check("server Heartbeat at least 30/s with every player connected", hz >= 30, string.format("%.1f/s", hz))
	collect(ctx, "multi.measured", players, 15)

	---------------------------------------------------------------------------------- 4. the buyer progresses
	local buyer = players[#players]
	local others = {}
	for _, p in players do
		if p ~= buyer then
			table.insert(others, p)
		end
	end
	local buyerPlot = buyer:GetAttribute("PlotIndex")
	local state = GameService.getState(buyer)
	local herd = state and state.herd
	local offerId = nil
	if herd and type(herd.offers) == "table" then
		for id, o in herd.offers do
			if type(o) == "table" and o.starter == true then
				offerId = id
			end
		end
	end
	local cowsBefore = countKeys(herd and herd.cows)
	ctx.check("buyer has the starter calf offer", offerId ~= nil, "no offer with starter = true in state.herd.offers (" .. countKeys(herd and herd.offers) .. " offers)")
	local baseline = 0
	for _, r in roster do
		if r.userId == buyer.UserId then
			baseline = r.cowCount
		end
	end
	if offerId then
		local t0 = os.clock()
		ctx.sendClient(buyer, "multi.do", { kind = "buy", offerId = offerId })
		local _, bought = ctx.waitClient("multi.bought", 25, buyer)
		ctx.check("buyer: Herd.BuyCalf through the real Command remote succeeded", type(bought) == "table" and bought.ok == true,
			"client answer: " .. (if type(bought) == "table" then tostring(bought.result) else "none in 25 s"))
		local okState = waitUntil(5, function()
			local s = GameService.getState(buyer)
			return s ~= nil and countKeys(s.herd and s.herd.cows) == cowsBefore + 1
		end)
		ctx.check("server state of the buyer holds the new calf", okState, string.format("cows before %d", cowsBefore))
		local okSummary = waitUntil(12, function()
			local s = decodeSummary(plotModel(buyerPlot))
			return s ~= nil and s.cowCount == baseline + 1
		end)
		ctx.check("buyer's ranch headline (Summary) shows the calf", okSummary,
			"Summary now: " .. tostring(plotModel(buyerPlot) and plotModel(buyerPlot):GetAttribute("Summary")))
		ctx.metric("headlineUpdateSeconds.server", r1(os.clock() - t0))
		if #others > 0 then
			for _, p in others do
				ctx.sendClient(p, "multi.do", { kind = "watch", userId = buyer.UserId, name = buyer.DisplayName, plot = buyerPlot, cowCount = baseline + 1 })
			end
			local watched, nW = collect(ctx, "multi.watched", others, 45)
			ctx.check("every other client watched the buyer's headline", nW == #others, "no answer from: " .. missingNames(watched, others))
		end
	end

	---------------------------------------------------------------------------------- 5. server-wide announcement
	ctx.sendClient(nil, "multi.do", { kind = "arm", userId = buyer.UserId, name = buyer.DisplayName })
	local armed, nArmed = collect(ctx, "multi.armed", players, 15)
	ctx.check("every client armed for the announcement", nArmed == #players, "no answer from: " .. missingNames(armed, players))
	GameService.broadcast("Milestone", { userId = buyer.UserId, name = buyer.DisplayName, what = "tier", value = 5 })
	local gseen, nG = collect(ctx, "multi.globalSeen", players, 30)
	ctx.check("every client reported on the announcement", nG == #players, "no answer from: " .. missingNames(gseen, players))

	---------------------------------------------------------------------------------- 6. a player leaves
	if ctx.args.noLeave or #players < 2 then
		ctx.note("leave not tested (" .. (if ctx.args.noLeave then "noLeave" else "only one player") .. ")")
	else
		local leaver = buyer
		local leaverId, leaverName, leaverPlot = leaver.UserId, leaver.DisplayName, leaver:GetAttribute("PlotIndex")
		ctx.sendClient(leaver, "multi.do", { kind = "leave" })
		ctx.waitClient("multi.leaving", 20, leaver)
		-- its client suite result must be in before it goes (the framework collects results after run)
		local resultIn = waitUntil(20, function()
			for _, m in ctx.bus.all("sys.result") do
				if m.player == leaver then
					return true
				end
			end
			return false
		end)
		ctx.check("leaving client delivered its results first", resultIn, "no sys.result from the leaver in 20 s")
		local removedAt = nil
		local kickAt = ctx.elapsed()
		local rc = Players.PlayerRemoving:Connect(function(p)
			if p == leaver then
				removedAt = ctx.elapsed()
			end
		end)
		leaver:Kick("Studio multi test: this player leaves on purpose")
		local gone = waitUntil(15, function()
			return Players:GetPlayerByUserId(leaverId) == nil
		end)
		rc:Disconnect()
		ctx.check("leaver removed from the server (PlayerRemoving)", gone, "still in Players after 15 s")
		if removedAt then
			ctx.metric("leave.playerRemovingSeconds", r1(removedAt - kickAt))
		end
		local model = plotModel(leaverPlot)
		local okVacant = waitUntil(15, function()
			return model ~= nil and model:GetAttribute("OwnerUserId") == 0 and model:GetAttribute("OwnerName") == ""
				and model:GetAttribute("Summary") == ""
		end)
		ctx.check("leaver's plot released on the server (owner 0, name and Summary empty)", okVacant,
			string.format("Plot%s OwnerUserId=%s OwnerName=%s Summary=%s", tostring(leaverPlot), tostring(model and model:GetAttribute("OwnerUserId")),
				tostring(model and model:GetAttribute("OwnerName")), tostring(model and model:GetAttribute("Summary"))))
		local okSign = waitUntil(5, function()
			return string.find(texts(model and model:FindFirstChild("Sign")), "Unclaimed", 1, true) ~= nil
		end)
		ctx.check("leaver's ranch sign reads Unclaimed", okSign, "sign texts: " .. texts(model and model:FindFirstChild("Sign")))
		local okSession = waitUntil(15, function()
			for _, p in GameService.loadedPlayers() do
				if p.UserId == leaverId then
					return false
				end
			end
			return true
		end)
		ctx.check("leaver's game session ended", okSession, "still in GameService.loadedPlayers after 15 s")
		local town = workspace:FindFirstChild("World") and workspace.World:FindFirstChild("Town")
		local boards = town and town:FindFirstChild("Leaderboards")
		local valley = boards and boards:FindFirstChild("Board_valley")
		local okBoard = waitUntil(12, function()
			local t = texts(valley)
			return t ~= "" and string.find(t, leaverName, 1, true) == nil
		end)
		ctx.check("valley board dropped the leaver", okBoard, "board texts: " .. texts(valley))
		local stay = {}
		for _, p in players do
			if p ~= leaver and p.Parent ~= nil then
				table.insert(stay, p)
			end
		end
		for _, p in stay do
			ctx.sendClient(p, "multi.do", { kind = "watchLeave", userId = leaverId, name = leaverName, plot = leaverPlot })
		end
		local ls, nL = collect(ctx, "multi.leaveSeen", stay, 40)
		ctx.check("every remaining client checked the released plot", nL == #stay, "no answer from: " .. missingNames(ls, stay))
	end

	---------------------------------------------------------------------------------- end of the client suites
	ctx.sendClient(nil, "multi.do", { kind = "end" })
end

-- after every client result was merged: errors and warnings per process, and no errors anywhere
function multi.finish(ctx)
	local per = {}
	for kind, bucket in ctx.report.logs do
		for _, e in bucket do
			for src, n in e do
				if src ~= "order" and type(n) == "number" then
					local base = string.gsub(src, "%-sc$", "")
					per[base] = per[base] or { error = {}, warning = {} }
					-- MessageOut and ScriptContext.Error report one error twice: per message the larger count
					per[base][kind][e] = math.max(per[base][kind][e] or 0, n)
				end
			end
		end
	end
	local names = {}
	for side in per do
		table.insert(names, side)
	end
	table.sort(names)
	local parts = {}
	for _, side in names do
		local ne, nw = 0, 0
		for _, n in per[side].error do
			ne += n
		end
		for _, n in per[side].warning do
			nw += n
		end
		table.insert(parts, string.format("%s errors=%d warnings=%d", side, ne, nw))
	end
	ctx.note("log messages per process: " .. (if #parts == 0 then "none" else table.concat(parts, "; ")))
	ctx.check("no script errors on the server or any client", ctx.errorCount() == 0,
		string.format("%d errors: %s", ctx.errorCount(), ctx.errorSummary(5)))
end

return multi
