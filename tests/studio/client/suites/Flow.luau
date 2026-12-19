--!nonstrict
-- Flow (SF), client half: the first session of a brand-new player on the real engine, driven through the real
-- Command remote (the wire app.Net wraps; the App table itself is private to Main.client and not reachable from
-- another LocalScript). Follows the tutorial in order as far as scripts can take it. After every step:
--   * an own replica (full + patches from the State remote, applied with Core/StateDiff exactly like ClientState)
--     equals the server's authoritative state (snapshot sent by the server half over the test bus),
--   * the HUD shows it: yen chip (Hud.Yen) = Format.yen(server yen), quest tracker (Hud.QuestTracker) names the
--     step, tutorial bubble (Tutorial.Bubble) says "Step i of N" + the step title,
--   * no new error / warning was logged on server or client.
-- Time is advanced by the server half (GameService.fastForward, the purchased time-skip path) on request.
-- Then the "second session": leave and rejoin is impossible in play solo; the server half runs the server's own
-- prepare + catchUp path on a copy of the live ranch and delivers the summary, the client checks the ceremony.
-- Run: node tools/studio/run.mjs --suite Flow --timeout 480

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Flow = { timeout = 380 }

local SLICES = { "wallet", "herd", "quests", "facilities", "unlocks", "stats", "market", "daily", "reputation" }
local STEP_BUDGET = 300 -- real seconds for the tutorial part (the rest of the time limit is for the checks after it)

---------------------------------------------------------------------------------------------- helpers

local function deepCopy(v: any): any
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, x in v do
		out[k] = deepCopy(x)
	end
	return out
end

local function deepEq(a: any, b: any, path: string, out: { string })
	if #out >= 12 then
		return
	end
	if type(a) ~= type(b) then
		table.insert(out, path .. ": " .. tostring(a) .. " vs " .. tostring(b))
		return
	end
	if type(a) == "number" then
		if a ~= b and not (a ~= a and b ~= b) and math.abs(a - b) > 1e-9 * math.max(1, math.abs(a)) then
			table.insert(out, path .. ": " .. tostring(a) .. " vs " .. tostring(b))
		end
		return
	end
	if type(a) ~= "table" then
		if a ~= b then
			table.insert(out, path .. ": " .. tostring(a) .. " vs " .. tostring(b))
		end
		return
	end
	for k, v in a do
		deepEq(v, b[k], path .. "/" .. tostring(k), out)
	end
	for k, v in b do
		if a[k] == nil then
			table.insert(out, path .. "/" .. tostring(k) .. ": nil vs " .. tostring(v))
		end
	end
end

local function round1(x: number): number
	return math.floor(x * 10 + 0.5) / 10
end

local function isVisible(g: Instance): boolean
	local cur: Instance? = g
	while cur and not cur:IsA("PlayerGui") do
		if cur:IsA("GuiObject") and not cur.Visible then
			return false
		end
		if cur:IsA("LayerCollector") and not cur.Enabled then
			return false
		end
		cur = cur.Parent
	end
	return cur ~= nil
end

local function textsUnder(root: Instance?, visibleOnly: boolean): string
	if root == nil then
		return ""
	end
	local parts = {}
	local function add(d)
		if (d:IsA("TextLabel") or d:IsA("TextButton") or d:IsA("TextBox")) and d.Text ~= "" then
			if not visibleOnly or isVisible(d) then
				table.insert(parts, d.Text)
			end
		end
	end
	add(root)
	for _, d in root:GetDescendants() do
		add(d)
	end
	return table.concat(parts, " | ")
end

---------------------------------------------------------------------------------------------- the suite

