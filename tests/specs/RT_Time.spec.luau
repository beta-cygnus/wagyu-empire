--!strict
-- RT2 red team, lens "Time": clocks, offline catch-up, time skips, cooldowns, boosts, prestige, determinism,
-- plus a systematic hostile-argument sweep over every client command.
-- Every test states one invariant that must hold whatever a client sends or a save contains. The game is
-- driven only through sim:command (client entry point, server = false), the kernel's public clock calls
-- (step / catchUp / fastForward / prepare, which the server calls with ITS clock) and persisted state.
-- Server-only helpers (game:give, sim:mutate, server commands) are used only to set up a scenario.
-- Failing invariants are real defects routed in design/requests/RT2.md (7 at the time of writing: EMA burst
-- rewards (K), calf-offer refresh on rejoin + reload nondeterminism (G1), login double claim and daily-quest
-- redraw on a backwards clock (G6b), VIP daily lock (G8), care lock on a fast clock (G1)).
-- Output is identical with --shuffle=3 and --shuffle=11 (fingerprint lines included).
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Util = require("../../src/shared/Core/Util")
local Validate = require("../../src/shared/Core/Validate")
local Stats = require("../../src/shared/Core/Stats")
local Mods = require("../../src/shared/Core/Mods")
local Sim = require("../../src/shared/Core/Sim")
local Reputation = require("../../src/shared/Core/Systems/Reputation")
local Boosts = require("../../src/shared/Core/Systems/Boosts")
local Daily = require("../../src/shared/Core/Systems/Daily")
local Herd = require("../../src/shared/Core/Systems/Herd")

local DAY = 86400

-- ------------------------------------------------------------------------------------------- helpers

local function sortedKeys(t: any): { any }
	if type(t) ~= "table" then
		return {}
	end
	return Util.sortedKeys(t)
end

local function firstKey(t: any): any
	return sortedKeys(t)[1]
end

local function stripDerived(state: any): any
	local c = Util.deepCopy(state)
	c.derived = nil
	return c
end

local function restoreInto(target: any, source: any)
	table.clear(target)
	for k, v in Util.deepCopy(source) do
		target[k] = v
	end
end

local function regularOffer(g: any): string?
	for _, oid in sortedKeys(g.state.herd.offers) do
		if not g.state.herd.offers[oid].starter then
			return oid
		end
	end
	return nil
end

local function regularOfferCount(state: any): number
	local n = 0
	for _, offer in state.herd.offers do
		if not offer.starter then
			n += 1
		end
	end
	return n
end

local function buyAllRegular(g: any): number
	local n = 0
	for _ = 1, 20 do
		local id = regularOffer(g)
		if id == nil then
			break
		end
		local ok = g:cmd("Herd.BuyCalf", { offerId = id })
		if not ok then
			break
		end
		n += 1
	end
	return n
end

local function anyCow(g: any, pred: ((any) -> boolean)?): any
	for _, id in sortedKeys(g.state.herd.cows) do
		local c = g.state.herd.cows[id]
		if pred == nil or pred(c) then
			return c
		end
	end
	return nil
end

-- Pins a cow the test follows (Herd.SetKeep, a client command). RTM round D: since the round E ORCH decision
-- (Market policy.offlineSell, on by default) finished cows are sold during offline catch-up and time skips, so a
-- test that measures one cow's age across the absence keeps that cow; the rest of the herd still sells.
local function keepCow(g: any, cow: any): any
	assert(cow ~= nil, "no cow to keep")
	assert((g:cmd("Herd.SetKeep", { cowId = cow.id, keep = true })), "Herd.SetKeep refused")
	return cow
end

-- Server-side setup only: reputation + run stats so facility / perk requirements are met.
local function boostProgress(g: any, rep: number)
	g.sim:mutate(g.state, g.now, function(state, ctx)
		Reputation.add(state, rep, "test", ctx)
		Stats.inc(state, "cows.sold", 50)
		Stats.inc(state, "cows.processed", 20)
		Stats.inc(state, "contracts.completed", 20)
		Stats.inc(state, "cows.finished", 200)
		Mods.invalidate(state)
	end)
end

-- A ranch with most systems in use: facilities, a full herd, research, staff, a processing job, straws,
-- a breeding job, an accepted contract and an aging rack (whatever the config lets us reach).
local function richGame(seed: number?): any
	local g = Helpers.newGame({ seed = seed or 777, yen = 1e10, unlockAll = true })
	local cfg = g.sim.config
	boostProgress(g, 2e5)
	for _ = 1, 8 do
		for _, f in cfg.Facilities.list do
			g:cmd("Facilities.Upgrade", { facilityId = f.id })
		end
	end
	for _ = 1, 3 do
		buyAllRegular(g)
		g:cmd("Herd.RerollOffers", {})
	end
	g:advance(420, 2)
	local finished = anyCow(g, function(c)
		return c.stage == "finished" and c.lock == nil
	end)
	if finished then
		g:cmd("Processing.Send", { cowId = finished.id })
	end
	g:cmd("Research.Start", { techId = cfg.ResearchTree.list[1].id })
	g:cmd("Staff.Hire", { roleId = cfg.StaffRoles.list[1].id })
	local cat = g.state.breeding.catalogue
	if cat[1] then
		g:cmd("Breeding.BuyStraw", { offerId = cat[1].id })
	end
	local dam = anyCow(g, function(c)
		return c.sex == "F" and c.lock == nil
	end)
	local lot = firstKey(g.state.breeding.straws)
	if dam and lot then
		g:cmd("Breeding.Start", { damId = dam.id, lotId = lot })
	end
	local offer = firstKey(g.state.contracts.offers)
	if offer then
		g:cmd("Contracts.Accept", { offerId = offer })
	end
	g:advance(60, 2)
	for _, lotKey in sortedKeys(g.state.inventory.lots) do
		local cutId, q = string.match(lotKey, "^(.-):(%d)$")
		if (g:cmd("Inventory.StartAging", { cutId = cutId, quality = tonumber(q), kg = 1 })) then
			break
		end
	end
	-- leave a butchery job and a research project in flight
	local next = anyCow(g, function(c)
		return (c.stage == "finished" or c.stage == "finisher") and c.lock == nil
	end)
	if next then
		g:cmd("Processing.Send", { cowId = next.id })
	end
	for _, tech in cfg.ResearchTree.list do
		if (g:cmd("Research.Start", { techId = tech.id })) then
			break
		end
	end
	g:events()
	g:errors()
	return g
end

-- Hostile values a client can put in any argument slot. `special` = cannot cross a Roblox remote
-- (metatables, cycles), so for those only transactionality is required, not a clean error code.
local function hostileValues(): { { label: string, value: any, special: boolean } }
	local cyc: any = {}
	cyc.self = cyc
	cyc.cowId = cyc
	local deep: any = {}
	local cur = deep
	for _ = 1, 80 do
		cur.x = {}
		cur = cur.x
	end
	local trap = setmetatable({}, {
		__index = function()
			error("metatable trap")
		end,
		__len = function()
			error("len trap")
		end,
	})
	local list = {
		{ label = "nil", value = nil, special = false },
		{ label = "false", value = false, special = false },
		{ label = "true", value = true, special = false },
		{ label = "0", value = 0, special = false },
		{ label = "-1", value = -1, special = false },
		{ label = "0.5", value = 0.5, special = false },
		{ label = "-0.5", value = -0.5, special = false },
		{ label = "1e308", value = 1e308, special = false },
		{ label = "-1e308", value = -1e308, special = false },
		{ label = "NaN", value = 0 / 0, special = false },
		{ label = "inf", value = math.huge, special = false },
		{ label = "-inf", value = -math.huge, special = false },
		{ label = "2^53", value = 2 ^ 53, special = false },
		{ label = "empty string", value = "", special = false },
		{ label = "huge string", value = string.rep("x", 200000), special = false },
		{ label = "path string", value = "a/b", special = false },
		{ label = "nul string", value = "c1\0", special = false },
		{ label = "numeric string", value = "1", special = false },
		{ label = "nonexistent id", value = "zz_does_not_exist", special = false },
		{ label = "empty table", value = {}, special = false },
		{ label = "array", value = { 1, 2, 3 }, special = false },
		{ label = "mixed table", value = { 1, x = 2, [3.5] = "y" }, special = false },
		{ label = "deep table", value = deep, special = false },
		{ label = "cycle", value = cyc, special = true },
		{ label = "metatable", value = trap, special = true },
	}
	return list
end

