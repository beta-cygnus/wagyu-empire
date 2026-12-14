--!nonstrict
-- RichState (SC): server half of the "client" and "tour" Studio suites.
-- Builds a late-game ranch for the player of a play session through the server's own services and the
-- simulation: trusted server commands (GameService.runServerCommand), purchased time skips
-- (GameService.fastForward), monetization grants the way MonetizationService applies them, and the kernel's
-- trusted mutation entry point (Sim:mutate with Wallet.earn / Reputation.add / Stats.inc / Unlocks.grant, the
-- way tests/Helpers.luau and the e2e lane build states). Never writes raw state.
-- Only ever required by the Studio test suites (never in a normal play session).
--
--   RichState.serve(ctx)  -- waits for "<suite>.rich" { want = bool } from the client, builds when asked,
--                         -- answers "<suite>.richDone" { ok, seconds, cows, yen, unlocked, failed, granted, ... }

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local RichState = {}

local function serverModules()
	local server = ServerScriptService:WaitForChild("Server", 10)
	local services = server and server:WaitForChild("Services", 10)
	local shared = ReplicatedStorage:WaitForChild("Shared", 10)
	local core = shared and shared:WaitForChild("Core", 10)
	return {
		GS = require(services:WaitForChild("GameService")),
		Wallet = require(core:WaitForChild("Wallet")),
		Unlocks = require(core:WaitForChild("Unlocks")),
		Stats = require(core:WaitForChild("Stats")),
		Reputation = require(core:WaitForChild("Systems"):WaitForChild("Reputation")),
	}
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

local function sortedKeys(t): { string }
	local out = {}
	if type(t) == "table" then
		for k in t do
			table.insert(out, tostring(k))
		end
	end
	table.sort(out)
	return out
end

local function listOf(cfgModule): { any }
	if type(cfgModule) == "table" and type(cfgModule.list) == "table" then
		return cfgModule.list
	end
	return {}
end