function Flow.run(ctx)
	local t0 = os.clock()
	local player = Players.LocalPlayer
	local playerGui = ctx.playerGui
	local Shared = ReplicatedStorage:WaitForChild("Shared")
	local Core = Shared:WaitForChild("Core")
	local StateDiff = require(Core:WaitForChild("StateDiff"))
	local LibFormat = require(Core:WaitForChild("Lib"):WaitForChild("Format"))
	local Config = require(Shared:WaitForChild("Config"):WaitForChild("Config"))
	local Remotes = require(Shared:WaitForChild("Net"):WaitForChild("Remotes"))
	local defs = Config.QuestDefs

	-- 0. own replica of the state, exactly as the wire delivers it ------------------------------------------------
	local replica: any = nil
	local fullCount, patchCount, applyFailures = 0, 0, {}
	local lastFullRef, sharedArgTables = nil, nil
	local events: { any } = {}
	local yenSeen: { number } = {} -- replica yen after each of the last State messages (the HUD chip may lag one)
	local stateRemote = Remotes.state()
	stateRemote.OnClientEvent:Connect(function(kind, data, _serverNow)
		if kind == "full" then
			lastFullRef = data
			replica = deepCopy(data)
			fullCount += 1
		elseif kind == "patch" and replica ~= nil then
			local ok, err = pcall(StateDiff.apply, replica, deepCopy(data))
			patchCount += 1
			if not ok then
				table.insert(applyFailures, tostring(err))
			end
		end
		if replica and replica.wallet and type(replica.wallet.yen) == "number" then
			table.insert(yenSeen, replica.wallet.yen)
			if #yenSeen > 4 then
				table.remove(yenSeen, 1)
			end
		end
	end)
	-- engine probe: do two connections of one RemoteEvent receive the same table object?
	stateRemote.OnClientEvent:Connect(function(kind, data)
		if kind == "full" and sharedArgTables == nil then
			task.defer(function()
				sharedArgTables = rawequal(data, lastFullRef)
			end)
		end
	end)
	Remotes.events().OnClientEvent:Connect(function(batch)
		if type(batch) == "table" then
			for _, e in batch do
				if type(e) == "table" and type(e.n) == "string" then
					table.insert(events, { n = e.n, p = e.p, at = os.clock() })
				end
			end
		end
	end)
	local commandRemote = Remotes.command()

	local info = ctx.waitReady()
	if not ctx.check("game client ready", info.ready, info.reason) then
		ctx.send("flow.done", {})
		return
	end
	ctx.metric("clientReadySeconds", info.seconds)

	-- the first full may have arrived before this script connected: ask for a resync (the server honours one
	-- Ready per 5 s), exactly what ClientState does after a failed patch
	local readyRemote = Remotes.ready()
	for _ = 1, 3 do
		if fullCount > 0 then
			break
		end
		readyRemote:FireServer()
		local deadline = os.clock() + 5.6
		while fullCount == 0 and os.clock() < deadline do
			task.wait(0.1)
		end
	end
	ctx.check("own replica received a full state", fullCount > 0, "no full after 3 Ready requests")
	if replica == nil then
		ctx.send("flow.done", {})
		return
	end

	-- 1. plumbing: commands, snapshots, time ---------------------------------------------------------------------
	local cmdLog = {}
	local function command(name: string, args: any?): (boolean, any)
		local okCall, ok, result = pcall(function()
			return commandRemote:InvokeServer(name, args or {})
		end)
		if not okCall then
			table.insert(cmdLog, name .. " threw " .. tostring(ok))
			return false, "Threw"
		end
		if not ok then
			table.insert(cmdLog, name .. " -> " .. tostring(result))
		end
		return ok == true, result
	end

	local snapId = 0
	local function snapshot(): any
		snapId += 1
		local id = snapId
		ctx.send("flow.snap", { id = id })
		local deadline = os.clock() + 8
		while os.clock() < deadline do
			local p = ctx.wait("flow.snapR", math.max(0.1, deadline - os.clock()))
			if p and p.id == id then
				return p
			end
		end
		return nil
	end

	local reqId = 0
	local function request(topic: string, payload: any, timeout: number): any
		reqId += 1
		payload.id = reqId
		ctx.send(topic, payload)
		local deadline = os.clock() + timeout
		while os.clock() < deadline do
			local p = ctx.wait(topic .. "R", math.max(0.1, deadline - os.clock()))
			if p and p.id == reqId then
				return p
			end
		end
		return nil
	end

	local function waitUntil(pred: () -> boolean, timeout: number): boolean
		local deadline = os.clock() + timeout
		repeat
			local ok, v = pcall(pred)
			if ok and v then
				return true
			end
			task.wait(0.1)
		until os.clock() > deadline
		return false
	end

	local function rep(): any
		return replica
	end
	local function stat(key: string): number
		local s = rep()
		return (s and s.stats and tonumber(s.stats[key])) or 0
	end
	local function yen(): number
		return (rep() and rep().wallet and rep().wallet.yen) or 0
	end
	local function tut(): any
		local s = rep()
		return s and s.derived and s.derived.quests and s.derived.quests.tutorial
	end
	local function cows(): { any }
		local out = {}
		for _, c in (rep() and rep().herd and rep().herd.cows) or {} do
			table.insert(out, c)
		end
		table.sort(out, function(a, b)
			return tostring(a.id) < tostring(b.id)
		end)
		return out
	end

	-- replica == server: compare right after a snapshot arrives; the server steps at 1 Hz and patches at <= 4 Hz,
	-- so retry until both describe the same instant (or report the differences)
	local lastErrors, lastWarnings = nil, nil
	local function compare(where: string): (boolean, any)
		local diff, snap = {}, nil
		for _ = 1, 14 do
			snap = snapshot()
			if snap == nil then
				diff = { "no snapshot from the server" }
				break
			end
			diff = {}
			for _, k in SLICES do
				deepEq(rep()[k], snap.slices[k], k, diff)
			end
			local rt = rep().derived and rep().derived.quests and rep().derived.quests.tutorial
			deepEq(rt, snap.tutorial, "derived/quests/tutorial", diff)
			if #diff == 0 then
				break
			end
			task.wait(0.27)
		end
		ctx.check(where .. ": client replica == server state", #diff == 0, table.concat(diff, "; "))
		-- no new error / warning since the previous check (client logs reach the server every 0.25 s)
		if snap then
			if lastErrors ~= nil then
				ctx.check(where .. ": no new script error", snap.errors <= lastErrors,
					string.format("%d -> %d: %s", lastErrors, snap.errors, tostring(snap.errorSummary)))
				ctx.check(where .. ": no new warning", snap.warnings <= lastWarnings,
					string.format("%d -> %d: %s", lastWarnings, snap.warnings, tostring(snap.warningSummary)))
			end
			lastErrors, lastWarnings = snap.errors, snap.warnings
		end
		return #diff == 0, snap
	end

	-- HUD readers (HintIds of G9b / G12b)
	local function hint(id: string): GuiObject?
		for _, d in playerGui:GetDescendants() do
			if d:IsA("GuiObject") and d:GetAttribute("HintId") == id then
				return d
			end
		end
		return nil
	end
	-- The yen chip must show the replicated balance. While feed is being bought the balance changes every server
	-- step (1 Hz), so accept the balance of any of the last State messages (the chip counts up over ~0.5 s).
	local function checkYenChip(where: string, _serverYen: number?)
		local got, want = "", ""
		local ok = waitUntil(function()
			local chip = hint("Hud.Yen")
			got = textsUnder(chip, true)
			if chip == nil or not isVisible(chip) then
				return false
			end
			local wants = {}
			for _, v in yenSeen do
				local w = LibFormat.yen(v)
				table.insert(wants, w)
				if string.find(got, w, 1, true) ~= nil then
					return true
				end
			end
			want = table.concat(wants, " / ")
			return false
		end, 4)
		ctx.check(where .. ": HUD yen chip shows the replicated balance", ok, "chip reads '" .. got .. "', balance of the last messages " .. want)
	end
	-- yen gained by an action = wallet delta + what feed cost in the meantime (feed is bought every server step)
	local function gainSince(yen0: number, feed0: number): number
		return (yen() - yen0) + (stat("feed.yen") - feed0)
	end
	local function checkTracker(where: string, title: string)
		local got = ""
		local ok = waitUntil(function()
			local tr = hint("Hud.QuestTracker")
			got = textsUnder(tr, true)
			return tr ~= nil and isVisible(tr) and string.find(got, title, 1, true) ~= nil
		end, 3)
		ctx.check(where .. ": quest tracker names '" .. title .. "'", ok, "tracker reads '" .. got .. "'")
	end
	local function checkBubble(where: string, entry: any, title: string): boolean
		local want = string.format("Step %d of %d", entry.index, entry.count)
		local got, visible = "", false
		local ok = waitUntil(function()
			local b = hint("Tutorial.Bubble")
			visible = b ~= nil and isVisible(b)
			got = textsUnder(b, false)
			return visible and string.find(got, want, 1, true) ~= nil and string.find(got, title, 1, true) ~= nil
		end, 3)
		ctx.check(where .. ": tutorial bubble shows '" .. want .. "' + title", ok,
			string.format("bubble visible=%s reads '%s'", tostring(visible), got))
		return ok
	end
	local function revealOpen(): boolean
		local s = hint("GradeReveal.Stamp")
		return s ~= nil and isVisible(s)
	end

	ctx.note(string.format("own replica: full messages %d before the flow; handler args shared between two connections: %s",
		fullCount, tostring(sharedArgTables)))

	-- 2. join state ----------------------------------------------------------------------------------------------
	local okJoin, snap0 = compare("join")
	local joinYen = snap0 and snap0.slices.wallet.yen or yen()
	ctx.check("join: a new ranch starts with 3,000 yen", joinYen == 3000, "yen " .. tostring(joinYen))
	checkYenChip("join", joinYen)
	local t1 = tut()
	ctx.check("join: tutorial on step 1 (tut.first_calf)", t1 and t1.questId == "tut.first_calf", "tutorial " .. tostring(t1 and t1.questId))

	-- 3. step actions -------------------------------------------------------------------------------------------
	local stepLog = {} -- { id, index, seconds, how, ok, reason }
	local reveals = {}
	local milestones = {}
	local function mark(name: string)
		if milestones[name] == nil then
			milestones[name] = round1(os.clock() - t0)
		end
	end

	local function advance(seconds: number, opts: any?): any
		local payload = { seconds = seconds, chunk = 600 }
		for k, v in (opts or {}) do
			payload[k] = v
		end
		local r = request("flow.advance", payload, 60)
		if r then
			task.wait(1.3) -- the server patches at most 4x/s and steps at 1 Hz: let the replica catch up
		end
		return r
	end

	local function cheapestOffer(): any
		local best = nil
		for _, o in (rep().herd and rep().herd.offers) or {} do
			if type(o) == "table" and type(o.price) == "number" and (best == nil or o.price < best.price) then
				best = o
			end
		end
		return best
	end
	local function freePens(): number
		local dh = rep().derived and rep().derived.herd
		return (dh and tonumber(dh.free)) or 0
	end

	local function buyCalf(reserve: number?): (boolean, string)
		local offer = cheapestOffer()
		if offer == nil then
			return false, "no calf offer in herd.offers"
		end
		if freePens() <= 0 then
			return false, "no free pen (derived.herd.free = 0)"
		end
		if yen() < offer.price + (reserve or 0) then
			return false, string.format("cannot afford the cheapest calf (%s for %s)", LibFormat.yen(yen()), LibFormat.yen(offer.price))
		end
		local n = #cows()
		local ok, res = command("Herd.BuyCalf", { offerId = offer.id })
		if not ok then
			return false, "Herd.BuyCalf " .. tostring(offer.id) .. " -> " .. tostring(res)
		end
		local arrived = waitUntil(function()
			return #cows() > n
		end, 3)
		return arrived, if arrived then "Herd.BuyCalf " .. tostring(offer.id) .. " (" .. LibFormat.yen(offer.price) .. ")" else "bought but the calf never reached the replica"
	end

	local function careActions(want: number): (boolean, string)
		local done, tried = 0, {}
		local deadline = os.clock() + 45
		while done < want and os.clock() < deadline do
			local progressed = false
			for _, cow in cows() do
				if cow.lock == nil and cow.stage ~= "finished" then
					for _, action in Config.CareActions.list do
						if done >= want then
							break
						end
						local ok, res = command("Herd.Care", { cowId = cow.id, actionId = action.id })
						if ok then
							done += 1
							progressed = true
							table.insert(tried, action.id)
						else
							tried[action.id .. ":" .. tostring(res)] = true
						end
					end
				end
			end
			if done < want and not progressed then
				task.wait(2) -- every action is cooling down (cooldowns run on the wall clock)
			end
		end
		if done < want then
			local why = {}
			for k, v in tried do
				if type(k) == "string" and v == true then
					table.insert(why, k)
				end
			end
			return false, string.format("%d of %d care actions accepted in 45 s (%s)", done, want, table.concat(why, ", "))
		end
		return true, string.format("%d x Herd.Care (%s)", done, table.concat(tried, ", "))
	end

	local function setFeedAll(feedId: string): boolean
		local okAny = false
		for _, cow in cows() do
			if cow.lock == nil then
				local ok = command("Herd.SetFeed", { feedId = feedId, cowId = cow.id })
				okAny = okAny or ok
			end
		end
		return okAny
	end

	local function betterFeed(): (boolean, string)
		local list = table.clone(Config.Feeds.list)
		table.sort(list, function(a, b)
			return (a.costPerKgMin or 0) < (b.costPerKgMin or 0)
		end)
		local target = cows()[1]
		if target == nil then
			return false, "no animal to feed"
		end
		local chosen = nil
		for _, f in list do
			if (f.costPerKgMin or 0) > 0.5 then
				local ok, res = command("Herd.SetFeed", { feedId = f.id, cowId = target.id })
				if ok then
					chosen = f.id
					break
				end
				if res == "InsufficientFunds" then
					break
				end
			end
		end
		if chosen == nil then
			return false, "no richer feed accepted by Herd.SetFeed: " .. table.concat(cmdLog, "; ", math.max(1, #cmdLog - 2))
		end
		if stat("feed.changes") > 0 then return true, "Herd.SetFeed " .. chosen end
		local r = advance(1800, { untilStat = "feed.yen", untilValue = 100, chunk = 30 })
		local okFeed = waitUntil(function()
			return stat("feed.yen") >= 100
		end, 3)
		-- a sensible player goes back to automatic feeding once the lesson is learnt (rich feed costs yen/kg/min)
		command("Herd.SetFeed", { feedId = "auto", cowId = target.id })
		return okFeed, string.format("Herd.SetFeed %s on %s, time skip %s s until feed.yen >= 100 (%s spent)", chosen, tostring(target.id),
			tostring(r and r.simulated), LibFormat.yen(stat("feed.yen")))
	end

	local function sellFinished(): (number, string)
		local sold = 0
		local parts = {}
		for _, cow in cows() do
			if cow.stage == "finished" and cow.lock == nil then
				local before = yen()
				local feed0 = stat("feed.yen")
				local sales0 = stat("sales.auction.yen")
				local evFrom = #events
				local tSell = os.clock()
				local ok, res = command("Market.SellCow", { cowId = cow.id })
				if ok then
					sold += 1
					mark("first.sale")
					local total = type(res) == "table" and tonumber(res.total) or nil
					local label = type(res) == "table" and type(res.grade) == "table" and res.grade.label or "?"
					-- the money arrives: wallet and the auction stat grow by the sale total
					local arrived = waitUntil(function()
						return total ~= nil and math.abs(gainSince(before, feed0) - total) < 1 and math.abs((stat("sales.auction.yen") - sales0) - total) < 0.5
					end, 4)
					ctx.check("sale " .. tostring(cow.id) .. ": money arrives (wallet + feed spent since = +" .. tostring(total) .. ")", arrived,
						string.format("wallet %s -> %s, feed spent +%s, auction stat +%s, result total %s", tostring(before), tostring(yen()),
							tostring(stat("feed.yen") - feed0), tostring(stat("sales.auction.yen") - sales0), tostring(total)))
					local gotEvent = waitUntil(function()
						for i = evFrom + 1, #events do
							if events[i].n == "Market.CowSold" then
								return true
							end
						end
						return false
					end, 3)
					ctx.check("sale " .. tostring(cow.id) .. ": Market.CowSold event delivered", gotEvent, "no Market.CowSold in the Events batches")
					-- the grade reveal (first one only: later ones queue behind it, it waits for a tap)
					if #reveals == 0 then
						local opened = waitUntil(revealOpen, 6)
						local tOpen = os.clock() - tSell
						task.wait(8) -- sub-scores, stamp and final price lines
						local stamp = textsUnder(hint("GradeReveal.Stamp"), true)
						local totalText = textsUnder(hint("GradeReveal.Total"), true)
						table.insert(reveals, { stamp = stamp, total = totalText, label = label, totalYen = total })
						ctx.check("grade reveal opens after the first sale", opened, "no visible GradeReveal.Stamp within 6 s")
						if opened then
							ctx.metric("revealOpenSeconds", round1(tOpen))
							ctx.check("grade reveal stamp shows the grade " .. tostring(label), string.find(stamp, tostring(label), 1, true) ~= nil, "stamp reads '" .. stamp .. "'")
							ctx.check("grade reveal total shows " .. LibFormat.yen(total or 0), total ~= nil and string.find(totalText, LibFormat.yen(total), 1, true) ~= nil,
								"total reads '" .. totalText .. "'")
						end
					end
					table.insert(parts, string.format("%s %s %s", tostring(cow.id), tostring(label), LibFormat.yen(total or 0)))
				else
					table.insert(parts, tostring(cow.id) .. " refused: " .. tostring(res))
				end
			end
		end
		return sold, table.concat(parts, ", ")
	end

	-- one ranch cycle: fill the pens, grow until something finishes (time skip), sell what finished
	local cycles = 0
	local function farmCycle(): (boolean, string)
		cycles += 1
		local bought = 0
		while freePens() > 0 do
			local ok = buyCalf(200)
			if not ok then
				break
			end
			bought += 1
		end
		local growing = 0
		for _, c in cows() do
			if c.stage ~= "finished" then
				growing += 1
			end
		end
		local finishedNow = false
		for _, c in cows() do
			if c.stage == "finished" then
				finishedNow = true
			end
		end
		if growing == 0 and not finishedNow then
			return false, "no animal on the ranch and no calf affordable (" .. LibFormat.yen(yen()) .. ")"
		end
		local r = nil
		if not finishedNow then
			r = advance(8 * 3600, { untilFinished = true })
			waitUntil(function()
				for _, c in cows() do
					if c.stage == "finished" then
						return true
					end
				end
				return false
			end, 3)
		end
		local sold, txt = sellFinished()
		return sold > 0, string.format("cycle %d: bought %d, skipped %s s, sold %d [%s]", cycles, bought, tostring(r and r.simulated or 0), sold, txt)
	end

	local function upgradeTo(facilityId: string, level: number): (boolean, string)
		local how = {}
		for _ = 1, 8 do
			local df = rep().derived and rep().derived.facilities
			local e = df and df.byId and df.byId[facilityId]
			if e and (e.level or 0) >= level then
				return true, table.concat(how, "; ")
			end
			if e and e.canUpgrade then
				local ok, res = command("Facilities.Upgrade", { facilityId = facilityId })
				table.insert(how, "Facilities.Upgrade " .. facilityId .. (if ok then " ok" else " -> " .. tostring(res)))
				mark("first.upgrade")
				waitUntil(function()
					local e2 = rep().derived.facilities.byId[facilityId]
					return e2 and e2.level >= (e.level or 0) + 1
				end, 3)
			else
				local why = if e == nil then "no derived entry" elseif not e.requirementsMet then "requirements: " .. table.concat(e.missing or {}, ",") else "cannot afford " .. LibFormat.yen(e.nextCost or 0)
				table.insert(how, why)
				local ok, txt = farmCycle()
				table.insert(how, txt)
				if not ok then
					return false, table.concat(how, "; ")
				end
			end
		end
		return false, "gave up after 8 rounds: " .. table.concat(how, "; ")
	end

	local function cheapestUpgrade(): (boolean, string)
		for _ = 1, 4 do
			local df = rep().derived and rep().derived.facilities
			local best = nil
			for id, e in (df and df.byId) or {} do
				if e.canUpgrade and (best == nil or (e.nextCost or 0) < (best.nextCost or 0)) then
					best = e
				end
			end
			if best then
				local ok, res = command("Facilities.Upgrade", { facilityId = best.id })
				mark("first.upgrade")
				return ok, "Facilities.Upgrade " .. tostring(best.id) .. " (" .. LibFormat.yen(best.nextCost or 0) .. ")" .. (if ok then "" else " -> " .. tostring(res))
			end
			local ok, txt = farmCycle()
			if not ok then
				return false, "nothing upgradable and " .. txt
			end
		end
		return false, "nothing upgradable after 4 ranch cycles"
	end

	local function untilStat(key: string, value: number, maxCycles: number): (boolean, string)
		local how = {}
		for _ = 1, maxCycles do
			if stat(key) >= value then
				break
			end
			local ok, txt = farmCycle()
			table.insert(how, txt)
			if not ok then
				break
			end
		end
		return stat(key) >= value, table.concat(how, "; ")
	end

	local function claimSide(): (boolean, string)
		for _ = 1, 4 do
			local lines = rep().derived and rep().derived.quests and rep().derived.quests.lines
			for lineId, e in lines or {} do
				if lineId ~= "tutorial" and e.ready then
					local ok, res = command("Quests.Claim", { questId = e.questId })
					return ok, "Quests.Claim " .. tostring(e.questId) .. (if ok then "" else " -> " .. tostring(res))
				end
			end
			local ok, txt = farmCycle()
			if not ok then
				return false, "no side quest ready; " .. txt
			end
		end
		return false, "no side quest became ready in 4 ranch cycles"
	end

	local handlers = {
		["tut.first_calf"] = function()
			local ok, how = buyCalf()
			return ok, how
		end,
		["tut.first_care"] = function()
			return careActions(3)
		end,
		["tut.second_calf"] = function()
			return buyCalf()
		end,
		["tut.better_feed"] = betterFeed,
		["tut.care_effect"] = function() return careActions(5) end,
		["tut.second_sale"] = function() return untilStat("cows.sold", 2, 3) end,
		["tut.first_finish"] = function()
			local r = advance(8 * 3600, { untilFinished = true })
			local ok = waitUntil(function()
				return stat("cows.finished") >= 1
			end, 4)
			mark("first.finish")
			return ok, "time skip " .. tostring(r and r.simulated) .. " s (GameService.fastForward, auto-sell off) until a cow finished"
		end,
		["tut.first_sale"] = function()
			local sold, txt = sellFinished()
			return sold > 0, "Market.SellCow " .. txt
		end,
		["tut.first_upgrade"] = cheapestUpgrade,
		["tut.more_pens"] = function()
			local ok1, how1 = untilStat("cows.finished", 2, 3)
			if not ok1 then
				return false, "second animal not finished: " .. how1
			end
			local ok2, how2 = upgradeTo("pens", 2)
			return ok2, how1 .. "; " .. how2
		end,
		["tut.quest_board"] = claimSide,
		["tut.daily_gift"] = function()
			local ok, res = command("Daily.Claim", {})
			return ok, "Daily.Claim" .. (if ok then "" else " -> " .. tostring(res))
		end,
		["tut.five_sold"] = function()
			return untilStat("cows.sold", 5, 6)
		end,
		-- a B3 or better: what an attentive player tries first: richer feed and every care action, then sell
		["tut.quality_three"] = function()
			local how = {}
			for c = 1, 3 do
				while freePens() > 0 and buyCalf(1500) do
				end
				local feeds = {}
				for _, cow in cows() do
					if cow.stage ~= "finished" and cow.lock == nil then
						for _, fid in { "grain", "barley" } do
							if command("Herd.SetFeed", { feedId = fid, cowId = cow.id }) then
								feeds[fid] = (feeds[fid] or 0) + 1
								break
							end
						end
						for _, a in Config.CareActions.list do
							command("Herd.Care", { cowId = cow.id, actionId = a.id })
						end
					end
				end
				local r = advance(8 * 3600, { untilFinished = true })
				waitUntil(function()
					for _, cow in cows() do
						if cow.stage == "finished" then
							return true
						end
					end
					return false
				end, 3)
				local sold, txt = sellFinished()
				table.insert(how, string.format("try %d: feed grain x%d barley x%d, skip %s s, sold %d [%s], yen %s", c, feeds.grain or 0,
					feeds.barley or 0, tostring(r and r.simulated), sold, txt, LibFormat.yen(yen())))
				local e = tut()
				if e and e.questId == "tut.quality_three" and e.ready then
					return true, table.concat(how, "; ")
				end
				if sold == 0 then
					break
				end
			end
			return false, "no B3 or better: " .. table.concat(how, "; ")
		end,
		["tut.butchery"] = function()
			return upgradeTo("butchery", 1)
		end,
	}

	-- Market auto-sell sells finished cattle during a time skip (ctx.offline); the flow sells by hand like an
	-- online player, so switch offline selling off first (the Market's Auto-sell toggle does the same).
	local okPol, resPol = command("Market.SetPolicy", { offlineSell = false })
	ctx.check("Market.SetPolicy offlineSell=false accepted", okPol, tostring(resPol))

	-- 4. the tutorial loop ---------------------------------------------------------------------------------------
	local stopReason = nil
	local lastIndex = 0
	while true do
		local entry = tut()
		if entry == nil then
			stopReason = "tutorial finished"
			break
		end
		if os.clock() - t0 > STEP_BUDGET then
			stopReason = string.format("time budget of %d s used up at step %d (%s)", STEP_BUDGET, entry.index, entry.questId)
			break
		end
		if entry.index <= lastIndex then
			stopReason = string.format("tutorial did not advance past step %d (%s)", entry.index, entry.questId)
			break
		end
		lastIndex = entry.index
		local qid = entry.questId
		local q = defs.quests[qid]
		local title = q and defs.guidance(rep(), q).title or qid
		local where = string.format("step %d %s", entry.index, qid)
		local tStep = os.clock()
		local rec = { id = qid, index = entry.index, how = "", ok = false }
		table.insert(stepLog, rec)

		-- what the player sees when the step starts
		compare(where .. " start")
		checkYenChip(where .. " start", yen())
		if not entry.ready then
			checkTracker(where .. " start", title)
			if revealOpen() then
				ctx.note(where .. ": a grade reveal ceremony is still open (it waits for a tap; scripts cannot tap): bubble check skipped")
			else
				checkBubble(where .. " start", entry, title)
			end
		else
			rec.selfCompleted = true
			ctx.note(where .. ": objective already met when the step became current (completes by itself)")
		end

		-- do it
		local handler = handlers[qid]
		local okAct, how = true, "already complete"
		if q and q.ack and not entry.ready then
			how = "acknowledge lesson"
		elseif not entry.ready then
			if handler == nil then
				rec.how = "no scripted action"
				rec.reason = "not automated in this suite"
				stopReason = string.format("step %d %s: %s", entry.index, qid, "no scripted action (beyond the first new system)")
				break
			end
			local okH, a, b = pcall(handler)
			if not okH then
				okAct, how = false, "handler threw: " .. tostring(a)
			else
				okAct, how = a == true, tostring(b)
			end
		end
		rec.how = how
		local ready = (q and q.ack == true) or waitUntil(function()
			local e = tut()
			return e ~= nil and e.questId == qid and e.ready == true
		end, 5)
		if not ready then
			rec.reason = how
			rec.seconds = round1(os.clock() - tStep)
			ctx.fail(where .. ": step completed", "objective not met: " .. how .. " | last refusals: " .. table.concat(cmdLog, "; ", math.max(1, #cmdLog - 3)))
			stopReason = where .. " could not be completed: " .. how
			break
		end
		if not okAct then
			ctx.note(where .. ": objective met although the action reported: " .. how)
		end
		-- the tracker / bubble switch to the claim state
		-- claim the step's reward on the server (Quests.Claim), the money arrives, the guide moves on
		local before, feed0 = yen(), stat("feed.yen")
		local okC, resC = command("Quests.Claim", { questId = qid })
		ctx.check(where .. ": Quests.Claim accepted", okC, tostring(resC))
		local rewardYen = type(resC) == "table" and tonumber(resC.yen) or nil
		if okC then
			local paid = waitUntil(function()
				local e = tut()
				return (e == nil or e.questId ~= qid) and (rewardYen == nil or math.abs(gainSince(before, feed0) - rewardYen) < 1)
			end, 4)
			ctx.check(where .. ": reward paid (wallet + feed spent since = reward) and the guide moved on", paid,
				string.format("yen %s -> %s, feed spent +%s (reward %s), tutorial now %s", tostring(before), tostring(yen()),
					tostring(stat("feed.yen") - feed0), tostring(rewardYen), tostring(tut() and tut().questId)))
			rec.reward = rewardYen
		end
		rec.ok = okC
		rec.seconds = round1(os.clock() - tStep)
		local okEnd, snapEnd = compare(where .. " end")
		checkYenChip(where .. " end", snapEnd and snapEnd.slices.wallet.yen or yen())

		-- milestones of the first session
		if qid == "tut.first_sale" then
			local unlocked = rep().unlocks and rep().unlocks["sys.facilities"] == true
			ctx.check("first new system: sys.facilities unlocked by the first sale", unlocked, "unlocks: " .. table.concat((function()
				local t = {}
				for k in rep().unlocks or {} do
					table.insert(t, tostring(k))
				end
				return t
			end)(), ","))
			local btnOk = waitUntil(function()
				local b = hint("Hud.Facilities")
				return b ~= nil and isVisible(b)
			end, 4)
			ctx.check("first new system: the Facilities button appears on the HUD", btnOk, "no visible HintId Hud.Facilities")
			mark("unlock.facilities")
		end
		if ctx.args.throughAuction and qid == "tut.second_sale" then
			stopReason = "second auction verified"
			break
		end
		if ctx.args.offlineEarly and qid == "tut.second_calf" then
			-- variant run: the second session right after two calves, before any grade reveal can block the
			-- ceremony queue (a reveal waits for a tap, which scripts cannot give)
			stopReason = "offlineEarly: stopped after step 3 to show the offline summary ceremony"
			break
		end
		if qid == "tut.butchery" then
			mark("unlock.processing")
			ctx.check("second new system: sys.processing unlocked by the Butchery", rep().unlocks["sys.processing"] == true, "not unlocked")
		end
	end
	ctx.note("tutorial loop stopped: " .. tostring(stopReason))
	ctx.metric("tutorialStepsCompleted", #stepLog - (if stepLog[#stepLog] and not stepLog[#stepLog].ok then 1 else 0))
	ctx.metric("ranchCycles", cycles)
	for name, at in milestones do
		ctx.metric("at." .. name, at)
	end
	for _, r in stepLog do
		ctx.note(string.format("STEP %2d %-20s %s %5.1fs  %s%s%s", r.index, r.id, if r.ok then "done" else "STOP", r.seconds or -1,
			r.how, if r.reward then " | reward " .. LibFormat.yen(r.reward) else "", if r.reason then " | reason: " .. r.reason else ""))
	end
	if reveals[1] then
		ctx.note(string.format("first reveal: grade %s, stamp '%s', total '%s'", tostring(reveals[1].label), reveals[1].stamp, reveals[1].total))
	end

	-- 5. second session -------------------------------------------------------------------------------------------
	-- the live session has no offline summary (away < 60 s): the idempotent pull says so
	local okS, resS = command("Server.GetOfflineSummary", {})
	ctx.check("Server.GetOfflineSummary on a fresh session returns no summary", okS and type(resS) == "table" and resS.summary == nil,
		"ok=" .. tostring(okS) .. " summary=" .. tostring(type(resS) == "table" and resS.summary))
	-- before "leaving": pens full (so the night has something to do) and offline selling back to its default
	local filled = 0
	while freePens() > 0 and buyCalf(300) do
		filled += 1
	end
	command("Market.SetPolicy", { offlineSell = true })
	task.wait(1.3)
	ctx.note(string.format("before leaving: bought %d calves, %d animals on the ranch, %s", filled, #cows(), LibFormat.yen(yen())))
	local offline = request("flow.offline", { away = 8 * 3600 }, 60)
	ctx.check("second session (server catch-up on a copy): summary produced", offline ~= nil and offline.summary ~= nil,
		offline and tostring(offline.error) or "no answer from the server half")
	if offline and offline.summary then
		local s = offline.summary
		ctx.note(string.format("second session after 8 h: away %s s, simulated %s s, yen earned %s, cows sold +%s, finished +%s",
			tostring(s.awaySeconds), tostring(s.simulatedSeconds), tostring(s.yenEarned), tostring(s.stats and s.stats["cows.sold"]),
			tostring(s.stats and s.stats["cows.finished"])))
		local opened = waitUntil(function()
			local p = hint("OfflineSummary.Panel")
			return p ~= nil and isVisible(p)
		end, 6)
		if opened then
			task.wait(4)
			local text = textsUnder(hint("OfflineSummary.Panel"), true)
			ctx.note("offline summary panel reads: " .. text)
			ctx.check("offline summary shows the time away (8h)", string.find(text, "8h", 1, true) ~= nil or string.find(text, "8 h", 1, true) ~= nil, text)
			local soldN = s.stats and tonumber(s.stats["cows.sold"]) or 0
			if soldN > 0 then
				ctx.check("offline summary shows the cattle sold (" .. soldN .. ")", string.find(text, tostring(soldN), 1, true) ~= nil, text)
			end
			local earned = tonumber(s.yenEarned) or 0
			if earned > 0 then
				ctx.check("offline summary shows the yen earned " .. LibFormat.yen(earned), string.find(text, LibFormat.yen(earned), 1, true) ~= nil, text)
			end
		elseif revealOpen() then
			ctx.note("offline summary ceremony not shown: it is queued behind the open grade reveal, which waits for a tap (scripts cannot tap)")
		else
			ctx.fail("offline summary ceremony opens after Offline.Summary", "no visible OfflineSummary.Panel within 6 s and no ceremony in front of it")
		end
	end

	-- 6. wrap-up -------------------------------------------------------------------------------------------------
	compare("end of flow")
	ctx.check("no patch failed to apply on the own replica", #applyFailures == 0, table.concat(applyFailures, " | "))
	ctx.metric("ownReplicaFull", fullCount)
	ctx.metric("ownReplicaPatches", patchCount)
	ctx.metric("eventsSeen", #events)
	ctx.metric("flowSeconds", round1(os.clock() - t0))
	if #cmdLog > 0 then
		ctx.note("refused commands: " .. table.concat(cmdLog, "; ", math.max(1, #cmdLog - 12)))
	end
	ctx.send("flow.done", {})
end

return Flow