-- Arguments a well-formed client would send for each command, built from the current state.
local function validArgs(g: any): { [string]: { [string]: any } }
	local cfg = g.sim.config
	local s = g.state
	local cow = anyCow(g, nil)
	local fem = anyCow(g, function(c)
		return c.sex == "F"
	end)
	local cowId = if cow then cow.id else "c1"
	local lotKey = firstKey(s.inventory.lots)
	local cutId, q = "ribeye", 3
	if type(lotKey) == "string" then
		local c, qq = string.match(lotKey, "^(.-):(%d)$")
		cutId, q = c :: string, tonumber(qq) :: number
	elseif cfg.Cuts.list[1] then
		cutId = cfg.Cuts.list[1].id
	end
	local catalogue = s.breeding.catalogue
	return {
		["Achievements.Claim"] = { id = cfg.AchievementDefs.list[1].id },
		["Breeding.BuyStraw"] = { offerId = if catalogue[1] then catalogue[1].id else "sire1" },
		["Breeding.Cancel"] = { jobId = firstKey(s.breeding.jobs) or "j1" },
		["Breeding.ClaimCalf"] = { nurseryId = firstKey(s.breeding.nursery) or "n1" },
		["Breeding.DiscardStraw"] = { lotId = firstKey(s.breeding.straws) or "s1" },
		["Breeding.Preview"] = { damId = if fem then fem.id else cowId, lotId = firstKey(s.breeding.straws) or "s1" },
		["Breeding.RegisterSire"] = { cowId = cowId },
		["Breeding.ReleaseCalf"] = { nurseryId = firstKey(s.breeding.nursery) or "n1" },
		["Breeding.RerollCatalogue"] = {},
		["Breeding.Start"] = { damId = if fem then fem.id else cowId, lotId = firstKey(s.breeding.straws) or "s1" },
		["Collection.ClaimMilestone"] = { milestoneId = "m1" },
		["Contracts.Abandon"] = { contractId = firstKey(s.contracts.active) or "k1" },
		["Contracts.Accept"] = { offerId = firstKey(s.contracts.offers) or "k1" },
		["Contracts.Decline"] = { offerId = firstKey(s.contracts.offers) or "k1" },
		["Contracts.Deliver"] = { contractId = firstKey(s.contracts.active) or "k1", line = 1, quality = q },
		["Daily.Claim"] = {},
		["Daily.ClaimPlaytime"] = { giftId = cfg.DailyRewards.playtime.list[1].id },
		["Facilities.Upgrade"] = { facilityId = "pens" },
		["Herd.BuyCalf"] = { offerId = regularOffer(g) or firstKey(s.herd.offers) or "o1" },
		["Herd.Care"] = { cowId = cowId, actionId = cfg.CareActions.list[1].id },
		["Herd.CareAll"] = {},
		["Herd.Release"] = { cowId = cowId },
		["Herd.RerollName"] = { cowId = cowId },
		["Herd.RerollOffers"] = {},
		["Herd.SetFeed"] = { feedId = cfg.Feeds.list[1].id, cowId = cowId, all = false },
		["Herd.SetKeep"] = { cowId = cowId, keep = true },
		["Inventory.StartAging"] = { cutId = cutId, quality = q, kg = 1 },
		["Market.SellAllFinished"] = {},
		["Market.SellCow"] = { cowId = cowId },
		["Market.SetPolicy"] = { enabled = true, minQuality = 3, holdForEvent = false },
		["Monetization.ClaimVipDaily"] = {},
		["Monetization.Ranch"] = { id = "brush", action = "buy", value = 500, on = true },
		["Prestige.BuyPerk"] = { perkId = cfg.PrestigePerks.list[1].id },
		["Prestige.Preview"] = {},
		["Prestige.Reset"] = { confirm = true },
		["Processing.SellAged"] = { rackId = firstKey(s.inventory.racks) or "r1" },
		["Processing.SellAll"] = { keepReserved = true },
		["Processing.SellCuts"] = { cutId = cutId, quality = q, kg = 1 },
		["Processing.SellOutput"] = {},
		["Processing.Send"] = { cowId = cowId },
		["Processing.SetAuto"] = { enabled = true, minBms = 5 },
		["Quests.Claim"] = { questId = "daily.1" },
		["Quests.RerollDaily"] = { slot = 1 },
		["Research.Cancel"] = { techId = cfg.ResearchTree.list[1].id },
		["Research.Prioritize"] = { techId = cfg.ResearchTree.list[1].id, position = 1 },
		["Research.Start"] = { techId = cfg.ResearchTree.list[2].id, position = 1 },
		["Retail.ClearMenu"] = {},
		["Retail.SetItem"] = { cutId = cutId, on = true, quality = q },
		["Settings.Set"] = { key = "musicVolume", value = 0.5 },
		["Staff.Dismiss"] = { roleId = cfg.StaffRoles.list[1].id, count = 1 },
		["Staff.Hire"] = { roleId = cfg.StaffRoles.list[1].id, count = 1 },
		["Staff.Train"] = { roleId = cfg.StaffRoles.list[1].id },
	}
end

local function walletSane(state: any): string?
	local y = state.wallet.yen
	if type(y) ~= "number" or y ~= y or y < 0 or y > 1e15 or y % 1 ~= 0 then
		return "wallet.yen = " .. tostring(y)
	end
	return nil
end

-- Runs one hostile call; returns a problem string or nil. Restores the base state afterwards.
-- RTM round D speed-up: right after restoreInto the state is a deep copy of `base`, so the "before" image is
-- the same value for every probe of one base; it is built once per base (read-only, deepEqual never writes).
local strippedBase: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any
local function probe(g: any, base: any, name: string, args: any, label: string, special: boolean): string?
	restoreInto(g.state, base)
	local before = strippedBase[base]
	if before == nil then
		before = stripDerived(g.state)
		strippedBase[base] = before
	end
	local ok, code, detail = g:cmd(name, args, false)
	local problem: string? = nil
	if not ok then
		if code == "Internal" and not special then
			problem = string.format("CRASH %s [%s] -> Internal: %s", name, label, tostring(detail))
		elseif not Util.deepEqual(before, stripDerived(g.state)) then
			problem = string.format("CORRUPTION %s [%s] failed with %s but changed the state", name, label, tostring(code))
		end
	end
	if problem == nil then
		local vok, why = Validate.check(g.state)
		if not vok then
			problem = string.format("CORRUPTION %s [%s] ok=%s left a non-JSON-safe state: %s", name, label, tostring(ok), tostring(why))
		end
	end
	if problem == nil then
		local w = walletSane(g.state)
		if w then
			problem = string.format("CORRUPTION %s [%s] %s", name, label, w)
		end
	end
	g:errors()
	g:events()
	return problem
end