-- Builds the late-game ranch. Returns a plain summary table (bus-safe).
function RichState.build(ctx, player: Player)
	local t0 = os.clock()
	local m = serverModules()
	local GS = m.GS
	local deadline = os.clock() + 30
	while not GS.isReady(player) and os.clock() < deadline do
		task.wait(0.2)
	end
	if not GS.isReady(player) then
		return { ok = false, reason = "session not ready after 30 s" }
	end
	local sim = GS.getSim()
	local cfg = sim.config
	local failed, okCounts, diagnostics = {}, {}, {}
	local stopDiag = GS.onDiagnostic(function(p, kind, detail)
		if p == player and #diagnostics < 12 then
			table.insert(diagnostics, tostring(kind) .. ": " .. string.gsub(string.sub(tostring(detail), 1, 160), "[\128-\255]", "?"))
		end
	end)
	local function live()
		return GS.getState(player)
	end
	local function cmd(name, args)
		local ok, res = GS.runServerCommand(player, name, args)
		if ok then
			okCounts[name] = (okCounts[name] or 0) + 1
		elseif #failed < 40 then
			table.insert(failed, name .. ":" .. tostring(res))
		end
		return ok, res
	end
	local function mutate(fn)
		local state = live()
		if state then
			sim:mutate(state, GS.now(), fn)
		end
	end
	local function skip(seconds)
		GS.fastForward(player, seconds)
		task.wait()
	end
	local function buyCalves()
		local s = live()
		local offers = s and s.herd and s.herd.offers or {}
		for _, id in sortedKeys(offers) do
			cmd("Herd.BuyCalf", { offerId = id })
		end
	end
	local function finished(): { string }
		local out = {}
		local s = live()
		for id, cow in (s and s.herd and s.herd.cows or {}) do
			if cow.stage == "finished" and cow.lock == nil then
				table.insert(out, id)
			end
		end
		table.sort(out)
		return out
	end

	-- what a paying late-game player owns: every pass (as MonetizationService grants them)
	for _, passId in { "vip", "offline_plus", "auto_care", "big_ranch", "lucky_genes" } do
		cmd("Monetization.GrantPass", { passId = passId, source = "studio-test" })
	end
	-- a long first run: money, reputation, finished cows (kernel trusted mutation, as tests/Helpers.luau does)
	mutate(function(state, c)
		m.Wallet.earn(state, 5e10, "studio-test", c)
		m.Reputation.add(state, 2e5, "studio-test", c)
		m.Stats.inc(state, "cows.finished", 30)
	end)
	buyCalves()
	skip(1800)
	local f = finished()
	if f[1] then
		cmd("Market.SellCow", { cowId = f[1] }) -- first sale: facilities + store
	end
	for _ = 1, 3 do
		for _, def in listOf(cfg.Facilities) do
			cmd("Facilities.Upgrade", { facilityId = def.id })
		end
	end
	for _, role in listOf(cfg.StaffRoles) do
		cmd("Staff.Hire", { roleId = role.id })
	end
	local started = 0
	for _, tech in listOf(cfg.ResearchTree) do
		if started < 3 and cmd("Research.Start", { techId = tech.id }) then
			started += 1
		end
	end
	buyCalves()
	skip(3600)
	buyCalves()
	-- butchery + cuts, contracts, retail, breeding
	f = finished()
	if f[1] then
		cmd("Processing.Send", { cowId = f[1] })
	end
	skip(900)
	local s = live()
	for _, id in sortedKeys(s and s.contracts and s.contracts.offers) do
		cmd("Contracts.Accept", { offerId = id })
		break
	end
	s = live()
	for _, key in sortedKeys(s and s.inventory and s.inventory.lots) do
		local cutId, q = string.match(key, "^(.-):(%d+)$")
		if cutId then
			cmd("Retail.SetItem", { cutId = cutId, quality = tonumber(q), on = true })
			break
		end
	end
	s = live()
	local b = s and s.breeding
	if b and type(b.catalogue) == "table" and b.catalogue[1] then
		cmd("Breeding.BuyStraw", { offerId = b.catalogue[1].id })
	end
	s = live()
	local damId, lotId
	for _, id in sortedKeys(s and s.herd and s.herd.cows) do
		local cow = s.herd.cows[id]
		if cow.sex == "F" and cow.lock == nil and (cow.stage == "finisher" or cow.stage == "finished") then
			damId = id
			break
		end
	end
	for _, id in sortedKeys(s and s.breeding and s.breeding.straws) do
		lotId = id
		break
	end
	if damId and lotId then
		cmd("Breeding.Start", { damId = damId, lotId = lotId })
	end
	buyCalves()
	skip(600)
	-- every system unlocked (fallback for any gate the commands above did not open; reported)
	local granted = {}
	mutate(function(state, c)
		for _, flag in { "sys.facilities", "sys.processing", "sys.contracts", "sys.staff", "sys.breeding", "sys.research", "sys.retail", "sys.prestige", "perm.store" } do
			if not m.Unlocks.has(state, flag) then
				table.insert(granted, flag)
				m.Unlocks.grant(state, flag, c)
			end
		end
	end)
	stopDiag()
	s = live()
	local names = {}
	for k, v in okCounts do
		table.insert(names, k .. "=" .. v)
	end
	table.sort(names)
	local summary = {
		ok = s ~= nil,
		seconds = math.floor((os.clock() - t0) * 10 + 0.5) / 10,
		cows = if s then count(s.herd and s.herd.cows) else 0,
		yen = if s and s.wallet then s.wallet.yen else 0,
		unlocked = if s then count(s.unlocks) else 0,
		commandsOk = table.concat(names, " "),
		failed = table.concat(failed, " "),
		granted = table.concat(granted, " "),
		diagnostics = table.concat(diagnostics, " | "),
	}
	ctx.note(string.format("rich state built in %.1f s: cows=%d unlocks=%d; commands ok: %s", summary.seconds, summary.cows, summary.unlocked, summary.commandsOk))
	if #failed > 0 then
		ctx.note("rich state: commands refused (expected for some gates): " .. summary.failed)
	end
	if #granted > 0 then
		ctx.note("rich state: gates granted by the fallback (not reached through commands): " .. summary.granted)
	end
	if #diagnostics > 0 then
		ctx.note("rich state: GameService diagnostics during the build: " .. summary.diagnostics)
	end
	return summary
end

-- Server half of a client-driven suite: answer the client's rich-state request, then return so the framework
-- collects the client result.
function RichState.serve(ctx)
	local players = ctx.waitForPlayers(nil, 60)
	if #players == 0 then
		ctx.fail("player joined", "no player in the session")
		return
	end
	local topic = ctx.suite .. ".rich"
	local wait = tonumber(ctx.args.richWait) or 300
	local player, payload = ctx.waitClient(topic, wait)
	if player == nil then
		ctx.note("no rich-state request from the client within " .. wait .. " s")
		return
	end
	if type(payload) == "table" and payload.want then
		local ok, summary = pcall(RichState.build, ctx, player)
		if not ok then
			ctx.fail("rich state build", summary)
			summary = { ok = false, reason = tostring(summary) }
		end
		ctx.sendClient(player, ctx.suite .. ".richDone", summary)
	else
		ctx.sendClient(player, ctx.suite .. ".richDone", { ok = true, skipped = true })
	end
end

return RichState
