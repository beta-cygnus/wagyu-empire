--!nonstrict
-- saves (SD): real saves on the real engine. Run ONLY as
--   node tools/studio/run.mjs --suite saves --real-saves --timeout 1200
-- The driver (tools/studio/driver.template.luau + ./RealSaves.luau) backs up the owner's keys, runs the sessions of
-- `plan` below one after the other in ONE Studio process (prep / after run in edit mode against the real store,
-- run(ctx) runs inside each play session) and restores the owner's keys at the end.
-- Test args: sessionName (set by the driver), carry (metrics of earlier sessions, "<session>.<metric>"), short (skip
-- the autosave wait), only ("a,b": run only these sessions), richIterations (late-game builder, default 60).
-- Every check that touches the store names what it read (sizes and hashes, never content or ids).

local RealSaves = require(script.Parent:WaitForChild("RealSaves"))

local saves = { timeout = 300 }

local CURRENT_SCHEMA = 1
local FOREIGN_LIVE = "studio-test:live-other-server"
local FOREIGN_DEAD = "studio-test:crashed-server"

-- ---------------------------------------------------------------------------------------------------------
-- play-session helpers
-- ---------------------------------------------------------------------------------------------------------

local function svc()
	local S = game:GetService("ServerScriptService"):WaitForChild("Server"):WaitForChild("Services")
	return {
		GS = require(S:WaitForChild("GameService")),
		DS = require(S:WaitForChild("DataService")),
		LB = require(S:WaitForChild("LeaderboardService")),
		SL = require(S:WaitForChild("SessionLock")),
	}
end

local function envText(env): string
	if env == nil then
		return "absent"
	end
	if type(env) ~= "table" then
		return type(env)
	end
	local keys = 0
	if type(env.data) == "table" then
		for _ in env.data do
			keys += 1
		end
	end
	return string.format(
		"schema=%s seq=%s session=%s data=%s(%d keys) json=%s",
		tostring(env.schema),
		tostring(env.seq),
		if type(env.session) == "table" then (if string.sub(tostring(env.session.id), 1, 11) == "studio-test" then tostring(env.session.id) else "server-session") else "nil",
		type(env.data),
		keys,
		RealSaves.fmt(RealSaves.jsonSize(env))
	)
end

local function readRaw(key: string)
	local opts = Instance.new("DataStoreGetOptions")
	opts.UseCache = false
	local store = game:GetService("DataStoreService"):GetDataStore(RealSaves.PROFILE_STORE)
	local ok, v, info = pcall(function()
		return store:GetAsync(key, opts)
	end)
	if not ok then
		return false, tostring(v), nil
	end
	return true, v, info
end

local function budgets()
	local DSS = game:GetService("DataStoreService")
	local out = {}
	for _, item in Enum.DataStoreRequestType:GetEnumItems() do
		local ok, v = pcall(function()
			return DSS:GetRequestBudgetForRequestType(item)
		end)
		out[item.Name] = if ok then v else -1
	end
	return out
end

local function budgetText(b): string
	local names = {}
	for k in b do
		table.insert(names, k)
	end
	table.sort(names)
	local parts = {}
	for _, k in names do
		table.insert(parts, k .. "=" .. tostring(b[k]))
	end
	return table.concat(parts, " ")
end

local function count(t): number
	local n = 0
	if type(t) == "table" then
		for _ in t do
			n += 1
		end
	end
	return n
end

local function cheapestOffer(state): string?
	local best, bestPrice = nil, math.huge
	local offers = state and state.herd and state.herd.offers
	for id, o in offers or {} do
		local price = tonumber(o.price) or 0
		if price < bestPrice or (price == bestPrice and tostring(id) < tostring(best)) then
			best, bestPrice = id, price
		end
	end
	return best
end

local function cowCount(state): number
	return count(state and state.herd and state.herd.cows)
end