-- Ids that exist in the rich state or the config, at most a few per category: cows in every lock / stage,
-- offers, straws, jobs, contracts, racks, techs, roles, perks, cuts, quests...
local function buildIdPool(g: any): { string }
	local s = g.state
	local cfg = g.sim.config
	local pool: { string } = {}
	local seen: { [string]: boolean } = {}
	local function add(id: any)
		if type(id) == "string" and not seen[id] then
			seen[id] = true
			table.insert(pool, id)
		end
	end
	local function addKeys(t: any, n: number)
		local i = 0
		for _, k in sortedKeys(t) do
			i += 1
			if i > n then
				break
			end
			add(k)
		end
	end
	-- one cow per (stage, lock, sex) combination
	local byKind: { [string]: boolean } = {}
	for _, id in sortedKeys(s.herd.cows) do
		local c = s.herd.cows[id]
		local kind = tostring(c.stage) .. tostring(c.lock) .. tostring(c.sex)
		if not byKind[kind] then
			byKind[kind] = true
			add(id)
		end
	end
	addKeys(s.herd.offers, 2)
	addKeys(s.breeding.straws, 2)
	addKeys(s.breeding.jobs, 2)
	addKeys(s.breeding.nursery, 2)
	if s.breeding.catalogue[1] then
		add(s.breeding.catalogue[1].id)
	end
	addKeys(s.contracts.offers, 2)
	addKeys(s.contracts.active, 2)
	addKeys(s.inventory.racks, 2)
	addKeys(s.inventory.lots, 2)
	addKeys(s.processing.jobs, 2)
	for _, item in s.research.queue do
		add(item.id)
	end
	for _, mod in { "Facilities", "StaffRoles", "ResearchTree", "PrestigePerks", "AchievementDefs", "Cuts", "CareActions", "Feeds", "Breeds", "BoostDefs" } do
		local m = cfg[mod]
		if m and m.list then
			add(m.list[1] and m.list[1].id)
			add(m.list[#m.list] and m.list[#m.list].id)
		end
	end
	for _, id in { "daily.1", "daily.3", "daily.bonus", "daily.4", "musicVolume", "auto", "starter", "vip" } do
		add(id)
	end
	add(cfg.DailyRewards.playtime.list[#cfg.DailyRewards.playtime.list].id)
	return pool
end

local idPool: { string } = {}

local function fuzzCommand(g: any, base: any, name: string, template: { [string]: any }): { string }
	local problems = {}
	local function note(p: string?)
		if p ~= nil and #problems < 12 then
			table.insert(problems, p)
		end
	end
	note(probe(g, base, name, table.clone(template), "valid template", false))
	for _, h in hostileValues() do
		note(probe(g, base, name, h.value, "args=" .. h.label, h.special))
	end
	for _, field in sortedKeys(template) do
		for _, h in hostileValues() do
			local args = table.clone(template)
			args[field] = h.value
			note(probe(g, base, name, args, field .. "=" .. h.label, h.special))
		end
		-- ids that exist but belong to something else / something in the wrong state
		if type(template[field]) == "string" then
			for _, id in idPool do
				local args = table.clone(template)
				args[field] = id
				note(probe(g, base, name, args, field .. "=" .. id, false))
			end
		end
	end
	return problems
end

-- Deterministic fingerprint (sorted keys) of a value, for cross-run comparison.
local function fingerprint(v: any): string
	local parts = {}
	local function walk(x: any, depth: number)
		local t = type(x)
		if t == "table" then
			if depth > 40 then
				table.insert(parts, "{deep}")
				return
			end
			table.insert(parts, "{")
			for _, k in Util.sortedKeys(x) do
				table.insert(parts, tostring(k) .. "=")
				walk(x[k], depth + 1)
				table.insert(parts, ",")
			end
			table.insert(parts, "}")
		elseif t == "number" then
			table.insert(parts, string.format("%.17g", x))
		else
			table.insert(parts, tostring(x))
		end
	end
	walk(v, 0)
	local s = table.concat(parts)
	-- djb2-style hash, kept in 32 bits
	local h = 5381
	for i = 1, #s do
		h = (h * 33 + string.byte(s, i)) % 4294967296
	end
	return string.format("%08x/%d", h, #s)
end

-- A fixed play script: buy, care, sell, process, upgrade, step; used by the determinism tests.
local function playScript(g: any, phase: number)
	local cfg = g.sim.config
	if phase == 1 then
		buyAllRegular(g)
		g:advance(60, 1)
		for _, id in sortedKeys(g.state.herd.cows) do
			g:cmd("Herd.Care", { cowId = id, actionId = cfg.CareActions.list[1].id })
		end
		g:advance(200, 1)
		g:cmd("Market.SellAllFinished", {})
		g:cmd("Facilities.Upgrade", { facilityId = "pens" })
		buyAllRegular(g)
		g:advance(30, 1)
	else
		g:cmd("Herd.RerollOffers", {})
		buyAllRegular(g)
		g:advance(240, 1)
		g:cmd("Market.SellAllFinished", {})
		g:cmd("Quests.Claim", { questId = "daily.1" })
		g:cmd("Daily.Claim", {})
		g:advance(30, 1)
	end
end

local function withoutLogins(state: any): any
	local c = stripDerived(state)
	c.stats.logins = nil
	c.runStats.logins = nil
	return c
end

local function firstDiff(a: any, b: any, path: string): string?
	if Util.deepEqual(a, b) then
		return nil
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return path .. ": " .. tostring(a) .. " vs " .. tostring(b)
	end
	local keys = {}
	for k in a do
		keys[k] = true
	end
	for k in b do
		keys[k] = true
	end
	for _, k in Util.sortedKeys(keys) do
		local d = firstDiff(a[k], b[k], path .. "/" .. tostring(k))
		if d then
			return d
		end
	end
	return path
end

-- A game ready for a Legacy reset through the client command (server-side setup of run progress).
local function prestigeReadyGame(): any
	local g = Helpers.newGame({ seed = 99, yen = 1e6, unlockAll = true })
	g.sim:mutate(g.state, g.now, function(state, ctx)
		Reputation.add(state, 2e5, "test", ctx)
		Stats.inc(state, "yen.earned", 2e9)
		Mods.invalidate(state)
	end)
	return g
end

-- ------------------------------------------------------------------------------------------- specs

return function(T: TestKit.T)
	T.describe("RT2 hostile arguments", function()
		T.it("every server command refuses a client call with Forbidden and no state change", function()
			local g = Helpers.newGame({ seed = 5, yen = 1e6, unlockAll = true })
			local problems = {}
			for name, entry in (g.sim :: any)._commands do
				if entry.server then
					for _, args in { {}, { boostId = "growth", seconds = 28800 }, { productId = "yen_small", purchaseId = "x" }, { passId = "vip" }, { seconds = 1800 } } do
						local before = stripDerived(g.state)
						local ok, code = g:cmd(name, args, false)
						if ok or code ~= "Forbidden" or not Util.deepEqual(before, stripDerived(g.state)) then
							table.insert(problems, name .. " -> " .. tostring(ok) .. " " .. tostring(code))
						end
					end
				end
			end
			if #problems > 0 then
				T.fail(table.concat(problems, "\n"))
			end
		end)

		T.it("an unknown or malformed command name is UnknownCommand", function()
			local g = Helpers.newGame({ seed = 5 })
			for _, name in { "", "Herd", "Herd.", ".BuyCalf", "herd.buycalf", string.rep("A", 97), "Herd.BuyCalf\0" } do
				local ok, code = g:cmd(name, {}, false)
				T.expect(ok).toBe(false)
				T.expect(code).toBe("UnknownCommand")
			end
			local ok, code = g.sim:command(g.state, 123 :: any, {}, g.now, nil)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("UnknownCommand")
		end)

		-- one test per client command: top-level hostile args, then each argument field replaced by each
		-- hostile value inside otherwise valid arguments.
		local shared: any = nil
		local function getShared(): any
			if shared == nil then
				local g = richGame(777)
				shared = { g = g, base = Util.deepCopy(g.state), valid = validArgs(g) }
				idPool = buildIdPool(g)
			end
			return shared
		end
		local names = {}
		do
			local probeGame = Helpers.newGame({ seed = 1 })
			for name, entry in (probeGame.sim :: any)._commands do
				if not entry.server then
					table.insert(names, name)
				end
			end
			table.sort(names)
		end
		for _, name in names do
			T.it("hostile args never crash or corrupt: " .. name, function()
				local sh = getShared()
				local template = sh.valid[name]
				if template == nil then
					T.fail("no template for " .. name .. " (new command: add it to validArgs)")
				end
				local problems = fuzzCommand(sh.g, sh.base, name, template)
				if #problems > 0 then
					T.fail(table.concat(problems, "\n      "))
				end
			end)
		end
	end)

	T.describe("RT2 offline catch-up", function()
		T.it("the same away time cannot be claimed twice", function()
			local g = Helpers.newGame({ seed = 11, yen = 1e6, unlockAll = true })
			buyAllRegular(g)
			g:advance(5, 1)
			local s1 = g:offline(3600)
			T.expect(s1).never.toBeNil()
			local after1 = stripDerived(g.state)
			local s2 = g.sim:catchUp(g.state, g.now)
			T.expect(s2).toBeNil()
			T.expect(Util.deepEqual(after1, stripDerived(g.state))).toBe(true)
		end)

		T.it("catch-up never simulates more than cap x efficiency, however long the absence", function()
			local g = Helpers.newGame({ seed = 12, yen = 1e9, unlockAll = true })
			buyAllRegular(g)
			g:advance(2, 1)
			local cow = keepCow(g, anyCow(g, nil))
			local age0 = cow.age
			local cap = Mods.get(g.state, "offline.capSeconds", 7200)
			local eff = Mods.get(g.state, "offline.efficiency", 0.5)
			local s = g:offline(1e9)
			T.expect(s).never.toBeNil()
			T.expect(s.simulatedSeconds).toBeLessThanOrEqual(math.floor(cap * math.min(eff, 1) + 0.5))
			T.expect(g.state.herd.cows[cow.id].age - age0).toBeLessThanOrEqual(cap * math.min(eff, 1) + 1e-6)
			T.expect(s.capped).toBe(true)
		end)

		T.it("catch-up applies the efficiency: 1000 s away at 50 % ages cattle 500 s", function()
			local g = Helpers.newGame({ seed = 13, yen = 1e9, unlockAll = true })
			buyAllRegular(g)
			g:advance(2, 1)
			local cow = keepCow(g, anyCow(g, nil))
			local age0 = cow.age
			g:offline(1000)
			T.expect(g.state.herd.cows[cow.id].age - age0).toBeCloseTo(500, 1e-6)
		end)

		T.it("a clock set backwards (lastSeen in the future) grants nothing and re-anchors lastSeen", function()
			local g = Helpers.newGame({ seed = 14, yen = 1e6, unlockAll = true })
			buyAllRegular(g)
			g:advance(2, 1)
			g.state.meta.lastSeen = g.now + 50000 -- save written by a server whose clock ran fast
			local before = stripDerived(g.state)
			local s = g.sim:catchUp(g.state, g.now)
			T.expect(s).toBeNil()
			T.expect(g.state.meta.lastSeen).toBe(g.now)
			local after = stripDerived(g.state)
			after.meta.lastSeen = before.meta.lastSeen
			T.expect(Util.deepEqual(before, after)).toBe(true)
			-- the next catch-up only counts from the re-anchored instant
			local cow = anyCow(g, nil)
			local age0 = cow.age
			g.now += 100
			g.sim:catchUp(g.state, g.now)
			T.expect(g.state.herd.cows[cow.id].age - age0).toBeLessThanOrEqual(100 + 1e-6)
		end)

		T.it("a hostile lastSeen in a save (NaN, inf, -inf, 0, string, huge negative) never grants more than the cap", function()
			local base = Helpers.newGame({ seed = 15, yen = 1e9, unlockAll = true })
			buyAllRegular(base)
			base:advance(2, 1)
			keepCow(base, base.state.herd.cows[firstKey(base.state.herd.cows)])
			local snap = Util.deepCopy(base.state)
			local cap = 7200 * 0.5
			for _, v in { 0 / 0, math.huge, -math.huge, 0, -1e308, "yesterday", 1e308, -5 } do
				local sim = Sim.new({ strict = true })
				local st = Util.deepCopy(snap)
				st.meta.lastSeen = v
				local cowId = firstKey(st.herd.cows)
				local age0 = st.herd.cows[cowId].age
				sim:prepare(st, base.now)
				local s = sim:catchUp(st, base.now)
				T.expect(st.herd.cows[cowId].age - age0).toBeLessThanOrEqual(cap + 1e-6)
				if s ~= nil then
					T.expect(s.simulatedSeconds).toBeLessThanOrEqual(cap)
				end
				local ok, why = Validate.check(st)
				if not ok then
					T.fail("lastSeen=" .. tostring(v) .. " left a corrupt state: " .. tostring(why))
				end
			end
		end)

		T.it("splitting an absence into many short ones never beats one long absence", function()
			local a = Helpers.newGame({ seed = 16, yen = 1e9, unlockAll = true })
			buyAllRegular(a)
			a:advance(2, 1)
			local b = Helpers.newGame({ seed = 16, yen = 1e9, unlockAll = true })
			buyAllRegular(b)
			b:advance(2, 1)
			local cowId = firstKey(a.state.herd.cows)
			keepCow(a, a.state.herd.cows[cowId])
			keepCow(b, b.state.herd.cows[cowId])
			for _ = 1, 30 do
				a:offline(100)
			end
			b:offline(3000)
			T.expect(a.state.herd.cows[cowId].age).toBeLessThanOrEqual(b.state.herd.cows[cowId].age + 1e-6)
			T.expect(Stats.get(a.state, "yen.earned")).toBeLessThanOrEqual(Stats.get(b.state, "yen.earned") * 1.01 + 1)
		end)

		T.it("offline catch-up does not count as active play (playtime, playtime gifts, income reference)", function()
			local g = Helpers.newGame({ seed = 17, yen = 1e9, unlockAll = true })
			buyAllRegular(g)
			g:advance(10, 1)
			local playtime = Stats.get(g.state, "playtime")
			local session = g.state.daily.playtime.seconds
			local ref = g.state.monetization.income.ref
			g:offline(7200)
			T.expect(Stats.get(g.state, "playtime")).toBe(playtime)
			T.expect(g.state.daily.playtime.seconds).toBeLessThanOrEqual(session)
			T.expect(g.state.monetization.income.ref).toBe(ref)
			for _, gift in g.sim.config.DailyRewards.playtime.list do
				local ok, code = g:cmd("Daily.ClaimPlaytime", { giftId = gift.id })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("NotReady")
			end
		end)

		T.it("catch-up with a cooperative yield gives exactly the same state", function()
			local a = Helpers.newGame({ seed = 18, yen = 1e9, unlockAll = true })
			buyAllRegular(a)
			a:advance(3, 1)
			local b = Helpers.newGame({ seed = 18, yen = 1e9, unlockAll = true })
			buyAllRegular(b)
			b:advance(3, 1)
			a.state.meta.lastSeen = a.now
			b.state.meta.lastSeen = b.now
			local yields = 0
			a.sim:catchUp(a.state, a.now + 7000)
			b.sim:catchUp(b.state, b.now + 7000, {
				yield = function()
					yields += 1
				end,
				yieldEvery = 7,
			})
			T.expect(yields).toBeGreaterThan(0)
			T.expect(fingerprint(stripDerived(a.state))).toBe(fingerprint(stripDerived(b.state)))
		end)

		T.it("catch-up never extends a boost: remaining time only goes down", function()
			local g = Helpers.newGame({ seed = 19, yen = 1e6, unlockAll = true })
			g:cmd("Boosts.Grant", { boostId = "growth", seconds = 1200 }, true)
			local r0 = Boosts.remaining(g.state, "growth")
			g:offline(1000)
			local r1 = Boosts.remaining(g.state, "growth")
			T.expect(r1).toBeLessThan(r0)
			T.expect(r1).toBeCloseTo(r0 - 500, 1e-6)
		end)

		T.it("a non-finite server clock is ignored by catchUp, step and fastForward", function()
			local g = Helpers.newGame({ seed = 20, yen = 1e6, unlockAll = true })
			buyAllRegular(g)
			g:advance(2, 1)
			local before = stripDerived(g.state)
			T.expect(g.sim:catchUp(g.state, 0 / 0)).toBeNil()
			g.sim:catchUp(g.state, math.huge)
			g.sim:step(g.state, 0 / 0, g.now)
			g.sim:step(g.state, -5, g.now)
			g.sim:step(g.state, math.huge, g.now)
			g.sim:fastForward(g.state, 0 / 0, g.now)
			g.sim:fastForward(g.state, -100, g.now)
			g.sim:fastForward(g.state, -math.huge, g.now)
			T.expect(Util.deepEqual(before, stripDerived(g.state))).toBe(true)
		end)
	end)

	T.describe("RT2 time skips", function()
		-- RTM round D speed-up: a day-long skip (17,280 sub-steps) dominated five tests that each built their
		-- own ranch. Their setups are applied to ONE ranch (login claimed, VIP claimed, a small herd), which is
		-- skipped once by a request of 1e9 s (capped to MAX_FAST_FORWARD = one day); each test asserts on a deep
		-- copy of the result, so the assertions are unchanged.
		local SKIP: any = nil
		local function skippedRanch(): (any, any)
			if SKIP == nil then
				local g = Helpers.newGame({ seed = 21, yen = 1e12, unlockAll = true })
				buyAllRegular(g)
				local pre: any = {}
				pre.claimed = (g:cmd("Daily.Claim", {}))
				pre.granted = (g:cmd("Monetization.GrantPass", { passId = "vip" }, true))
				pre.vip = (g:cmd("Monetization.ClaimVipDaily", {}))
				g:advance(5, 1)
				pre.quests = Util.deepCopy(g.state.quests.daily)
				pre.playtime = Stats.get(g.state, "playtime")
				local cow = anyCow(g, nil)
				if cow then
					keepCow(g, cow)
				end
				pre.cowId = if cow then cow.id else nil
				pre.age0 = if cow then cow.age else nil
				g:fastForward(1e9)
				SKIP = { pre = pre, state = Util.deepCopy(g.state), sim = g.sim, now = g.now, mt = getmetatable(g) }
			end
			local copy = setmetatable({ sim = SKIP.sim, state = Util.deepCopy(SKIP.state), now = SKIP.now }, SKIP.mt)
			return copy, SKIP.pre
		end

		T.it("a time skip does not open the daily login reward", function()
			local g, pre = skippedRanch()
			T.expect(pre.claimed).toBe(true)
			local ok2, code = g:cmd("Daily.Claim", {})
			T.expect(ok2).toBe(false)
			T.expect(code).toBe("Cooldown")
		end)

		T.it("a time skip does not redraw or reset the daily quests", function()
			local g, pre = skippedRanch()
			local before = pre.quests
			T.expect(g.state.quests.daily.day).toBe(before.day)
			T.expect(g.state.quests.daily.rerolls).toBe(before.rerolls)
			for key, slot in before.slots do
				T.expect(g.state.quests.daily.slots[key].id).toBe(slot.id)
			end
		end)

		T.it("a time skip does not reopen the VIP daily gift", function()
			local g, pre = skippedRanch()
			T.expect(pre.granted).toBe(true)
			T.expect(pre.vip).toBe(true)
			local ok, code = g:cmd("Monetization.ClaimVipDaily", {})
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Cooldown")
		end)

		T.it("a time skip does not fill session playtime gifts or the playtime stat", function()
			local g, pre = skippedRanch()
			T.expect(Stats.get(g.state, "playtime")).toBe(pre.playtime)
			local ok, code = g:cmd("Daily.ClaimPlaytime", { giftId = g.sim.config.DailyRewards.playtime.list[1].id })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("NotReady")
		end)

		T.it("a time skip leaves lastSeen alone, so it cannot be turned into extra offline time", function()
			local g = Helpers.newGame({ seed = 25, yen = 1e6, unlockAll = true })
			g:advance(5, 1)
			local last = g.state.meta.lastSeen
			g:fastForward(1800)
			T.expect(g.state.meta.lastSeen).toBe(last)
		end)

		T.it("a time skip ages cattle by exactly the skipped seconds (what the product sells)", function()
			local g = Helpers.newGame({ seed = 26, yen = 1e9, unlockAll = true })
			buyAllRegular(g)
			g:advance(2, 1)
			local cow = keepCow(g, anyCow(g, nil))
			local age0 = cow.age
			g:fastForward(1800)
			T.expect(g.state.herd.cows[cow.id].age - age0).toBeCloseTo(1800, 1e-6)
		end)

		T.it("a time skip is capped at MAX_FAST_FORWARD", function()
			local g, pre = skippedRanch() -- the shared ranch was skipped by a request of 1e9 seconds
			T.expect(pre.cowId).never.toBeNil()
			T.expect(g.state.herd.cows[pre.cowId].age - pre.age0).toBeLessThanOrEqual(DAY + 1e-6)
		end)

		T.it("a time skip progresses manual-care cooldowns", function()
			local g = Helpers.newGame({ seed = 28, yen = 1e9, unlockAll = true })
			buyAllRegular(g)
			local cow = keepCow(g, anyCow(g, nil))
			local action = g.sim.config.CareActions.list[1]
			T.expect((g:cmd("Herd.Care", { cowId = cow.id, actionId = action.id }))).toBe(true)
			local ok, code = g:cmd("Herd.Care", { cowId = cow.id, actionId = action.id })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Cooldown")
			g:fastForward(1800)
			T.expect((g:cmd("Herd.Care", { cowId = cow.id, actionId = action.id }))).toBe(true)
		end)

		T.it("a time skip progresses research, butchery, breeding and dry-aging timers", function()
			local g = richGame(31)
			local s = g.state
			-- RTM round H: richGame's own butchery job finishes during its setup and its second Send picks a cow
			-- that is not finished yet (NotReady), so no butchery job was in flight here. Put one in flight.
			for _ = 1, 40 do
				if Util.count(s.processing.jobs) > 0 then
					break
				end
				local ready = anyCow(g, function(c)
					return c.stage == "finished" and c.lock == nil
				end)
				if ready ~= nil then
					local okSend, whySend = g:cmd("Processing.Send", { cowId = ready.id })
					if not okSend then
						T.fail("setup: Processing.Send refused: " .. tostring(whySend))
					end
				else
					g:advance(30, 2)
				end
			end
			local queued = #s.research.queue
			local jobs = Util.count(s.processing.jobs)
			local breeding = Util.count(s.breeding.jobs)
			local racks = {}
			for id, r in s.inventory.racks do
				racks[id] = Util.deepCopy(r)
			end
			-- RTM round D speed-up: the same day-long skip in 30-minute slices (equal to one call, see "thirty
			-- 60-second skips"), stopping as soon as every timer that was running has completed something.
			local skipped = 0
			while skipped < DAY do
				g:fastForward(1800)
				skipped += 1800
				local r = queued == 0 or #s.research.queue < queued
				local p = jobs == 0 or Util.count(s.processing.jobs) < jobs
				local b = breeding == 0 or Util.count(s.breeding.jobs) < breeding
				if r and p and b then
					break
				end
			end
			-- RTM round H: every timer of the title must have been running, or its part of the test was skipped
			-- silently (each check used to be guarded by `if <timer> > 0`, and dry-aging was never checked)
			if queued == 0 or jobs == 0 or breeding == 0 or Util.count(racks) == 0 then
				T.fail(string.format("setup: timers in flight research=%d butchery=%d breeding=%d racks=%d (all must run)", queued, jobs, breeding, Util.count(racks)))
			end
			T.expect(#s.research.queue).toBeLessThan(queued)
			T.expect(Util.count(s.processing.jobs)).toBeLessThan(jobs)
			T.expect(Util.count(s.breeding.jobs)).toBeLessThan(breeding)
			for id, r in racks do
				local now = s.inventory.racks[id]
				-- a rack still aging has progressed; a finished one may have been sold by automation
				if now ~= nil and r.progress < 1 then
					T.expect(now.progress).toBeGreaterThan(r.progress)
				end
			end
		end)

		T.it("thirty 60-second skips equal one 1800-second skip", function()
			local a = Helpers.newGame({ seed = 32, yen = 1e9, unlockAll = true })
			local b = Helpers.newGame({ seed = 32, yen = 1e9, unlockAll = true })
			for _, g in { a, b } do
				buyAllRegular(g)
				g:advance(3, 1)
			end
			for _ = 1, 30 do
				a:fastForward(60)
			end
			b:fastForward(1800)
			local d = firstDiff(stripDerived(a.state), stripDerived(b.state), "")
			if d then
				T.fail("sliced skip differs at " .. d)
			end
		end)
	end)

	T.describe("RT2 cooldowns and clocks", function()
		T.it("the login reward pays once per day, also when claimed twice in one command burst", function()
			local g = Helpers.newGame({ seed = 41, yen = 1e6, unlockAll = true })
			T.expect((g:cmd("Daily.Claim", {}))).toBe(true)
			for _ = 1, 5 do
				local ok, code = g:cmd("Daily.Claim", {})
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Cooldown")
			end
		end)

		T.it("server hopping across midnight onto a slightly slow clock cannot claim the login reward twice", function()
			-- Claim at 00:00:05 UTC on day D; rejoin a server whose clock reads 23:59:55 (D-1); back at day D.
			local dayStart = math.floor(Helpers.DEFAULT_NOW / DAY + 1) * DAY
			local g = Helpers.newGame({ seed = 42, yen = 1e6, unlockAll = true, now = dayStart + 5 })
			T.expect((g:cmd("Daily.Claim", {}))).toBe(true)
			local streak = g.state.daily.login.streak
			local yen = g.state.wallet.yen
			-- save, load on the slow server (prepare runs every init with that server's clock)
			local saved = Util.deepCopy(g.state)
			local sim2 = Sim.new({ strict = true })
			sim2:prepare(saved, dayStart - 5)
			-- back on a correct clock, still day D
			local sim3 = Sim.new({ strict = true })
			sim3:prepare(saved, dayStart + 20)
			local ok, code = sim3:command(saved, "Daily.Claim", {}, dayStart + 20, nil)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Cooldown")
			T.expect(saved.daily.login.streak).toBe(streak)
			T.expect(saved.wallet.yen).toBeLessThanOrEqual(yen)
		end)

		T.it("a clock wobble across midnight does not reopen today's claimed daily quests", function()
			local dayStart = math.floor(Helpers.DEFAULT_NOW / DAY + 1) * DAY
			local g = Helpers.newGame({ seed = 43, yen = 1e9, unlockAll = true, now = dayStart + 5 })
			g:advance(2, 1)
			-- complete and claim whatever daily slot we can by forcing its stats (server-side setup)
			local q = g.state.quests.daily
			local claimed = 0
			for _, key in sortedKeys(q.slots) do
				local slot = q.slots[key]
				local def = g.sim.config.QuestDefs.daily.byId[slot.id]
				g.sim:mutate(g.state, g.now, function(state, _ctx)
					for _, stat in def.stats do
						Stats.inc(state, stat, slot.target * 10 + 1e7)
					end
				end)
				g:advance(1, 1)
				if (g:cmd("Quests.Claim", { questId = "daily." .. key })) then
					claimed += 1
				end
			end
			T.expect(claimed).toBeGreaterThan(0)
			local yenAfter = Stats.get(g.state, "yen.earned")
			local walletAfter = g.state.wallet.yen
			-- RTM round D: the test itself injects target * 10 + 1e7 into each slot's stats; when the seed draws a
			-- daily that tracks yen.earned (d_earn), that injection is not a reward and is subtracted below.
			local injectedEarned = 0
			-- one step on a server whose clock is 10 s behind (previous day), then back to day D
			g.sim:step(g.state, 1, dayStart - 5)
			g.now += 2
			g.sim:step(g.state, 1, g.now)
			T.expect(Util.dayIndex(g.now)).toBe(Util.dayIndex(dayStart + 5))
			-- the player does the objectives again on the same day D
			local again = 0
			for _, key in sortedKeys(g.state.quests.daily.slots) do
				local slot = g.state.quests.daily.slots[key]
				local def = g.sim.config.QuestDefs.daily.byId[slot.id]
				g.sim:mutate(g.state, g.now, function(state, _ctx)
					for _, stat in def.stats do
						Stats.inc(state, stat, slot.target * 10 + 1e7)
						if stat == "yen.earned" then
							injectedEarned += slot.target * 10 + 1e7
						end
					end
				end)
				g:advance(1, 1)
				if (g:cmd("Quests.Claim", { questId = "daily." .. key })) then
					again += 1
				end
			end
			T.expect(again).toBe(0)
			-- no reward reached the wallet or the earnings by any other path either
			T.expect(g.state.wallet.yen).toBe(walletAfter)
			T.expect(Stats.get(g.state, "yen.earned") - injectedEarned).toBe(yenAfter)
		end)

		T.it("care done on a fast-clock server cannot lock that care action for days", function()
			local g = Helpers.newGame({ seed = 92, yen = 1e9, unlockAll = true })
			buyAllRegular(g)
			local cow = anyCow(g, nil)
			local action = g.sim.config.CareActions.list[1]
			-- one command handled by a server whose clock is a day ahead
			T.expect((g.sim:command(g.state, "Herd.Care", { cowId = cow.id, actionId = action.id }, g.now + DAY, nil))).toBe(true)
			-- reload on a correct clock; after one full cooldown the action must be available again
			local saved = Util.deepCopy(g.state)
			local sim2 = Sim.new({ strict = true })
			local t = g.now + 1
			sim2:prepare(saved, t)
			local cd = action.cooldown * 4 + 5
			for i = 1, math.ceil(cd) do
				sim2:step(saved, 1, t + i)
			end
			local ok, code = sim2:command(saved, "Herd.Care", { cowId = cow.id, actionId = action.id }, t + math.ceil(cd), nil)
			-- RTM round D: a successful command returns (true, resultTable), so only a refusal carries a code
			if not ok then
				T.fail("care action still locked after a full cooldown on the correct clock: " .. tostring(code))
			end
			T.expect(ok).toBe(true)
		end)

		T.it("a hostile herd clock marker in a save pulls care cooldowns forward by at most one step", function()
			local g = Helpers.newGame({ seed = 93, yen = 1e9, unlockAll = true })
			buyAllRegular(g)
			local cow = anyCow(g, nil)
			local action = g.sim.config.CareActions.list[1]
			T.expect((g:cmd("Herd.Care", { cowId = cow.id, actionId = action.id }))).toBe(true)
			local readyAt = g.state.herd.cows[cow.id].care[action.id]
			for _, v in { 1e12, 1e308, -1e12 } do
				local saved = Util.deepCopy(g.state)
				saved.herd.lastNow = v
				local sim2 = Sim.new({ strict = true })
				sim2:prepare(saved, g.now)
				sim2:step(saved, 1, g.now + 1)
				T.expect(saved.herd.cows[cow.id].care[action.id]).toBeGreaterThanOrEqual(readyAt - 1 - 1e-9)
			end
		end)

		T.it("rejoin spam at one instant changes nothing but the login count", function()
			local g = richGame(91)
			g:cmd("Herd.RerollOffers", {})
			g:advance(3, 1)
			T.expect(regularOfferCount(g.state)).toBeGreaterThan(0)
			local before = withoutLogins(g.state)
			for _ = 1, 5 do
				local sim2 = Sim.new({ strict = true })
				sim2:prepare(g.state, g.now)
				sim2:catchUp(g.state, g.now)
			end
			local d = firstDiff(before, withoutLogins(g.state), "")
			if d then
				T.fail("a rejoin changed " .. d)
			end
		end)

		T.it("a yenMinutes reward claimed right after one big sale pays no more than the yen earned in those minutes", function()
			local g = Helpers.newGame({ seed = 81, yen = 1e9, unlockAll = true })
			buyAllRegular(g)
			g:advance(420, 2)
			T.expect(Stats.get(g.state, "yen.earned")).toBe(0)
			-- server setup: a 6-day streak claimed yesterday, so today's claim is the 25-minute day-7 reward
			g.sim:mutate(g.state, g.now, function(state, _ctx)
				state.daily.login.streak = 6
				state.daily.login.lastClaimDay = Util.dayIndex(g.now) - 1
			end)
			local okSell, sold = g:cmd("Market.SellAllFinished", {})
			T.expect(okSell).toBe(true)
			local sale = Stats.get(g.state, "yen.earned")
			T.expect(sale).toBeGreaterThan(0)
			local ok, res = g:cmd("Daily.Claim", {})
			T.expect(ok).toBe(true)
			local minutes = res.reward.yenMinutes
			T.expect(minutes).toBeGreaterThan(10)
			local floor = g.sim.config.Balance.REWARD_MIN_INCOME_PER_MIN
			-- the only income of the last `minutes` minutes was `sale`
			T.expect(res.yen).toBeLessThanOrEqual(math.max(sale, minutes * floor) + 1)
		end)

		T.it("a fast server clock cannot lock the VIP daily gift for days", function()
			local g = Helpers.newGame({ seed = 44, yen = 1e6, unlockAll = true })
			T.expect((g:cmd("Monetization.GrantPass", { passId = "vip" }, true))).toBe(true)
			-- one session on a server whose clock is 30 days ahead
			local ok = g.sim:command(g.state, "Monetization.ClaimVipDaily", {}, g.now + 30 * DAY, nil)
			T.expect(ok).toBe(true)
			-- reload on a correct clock the next real day: the gift must be claimable again
			local saved = Util.deepCopy(g.state)
			local sim2 = Sim.new({ strict = true })
			sim2:prepare(saved, g.now + DAY)
			local ok2, code = sim2:command(saved, "Monetization.ClaimVipDaily", {}, g.now + DAY, nil)
			-- RTM round D: a successful claim returns (true, { yen = ... }); only a refusal carries a code
			if not ok2 then
				T.fail("VIP gift still locked on the next real day after a fast-clock claim: " .. tostring(code))
			end
			T.expect(ok2).toBe(true)
			-- and it is still once per day on the correct clock
			T.expect((sim2:command(saved, "Monetization.ClaimVipDaily", {}, g.now + DAY, nil))).toBe(false)
		end)

		T.it("a fast server clock locks the login calendar for at most one day (control for the VIP test)", function()
			local g = Helpers.newGame({ seed = 45, yen = 1e6, unlockAll = true })
			T.expect((g.sim:command(g.state, "Daily.Claim", {}, g.now + 30 * DAY, nil))).toBe(true)
			local saved = Util.deepCopy(g.state)
			local sim2 = Sim.new({ strict = true })
			sim2:prepare(saved, g.now + DAY)
			T.expect((sim2:command(saved, "Daily.Claim", {}, g.now + 2 * DAY, nil))).toBe(true)
		end)

		T.it("manual care cannot be repeated inside its cooldown, by Care or by CareAll", function()
			local g = Helpers.newGame({ seed = 46, yen = 1e9, unlockAll = true })
			buyAllRegular(g)
			g:unlock("herd.careAll")
			local cow = anyCow(g, nil)
			local action = g.sim.config.CareActions.list[1]
			T.expect((g:cmd("Herd.Care", { cowId = cow.id, actionId = action.id }))).toBe(true)
			local readyAt = g.state.herd.cows[cow.id].care[action.id]
			local care0 = Stats.get(g.state, "care." .. action.id)
			g:cmd("Herd.CareAll", {})
			T.expect(g.state.herd.cows[cow.id].care[action.id]).toBe(readyAt)
			T.expect(Stats.get(g.state, "care." .. action.id) - care0).toBeLessThanOrEqual(Util.count(g.state.herd.cows) - 1)
		end)

		T.it("rejoining does not refresh the calf offers early (the refresh timer and paid reroll stand)", function()
			local g = Helpers.newGame({ seed = 47, yen = 1e9, unlockAll = true })
			-- RTM round D: the base pens (2) cannot hold the 3 regular offers, so the board could never be bought
			-- empty and the test stopped at its own setup. Build pens until the whole board fits.
			-- RTM round H: since round G Pens L2+ need cattle finished this run and the board holds 5 offers.
			-- Server-side setup only: credit the run's finished cattle (what the Pens requirement reads), then build
			-- the pens through the client command. The board itself is untouched.
			g.sim:mutate(g.state, g.now, function(state, _ctx)
				Stats.inc(state, "cows.finished", 50)
				Mods.invalidate(state)
			end)
			local boardSize = regularOfferCount(g.state)
			T.expect(boardSize).toBeGreaterThan(0)
			for _ = 1, 8 do
				if Herd.capacity(g.state) - Herd.count(g.state) >= boardSize then
					break
				end
				local okUp, whyUp = g:cmd("Facilities.Upgrade", { facilityId = "pens" })
				if not okUp then
					T.fail("setup: Pens upgrade refused: " .. tostring(whyUp))
				end
			end
			T.expect(Herd.capacity(g.state) - Herd.count(g.state)).toBeGreaterThanOrEqual(boardSize)
			g:advance(2, 1)
			local bought = buyAllRegular(g)
			T.expect(bought).toBeGreaterThan(0)
			T.expect(regularOfferCount(g.state)).toBe(0)
			local offersIn = g.state.herd.offersIn
			T.expect(offersIn).toBeGreaterThan(10)
			-- rejoin at the same instant (save + load on another server)
			local saved = Util.deepCopy(g.state)
			local sim2 = Sim.new({ strict = true })
			sim2:prepare(saved, g.now)
			T.expect(regularOfferCount(saved)).toBe(0)
			T.expect(saved.herd.offersIn).toBeCloseTo(offersIn, 1e-6)
		end)

		T.it("a playtime gift pays once per session, also across a quick rejoin", function()
			local g = Helpers.newGame({ seed = 48, yen = 1e6, unlockAll = true })
			local gift = g.sim.config.DailyRewards.playtime.list[1]
			g:advance(gift.seconds + 2, 2)
			T.expect((g:cmd("Daily.ClaimPlaytime", { giftId = gift.id }))).toBe(true)
			local ok, code = g:cmd("Daily.ClaimPlaytime", { giftId = gift.id })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Invalid")
			local saved = Util.deepCopy(g.state)
			local sim2 = Sim.new({ strict = true })
			sim2:prepare(saved, g.now + 30)
			sim2:catchUp(saved, g.now + 30)
			sim2:step(saved, 1, g.now + 31)
			local ok2 = sim2:command(saved, "Daily.ClaimPlaytime", { giftId = gift.id }, g.now + 31, nil)
			T.expect(ok2).toBe(false)
		end)

		T.it("hostile daily / quest / VIP day fields in a save cannot unlock extra claims", function()
			local g = Helpers.newGame({ seed = 49, yen = 1e6, unlockAll = true })
			T.expect((g:cmd("Daily.Claim", {}))).toBe(true)
			for _, v in { 0 / 0, math.huge, -math.huge, -1e308, 1e308, "x", 2.5, -2 } do
				local saved = Util.deepCopy(g.state)
				saved.daily.login.lastClaimDay = v
				saved.daily.login.streak = v
				local sim2 = Sim.new({ strict = true })
				sim2:prepare(saved, g.now)
				local ok, why = Validate.check(saved)
				if not ok then
					T.fail("lastClaimDay=" .. tostring(v) .. " corrupt: " .. tostring(why))
				end
				T.expect(saved.daily.login.streak).toBeLessThanOrEqual(g.sim.config.DailyRewards.STREAK_CAP)
				T.expect(saved.daily.login.streak).toBeGreaterThanOrEqual(0)
			end
		end)
	end)

	T.describe("RT2 boosts", function()
		T.it("repeated grants never push a boost past its maximum", function()
			local g = Helpers.newGame({ seed = 51, yen = 1e6, unlockAll = true })
			local defs = g.sim.config.BoostDefs
			for _, def in defs.list do
				for _ = 1, 40 do
					g:cmd("Boosts.Grant", { boostId = def.id, seconds = defs.MAX_GRANT_SECONDS }, true)
				end
				T.expect(Boosts.remaining(g.state, def.id)).toBeLessThanOrEqual(def.maxSeconds)
			end
		end)

		T.it("hostile boost timers in a save are clamped or dropped on load", function()
			local g = Helpers.newGame({ seed = 52, yen = 1e6, unlockAll = true })
			local byId = g.sim.config.BoostDefs.byId
			local saved = Util.deepCopy(g.state)
			-- design decision (round F): an IMPOSSIBLE timer (not finite, negative, or longer than the longest
			-- boost the game can grant) loads as spent or absent, never as a positive capped boost; a large but
			-- legal timer (at most the cap) loads unchanged
			saved.boosts.active = {
				growth = { remaining = 1e12, total = 1e12 },
				genes = { remaining = byId.genes.maxSeconds + 1, total = byId.genes.maxSeconds + 1 },
				marbling = { remaining = 0 / 0, total = 5 },
				sell = { remaining = -50, total = 10 },
				care = { remaining = math.huge, total = math.huge },
				not_a_boost = { remaining = 100, total = 100 },
				feed = "x",
				research = { remaining = byId.research.maxSeconds, total = byId.research.maxSeconds },
				praise = { remaining = byId.praise.maxSeconds - 0.5, total = byId.praise.maxSeconds },
			}
			local sim2 = Sim.new({ strict = true })
			sim2:prepare(saved, g.now)
			local active = saved.boosts.active
			for id, b in active do
				T.expect(byId[id]).never.toBeNil()
				T.expect(type(b)).toBe("table")
				T.expect(b.remaining).toBeLessThanOrEqual(byId[id].maxSeconds)
			end
			for _, id in { "growth", "genes", "marbling", "sell", "care", "feed" } do
				local b = active[id]
				if b ~= nil and not (b.remaining <= 0) then
					T.fail(string.format("impossible saved %s timer loaded as a live boost with %s s left (must load spent or absent)", id, tostring(b.remaining)))
				end
				T.expect(Boosts.isActive(saved, id)).toBe(false)
			end
			T.expect(active.not_a_boost).toBeNil()
			T.expect(active.research).never.toBeNil()
			T.expect(active.research.remaining).toBe(byId.research.maxSeconds)
			T.expect(active.praise).never.toBeNil()
			T.expect(active.praise.remaining).toBe(byId.praise.maxSeconds - 0.5)
			T.expect(Boosts.isActive(saved, "research")).toBe(true)
		end)

		T.it("a boost ends exactly once and its modifier is gone afterwards", function()
			local g = Helpers.newGame({ seed = 53, yen = 1e6, unlockAll = true })
			local base = Mods.get(g.state, "cattle.growthRate", 1)
			g:cmd("Boosts.Grant", { boostId = "growth", seconds = 60 }, true)
			T.expect(Mods.get(g.state, "cattle.growthRate", 1)).toBeGreaterThan(base)
			g:events()
			g:advance(65, 1)
			g:fastForward(120)
			local ended = Helpers.eventsNamed(g:events(), "Boosts.Ended")
			T.expect(#ended).toBe(1)
			T.expect(Mods.get(g.state, "cattle.growthRate", 1)).toBe(base)
		end)
	end)

	T.describe("RT2 prestige", function()
		T.it("a Legacy reset cannot be repeated immediately for more points", function()
			local g = prestigeReadyGame()
			local ok, res = g:cmd("Prestige.Reset", { confirm = true })
			T.expect(ok).toBe(true)
			T.expect(res.points).toBeGreaterThan(0)
			local lp = g.state.prestige.points
			for _ = 1, 3 do
				local ok2, code = g:cmd("Prestige.Reset", { confirm = true })
				T.expect(ok2).toBe(false)
				T.expect(code).toBe("Requirements")
			end
			T.expect(g.state.prestige.points).toBe(lp)
		end)

		T.it("Reset only accepts confirm == true", function()
			local g = prestigeReadyGame()
			for _, v in { 1, "true", {}, 0 / 0, false } do
				local before = stripDerived(g.state)
				local ok, code = g:cmd("Prestige.Reset", { confirm = v })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("BadArgs")
				T.expect(Util.deepEqual(before, stripDerived(g.state))).toBe(true)
			end
		end)

		T.it("a Legacy reset clears every run slice and keeps every lifetime slice", function()
			local g = richGame(61)
			g:cmd("Boosts.Grant", { boostId = "growth", seconds = 3600 }, true)
			g:cmd("Monetization.GrantProduct", { productId = g.sim.config.Products.list[1].id, purchaseId = "p1" }, true)
			local lifeStats = Util.deepCopy(g.state.stats)
			local settings = Util.deepCopy(g.state.settings)
			local collection = Util.deepCopy(g.state.collection)
			local passes = Util.deepCopy(g.state.monetization.passes)
			local pending = g.state.monetization.pendingSkip
			local achievements = Util.deepCopy(g.state.achievements)
			T.expect(g:prestige()).toBe(true)
			local s = g.state
			local problems = {}
			local function check(cond: boolean, what: string)
				if not cond then
					table.insert(problems, what)
				end
			end
			check(Util.count(s.herd.cows) == 0, "herd.cows kept")
			check(s.wallet.yen == 3000 + Mods.get(s, "prestige.startYen", 0), "wallet not reset: " .. tostring(s.wallet.yen))
			check(next(s.boosts.active) == nil, "boosts kept")
			check(#s.research.queue == 0 and next(s.research.done) == nil, "research kept")
			check(Util.count(s.processing.jobs) == 0, "processing jobs kept")
			check(Util.count(s.inventory.lots) == 0 and Util.count(s.inventory.racks) == 0, "inventory kept")
			check(Util.count(s.contracts.active) == 0, "contracts kept")
			check(Util.count(s.breeding.jobs) == 0, "breeding jobs kept")
			for _, f in g.sim.config.Facilities.list do
				local lv = s.facilities.levels and s.facilities.levels[f.id] or 0
				check(lv <= 1, "facility kept: " .. f.id .. " lv " .. tostring(lv))
			end
			for flag in s.unlocks do
				check(string.sub(flag, 1, 5) == "perm." or flag == "sys.prestige" or string.sub(flag, 1, 5) == "feed." or string.sub(flag, 1, 6) == "breed." or flag == "sys.facilities" or string.sub(flag, 1, 6) == "store." or string.sub(flag, 1, 6) == "buyer.", "run flag kept: " .. flag)
			end
			check(next(s.runStats) == nil or (Util.count(s.runStats) <= 3), "runStats kept")
			for k, v in lifeStats do
				check((s.stats[k] or 0) >= v, "lifetime stat lost: " .. k)
			end
			check(Util.deepEqual(settings, s.settings), "settings changed")
			check(Util.deepEqual(passes, s.monetization.passes), "passes changed")
			check(s.monetization.pendingSkip == pending, "pending time skip lost")
			check(Util.count(s.collection) >= Util.count(collection), "collection lost")
			check(Util.count(s.achievements) >= Util.count(achievements), "achievements lost")
			if #problems > 0 then
				T.fail(table.concat(problems, "\n      "))
			end
		end)

		T.it("hostile prestige fields in a save cannot mint Legacy points", function()
			local g = Helpers.newGame({ seed = 62, yen = 1e6, unlockAll = true })
			local cap = g.sim.config.PrestigePerks.POINTS_CAP
			for _, v in { 1e308, math.huge, 0 / 0, -1e9, "9", 2.5 } do
				local saved = Util.deepCopy(g.state)
				saved.prestige.points = v
				saved.prestige.earned = 0
				saved.prestige.perks = { [g.sim.config.PrestigePerks.list[1].id] = 1e9 }
				local sim2 = Sim.new({ strict = true })
				sim2:prepare(saved, g.now)
				T.expect(saved.prestige.points).toBeLessThanOrEqual(saved.prestige.earned)
				T.expect(saved.prestige.points).toBeGreaterThanOrEqual(0)
				T.expect(saved.prestige.points).toBeLessThanOrEqual(cap)
				T.expect(Util.count(saved.prestige.perks)).toBe(0)
			end
		end)

		T.it("the next run's points come only from the next run's earnings", function()
			local g = prestigeReadyGame()
			T.expect((g:cmd("Prestige.Reset", { confirm = true }))).toBe(true)
			local earned = g.state.prestige.earned
			-- a second run with the same earnings pays at most the same (no perks bought)
			g.sim:mutate(g.state, g.now, function(state, ctx)
				Reputation.add(state, 2e5, "test", ctx)
				Stats.inc(state, "yen.earned", 2e9)
				Mods.invalidate(state)
			end)
			local ok, res = g:cmd("Prestige.Reset", { confirm = true })
			T.expect(ok).toBe(true)
			T.expect(res.points).toBeLessThanOrEqual(earned)
		end)
	end)

	T.describe("RT2 determinism", function()
		T.it("same seed and same commands give exactly the same state", function()
			local a = Helpers.newGame({ seed = 71, yen = 50000 })
			local b = Helpers.newGame({ seed = 71, yen = 50000 })
			playScript(a, 1)
			playScript(a, 2)
			playScript(b, 1)
			playScript(b, 2)
			local d = firstDiff(stripDerived(a.state), stripDerived(b.state), "")
			if d then
				T.fail("diverged at " .. d)
			end
			print("RT2 fingerprint same-seed: " .. fingerprint(stripDerived(a.state)))
		end)

		T.it("a save and reload in the middle of a run does not change the future", function()
			local a = Helpers.newGame({ seed = 72, yen = 50000 })
			local b = Helpers.newGame({ seed = 72, yen = 50000 })
			playScript(a, 1)
			playScript(b, 1)
			-- b: save (touch + deep copy), load on a new server at the same instant
			b.sim:touch(b.state, b.now)
			local saved = Util.deepCopy(b.state)
			local sim2 = Sim.new({ strict = true })
			sim2:prepare(saved, b.now)
			sim2:catchUp(saved, b.now)
			b.sim = sim2
			b.state = saved
			playScript(a, 2)
			playScript(b, 2)
			local d = firstDiff(withoutLogins(a.state), withoutLogins(b.state), "")
			if d then
				T.fail("reload changed the future at " .. d)
			end
		end)

		T.it("a save and reload with offers on the board, mid-gestation and mid-butchery, does not change the future", function()
			local a = richGame(75)
			local b = richGame(75)
			for _, g in { a, b } do
				g:cmd("Herd.RerollOffers", {})
				g:advance(5, 1)
			end
			T.expect(regularOfferCount(b.state)).toBeGreaterThan(0)
			b.sim:touch(b.state, b.now)
			local saved = Util.deepCopy(b.state)
			local sim2 = Sim.new({ strict = true })
			sim2:prepare(saved, b.now)
			sim2:catchUp(saved, b.now)
			b.sim = sim2
			b.state = saved
			for _, g in { a, b } do
				g:advance(120, 1)
				g:cmd("Market.SellAllFinished", {})
				g:cmd("Processing.SellAll", {})
				g:advance(60, 1)
			end
			local d = firstDiff(withoutLogins(a.state), withoutLogins(b.state), "")
			if d then
				T.fail("reload changed the future at " .. d)
			end
		end)

		T.it("one 10-second step equals ten 1-second steps", function()
			local a = Helpers.newGame({ seed = 73, yen = 1e6, unlockAll = true })
			local b = Helpers.newGame({ seed = 73, yen = 1e6, unlockAll = true })
			for _, g in { a, b } do
				buyAllRegular(g)
			end
			a.sim:step(a.state, 10, a.now + 10)
			for i = 1, 10 do
				b.sim:step(b.state, 1, b.now + i)
			end
			local d = firstDiff(stripDerived(a.state), stripDerived(b.state), "")
			if d then
				T.fail("step slicing differs at " .. d)
			end
		end)

		T.it("the rng is persisted: reloading cannot re-roll calf offers", function()
			local g = Helpers.newGame({ seed = 74, yen = 1e9, unlockAll = true })
			g:advance(2, 1)
			local saved = Util.deepCopy(g.state)
			local first = {}
			local okA = g:cmd("Herd.RerollOffers", {})
			T.expect(okA).toBe(true)
			for id, o in g.state.herd.offers do
				first[id] = o.genes
			end
			local sim2 = Sim.new({ strict = true })
			sim2:prepare(saved, g.now)
			local okB = sim2:command(saved, "Herd.RerollOffers", {}, g.now, nil)
			T.expect(okB).toBe(true)
			local d = firstDiff(first, (function()
				local t = {}
				for id, o in saved.herd.offers do
					t[id] = o.genes
				end
				return t
			end)(), "")
			if d then
				T.fail("reload re-rolled the offers: " .. d)
			end
		end)

		T.it("a long mixed run (play, offline, skip, prestige) is reproducible", function()
			local function run(): any
				local g = prestigeReadyGame()
				playScript(g, 1)
				g:offline(5000)
				g:fastForward(900)
				g:cmd("Prestige.Reset", { confirm = true })
				playScript(g, 2)
				return g
			end
			local a, b = run(), run()
			local d = firstDiff(stripDerived(a.state), stripDerived(b.state), "")
			if d then
				T.fail("diverged at " .. d)
			end
			print("RT2 fingerprint mixed-run: " .. fingerprint(stripDerived(a.state)))
		end)
	end)

	-- RTM round D attack pass: the round B/C clock fixes (a far-future claim day is treated as broken and
	-- bounded to today; a lastSeen in the future is re-anchored to now) each forget the fast clock's claim, so a
	-- player who hops between a fast-clock server and a correct one repeats it on every hop.
	T.describe("RT2 server hopping between a fast and a correct clock", function()
		-- Sessions alternate: odd hops on a server `ahead` seconds fast, even hops on a correct server, `gap`
		-- real seconds apart. `visit(sim, state, t)` runs one session at server time t.
		local function hop(state: any, now: number, ahead: number, gap: number, hops: number, visit: (any, any, number) -> ())
			for i = 1, hops do
				local t = if i % 2 == 1 then now + ahead + i * gap else now + i * gap
				local sim = Sim.new({ strict = true })
				sim:prepare(state, t)
				visit(sim, state, t)
			end
		end

		T.it("hopping between a server 30 days fast and a correct one pays the VIP gift at most once per clock", function()
			local g = Helpers.newGame({ seed = 44, yen = 1e6, unlockAll = true })
			T.expect((g:cmd("Monetization.GrantPass", { passId = "vip" }, true))).toBe(true)
			local claims, paid = 0, 0
			hop(g.state, g.now, 30 * DAY, 60, 6, function(sim, st, t)
				local w = st.wallet.yen
				if (sim:command(st, "Monetization.ClaimVipDaily", {}, t, nil)) then
					claims += 1
					paid += st.wallet.yen - w
				end
			end)
			-- today and the fast server's day may each pay once (the fast server must not lock the gift)
			if claims > 2 then
				T.fail(string.format("6 sessions within 6 real minutes, alternating fast and correct clock: %d VIP gifts paid %d yen (vipDayOpen reopens a far-future vipDay, and the fast server reopens today's)", claims, paid))
			end
		end)

		T.it("hopping between a server 2 days fast and a correct one pays the login reward and the daily quests at most once per clock", function()
			local g = Helpers.newGame({ seed = 43, yen = 1e9, unlockAll = true })
			local logins, quests, slots = 0, 0, 0
			hop(g.state, g.now, 2 * DAY, 60, 6, function(sim, st, t)
				sim:step(st, 1, t + 1)
				if (sim:command(st, "Daily.Claim", {}, t + 1, nil)) then
					logins += 1
				end
				slots = 0
				for _, key in sortedKeys(st.quests.daily.slots) do
					slots += 1
					local slot = st.quests.daily.slots[key]
					local def = sim.config.QuestDefs.daily.byId[slot.id]
					sim:mutate(st, t + 1, function(state, _ctx)
						for _, stat in def.stats do
							Stats.inc(state, stat, slot.target * 10 + 1e7)
						end
					end)
					sim:step(st, 1, t + 2)
					if (sim:command(st, "Quests.Claim", { questId = "daily." .. key }, t + 2, nil)) then
						quests += 1
					end
				end
			end)
			if logins > 2 or quests > 2 * slots then
				T.fail(string.format("6 sessions within 6 real minutes, alternating a +2 day and a correct clock: %d login rewards (max 2) and %d daily quest claims (max %d): Daily/Quests.init bound the fast day to today, which reopens it on the fast server", logins, quests, 2 * slots))
			end
		end)

		T.it("hopping between a server one hour fast and a correct one does not mint offline time on every hop", function()
			local g = Helpers.newGame({ seed = 12, yen = 1e9, unlockAll = true })
			buyAllRegular(g)
			g:advance(2, 1)
			local eff = math.min(Mods.get(g.state, "offline.efficiency", 0.5), 1)
			local simulated = 0
			-- six sessions of 30 s, 60 s apart in real time: 6 minutes away in total, plus the one-hour offset that the
			-- first hop to the fast server cannot tell from a real absence
			hop(g.state, g.now, 3600, 90, 6, function(sim, st, t)
				local s = sim:catchUp(st, t)
				if s ~= nil then
					simulated += s.simulatedSeconds
				end
				for k = 1, 30 do
					sim:step(st, 1, t + k)
				end
			end)
			local bound = (3600 + 6 * 60) * eff + 1
			if simulated > bound then
				T.fail(string.format("6 short sessions (6 real minutes away) alternating a +1 h and a correct clock simulated %d s of offline progress (bound %.0f): catchUp re-anchors a future lastSeen to the slow clock, so every return to the fast server is a fresh hour away", simulated, bound))
			end
		end)
	end)

	-- RTM round H: the offline refill of round G (ORCH decision B: Herd.restock, called from Herd.onEvent on a
	-- Market.CowSold with payload.restock, under the player's policy.offlineRestock).
	T.describe("RT2 round H: the offline refill (Herd.restock)", function()
		local Cattle = require("../../src/shared/Core/Lib/Cattle")
		local Grading = require("../../src/shared/Core/Lib/Grading")
		local Genetics = require("../../src/shared/Core/Lib/Genetics")
		local Unlocks = require("../../src/shared/Core/Unlocks")

		-- A finished animal the player legitimately holds (bred or raised earlier), added through Herd.addCow
		-- (pen capacity permitting). Server-side setup only.
		local function addFinished(g: any, id: string, breed: any, stars: number, gene: number)
			local added = false
			g.sim:mutate(g.state, g.now, function(state, ctx)
				local config = ctx.config
				local genes = { marbling = gene, growth = gene, frame = gene, temperament = gene, vitality = gene }
				local cow: any = Cattle.newCow({ id = id, name = "RT " .. id, breedId = breed.id, sex = "F", genes = genes }, config)
				cow.stars = stars
				cow.stage = "finished"
				cow.marbling = 80
				cow.health = 95
				cow.calm = 90
				cow.stress = 3
				cow.fat = 90
				cow.age = Grading.idealAge(stars, state) * 1.3
				cow.weight = Cattle.targetWeight(cow, config)
				added = Herd.addCow(state, cow, ctx)
			end)
			g:events()
			assert(added, "setup: Herd.addCow refused " .. id)
		end

		-- A ranch at reputation tier 1 holding `n` finished animals of `breed` (default: the first breed) in
		-- star row `stars`, with pens built for them (the run's finished cattle credited for the Pens requirement).
		local function refillRanch(seed: number, n: number, stars: number, opts: any?): (any, any)
			local o = opts or {}
			local g = Helpers.newGame({ seed = seed, yen = 5_000_000, unlockAll = o.unlockAll ~= false })
			if o.unlockAll == false then
				g:unlock("sys.facilities")
			end
			g.sim:mutate(g.state, g.now, function(state, _ctx)
				Stats.inc(state, "cows.finished", 50)
				Mods.invalidate(state)
			end)
			for _ = 1, 12 do
				if Herd.capacity(g.state) - Herd.count(g.state) >= n then
					break
				end
				local ok, why = g:cmd("Facilities.Upgrade", { facilityId = "pens" })
				assert(ok, "setup: Pens upgrade refused: " .. tostring(why))
			end
			local breed = o.breed or g.sim.config.Breeds.list[1]
			for i = 1, n do
				addFinished(g, "rt" .. i, breed, stars, o.gene or 92)
			end
			return g, breed
		end

		local function fork(g: any): any
			return setmetatable({ sim = g.sim, state = Util.deepCopy(g.state), now = g.now }, getmetatable(g))
		end

		-- Away `seconds`; returns the offline sales and the offline refills (Herd.CalfBought with restock = true).
		local function away(g: any, seconds: number): ({ any }, { any }, number)
			g:events()
			local yen0 = g.state.wallet.yen
			g:offline(seconds)
			local evs = g:events()
			local refills = {}
			for _, p in Helpers.eventsNamed(evs, "Herd.CalfBought") do
				if p.restock == true then
					table.insert(refills, p)
				end
			end
			return Helpers.eventsNamed(evs, "Market.CowSold"), refills, yen0
		end

		T.it("an offline refill never buys a calf better than the calf market may offer this ranch", function()
			local g = refillRanch(61, 4, 5)
			local cfg = g.sim.config
			local sold, refills = away(g, 4 * 3600)
			T.expect(#sold).toBeGreaterThan(0)
			if #refills == 0 then
				T.fail("setup: " .. #sold .. " animals sold while away but no pen was refilled")
			end
			-- the best calf the market can roll here: CalfOffers row of the ranch's tier (the highest it reached),
			-- quality + QUALITY_SPREAD + calf.qualityBonus, through Genetics.random's band [q x shift, 1 - shift + q x shift]
			local tier = math.floor(math.clamp(Stats.getRun(g.state, "rep.tier"), 1, #cfg.CalfOffers.list))
			local row = cfg.CalfOffers.list[tier]
			local bonus = Mods.get(g.state, "calf.qualityBonus", 0)
			local qMax = math.clamp(row.quality + cfg.CalfOffers.QUALITY_SPREAD + bonus, 0, 1)
			local shift = math.clamp(cfg.BreedingTuning.QUALITY_SHIFT or 0.6, 0, 1)
			local fMax = (1 - shift) + qMax * shift
			local over: { string } = {}
			local checked = 0
			for _, p in refills do
				local cow = g.state.herd.cows[p.cowId]
				if cow ~= nil then
					checked += 1
					local breed = cfg.Breeds.byId[cow.breedId]
					for _, trait in sortedKeys(cow.genes) do
						local r = Genetics.breedRange(breed, trait, cfg.BreedingTuning)
						local cap = r.min + fMax * (r.max - r.min)
						if cow.genes[trait] > cap + 0.51 and #over < 4 then
							table.insert(over, string.format("%s %s %.1f > %.1f", p.cowId, trait, cow.genes[trait], cap))
						end
					end
				end
			end
			T.expect(checked).toBeGreaterThan(0)
			if #over > 0 then
				local stars = {}
				for i = 1, math.min(6, #refills) do
					table.insert(stars, tostring(refills[i].stars) .. "*/" .. tostring(refills[i].price))
				end
				T.fail(string.format("rep tier %d (market quality <= %.2f, gene share <= %.2f): of %d refills, some calves lie outside the calf market's band (first refills %s): %s", tier, qMax, fMax, #refills, table.concat(stars, " "), table.concat(over, "; ")))
			end
		end)

		T.it("offline refills stay inside the pens and the wallet, cost at least the minimum list price and count once each", function()
			local g = refillRanch(62, 4, 3, { gene = 70 })
			local cfg = g.sim.config
			local bought0 = Stats.get(g.state, "cows.bought")
			local sold, refills, yen0 = away(g, 4 * 3600)
			if #refills == 0 then
				T.fail("setup: " .. #sold .. " animals sold while away but no pen was refilled")
			end
			T.expect(#refills).toBeLessThanOrEqual(#sold)
			T.expect(Herd.count(g.state)).toBeLessThanOrEqual(Herd.capacity(g.state))
			T.expect(Stats.get(g.state, "cows.bought") - bought0).toBe(#refills)
			for _, p in refills do
				T.expect(p.price).toBeGreaterThanOrEqual(cfg.CalfOffers.MIN_PRICE)
			end
			-- each refill pays for itself out of the sale that freed its pen: time away never ends below the wallet
			-- the player left with
			T.expect(g.state.wallet.yen).toBeGreaterThanOrEqual(yen0)
		end)

		T.it("with the refill switch off nothing is bought while away; a hostile switch value loads as a plain on/off", function()
			local g = refillRanch(63, 3, 3, { gene = 70 })
			local base = fork(g)
			T.expect((g:cmd("Market.SetPolicy", { offlineRestock = false }))).toBe(true)
			local bought0 = Stats.get(g.state, "cows.bought")
			local sold, refills = away(g, 4 * 3600)
			T.expect(#sold).toBeGreaterThan(0)
			T.expect(#refills).toBe(0)
			T.expect(Stats.get(g.state, "cows.bought")).toBe(bought0)
			for _, v in { 0 / 0, "off", {}, 1e308, -1 } do
				local h = fork(base)
				h.state.market.policy.offlineRestock = v
				h.sim:prepare(h.state, h.now)
				h:events()
				T.expect(type(h.state.market.policy.offlineRestock)).toBe("boolean")
				away(h, 2 * 3600)
				T.expect(Herd.count(h.state)).toBeLessThanOrEqual(Herd.capacity(h.state))
				local w = h.state.wallet.yen
				T.expect(w == w and w >= 0 and w % 1 == 0).toBe(true)
			end
		end)

		T.it("a sold animal of a locked or unknown breed, or with hostile stars, never refills with a breed the market would not offer", function()
			local probe = Helpers.newGame({ seed = 64 })
			local locked = nil
			for i = #probe.sim.config.Breeds.list, 1, -1 do
				local b = probe.sim.config.Breeds.list[i]
				if b.unlock ~= nil and not Unlocks.has(probe.state, "breed." .. b.id) then
					locked = b
					break
				end
			end
			assert(locked ~= nil, "setup: every breed is unlocked on a fresh ranch")
			local g = refillRanch(64, 4, 5, { unlockAll = false, breed = locked })
			-- through a save: one animal of an unknown breed, one with non-finite / absurd stars
			local save = Util.deepCopy(g.state)
			save.herd.cows.rt3.breedId = "rt_ghost_breed"
			save.herd.cows.rt4.stars = 1e308
			save.herd.cows.rt2.stars = 0 / 0
			g.state = save
			g.sim:prepare(g.state, g.now)
			g:events()
			local sold, refills = away(g, 4 * 3600)
			T.expect(#sold).toBeGreaterThan(0)
			local allowed = {}
			for _, b in Herd.availableBreeds(g.state, g.sim.config) do
				allowed[b.id] = true
			end
			for _, p in refills do
				if not allowed[p.breedId] then
					T.fail(string.format("refilled a pen with %s (calf %s, %s yen), a breed this ranch's calf market cannot offer", tostring(p.breedId), tostring(p.cowId), tostring(p.price)))
				end
			end
			T.expect(Herd.count(g.state)).toBeLessThanOrEqual(Herd.capacity(g.state))
		end)

		T.it("a month away sells and refills no more than an absence at the offline cap (the sale-refill chain is bounded)", function()
			local base = refillRanch(65, 4, 3, { gene = 70 })
			local capSeconds = Mods.get(base.state, "offline.capSeconds", 7200)
			local atCap, month = fork(base), fork(base)
			-- counted from the stats, not the events: a long catch-up may not hand every event back
			local function counts(g: any, seconds: number): (number, number)
				local sold0, bought0 = Stats.get(g.state, "cows.sold"), Stats.get(g.state, "cows.bought")
				away(g, seconds)
				return Stats.get(g.state, "cows.sold") - sold0, Stats.get(g.state, "cows.bought") - bought0
			end
			local soldA, boughtA = counts(atCap, capSeconds)
			local soldB, boughtB = counts(month, 30 * DAY)
			if boughtA == 0 then
				T.fail("setup: no refill during an absence at the cap (" .. soldA .. " sold)")
			end
			-- the simulated time is the same (cap x efficiency), so the chain sale -> refill -> finish -> sale cannot
			-- run longer; which sales refill may differ (sale totals follow the wall-clock market events)
			if soldB > soldA or boughtA > soldA or boughtB > soldB then
				T.fail(string.format("away at the cap (%d s): %d sold, %d refilled; away 30 days: %d sold, %d refilled", capSeconds, soldA, boughtA, soldB, boughtB))
			end
		end)
	end)
end
