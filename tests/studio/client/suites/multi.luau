--!nonstrict
-- multi (SM), client half: runs on every client of a multiplayer test and follows the server's instructions
-- (protocol in tests/studio/server/suites/multi.luau). Checks what THIS client sees of the other players: their
-- ranch headline (replicated plot attributes and Summary, the client world plot, the Social list through
-- Server.GetSocial), the buyer's progress, the server-wide announcement (Global remote, HUD ticker) and a leaver's
-- plot being released. Buys the starter calf through the real Command remote when told to.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local multi = { timeout = 330 }

local function r1(x: number): number
	return math.floor(x * 10 + 0.5) / 10
end

local function waitUntil(timeout: number, pred: () -> any, step: number?): boolean
	local deadline = os.clock() + timeout
	repeat
		local ok, v = pcall(pred)
		if ok and v then
			return true
		end
		task.wait(step or 0.1)
	until os.clock() > deadline
	local ok, v = pcall(pred)
	return ok and v and true or false
end

local function plotModel(i: any): Model?
	local world = workspace:FindFirstChild("World")
	local plots = world and world:FindFirstChild("Plots")
	return plots and plots:FindFirstChild("Plot" .. tostring(i)) or nil
end

local function clientPlot(i: any): Instance?
	local cw = workspace:FindFirstChild("ClientWorld")
	local plots = cw and cw:FindFirstChild("Plots")
	return plots and plots:FindFirstChild("Plot" .. tostring(i)) or nil
end

local function cowModels(i: any): { Instance }
	local p = clientPlot(i)
	local cows = p and p:FindFirstChild("Cows")
	return if cows then cows:GetChildren() else {}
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