-- Instruments the default DataService instance (store proxy and load / save / release wrappers) and GameService
-- (diagnostics, session loaded). Must run before the player's load starts: the test script starts with Main.
local function observe(ctx)
	local obs = { diags = {}, ops = {}, loads = {}, saves = {}, releases = {}, t0 = os.clock(), logs = {} }
	-- 1. DataService first (it never yields at require): wrap the module-level functions GameService calls
	--    (DataService.load / save / release are looked up at call time) before Main's boot reaches GameService.
	local SV = game:GetService("ServerScriptService"):WaitForChild("Server"):WaitForChild("Services")
	local DS = require(SV:WaitForChild("DataService"))
	local SL = require(SV:WaitForChild("SessionLock"))
	local installStore
	local origInit, origLoad, origSave, origRelease = DS.init, DS.load, DS.save, DS.release
	DS.init = function(opts)
		local inst = origInit(opts)
		installStore(inst)
		return inst
	end
	DS.load = function(uid)
		local t = os.clock()
		local ok, data = origLoad(uid)
		local rec = { t = t, at = os.clock(), ok = ok, code = if ok then nil else tostring(data), present = ok and data ~= nil }
		if ok and data ~= nil then
			rec.digest = RealSaves.hash(data)
			rec.loose = RealSaves.hash(data, 10)
			rec.json = RealSaves.jsonSize(data)
			rec.cows = cowCount(data)
			rec.createdAt = type(data.meta) == "table" and data.meta.createdAt or nil
		end
		table.insert(obs.loads, rec)
		return ok, data
	end
	DS.save = function(uid, st)
		local t = os.clock()
		local ok = origSave(uid, st)
		local inst = DS.instance()
		local sess = inst and inst.sessions[uid]
		table.insert(obs.saves, { t = t, dt = os.clock() - t, ok = ok, seq = if sess then sess.seq else nil, err = inst and inst.errors[uid] })
		return ok
	end
	DS.release = function(uid, st)
		local rec = { t = os.clock(), hasState = st ~= nil }
		if st ~= nil then
			local snap, bytes, serr = SL.snapshot(st, SL.MAX_BYTES)
			rec.bytes = bytes
			rec.err = serr
			if snap then
				rec.snap = snap
				rec.digest = RealSaves.hash(snap)
				rec.loose = RealSaves.hash(snap, 10)
				rec.json = RealSaves.jsonSize(snap)
			end
		end
		local ok = origRelease(uid, st)
		rec.ok = ok
		rec.dt = os.clock() - rec.t
		table.insert(obs.releases, rec)
		return ok
	end
	installStore = function(inst)
		if inst == nil or obs.proxied then
			return
		end
		local real = inst.store
		if typeof(real) ~= "Instance" then
			return
		end
		local proxy = {}
		for _, m in { "GetAsync", "SetAsync", "UpdateAsync", "RemoveAsync" } do
			proxy[m] = function(_self, key, ...)
				local t = os.clock()
				local packed = table.pack(pcall(real[m], real, key, ...))
				table.insert(obs.ops, { m = m, key = key, t = t - obs.t0, dt = os.clock() - t, ok = packed[1], err = if packed[1] then nil else tostring(packed[2]) })
				if not packed[1] then
					error(packed[2], 0)
				end
				return table.unpack(packed, 2, packed.n)
			end
		end
		inst.store = proxy
		obs.proxied = true
	end
	obs.wrappedBeforeInit = DS.instance() == nil
	local s = svc()
	obs.s = s
	s.GS.onDiagnostic(function(_player, kind, detail)
		table.insert(obs.diags, { t = os.clock(), kind = kind, detail = tostring(detail) })
		if kind == "LoadFailed" and ctx.flushShadow then
			-- GameService kicks right after this diagnostic and Studio ends the play test ~1 s after the kicked
			-- player left, before EndTest. Yielding here (observer, inside GameService's pcall) delays the kick so
			-- the main thread records its checks, then the results go to the test store for the driver.
			task.wait(1)
			ctx.flushShadow()
		end
	end)
	s.GS.onSessionLoaded(function()
		obs.loadedAt = os.clock()
	end)
	game:GetService("LogService").MessageOut:Connect(function(m, kind)
		if string.find(m, "Server Kick Message", 1, true) and ctx.flushShadow then
			ctx.note("kick message the player sees: " .. (string.match(m, "Server Kick Message: (.-); Metadata") or m))
			task.spawn(ctx.flushShadow)
		end
		if string.find(m, "DataService", 1, true) or string.find(m, "DataStore", 1, true) or string.find(m, "LeaderboardService", 1, true) or string.find(m, "GameService", 1, true) then
			table.insert(obs.logs, { t = os.clock(), kind = kind.Name, m = m })
		end
	end)
	local Players = game:GetService("Players")
	Players.PlayerAdded:Connect(function(p)
		obs.joinAt = obs.joinAt or os.clock()
		obs.player = obs.player or p
	end)
	local inst
	local deadline = os.clock() + 20
	while os.clock() < deadline do
		inst = s.DS.instance()
		if inst then
			break
		end
		task.wait()
	end
	obs.inst = inst
	installStore(inst) -- no-op when DS.init was wrapped in time
	local players = ctx.waitForPlayers(1, 40)
	obs.player = obs.player or players[1]
	obs.joinAt = obs.joinAt or os.clock()
	return obs
end

local function lastDiag(obs, kind: string)
	for i = #obs.diags, 1, -1 do
		if obs.diags[i].kind == kind then
			return obs.diags[i]
		end
	end
	if kind == "LoadFailed" then
		-- the DataService.load wrapper sees a failed load even if the diagnostic fired before we subscribed
		for _, l in obs.loads do
			if not l.ok then
				return { t = l.at, kind = "LoadFailed", detail = l.code }
			end
		end
	end
	return nil
end

local function diagText(obs): string
	local parts = {}
	for _, d in obs.diags do
		table.insert(parts, d.kind .. "(" .. d.detail .. ")")
	end
	return if #parts == 0 then "no diagnostics" else table.concat(parts, ", ")
end

-- Waits until the player is ready, kicked, or a load failed. Returns "ready" | "failed" | "gone" | "timeout".
local function waitOutcome(obs, timeout: number): string
	local GS = obs.s.GS
	local player = obs.player
	local deadline = os.clock() + timeout
	while os.clock() < deadline do
		if player and GS.isReady(player) then
			return "ready"
		end
		if lastDiag(obs, "LoadFailed") then
			return "failed"
		end
		if player == nil or player.Parent == nil then
			return "gone"
		end
		task.wait(0.1)
	end
	return "timeout"
end

local function waitFor(pred, timeout: number): boolean
	local deadline = os.clock() + timeout
	while not pred() do
		if os.clock() > deadline then
			return false
		end
		task.wait(0.1)
	end
	return true
end

local function opsText(obs, m: string?): string
	local n, fails, maxDt = 0, 0, 0
	for _, o in obs.ops do
		if m == nil or o.m == m then
			n += 1
			if not o.ok then
				fails += 1
			end
			maxDt = math.max(maxDt, o.dt)
		end
	end
	return string.format("%s calls=%d failed=%d maxSeconds=%.2f", m or "all", n, fails, maxDt)
end

local function commonChecks(ctx, obs)
	local inst = obs.inst
	ctx.check("real DataStore in use (not the mock)", inst ~= nil and inst.usingMock == false and inst.storeName == RealSaves.PROFILE_STORE and obs.proxied == true,
		if inst then string.format("usingMock=%s store=%s proxied=%s", tostring(inst.usingMock), tostring(inst.storeName), tostring(obs.proxied)) else "DataService has no default instance")
	ctx.check("the guard protects the key of the player in this session", obs.player ~= nil and RealSaves.keyHash(obs.player.UserId) == ctx.args.guardKeyHash,
		"the player's key hash differs from the guarded key hash (guard " .. tostring(ctx.args.guardKeyHash) .. ")")
end

-- Late-game builder: only the simulation's commands (through GameService.runServerCommand) and the purchased time
-- skip (GameService.fastForward). Never writes raw state.
local function buildRich(ctx, obs, iterations: number)
	local GS = obs.s.GS
	local player = obs.player
	local cfg = GS.getSim().config
	local function ids(module)
		local out = {}
		if type(module) == "table" and type(module.byId) == "table" then
			for id in module.byId do
				table.insert(out, id)
			end
		end
		table.sort(out)
		return out
	end
	local facilities, roles, techs = ids(cfg.Facilities), ids(cfg.StaffRoles), ids(cfg.ResearchTree)
	local counts = {}
	local function cmd(name, args)
		local ok = GS.runServerCommand(player, name, args)
		if ok then
			counts[name] = (counts[name] or 0) + 1
		end
		return ok
	end
	local t0 = os.clock()
	-- what a paying late-game player owns: every pass (Monetization.GrantPass, as MonetizationService does)
	for _, passId in { "vip", "offline_plus", "auto_care", "big_ranch", "lucky_genes" } do
		cmd("Monetization.GrantPass", { passId = passId, source = "studio-test" })
	end
	for i = 1, iterations do
		if player.Parent == nil or GS.getState(player) == nil or os.clock() - t0 > 150 then
			ctx.note("late-game builder stopped after " .. (i - 1) .. " iterations")
			break
		end
		GS.fastForward(player, 3 * 3600)
		-- purchases the way ProcessReceipt applies them (one receipt each, so the receipt history grows too)
		for _, productId in { "yen_xl", "boost_l" } do
			cmd("Monetization.GrantProduct", { productId = productId, purchaseId = string.format("studio-rich-%s-%d-%s", tostring(ctx.args.runId), i, productId), robux = 0 })
		end
		cmd("Herd.CareAll", {})
		cmd("Herd.SetFeed", { feedId = "auto", all = true })
		cmd("Market.SellAllFinished", {})
		for _ = 1, 4 do
			local id = cheapestOffer(GS.getState(player))
			if id == nil or not cmd("Herd.BuyCalf", { offerId = id }) then
				break
			end
		end
		for _, id in facilities do
			cmd("Facilities.Upgrade", { facilityId = id })
		end
		for _, id in roles do
			cmd("Staff.Hire", { roleId = id })
		end
		for _, id in techs do
			cmd("Research.Start", { techId = id })
		end
		cmd("Daily.Claim", {})
		task.wait()
	end
	local names = {}
	for k, v in counts do
		table.insert(names, k .. "=" .. v)
	end
	table.sort(names)
	ctx.note(string.format("late-game builder: %d iterations x 3 h skip in %.1f s; commands ok: %s", iterations, os.clock() - t0, table.concat(names, " ")))
	return counts
end

-- Engine probes against the test store (never the game's stores): what the real engine does that the mock does not.
local function engineProbes(ctx)
	local DSS = game:GetService("DataStoreService")
	local store = DSS:GetDataStore(RealSaves.TEST_STORE)
	local run = tostring(ctx.args.runId or "x")
	local function fact(text)
		ctx.note("ENGINE " .. text)
	end
	local function short(e): string
		local s = tostring(e)
		s = string.gsub(s, "\n.*", "")
		return string.sub(s, 1, 150)
	end
	fact("budgets at session start: " .. budgetText(budgets()))
	-- missing key
	local ok, v, info = pcall(function()
		return store:GetAsync("missing_" .. run)
	end)
	fact(string.format("GetAsync(missing key): ok=%s value=%s keyInfo=%s", tostring(ok), typeof(v), typeof(info)))
	-- SetAsync return and keyInfo
	local okS, ver = pcall(function()
		return store:SetAsync("probe_a", { a = 1, f = 0.1 + 0.2, big = 2 ^ 53 + 2, tiny = 1e-300 })
	end)
	local verS = tostring(ver)
	fact(string.format("SetAsync: ok=%s returns %s of length %d (%s)", tostring(okS), typeof(ver), #verS, if string.match(verS, "^0x%x+$") then "0x-hex" elseif string.match(verS, "^%d+$") then "digits" else "other"))
	local okG, val, ki = pcall(function()
		return store:GetAsync("probe_a")
	end)
	if okG and typeof(ki) == "Instance" then
		local created = ki.CreatedTime
		fact(string.format("keyInfo: %s Version=%s CreatedTime %s (%s) GetUserIds=%s GetMetadata=%s", ki.ClassName, typeof(ki.Version), typeof(created),
			if type(created) == "number" and created > 1e12 then "unix ms" else "?", typeof(ki:GetUserIds()), typeof(ki:GetMetadata())))
	else
		fact("keyInfo: " .. typeof(ki) .. " ok=" .. tostring(okG))
	end
	if okG and type(val) == "table" then
		fact(string.format("number round trip: 0.1+0.2 exact=%s, 2^53+2 exact=%s, 1e-300 exact=%s", tostring(val.f == 0.1 + 0.2), tostring(val.big == 2 ^ 53 + 2), tostring(val.tiny == 1e-300)))
		local v2 = store:GetAsync("probe_a")
		val.a = 99
		local v3 = store:GetAsync("probe_a")
		fact(string.format("GetAsync copies: two reads distinct tables=%s, mutating a returned table leaks into the next (cached) read=%s", tostring(not rawequal(val, v2)), tostring(v3.a == 99)))
	end
	-- per-key write limit: three writes to one key back to back
	local durs = {}
	for i = 1, 3 do
		local t = os.clock()
		local okW, e = pcall(function()
			store:SetAsync("probe_throttle", i)
		end)
		table.insert(durs, string.format("%.2f s%s", os.clock() - t, if okW then "" else " ERR " .. short(e)))
	end
	fact("three SetAsync on one key back to back took: " .. table.concat(durs, ", "))
	-- values the mock refuses or treats differently
	local deep = {}
	local cur = deep
	for _ = 1, 100 do
		cur.n = {}
		cur = cur.n
	end
	local cases = {
		{ "NaN", { x = 0 / 0 } },
		{ "inf", { x = math.huge } },
		{ "mixed table", { 1, 2, a = 3 } },
		{ "sparse array", { [1] = 1, [3] = 3 } },
		{ "number keys (non-sequence)", { [2] = "a", [5] = "b" } },
		{ "Instance", { x = workspace } },
		{ "Vector3", { x = Vector3.new(1, 2, 3) } },
		{ "nesting 100", deep },
		{ "string with NUL", { s = "a\0b" } },
		{ "invalid UTF-8", { s = "\255\254" } },
	}
	for i, c in cases do
		local key = "probe_v" .. i
		local okV, e = pcall(function()
			store:SetAsync(key, c[2])
		end)
		local back = ""
		if okV then
			local okB, b = pcall(function()
				return store:GetAsync(key)
			end)
			back = " read back " .. (if okB then RealSaves.canon(b, 6) else "ERR " .. short(b))
		end
		fact(string.format("SetAsync(%s): ok=%s%s%s", c[1], tostring(okV), if okV then "" else " " .. short(e), string.sub(back, 1, 120)))
	end
	-- key length
	local okK, eK = pcall(function()
		store:SetAsync(string.rep("k", 51), 1)
	end)
	fact("SetAsync(key of 51 characters): ok=" .. tostring(okK) .. (if okK then "" else " " .. short(eK)))
	local okK2, eK2 = pcall(function()
		store:SetAsync(string.rep("k", 50), 1)
	end)
	fact("SetAsync(key of 50 characters): ok=" .. tostring(okK2) .. (if okK2 then "" else " " .. short(eK2)))
	-- value size limit (JSON characters including the quotes)
	for _, n in { 4194302, 4194303 } do
		local t = os.clock()
		local okL, eL = pcall(function()
			store:SetAsync("probe_size_" .. n % 10, string.rep("a", n))
		end)
		fact(string.format("SetAsync(string of JSON length %s): ok=%s in %.1f s%s", RealSaves.fmt(n + 2), tostring(okL), os.clock() - t, if okL then "" else " " .. short(eL)))
	end
	-- UpdateAsync: cancel, keyInfo argument, return values
	local calls, sawInfo = 0, "?"
	local okU, rv, rki = pcall(function()
		return store:UpdateAsync("probe_a", function(cur2, keyInfo)
			calls += 1
			sawInfo = typeof(keyInfo)
			return nil
		end)
	end)
	fact(string.format("UpdateAsync cancelled (transform returns nil): ok=%s calls=%d transform keyInfo=%s returns %s,%s", tostring(okU), calls, sawInfo, typeof(rv), typeof(rki)))
	local okU2, rv2, rki2 = pcall(function()
		return store:UpdateAsync("probe_a", function(cur2)
			cur2.a = 2
			return cur2
		end)
	end)
	fact(string.format("UpdateAsync write: ok=%s returns %s,%s", tostring(okU2), typeof(rv2), typeof(rki2)))
	local okR, old, oki = pcall(function()
		return store:RemoveAsync("probe_a")
	end)
	fact(string.format("RemoveAsync: ok=%s returns old value %s and %s", tostring(okR), typeof(old), typeof(oki)))
	-- ordered store values
	local ord = DSS:GetOrderedDataStore("WE_StudioTest_Ordered_v1")
	for _, x in { 1.5, -3, 2 ^ 53 } do
		local okO, eO = pcall(function()
			ord:SetAsync("probe", x)
		end)
		local okB, b = pcall(function()
			return ord:GetAsync("probe")
		end)
		fact(string.format("OrderedDataStore SetAsync(%s): ok=%s%s read back %s", tostring(x), tostring(okO), if okO then "" else " " .. short(eO), if okB then tostring(b) else "ERR"))
	end
	fact("budgets after the probes: " .. budgetText(budgets()))
end

-- ---------------------------------------------------------------------------------------------------------
-- sessions (inside play)
-- ---------------------------------------------------------------------------------------------------------

local S = {}

function S.fresh(ctx, obs)
	local GS = obs.s.GS
	local outcome = waitOutcome(obs, 60)
	commonChecks(ctx, obs)
	if not ctx.check("fresh key: the player becomes ready", outcome == "ready", outcome .. ": " .. diagText(obs)) then
		return
	end
	local player = obs.player
	local key = RealSaves.keyFor(player.UserId)
	local load = obs.loads[1]
	ctx.check("fresh key: DataService.load returned no saved state", load ~= nil and load.ok and not load.present, if load then string.format("ok=%s present=%s", tostring(load.ok), tostring(load.present)) else "no load seen")
	local okR, env = readRaw(key)
	ctx.check("fresh key: the claim stored a lock-only envelope (schema 1, seq 1, our session, no data)",
		okR and type(env) == "table" and env.schema == 1 and env.seq == 1 and type(env.session) == "table" and env.session.id == obs.inst.sessionId and env.data == nil,
		envText(env))
	ctx.metric("claimJson", RealSaves.jsonSize(env))

	-- progress through the simulation's commands on the server (the same handlers the Command remote reaches)
	local state = GS.getState(player)
	local yen0 = state.wallet.yen
	local offerId = cheapestOffer(state)
	local okBuy, resBuy = GS.runServerCommand(player, "Herd.BuyCalf", { offerId = offerId })
	ctx.check("progress: Herd.BuyCalf (starter calf)", okBuy, tostring(resBuy))
	-- the first care action a new player has unlocked (Herd.CareAll is still Locked at this point of the tutorial)
	local okCare, resCare = false, "no calf"
	local cowId = type(resBuy) == "table" and resBuy.cowId or nil
	for _, action in GS.getSim().config.CareActions.list do
		if cowId then
			okCare, resCare = GS.runServerCommand(player, "Herd.Care", { cowId = cowId, actionId = action.id })
			if okCare then
				ctx.note("care action used: " .. tostring(action.id))
				break
			end
		end
	end
	ctx.check("progress: Herd.Care (care action)", okCare, tostring(resCare))
	-- a purchase the way MonetizationService.ProcessReceipt applies it: GrantProduct, then GameService.saveNow
	local okP, resP = GS.runServerCommand(player, "Monetization.GrantProduct", { productId = "starter_pack", purchaseId = "studio-saves-" .. tostring(ctx.args.runId), robux = 0 })
	ctx.check("progress: Monetization.GrantProduct starter_pack (purchase)", okP, tostring(resP))
	local t = os.clock()
	local okSave = GS.saveNow(player)
	ctx.metric("saveNowSeconds", math.floor((os.clock() - t) * 100) / 100)
	ctx.check("saveNow after the purchase returns true", okSave, "saves: " .. tostring(#obs.saves) .. " last err " .. tostring(obs.saves[#obs.saves] and obs.saves[#obs.saves].err))
	local _, env2 = readRaw(key)
	ctx.check("after saveNow: stored envelope holds data and keeps our lock (seq 2)",
		type(env2) == "table" and type(env2.data) == "table" and type(env2.session) == "table" and env2.session.id == obs.inst.sessionId and env2.seq == 2, envText(env2))
	ctx.metric("newProfileJson", RealSaves.jsonSize(env2))
	ctx.check("after saveNow: stored state has the calf, the founder unlock and the purchase",
		type(env2) == "table" and type(env2.data) == "table" and cowCount(env2.data) >= 1 and type(env2.data.unlocks) == "table" and env2.data.unlocks["perm.founder"] == true,
		type(env2) == "table" and type(env2.data) == "table" and string.format("cows=%d founder=%s", cowCount(env2.data), tostring(env2.data.unlocks and env2.data.unlocks["perm.founder"])) or envText(env2))

	-- grow and sell (feeds the earnings / best-sale boards), buy another calf
	GS.fastForward(player, 4 * 3600)
	GS.runServerCommand(player, "Herd.CareAll", {})
	local okSell, resSell = GS.runServerCommand(player, "Market.SellAllFinished", {})
	ctx.note("Market.SellAllFinished after a 4 h skip: ok=" .. tostring(okSell) .. " sold=" .. tostring(type(resSell) == "table" and resSell.count or resSell))
	local id2 = cheapestOffer(GS.getState(player))
	if id2 then
		GS.runServerCommand(player, "Herd.BuyCalf", { offerId = id2 })
	end
	state = GS.getState(player)
	ctx.note(string.format("state before leaving: cows=%d yen %s -> %s", cowCount(state), RealSaves.fmt(yen0), RealSaves.fmt(state.wallet.yen)))

	-- leave: the save on leave (PlayerRemoving -> endSession -> DataService.release(userId, state))
	local saved0 = #obs.releases
	player:Kick("Studio test (saves): leaving to test the save on leave")
	local released = waitFor(function()
		return #obs.releases > saved0 and not obs.s.DS.isLoaded(player.UserId)
	end, 40)
	local rel = obs.releases[#obs.releases]
	if not ctx.check("leave: DataService.release ran with the final state", released and rel and rel.hasState and rel.ok, if rel then string.format("ok=%s hasState=%s err=%s", tostring(rel.ok), tostring(rel.hasState), tostring(rel.err)) else "no release within 40 s") then
		return
	end
	ctx.metric("releaseSeconds", math.floor(rel.dt * 100) / 100)
	local _, env3 = readRaw(key)
	ctx.check("leave: lock released (session nil) and seq advanced", type(env3) == "table" and env3.session == nil and env3.seq == 3, envText(env3))
	local storedDigest = if type(env3) == "table" then RealSaves.hash(env3.data) else "none"
	local storedLoose = if type(env3) == "table" then RealSaves.hash(env3.data, 10) else "none"
	ctx.check("leave: stored data equals the released state (all numbers to 10 digits)", storedLoose == rel.loose, string.format("stored %s, released %s (%s json)", storedLoose, tostring(rel.loose), RealSaves.fmt(rel.json)))
	ctx.check("leave: stored data equals the released state bit for bit (17 digits)", storedDigest == rel.digest, string.format("stored %s, released %s: the JSON round trip changed at least one number", storedDigest, tostring(rel.digest)))
	ctx.metric("storedDigest", storedDigest)
	ctx.metric("storedLoose", storedLoose)
	ctx.metric("cows", cowCount(rel.snap))
	local Monetization = require(game:GetService("ReplicatedStorage").Shared.Core.Systems.Monetization)
	ctx.metric("lbEarnings", math.floor(Monetization.organicEarned(rel.snap)))
	local best = rel.snap.stats and rel.snap.stats["best.sale"]
	ctx.metric("lbBestSale", math.floor(tonumber(best) or 0))
	ctx.metric("createdAt", rel.snap.meta and rel.snap.meta.createdAt or 0)
	ctx.note("game DataStore calls this session: " .. opsText(obs))
end

function S.reload(ctx, obs)
	local GS, LB = obs.s.GS, obs.s.LB
	local b0 = budgets()
	local outcome = waitOutcome(obs, 60)
	commonChecks(ctx, obs)
	if not ctx.check("reload: the player becomes ready", outcome == "ready", outcome .. ": " .. diagText(obs)) then
		return
	end
	local player = obs.player
	local key = RealSaves.keyFor(player.UserId)
	local carry = ctx.args.carry or {}
	local load = obs.loads[1]
	ctx.check("reload: loaded state equals the stored state of session 1 (17-digit digest of the whole state)",
		load and load.present and load.digest == carry["fresh.storedDigest"], string.format("loaded %s, stored by session 1 %s", tostring(load and load.digest), tostring(carry["fresh.storedDigest"])))
	ctx.check("reload: same ranch (createdAt) and same herd size",
		load and load.createdAt == carry["fresh.createdAt"] and load.cows == carry["fresh.cows"], string.format("createdAt same=%s cows %s vs %s", tostring(load and load.createdAt == carry["fresh.createdAt"]), tostring(load and load.cows), tostring(carry["fresh.cows"])))
	local _, env = readRaw(key)
	ctx.check("reload: the load took the lock (our session, seq 4)", type(env) == "table" and type(env.session) == "table" and env.session.id == obs.inst.sessionId and env.seq == 4, envText(env))

	-- leaderboards: the value written on leave in session 1 is read back from the real OrderedDataStore
	local earn = tonumber(carry["fresh.lbEarnings"]) or 0
	local okD, direct = pcall(function()
		return game:GetService("DataStoreService"):GetOrderedDataStore("WE_LB_earnings_v1"):GetAsync(tostring(player.UserId))
	end)
	if earn > 0 then
		ctx.check("leaderboard: earnings value of session 1 is in the OrderedDataStore", okD and direct == earn, string.format("stored %s, expected %s", tostring(direct), RealSaves.fmt(earn)))
	else
		ctx.fail("leaderboard: session 1 had no organic earnings to submit", "the first session sold nothing (SellAllFinished after a 4 h skip): nothing to read back")
	end
	waitFor(function()
		local r = LB.get("earnings", player)
		return r ~= nil and r.updatedAt > 0
	end, 25)
	local res = LB.get("earnings", player)
	local row = nil
	for _, e in (res and res.entries) or {} do
		if e.userId == player.UserId then
			row = e
		end
	end
	ctx.check("leaderboard: LeaderboardService fetched the global board (updatedAt > 0)", res ~= nil and res.updatedAt > 0, "updatedAt=" .. tostring(res and res.updatedAt))
	ctx.check("leaderboard: the player's row shows the stored value", row ~= nil and row.value >= earn and earn > 0, if row then string.format("row value %s rank %s, stored %s", RealSaves.fmt(row.value), tostring(row.rank), RealSaves.fmt(earn)) else "no row for the player")
	local okSorted, top = pcall(function()
		return game:GetService("DataStoreService"):GetOrderedDataStore("WE_LB_earnings_v1"):GetSortedAsync(false, 10):GetCurrentPage()
	end)
	ctx.note(string.format("GetSortedAsync(earnings): ok=%s entries=%s", tostring(okSorted), if okSorted then tostring(#top) else tostring(top)))

	-- autosave cadence on the real store
	if ctx.args.short then
		ctx.note("short run: autosave cadence skipped")
		return
	end
	local stagger = player.UserId % 20
	local loadedAt = obs.loadedAt or load.at
	local want = 90 + stagger
	waitFor(function()
		return #obs.saves >= 2
	end, (loadedAt + want + 90 + 25) - os.clock())
	local s1, s2 = obs.saves[1], obs.saves[2]
	ctx.check("autosave 1 at loaded + 90 + userId % 20 s (+- 3 s)", s1 ~= nil and math.abs((s1.t - loadedAt) - want) <= 3,
		string.format("first autosave after %s s, expected %d s (stagger %d)", if s1 then string.format("%.1f", s1.t - loadedAt) else "none", want, stagger))
	ctx.check("autosave 2 90 s after the first (+- 3 s)", s1 ~= nil and s2 ~= nil and math.abs((s2.t - s1.t) - 90) <= 3,
		string.format("gap %s s", if s1 and s2 then string.format("%.1f", s2.t - s1.t) else "n/a"))
	if s1 then
		ctx.metric("autosave1AfterLoad", math.floor((s1.t - loadedAt) * 10) / 10)
		ctx.metric("autosaveSeconds", math.floor(s1.dt * 100) / 100)
	end
	if s2 and s1 then
		ctx.metric("autosaveGap", math.floor((s2.t - s1.t) * 10) / 10)
	end
	local _, envA = readRaw(key)
	ctx.check("autosave: stored seq advanced by one per autosave and the lock is kept",
		s1 and s2 and s1.ok and s2.ok and s1.seq == 5 and s2.seq == 6 and type(envA) == "table" and envA.seq == 6 and type(envA.session) == "table",
		string.format("saves ok %s/%s seq %s/%s; stored %s", tostring(s1 and s1.ok), tostring(s2 and s2.ok), tostring(s1 and s1.seq), tostring(s2 and s2.seq), envText(envA)))
	ctx.metric("lastSeq", if type(envA) == "table" then envA.seq else -1)
	ctx.note("autosave writes even when only the clock moved: GameService.autosave has no dirty check (G8 spec 5.x: every 90 s, sim:touch then save); with the sim stepping at 1 Hz the state always changes anyway")
	local b1 = budgets()
	ctx.note("request budget at session start: " .. budgetText(b0))
	ctx.note("request budget after load + boards + 2 autosaves: " .. budgetText(b1))
	ctx.metric("budgetUpdateStart", b0.UpdateAsync or -1)
	ctx.metric("budgetUpdateEnd", b1.UpdateAsync or -1)
	ctx.note("game DataStore calls this session: " .. opsText(obs) .. "; " .. opsText(obs, "UpdateAsync"))
	-- the session now ends with the player present: the save on shutdown (checked in edit mode after the session)
end

function S.lockHeld(ctx, obs)
	local probes = false
	task.spawn(function()
		local ok, err = pcall(engineProbes, ctx)
		if not ok then
			ctx.fail("engine probes threw", err)
		end
		probes = true
	end)
	local outcome = waitOutcome(obs, 70)
	local elapsed = os.clock() - (obs.joinAt or obs.t0)
	commonChecks(ctx, obs)
	local d = lastDiag(obs, "LoadFailed")
	ctx.check("live foreign lock: the join is refused with SessionLocked (no takeover)", outcome == "failed" and d and d.detail == "SessionLocked", outcome .. ": " .. diagText(obs))
	ctx.check("live foreign lock: GameService waited the documented ~24 s before refusing", elapsed >= 23 and elapsed <= 45, string.format("refused %.1f s after the join", elapsed))
	ctx.metric("refusedAfter", math.floor(elapsed * 10) / 10)
	ctx.note("load attempts against the held lock: " .. opsText(obs, "UpdateAsync"))
	local gone = waitFor(function()
		return obs.player == nil or obs.player.Parent == nil
	end, 10)
	ctx.check("live foreign lock: the player is kicked (message: LOAD_MESSAGES.SessionLocked + code)", gone, "player still in the game 10 s after the refusal")
	if obs.player then
		local _, env = readRaw(RealSaves.keyFor(obs.player.UserId))
		ctx.check("live foreign lock: nothing was written (stored value identical to the prepared one)", RealSaves.hash(env, 12) == ctx.args.preparedHash, "stored " .. envText(env))
	end
	waitFor(function()
		return probes
	end, 120)
end

function S.staleLock(ctx, obs)
	local GS = obs.s.GS
	local outcome = waitOutcome(obs, 60)
	commonChecks(ctx, obs)
	local elapsed = os.clock() - (obs.joinAt or obs.t0)
	if not ctx.check("expired lock: taken over, the player becomes ready", outcome == "ready", outcome .. ": " .. diagText(obs)) then
		return
	end
	ctx.metric("readyAfter", math.floor(elapsed * 10) / 10)
	-- the warning is emitted during the load (before this script subscribed); it reaches the log history late
	local took = waitFor(function()
		for _, l in obs.logs do
			if string.find(l.m, "took over a stale lock", 1, true) then
				return true
			end
		end
		local okH, history = pcall(function()
			return game:GetService("LogService"):GetLogHistory()
		end)
		for _, h in (if okH then history else {}) do
			if string.find(tostring(h.message), "took over a stale lock", 1, true) then
				return true
			end
		end
		return false
	end, 8)
	ctx.check("expired lock: DataService logged the takeover", took, "no 'took over a stale lock' warning seen")
	local player = obs.player
	local key = RealSaves.keyFor(player.UserId)
	local load = obs.loads[1]
	ctx.check("expired lock: the data under the stale lock was loaded unchanged", load and load.present and load.digest == ctx.args.preparedDataDigest,
		string.format("loaded %s, prepared %s", tostring(load and load.digest), tostring(ctx.args.preparedDataDigest)))
	local _, env = readRaw(key)
	ctx.check("expired lock: the lock now belongs to this server", type(env) == "table" and type(env.session) == "table" and env.session.id == obs.inst.sessionId and env.seq == (ctx.args.preparedSeq or -9) + 1, envText(env))

	-- late-game state through the simulation's commands, then its stored size
	local b0 = budgets()
	local iterations = tonumber(ctx.args.richIterations) or 60
	buildRich(ctx, obs, iterations)
	local state = GS.getState(player)
	if state == nil then
		ctx.fail("late game: state", "no state after the builder")
		return
	end
	local snap, bytes = obs.s.SL.snapshot(state, 1e9)
	ctx.note(string.format("late-game state: cows=%d keys=%d stats=%d snapshot estimate %s bytes", cowCount(state), count(state), count(state.stats), RealSaves.fmt(bytes)))
	local t = os.clock()
	local okSave = GS.saveNow(player)
	local dt = os.clock() - t
	local _, env2 = readRaw(key)
	local size = RealSaves.jsonSize(env2) or -1
	ctx.check("late game: saveNow writes the late-game state", okSave and type(env2) == "table" and type(env2.data) == "table", "saveNow=" .. tostring(okSave) .. " " .. envText(env2))
	ctx.check("late game: stored size is far below the 4,194,304 per-key limit (< 25 %)", size > 0 and size < RealSaves.MAX_VALUE / 4,
		string.format("stored %s JSON characters = %.1f %% of the limit", RealSaves.fmt(size), size * 100 / RealSaves.MAX_VALUE))
	ctx.metric("lateProfileJson", size)
	ctx.metric("lateProfilePercentOfLimit", math.floor(size * 1000 / RealSaves.MAX_VALUE) / 10)
	ctx.metric("lateSnapshotEstimate", bytes)
	ctx.metric("lateSaveSeconds", math.floor(dt * 100) / 100)
	ctx.metric("lateCows", cowCount(state))
	local b1 = budgets()
	ctx.note("request budget before the builder: " .. budgetText(b0))
	ctx.note("request budget after builder + saveNow: " .. budgetText(b1))
	ctx.note("game DataStore calls this session: " .. opsText(obs))
	-- ends with the player present: shutdown save, checked after the session
end

-- corrupted values: the join must fail cleanly (or load what is there) and never overwrite the stored data
local function corruptSession(expectCode: string?)
	return function(ctx, obs)
		local GS = obs.s.GS
		local outcome = waitOutcome(obs, 60)
		commonChecks(ctx, obs)
		local d = lastDiag(obs, "LoadFailed")
		local player = obs.player
		local what = string.format("outcome=%s diagnostics=%s", outcome, diagText(obs))
		if outcome == "ready" then
			local state = GS.getState(player)
			local created = state and state.meta and state.meta.createdAt
			local fresh = created ~= nil and math.abs(created - GS.now()) < 120
			what ..= string.format(" | session started: cows=%d yen=%s createdAt %s", cowCount(state), RealSaves.fmt(state and state.wallet and state.wallet.yen), if fresh then "= now (a FRESH ranch)" else "kept")
			ctx.metric("startedFresh", fresh)
			ctx.metric("startedCows", cowCount(state))
		end
		if expectCode then
			ctx.check("the join is refused with " .. expectCode, outcome == "failed" and d ~= nil and d.detail == expectCode, what)
		else
			ctx.check("the join does not start a fresh ranch over saved data", outcome ~= "ready" or ctx.args.preparedCows == nil or cowCount(GS.getState(player)) >= ctx.args.preparedCows, what)
		end
		ctx.note(what)
		ctx.note("game DataStore calls: " .. opsText(obs) .. "; load " .. (if obs.loads[1] then string.format("ok=%s code=%s present=%s", tostring(obs.loads[1].ok), tostring(obs.loads[1].code), tostring(obs.loads[1].present)) else "none"))
		if player and outcome ~= "ready" then
			task.wait(2)
			local _, env = readRaw(RealSaves.keyFor(player.UserId))
			ctx.check("stored value untouched after the refusal", RealSaves.hash(env, 12) == ctx.args.preparedHash or (ctx.args.preparedDataHash ~= nil and type(env) == "table" and RealSaves.hash(env.data, 12) == ctx.args.preparedDataHash),
				"stored now: " .. envText(env))
			if ctx.args.preparedHash and RealSaves.hash(env, 12) ~= ctx.args.preparedHash then
				ctx.note("envelope changed (data kept?): " .. envText(env))
			end
		end
	end
end

S.corruptType = corruptSession("Corrupt")
S.noData = corruptSession(nil)
S.dataNoMeta = corruptSession(nil)
S.schemaFuture = corruptSession("SchemaTooNew")
S.dataFuture = corruptSession("SchemaTooNew")

function saves.run(ctx)
	if not ctx.args.sessionName then
		ctx.fail("saves", "run this suite only with --real-saves (the driver runs its session plan)")
		return
	end
	if ctx.args.realSaves ~= true then
		ctx.fail("guard", "the driver's guard failed: this session runs on the in-memory mock, nothing here is a real save")
	end
	local fn = S[ctx.args.sessionName]
	if fn == nil then
		ctx.fail("saves", "unknown session " .. tostring(ctx.args.sessionName))
		return
	end
	-- shadow copy of this session's results in the test store (RealSaves.play merges it when Studio ends the session
	-- before EndTest, which it does ~1 s after the game kicked the only player)
	local shadow = { passed = 0, failed = 0, failures = {}, notes = {}, metrics = {} }
	local check, fail, note, metric = ctx.check, ctx.fail, ctx.note, ctx.metric
	ctx.check = function(name, cond, msg)
		if cond then
			shadow.passed += 1
		else
			shadow.failed += 1
			table.insert(shadow.failures, { name = name, message = string.sub(tostring(msg or "check failed"), 1, 400) })
		end
		return check(name, cond, msg)
	end
	ctx.fail = function(name, msg)
		shadow.failed += 1
		table.insert(shadow.failures, { name = name, message = string.sub(tostring(msg or "failed"), 1, 400) })
		return fail(name, msg)
	end
	ctx.note = function(text)
		table.insert(shadow.notes, string.sub(tostring(text), 1, 400))
		return note(text)
	end
	ctx.metric = function(name, value)
		shadow.metrics[name] = value
		return metric(name, value)
	end
	ctx.flushShadow = function()
		pcall(function()
			game:GetService("DataStoreService"):GetDataStore(RealSaves.TEST_STORE):SetAsync(RealSaves.shadowKey(ctx.args.sessionName), shadow)
		end)
	end
	local obs = observe(ctx)
	fn(ctx, obs)
	ctx.flushShadow()
end

-- ---------------------------------------------------------------------------------------------------------
-- the session plan (edit mode: prep before, after after each play session)
-- ---------------------------------------------------------------------------------------------------------

local function deepCopy(v)
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, x in v do
		out[k] = deepCopy(x)
	end
	return out
end

saves.plan = {
	{
		name = "fresh",
		prep = function(api)
			for _, suffix in { "", "_b1", "_b2", "_corrupt" } do
				api.write(api.key .. suffix, nil)
			end
			for _, s in RealSaves.LB_STORES do
				api.writeBoard(s, nil)
			end
			local v = api.read()
			api.check("prep: the player's key is empty", v == nil, envText(v))
			return nil
		end,
		after = function(api)
			local v = api.read()
			api.check("after the session: stored data still equals what the session released",
				type(v) == "table" and RealSaves.hash(v.data) == api.carry["fresh.storedDigest"] and v.session == nil,
				"stored " .. envText(v) .. " digest " .. (if type(v) == "table" then RealSaves.hash(v.data) else "-") .. " vs " .. tostring(api.carry["fresh.storedDigest"]))
			local earn = tonumber(api.carry["fresh.lbEarnings"]) or 0
			local best = tonumber(api.carry["fresh.lbBestSale"]) or 0
			local e = api.readBoard("WE_LB_earnings_v1")
			local b = api.readBoard("WE_LB_bestSale_v1")
			api.check("boards written on leave: earnings and best sale", (earn == 0 or e == earn) and (best == 0 or b == best),
				string.format("earnings stored %s expected %s; best sale stored %s expected %s", tostring(e), RealSaves.fmt(earn), tostring(b), RealSaves.fmt(best)))
		end,
	},
	{
		name = "reload",
		args = { suiteTimeout = 290 },
		after = function(api)
			local v = api.read()
			local last = tonumber(api.carry["reload.lastSeq"])
			api.check("save on shutdown: lock released and one more write after the last autosave",
				type(v) == "table" and v.session == nil and type(v.data) == "table" and (last == nil or v.seq == last + 1),
				string.format("stored %s, last autosave seq %s", envText(v), tostring(last)))
		end,
	},
	{
		name = "lockHeld",
		args = { suiteTimeout = 200 },
		prep = function(api)
			local v = api.read()
			if type(v) ~= "table" then
				error("lockHeld prep: no stored envelope to lock (" .. envText(v) .. ")")
			end
			v.session = { id = FOREIGN_LIVE, at = api.now() }
			api.write(nil, v)
			local back = api.read()
			api.check("prep: a live foreign lock is stored", type(back) == "table" and type(back.session) == "table" and back.session.id == FOREIGN_LIVE, envText(back))
			return { preparedHash = RealSaves.hash(back, 12) }
		end,
		after = function(api, report)
			local v = api.read()
			api.check("after the refused session: the foreign lock and the data are untouched", type(v) == "table" and type(v.session) == "table" and v.session.id == FOREIGN_LIVE, envText(v))
		end,
	},
	{
		name = "staleLock",
		args = { suiteTimeout = 280 },
		prep = function(api)
			local v = api.read()
			if type(v) ~= "table" then
				error("staleLock prep: no stored envelope (" .. envText(v) .. ")")
			end
			v.session = { id = FOREIGN_DEAD, at = api.now() - 400 }
			api.write(nil, v)
			local back = api.read()
			return { preparedSeq = back.seq, preparedDataDigest = RealSaves.hash(back.data) }
		end,
		after = function(api)
			local v = api.read()
			api.check("after the late-game session: lock released, late-game data stored", type(v) == "table" and v.session == nil and type(v.data) == "table", envText(v))
			if type(v) == "table" and type(v.data) == "table" then
				api.carry.richEnvelope = deepCopy(v)
				api.metric("lateStoredJson", RealSaves.jsonSize(v))
			end
		end,
	},
	{
		name = "corruptType",
		prep = function(api)
			api.write(api.key .. "_corrupt", nil)
			local value = "studio-test: this is not a table"
			api.write(nil, value)
			return { preparedHash = RealSaves.hash(value, 12) }
		end,
		after = function(api)
			local v = api.read()
			api.check("wrong type: the stored string is still there", v == "studio-test: this is not a table", envText(v))
			local c = api.read(api.key .. "_corrupt")
			api.check("wrong type: DataService preserved the unreadable value at <key>_corrupt", type(c) == "table" and c.raw == "studio-test: this is not a table", "corrupt key: " .. envText(c))
		end,
	},
	{
		name = "noData",
		prep = function(api)
			local value = { schema = 1, seq = 40, savedAt = api.now() - 3600 }
			api.write(nil, value)
			return { preparedHash = RealSaves.hash(value, 12), preparedCows = 1 }
		end,
		after = function(api, report)
			local v = api.read()
			api.check("missing data field (seq 40, savedAt set): not replaced by a fresh ranch",
				type(v) == "table" and v.data == nil,
				"stored now " .. envText(v) .. " (the game treated a saved envelope without its data as a new player and wrote a fresh ranch over it)")
		end,
	},
	{
		name = "dataNoMeta",
		prep = function(api)
			local rich = api.carry.richEnvelope
			if type(rich) ~= "table" then
				error("dataNoMeta prep: no late-game envelope from staleLock")
			end
			local data = deepCopy(rich.data)
			data.meta = nil
			data.v = nil
			local value = { schema = 1, seq = rich.seq + 10, savedAt = rich.savedAt, data = data }
			api.write(nil, value)
			return { preparedHash = RealSaves.hash(value, 12), preparedDataHash = RealSaves.hash(data, 12), preparedCows = cowCount(data) }
		end,
		after = function(api, report)
			local v = api.read()
			local rich = api.carry.richEnvelope
			api.check("data without meta / v (herd, wallet, stats present): not replaced by a fresh ranch",
				type(v) == "table" and type(v.data) == "table" and cowCount(v.data) >= cowCount(rich and rich.data),
				string.format("stored now %s cows=%d (prepared cows=%d)", envText(v), if type(v) == "table" then cowCount(v.data) else -1, cowCount(rich and rich.data)))
		end,
	},
	{
		name = "schemaFuture",
		prep = function(api)
			local rich = api.carry.richEnvelope
			local value = { schema = CURRENT_SCHEMA + 1, seq = 70, savedAt = api.now(), data = deepCopy(rich and rich.data) }
			api.write(nil, value)
			return { preparedHash = RealSaves.hash(value, 12) }
		end,
		after = function(api)
			local v = api.read()
			api.check("envelope schema from the future: untouched", type(v) == "table" and v.schema == CURRENT_SCHEMA + 1 and v.seq == 70, envText(v))
		end,
	},
	{
		name = "dataFuture",
		prep = function(api)
			local rich = api.carry.richEnvelope
			local data = deepCopy(rich and rich.data)
			data.v = 2
			local value = { schema = 1, seq = 80, savedAt = api.now(), data = data }
			api.write(nil, value)
			return { preparedHash = RealSaves.hash(value, 12), preparedDataHash = RealSaves.hash(data, 12) }
		end,
		after = function(api)
			local v = api.read()
			api.check("data version from the future (data.v = 2): data untouched", type(v) == "table" and type(v.data) == "table" and v.data.v == 2, envText(v))
			api.check("data version from the future: envelope untouched (no lock taken, no write)", type(v) == "table" and v.seq == 80 and v.session == nil, envText(v))
		end,
	},
}

return saves