function multi.run(ctx)
	local me = ctx.player
	local remotes = ReplicatedStorage:WaitForChild("Remotes", 60)
	local globalRemote = remotes and remotes:WaitForChild("Global", 30)
	local commandRemote = remotes and remotes:WaitForChild("Command", 30)
	ctx.check("Remotes.Global and Remotes.Command exist", globalRemote ~= nil and commandRemote ~= nil, "missing remote(s)")

	-- every Global this client receives, from the start of the suite
	local globals = {}
	if globalRemote then
		globalRemote.OnClientEvent:Connect(function(kind, payload)
			table.insert(globals, { kind = kind, payload = payload, t = os.clock() })
		end)
	end

	local function command(name: string, args: any): (boolean, any)
		if commandRemote == nil then
			return false, "no Command remote"
		end
		local okCall, ok, result = pcall(function()
			return commandRemote:InvokeServer(name, args)
		end)
		if not okCall then
			return false, "InvokeServer threw: " .. tostring(ok)
		end
		return ok == true, result
	end

	-- the Social list (Server.GetSocial): { [userId] = SocialPlayer }
	local function social(): ({ [number]: any }?, string?)
		local ok, result = command("Server.GetSocial", {})
		if not ok or type(result) ~= "table" or type(result.players) ~= "table" then
			return nil, tostring(result)
		end
		local out = {}
		for _, sp in result.players do
			if type(sp) == "table" and type(sp.userId) == "number" then
				out[sp.userId] = sp
			end
		end
		return out, nil
	end

	local info = ctx.waitReady()
	if not ctx.check("game client ready", info.ready, info.reason) then
		return
	end

	---------------------------------------------------------------------------------- headlines of the others
	local roster = ctx.wait("multi.roster", 240)
	if not ctx.check("roster arrived from the server", type(roster) == "table", "no multi.roster in 240 s") then
		return
	end
	local myPlot = nil
	for _, r in roster do
		if r.userId == me.UserId then
			myPlot = r.plot
		end
	end
	ctx.check("own plot is marked local in the client world", waitUntil(10, function()
		local cp = clientPlot(myPlot)
		return cp ~= nil and cp:GetAttribute("IsLocal") == true
	end), "ClientWorld.Plots.Plot" .. tostring(myPlot) .. " IsLocal=" .. tostring(clientPlot(myPlot) and clientPlot(myPlot):GetAttribute("IsLocal")))
	local seenOthers = 0
	for _, r in roster do
		if r.userId ~= me.UserId then
			local model = plotModel(r.plot)
			local okAttr = waitUntil(15, function()
				return model ~= nil and model:GetAttribute("OwnerUserId") == r.userId and model:GetAttribute("OwnerName") == r.displayName
					and decodeSummary(model) ~= nil
			end)
			local s = decodeSummary(model)
			ctx.check(string.format("sees %s's ranch headline (Plot%s owner, name, Summary)", r.name, tostring(r.plot)), okAttr,
				string.format("OwnerUserId=%s OwnerName=%s Summary=%s", tostring(model and model:GetAttribute("OwnerUserId")),
					tostring(model and model:GetAttribute("OwnerName")), tostring(model and model:GetAttribute("Summary"))))
			if s then
				ctx.check(string.format("%s's headline shows its herd size", r.name), s.cowCount == r.cowCount,
					string.format("client Summary cowCount=%s, server %s", tostring(s.cowCount), tostring(r.cowCount)))
			end
			local okCw = waitUntil(10, function()
				local cp = clientPlot(r.plot)
				return cp ~= nil and cp:GetAttribute("OwnerUserId") == r.userId and cp:GetAttribute("IsLocal") ~= true
			end)
			ctx.check(string.format("client world shows %s's plot as a neighbour's", r.name), okCw,
				string.format("ClientWorld Plot%s OwnerUserId=%s IsLocal=%s", tostring(r.plot), tostring(clientPlot(r.plot) and clientPlot(r.plot):GetAttribute("OwnerUserId")),
					tostring(clientPlot(r.plot) and clientPlot(r.plot):GetAttribute("IsLocal"))))
			seenOthers += 1
		end
	end
	local list, err = social()
	local missing = {}
	if list then
		for _, r in roster do
			local sp = list[r.userId]
			if sp == nil or sp.plot ~= r.plot then
				table.insert(missing, string.format("%s (plot %s)", r.name, tostring(sp and sp.plot)))
			end
		end
	end
	ctx.check("Social list (Server.GetSocial) has every player with its plot", list ~= nil and #missing == 0,
		if list == nil then "GetSocial failed: " .. tostring(err) else "missing or wrong plot: " .. table.concat(missing, ", "))
	ctx.send("multi.seen", { others = seenOthers })

	---------------------------------------------------------------------------------- instructions
	while true do
		local msg = ctx.wait("multi.do", 240)
		if type(msg) ~= "table" then
			ctx.fail("instructions from the server", "no multi.do message in 240 s")
			return
		end
		local kind = msg.kind
		if kind == "end" then
			return
		elseif kind == "measure" then
			local beats, frames = 0, 0
			local c1 = RunService.Heartbeat:Connect(function()
				beats += 1
			end)
			local c2 = RunService.RenderStepped:Connect(function()
				frames += 1
			end)
			local start = os.clock()
			task.wait(tonumber(msg.seconds) or 10)
			c1:Disconnect()
			c2:Disconnect()
			local span = math.max(0.001, os.clock() - start)
			ctx.metric(me.Name .. ".heartbeatHz", r1(beats / span))
			ctx.metric(me.Name .. ".renderHz", r1(frames / span))
			local cam = workspace.CurrentCamera
			if cam then
				ctx.metric(me.Name .. ".viewport", string.format("%dx%d", cam.ViewportSize.X, cam.ViewportSize.Y))
			end
			ctx.send("multi.measured", { hz = r1(beats / span) })
		elseif kind == "buy" then
			local t0 = os.clock()
			local ok, result = command("Herd.BuyCalf", { offerId = msg.offerId })
			ctx.check("bought the starter calf through the Command remote (Herd.BuyCalf)", ok,
				"reply: " .. (if type(result) == "table" then HttpService:JSONEncode(result) else tostring(result)))
			ctx.metric(me.Name .. ".buyCalfReplySeconds", r1(os.clock() - t0))
			ctx.send("multi.bought", {
				ok = ok,
				result = if type(result) == "table" then tostring(result.cowId) .. " for " .. tostring(result.price) else tostring(result),
			})
			local okOwn = waitUntil(10, function()
				for _, m in cowModels(myPlot) do
					if m:GetAttribute("Own") == true then
						return true
					end
				end
				return false
			end)
			ctx.check("own calf appears on own pasture", okOwn, string.format("%d cow models on Plot%s", #cowModels(myPlot), tostring(myPlot)))
		elseif kind == "watch" then
			local t0 = os.clock()
			local model = plotModel(msg.plot)
			local okSummary = waitUntil(15, function()
				local s = decodeSummary(model)
				return s ~= nil and s.cowCount == msg.cowCount
			end)
			local summarySeconds = r1(os.clock() - t0)
			ctx.check(string.format("%s's headline follows its progress (Summary cowCount %s)", msg.name, tostring(msg.cowCount)), okSummary,
				"Summary now: " .. tostring(model and model:GetAttribute("Summary")))
			ctx.metric(me.Name .. ".headlineUpdateSeconds", summarySeconds)
			local okModel = waitUntil(15, function()
				return #cowModels(msg.plot) >= msg.cowCount
			end)
			ctx.check(string.format("%s's calf is visible on its pasture", msg.name), okModel,
				string.format("%d cow models on ClientWorld Plot%s", #cowModels(msg.plot), tostring(msg.plot)))
			local herdNow = nil
			local okSocial = waitUntil(12, function()
				local l = social()
				herdNow = l and l[msg.userId] and l[msg.userId].herd
				return herdNow == msg.cowCount
			end, 1.5)
			ctx.check(string.format("Social list shows %s with %s head", msg.name, tostring(msg.cowCount)), okSocial, "herd=" .. tostring(herdNow))
			ctx.send("multi.watched", { summarySeconds = summarySeconds })
		elseif kind == "arm" then
			local from = #globals
			local expected = tostring(msg.name) .. "'s brand is now International"
			local hud = ctx.playerGui:FindFirstChild("WE_Hud")
			local ticker = hud and hud:FindFirstChild("Ticker", true)
			local line = ticker and ticker:FindFirstChild("Line")
			local hits = 0
			local conn = nil
			if line and line:IsA("TextLabel") then
				conn = line:GetPropertyChangedSignal("Text"):Connect(function()
					if string.find(line.Text, expected, 1, true) then
						hits += 1
					end
				end)
			end
			local armedAt = os.clock()
			ctx.send("multi.armed", {})
			local function matching(): (number, number?)
				local n, firstAt = 0, nil
				for i = from + 1, #globals do
					local g = globals[i]
					local p = g.payload
					if g.kind == "Milestone" and type(p) == "table" and p.userId == msg.userId and p.what == "tier" then
						n += 1
						firstAt = firstAt or g.t
					end
				end
				return n, firstAt
			end
			waitUntil(15, function()
				return (matching()) >= 1
			end)
			-- a duplicate or the ticker line would show within this window (pushed lines interrupt after a short beat)
			task.wait(8)
			if conn then
				conn:Disconnect()
			end
			local n, firstAt = matching()
			ctx.check("server-wide announcement arrived exactly once", n == 1, string.format("received %d times", n))
			if firstAt then
				ctx.metric(me.Name .. ".announcementSeconds", r1(firstAt - armedAt))
			end
			ctx.check("announcement shown once in the HUD ticker", line ~= nil and hits == 1,
				if line == nil then "WE_Hud Ticker.Line not found"
					else string.format("ticker showed it %d times (ticker visible=%s, text now %q)", hits, tostring(ticker.Visible), line.Text))
			ctx.send("multi.globalSeen", { n = n, ticker = hits })
		elseif kind == "leave" then
			ctx.note(me.Name .. " leaves now (the server kicks it after this result)")
			ctx.send("multi.leaving", {})
			return
		elseif kind == "watchLeave" then
			local model = plotModel(msg.plot)
			local okVacant = waitUntil(15, function()
				return model ~= nil and model:GetAttribute("OwnerUserId") == 0 and model:GetAttribute("OwnerName") == ""
					and model:GetAttribute("Summary") == ""
			end)
			ctx.check(string.format("sees %s's plot released (owner 0, name and Summary empty)", msg.name), okVacant,
				string.format("OwnerUserId=%s OwnerName=%s Summary=%s", tostring(model and model:GetAttribute("OwnerUserId")),
					tostring(model and model:GetAttribute("OwnerName")), tostring(model and model:GetAttribute("Summary"))))
			local okCw = waitUntil(10, function()
				local cp = clientPlot(msg.plot)
				return cp ~= nil and (cp:GetAttribute("OwnerUserId") or 0) == 0 and #cowModels(msg.plot) == 0
			end)
			ctx.check(string.format("client world shows %s's plot vacant, its calf gone", msg.name), okCw,
				string.format("ClientWorld Plot%s OwnerUserId=%s, %d cow models", tostring(msg.plot),
					tostring(clientPlot(msg.plot) and clientPlot(msg.plot):GetAttribute("OwnerUserId")), #cowModels(msg.plot)))
			ctx.check(string.format("%s left this client's player list", msg.name), Players:GetPlayerByUserId(msg.userId) == nil, "still listed")
			local l = social()
			ctx.check(string.format("Social list no longer has %s", msg.name), l ~= nil and l[msg.userId] == nil,
				if l == nil then "GetSocial failed" else "still listed")
			ctx.send("multi.leaveSeen", {})
		else
			ctx.note("unknown instruction " .. tostring(kind))
		end
	end
end

return multi
