-- RT3 red team, lens "Gates": gates, ownership and limits.
-- Every test states ONE invariant that must hold whatever a client sends through the client command entry point
-- (sim:command with server = false) or whatever a persisted save contains. Setup that a real player reaches
-- through normal progression (a built facility, a finished cow, cuts in storage) is done through trusted
-- sim:mutate / sim:prepare so each test stays short; the attack itself only uses client commands.
local Helpers = require("../Helpers")
local Herd = require("../../src/shared/Core/Systems/Herd")
local Breeding = require("../../src/shared/Core/Systems/Breeding")
local Inventory = require("../../src/shared/Core/Systems/Inventory")
local Processing = require("../../src/shared/Core/Systems/Processing")
local Contracts = require("../../src/shared/Core/Systems/Contracts")
local Retail = require("../../src/shared/Core/Systems/Retail")
local Research = require("../../src/shared/Core/Systems/Research")
local Staff = require("../../src/shared/Core/Systems/Staff")
local Monetization = require("../../src/shared/Core/Systems/Monetization")
local Cattle = require("../../src/shared/Core/Lib/Cattle")
local Mods = require("../../src/shared/Core/Mods")
local Stats = require("../../src/shared/Core/Stats")
local Unlocks = require("../../src/shared/Core/Unlocks")
local Requirements = require("../../src/shared/Core/Requirements")
local Util = require("../../src/shared/Core/Util")

-- ------------------------------------------------------------------------------------------------ helpers

local function uniform(x: number): any
	return { marbling = x, growth = x, frame = x, temperament = x, vitality = x }
end

local function count(t: any): number
	local n = 0
	if type(t) == "table" then
		for _ in t do
			n += 1
		end
	end
	return n
end

-- Adds a cow through Herd.createCalf (trusted setup). opts: sex, breed, finished, stage, genes.
local function addCow(game: any, opts: any?): string?
	local o = opts or {}
	local id: string? = nil
	game.sim:mutate(game.state, game.now, function(state, ctx)
		local cow = Herd.createCalf(state, {
			breedId = o.breed or "mizuho_black",
			genes = o.genes or uniform(50),
			sex = o.sex or "F",
			gen = 0,
		}, ctx)
		if cow ~= nil then
			id = cow.id
			if o.finished then
				cow.weight = Cattle.targetWeight(cow, ctx.config)
				cow.stage = "finished"
				cow.finishedAge = cow.age
				cow.marbling = 45
			elseif o.stage then
				cow.stage = o.stage
				cow.weight = Cattle.targetWeight(cow, ctx.config) * 0.8
			end
		end
	end)
	return id
end

-- Builds facility levels as if bought earlier in the run, then reloads so every init re-grants its flags.
local function setFacilities(game: any, levels: { [string]: number })
	game.sim:mutate(game.state, game.now, function(state, _ctx)
		for id, lv in levels do
			state.facilities.levels[id] = lv
		end
		Mods.invalidate(state)
	end)
	game.sim:prepare(game.state, game.now)
	game.sim:drainEvents(game.state)
end

local function setRepPoints(game: any, points: number)
	game.state.reputation.points = points
	game.sim:prepare(game.state, game.now)
	game.sim:drainEvents(game.state)
end

local function addCuts(game: any, cutId: string, quality: number, kg: number)
	game.sim:mutate(game.state, game.now, function(state, ctx)
		Inventory.add(state, cutId, quality, kg, ctx)
	end)
end

local function starterOffer(game: any): string?
	for id, offer in game.state.herd.offers do
		if offer.starter then
			return id
		end
	end
	return nil
end

local function anyOffer(game: any): string?
	local ids = Util.sortedKeys(game.state.herd.offers)
	return ids[1]
end

local function cmdOk(game: any, name: string, args: any)
	local ok, res, detail = game:cmd(name, args)
	if not ok then
		error(string.format("setup command %s failed: %s %s", name, tostring(res), tostring(detail)), 2)
	end
	return res
end

-- RTM round D speed-up: the same walk as `sanity` below (same order, same depth limit, same cycle rule) but
-- without building a path string for every node; `sanity` only builds paths when this finds a problem.
local function anyBad(state: any): boolean
	local seen = {}
	local function walk(v: any, depth: number): boolean
		if depth > 40 then
			return false
		end
		if type(v) == "number" then
			return v ~= v or v == math.huge or v == -math.huge
		elseif type(v) == "table" then
			if seen[v] then
				return true
			end
			seen[v] = true
			for k, x in v do
				if type(k) == "number" and (k ~= k or k == math.huge or k == -math.huge) then
					return true
				end
				if walk(x, depth + 1) then
					return true
				end
			end
		end
		return false
	end
	for k, v in state do
		if k ~= "derived" and walk(v, 0) then
			return true
		end
	end
	return false
end

-- Every number outside `derived` must be finite; the wallet must be a non-negative integer.
local function sanity(state: any): string?
	if not anyBad(state) then
		local yen = state.wallet.yen
		if type(yen) ~= "number" or yen < 0 or yen % 1 ~= 0 then
			return "wallet.yen = " .. tostring(yen)
		end
		return nil
	end
	local bad: string? = nil
	local seen = {}
	local function walk(v: any, path: string, depth: number)
		if bad or depth > 40 then
			return
		end
		if type(v) == "number" then
			if v ~= v or v == math.huge or v == -math.huge then
				bad = path .. " = " .. tostring(v)
			end
		elseif type(v) == "table" then
			if seen[v] then
				bad = path .. " (cycle / shared table)"
				return
			end
			seen[v] = true
			for k, x in v do
				if type(k) == "number" and (k ~= k or k == math.huge or k == -math.huge) then
					bad = path .. " has key " .. tostring(k)
					return
				end
				walk(x, path .. "/" .. tostring(k), depth + 1)
			end
		end
	end
	for k, v in state do
		if k ~= "derived" then
			walk(v, tostring(k), 0)
		end
	end
	if bad then
		return bad
	end
	local yen = state.wallet.yen
	if type(yen) ~= "number" or yen < 0 or yen % 1 ~= 0 then
		return "wallet.yen = " .. tostring(yen)
	end
	return nil
end

local function expectSane(game: any)
	local why = sanity(game.state)
	if why then
		error("state corrupted: " .. why, 2)
	end
end

-- Client-callable and server-only command names, straight from the registered systems.
local function commandNames(game: any): ({ string }, { string })
	local client, server = {}, {}
	for _, sys in game.sim.systems do
		if type(sys.commands) == "table" then
			for name in sys.commands do
				table.insert(client, sys.name .. "." .. name)
			end
		end
		if type(sys.serverCommands) == "table" then
			for name in sys.serverCommands do
				table.insert(server, sys.name .. "." .. name)
			end
		end
	end
	table.sort(client)
	table.sort(server)
	return client, server
end

-- A mid-game ranch with every system open, cattle in every relevant state, cuts in storage, contracts posted.
local function richGame(): any
	local game = Helpers.newGame({ yen = 50_000_000, unlockAll = true })
	setFacilities(game, {
		pens = 5, barn = 2, feed_mill = 2, butchery = 3, cold_storage = 3, sales_office = 2,
		bunkhouse = 3, genetics_lab = 2, research_institute = 2, farm_shop = 1,
	})
	addCow(game, { sex = "F", finished = true })
	addCow(game, { sex = "F", finished = true })
	addCow(game, { sex = "M", finished = true })
	addCow(game, { sex = "F", stage = "grower" })
	addCow(game) -- a calf
	addCuts(game, "ribeye", 4, 30)
	addCuts(game, "sirloin", 5, 12)
	addCuts(game, "brisket", 2, 40)
	game:advance(3)
	game:events()
	return game
end

local HOSTILE_FIELDS = {
	"offerId", "cowId", "feedId", "actionId", "keep", "all", "damId", "lotId", "jobId", "nurseryId",
	"cutId", "quality", "kg", "rackId", "enabled", "minBms", "minQuality", "holdForEvent", "keepReserved",
	"contractId", "line", "on", "facilityId", "roleId", "techId", "perkId", "confirm", "questId", "slot",
	"id", "giftId", "milestoneId", "key", "value", "boostId", "seconds", "passId", "productId",
}

local function hostileValues(): { { label: string, value: any } }
	local cyc: any = {}
	cyc.self = cyc
	cyc.cowId = cyc
	return {
		{ label = "nil", value = nil },
		{ label = "false", value = false },
		{ label = "true", value = true },
		{ label = "0", value = 0 },
		{ label = "-1", value = -1 },
		{ label = "0.5", value = 0.5 },
		{ label = "2.5", value = 2.5 },
		{ label = "1e308", value = 1e308 },
		{ label = "-1e308", value = -1e308 },
		{ label = "NaN", value = 0 / 0 },
		{ label = "inf", value = math.huge },
		{ label = "-inf", value = -math.huge },
		{ label = "empty string", value = "" },
		{ label = "huge string", value = string.rep("x", 200000) },
		{ label = "pattern string", value = "%d+.*[" },
		{ label = "c1", value = "c1" },
		{ label = "__index", value = "__index" },
		{ label = "empty table", value = {} },
		{ label = "array", value = { 1, 2, 3 } },
		{ label = "cyclic table", value = cyc },
	}
end

-- ------------------------------------------------------------------------------------------------ spec

return function(T: any)
	local expect = T.expect

	-- ============================================================================================
	T.describe("RT3 server-only commands are unreachable from the client entry point", function()
		T.it("every serverCommand answers Forbidden to a client and leaves the state untouched", function()
			local game = richGame()
			local _, server = commandNames(game)
			expect(#server > 0).toBe(true)
			local argsFor: { [string]: any } = {
				["Boosts.Grant"] = { boostId = "growth", seconds = 3600 },
				["Monetization.GrantPass"] = { passId = "vip" },
				["Monetization.GrantProduct"] = { productId = "yen_xl", purchaseId = "fake-1", minYen = 1e15 },
				["Monetization.ConsumeSkip"] = { seconds = 600 },
				["Monetization.SetPolicy"] = { paidRandomRestricted = false },
				["Monetization.PraiseGiven"] = { userId = 1 },
				["Monetization.PraiseReceived"] = { fromUserId = 2, fromName = "x" },
			}
			for _, name in server do
				local before = game:copy()
				local ok, code = game:cmd(name, argsFor[name] or {})
				if ok or code ~= "Forbidden" then
					error(name .. " reachable from the client: " .. tostring(ok) .. " " .. tostring(code))
				end
				expect(Util.deepEqual(before, game:copy())).toBe(true)
			end
		end)

		T.it("look-alike names of server commands never resolve (case, padding, NUL, prefixes, non-strings)", function()
			local game = richGame()
			local names: { any } = {
				"boosts.grant", "Boosts.grant", " Boosts.Grant", "Boosts.Grant ", "Boosts.Grant\0", "Boosts..Grant",
				"Boosts.serverCommands.Grant", "Monetization.serverCommands", "Server.GrantPass", "Monetization.GrantPass.",
				"Boosts:Grant", "Grant", "", string.rep("A", 97), 42, true, {}, nil,
			}
			for _, name in names do
				local ok, code = game:cmd(name, { boostId = "growth", seconds = 3600, passId = "vip" })
				expect(ok).toBe(false)
				expect(code).toBe("UnknownCommand")
			end
			expect(Monetization.hasPass(game.state, "vip")).toBe(false)
			expect(next(game.state.boosts.active)).toBeNil()
		end)

		T.it("a client cannot grant itself a boost, a pass or yen with any server-command argument shape", function()
			local game = richGame()
			local yen = game.state.wallet.yen
			for _, args in { nil, {}, { boostId = "sell", seconds = 1 }, { id = "sell", seconds = 604800 } } do
				game:cmd("Boosts.Grant", args)
			end
			for _, p in { "vip", "big_ranch", "auto_care", "offline_plus", "lucky_genes" } do
				game:cmd("Monetization.GrantPass", { passId = p, source = "purchase" })
			end
			game:cmd("Monetization.GrantProduct", { productId = "starter_pack", purchaseId = "p" })
			expect(game.state.wallet.yen).toBe(yen)
			expect(count(game.state.monetization.passes)).toBe(0)
			expect(count(game.state.boosts.active)).toBe(0)
		end)

		T.it("the VIP daily gift is pass-only and once per UTC day", function()
			local game = Helpers.newGame({ yen = 1000 })
			local ok, code = game:cmd("Monetization.ClaimVipDaily", {})
			expect(ok).toBe(false)
			expect(code).toBe("Locked")
			expect(game.state.wallet.yen).toBe(1000)
			-- with the pass (granted by the server), exactly one claim per day
			local okG = game:cmd("Monetization.GrantPass", { passId = "vip" }, true)
			expect(okG).toBe(true)
			expect((game:cmd("Monetization.ClaimVipDaily", {}))).toBe(true)
			local again, code2 = game:cmd("Monetization.ClaimVipDaily", {})
			expect(again).toBe(false)
			expect(code2).toBe("Cooldown")
		end)

		T.it("a duplicate purchase receipt never pays twice (idempotent grants)", function()
			local game = Helpers.newGame({ yen = 0 })
			local ok1, r1 = game:cmd("Monetization.GrantProduct", { productId = "yen_s", purchaseId = "abc" }, true)
			expect(ok1).toBe(true)
			local yen = game.state.wallet.yen
			for _ = 1, 3 do
				local ok, r = game:cmd("Monetization.GrantProduct", { productId = "yen_s", purchaseId = "abc" }, true)
				expect(ok).toBe(true)
				expect(r.duplicate).toBe(true)
			end
			expect(game.state.wallet.yen).toBe(yen)
			expect(r1.yen > 0).toBe(true)
		end)
	end)

	-- ============================================================================================
	T.describe("RT3 systematic hostile arguments: no crash, no corruption", function()
		-- one test per client command, so a defect names its command
		local probe = Helpers.newGame()
		local client = commandNames(probe)
		for _, name in client do
			T.it(name .. " survives every hostile argument shape without Internal errors or NaN state", function()
				local game = richGame()
				local values = hostileValues()
				local failures: { string } = {}
				local function try(label: string, args: any)
					local ok, code, detail = game:cmd(name, args)
					if not ok and code == "Internal" then
						table.insert(failures, label .. " -> Internal: " .. tostring(detail))
					end
					local why = sanity(game.state)
					if why then
						table.insert(failures, label .. " -> corrupted " .. why)
					end
				end
				for _, hv in values do
					try("args=" .. hv.label, hv.value)
					local all = {}
					for _, f in HOSTILE_FIELDS do
						all[f] = hv.value
					end
					try("all fields=" .. hv.label, all)
					for _, f in HOSTILE_FIELDS do
						try(f .. "=" .. hv.label, { [f] = hv.value })
					end
				end
				if #failures > 0 then
					error(string.format("%d failures, first: %s", #failures, failures[1]))
				end
			end)
		end

		T.it("a metatable argument whose fields change on every read cannot pass validation (TOCTOU)", function()
			local game = richGame()
			local cows = Util.sortedKeys(game.state.herd.cows)
			local n = 0
			-- first read returns a real cow id (passes validation), later reads return a hostile table
			local tricky = setmetatable({}, {
				__index = function(_, _k)
					n += 1
					if n % 2 == 1 then
						return cows[1]
					end
					return { evil = true }
				end,
			})
			for _, name in { "Herd.Release", "Market.SellCow", "Processing.Send", "Herd.SetKeep", "Herd.RerollName" } do
				n = 0
				local ok, code = game:cmd(name, tricky)
				-- whatever happens, it must not crash the server or corrupt the state
				expect(code ~= "Internal" or ok == false).toBe(true)
				expectSane(game)
			end
		end)

		T.it("Settings.Set only stores whitelisted keys and normalised values", function()
			local game = Helpers.newGame()
			for _, key in { "__index", "wallet", "musicVolume\0", string.rep("k", 65), "yen" } do
				game:cmd("Settings.Set", { key = key, value = 1 })
				expect(game.state.settings[key]).toBeNil()
			end
			for _, v in { 0 / 0, math.huge, -math.huge, 1e308, "loud", {} } do
				game:cmd("Settings.Set", { key = "musicVolume", value = v })
				local stored = game.state.settings.musicVolume
				expect(type(stored) == "number" and stored == stored and stored >= 0 and stored <= 1).toBe(true)
			end
		end)
	end)

	-- ============================================================================================
	T.describe("RT3 system gates hold while the system is locked", function()
		T.it("Facilities.Upgrade is Locked before sys.facilities, whatever the wallet", function()
			local game = Helpers.newGame({ yen = 1e12 })
			for _, id in { "pens", "barn", "butchery", "farm_shop", "ranch_house" } do
				local ok, code = game:cmd("Facilities.Upgrade", { facilityId = id })
				expect(ok).toBe(false)
				expect(code).toBe("Locked")
			end
			expect(game.state.wallet.yen).toBe(1e12)
		end)

		T.it("facility level requirements cannot be skipped by money (butchery needs 4 finished cattle)", function()
			local game = Helpers.newGame({ yen = 1e12 })
			game:unlock("sys.facilities")
			local ok, code = game:cmd("Facilities.Upgrade", { facilityId = "butchery" })
			expect(ok).toBe(false)
			expect(code).toBe("Requirements")
			local ok2, code2 = game:cmd("Facilities.Upgrade", { facilityId = "genetics_lab" })
			expect(ok2).toBe(false)
			expect(code2).toBe("Requirements")
			expect(Unlocks.has(game.state, "sys.processing")).toBe(false)
			expect(Unlocks.has(game.state, "sys.breeding")).toBe(false)
		end)

		T.it("butchery commands are Locked without sys.processing even with a finished cow and cuts", function()
			local game = Helpers.newGame({ yen = 1e9 })
			local cow = addCow(game, { finished = true })
			addCuts(game, "ribeye", 3, 10)
			local yen = game.state.wallet.yen
			for _, c in {
				{ "Processing.Send", { cowId = cow } },
				{ "Processing.SellCuts", { cutId = "ribeye", quality = 3 } },
				{ "Processing.SellAll", {} },
				{ "Processing.SellAged", { rackId = "rk1" } },
			} do
				local ok, code = game:cmd(c[1], c[2])
				expect(ok).toBe(false)
				expect(code).toBe("Locked")
			end
			expect(game.state.wallet.yen).toBe(yen)
			expect(Herd.getCow(game.state, cow :: string)).never.toBeNil()
		end)

		T.it("dry-aging is Locked until Cold Storage is built", function()
			local game = Helpers.newGame({ yen = 1e9, unlockAll = true })
			addCuts(game, "ribeye", 4, 20)
			local ok, code = game:cmd("Inventory.StartAging", { cutId = "ribeye", quality = 4, kg = 5 })
			expect(ok).toBe(false)
			expect(code).toBe("Locked")
		end)

		T.it("contract commands are Locked without sys.contracts", function()
			local game = Helpers.newGame({ yen = 1e9 })
			for _, c in {
				{ "Contracts.Accept", { offerId = "ct1" } },
				{ "Contracts.Decline", { offerId = "ct1" } },
				{ "Contracts.Deliver", { contractId = "ct1" } },
				{ "Contracts.Abandon", { contractId = "ct1" } },
			} do
				local ok, code = game:cmd(c[1], c[2])
				expect(ok).toBe(false)
				expect(code).toBe("Locked")
			end
			game:advance(5)
			expect(count(game.state.contracts.offers)).toBe(0)
		end)

		T.it("staff cannot be hired or trained without sys.staff", function()
			local game = Helpers.newGame({ yen = 1e12 })
			for _, role in { "ranch_hand", "groomer", "sales_agent" } do
				local ok, code = game:cmd("Staff.Hire", { roleId = role })
				expect(ok).toBe(false)
				expect(code).toBe("Locked")
				local ok2, code2 = game:cmd("Staff.Train", { roleId = role })
				expect(ok2).toBe(false)
				expect(code2).toBe("Locked")
			end
			expect(Mods.get(game.state, "auto.sell", 0)).toBe(0)
		end)

		T.it("breeding is Locked without sys.breeding even when the player holds a straw", function()
			local game = Helpers.newGame({ yen = 1e9 })
			local dam = addCow(game, { sex = "F", finished = true }) :: string
			local bull = addCow(game, { sex = "M", finished = true }) :: string
			-- a reward straw (e.g. from a collection milestone) arrives before the lab exists
			game.sim:mutate(game.state, game.now, function(_state, ctx)
				ctx.emit("Rewards.StrawGranted", { breedId = "mizuho_black", quality = 0.5 })
			end)
			local lotId = Util.sortedKeys(game.state.breeding.straws)[1]
			expect(lotId).never.toBeNil()
			for _, c in {
				{ "Breeding.Preview", { damId = dam, lotId = lotId } },
				{ "Breeding.Start", { damId = dam, lotId = lotId } },
				{ "Breeding.BuyStraw", { offerId = "x" } },
				{ "Breeding.RerollCatalogue", {} },
				{ "Breeding.RegisterSire", { cowId = bull } },
			} do
				local ok, code = game:cmd(c[1], c[2])
				expect(ok).toBe(false)
				expect(code).toBe("Locked")
			end
			expect(Herd.getCow(game.state, dam).lock).toBeNil()
		end)

		T.it("research is Locked without sys.research", function()
			local game = Helpers.newGame({ yen = 1e12 })
			local ok, code = game:cmd("Research.Start", { techId = "hus_gentle_handling" })
			expect(ok).toBe(false)
			expect(code).toBe("Locked")
			expect(#game.state.research.queue).toBe(0)
		end)

		T.it("research tiers need the institute level even with the system open", function()
			local game = Helpers.newGame({ yen = 1e12 })
			game:unlock("sys.research")
			local ok, code = game:cmd("Research.Start", { techId = "hus_gentle_handling" })
			expect(ok).toBe(false)
			expect(code).toBe("Requirements")
		end)

		T.it("retail menu commands are Locked without sys.retail and nothing sells", function()
			local game = Helpers.newGame({ yen = 0 })
			addCuts(game, "ribeye", 4, 20)
			local ok, code = game:cmd("Retail.SetItem", { cutId = "ribeye", on = true })
			expect(ok).toBe(false)
			expect(code).toBe("Locked")
			local ok2, code2 = game:cmd("Retail.ClearMenu", {})
			expect(ok2).toBe(false)
			expect(code2).toBe("Locked")
			game:advance(30)
			expect(Inventory.amount(game.state, "ribeye", 4)).toBe(20)
		end)

		T.it("a Legacy reset is refused without sys.prestige and without the run requirements", function()
			local game = Helpers.newGame({ yen = 1e12 })
			local ok, code = game:cmd("Prestige.Reset", { confirm = true })
			expect(ok).toBe(false)
			expect(code).toBe("Locked")
			game:unlock("sys.prestige")
			local ok2, code2 = game:cmd("Prestige.Reset", { confirm = true })
			expect(ok2).toBe(false)
			expect(code2).toBe("Requirements")
			expect(game.state.prestige.count).toBe(0)
		end)

		T.it("Legacy perks cannot be bought without points or out of tree order", function()
			local game = Helpers.newGame()
			local ok, code = game:cmd("Prestige.BuyPerk", { perkId = "h_growth" })
			expect(ok).toBe(false)
			expect(code).toBe("InsufficientFunds")
			game.state.prestige.points = 100
			game.state.prestige.earned = 100
			local ok2, code2 = game:cmd("Prestige.BuyPerk", { perkId = "x_founder" })
			expect(ok2).toBe(false)
			expect(code2).toBe("Requirements")
		end)

		T.it("CareAll needs the Barn and the vet check-up needs Barn level 2", function()
			local game = Helpers.newGame({ yen = 1e6 })
			local cow = addCow(game) :: string
			local ok, code = game:cmd("Herd.CareAll", {})
			expect(ok).toBe(false)
			expect(code).toBe("Locked")
			local ok2, code2 = game:cmd("Herd.Care", { cowId = cow, actionId = "checkup" })
			expect(ok2).toBe(false)
			expect(code2).toBe("Locked")
		end)

		T.it("locked feeds cannot be pinned, and 'auto' never picks a locked feed", function()
			local game = Helpers.newGame({ yen = 1e9 })
			local cow = addCow(game) :: string
			for _, feed in game.sim.config.Feeds.list do
				if not Herd.feedUnlocked(game.state, feed, game.sim.config) then
					local ok, code = game:cmd("Herd.SetFeed", { feedId = feed.id, cowId = cow })
					expect(ok).toBe(false)
					expect(code).toBe("Locked")
					local ok2 = game:cmd("Herd.SetFeed", { feedId = feed.id, all = true })
					expect(ok2).toBe(false)
				end
			end
			cmdOk(game, "Herd.SetFeed", { feedId = "auto", all = true })
			local feed = game.sim.config.Feeds.byId[Herd.getCow(game.state, cow).feedId]
			expect(Herd.feedUnlocked(game.state, feed, game.sim.config)).toBe(true)
		end)

		T.it("the calf market never offers a breed whose unlock is unmet, across many rerolls", function()
			local game = Helpers.newGame({ yen = 1e12 })
			local breeds = game.sim.config.Breeds.byId
			for _ = 1, 25 do
				cmdOk(game, "Herd.RerollOffers", {})
				for _, offer in game.state.herd.offers do
					local b = breeds[offer.breedId]
					local open = b.unlock == nil or Unlocks.has(game.state, "breed." .. b.id)
					if not open then
						error("locked breed offered: " .. offer.breedId)
					end
				end
			end
		end)

		T.it("the sire catalogue never offers a locked breed", function()
			local game = Helpers.newGame({ yen = 1e12 })
			game:unlock("sys.breeding")
			game:advance(2)
			local breeds = game.sim.config.Breeds.byId
			for _ = 1, 15 do
				cmdOk(game, "Breeding.RerollCatalogue", {})
				for _, offer in game.state.breeding.catalogue do
					local b = breeds[offer.breedId]
					if not (b.unlock == nil or Unlocks.has(game.state, "breed." .. b.id)) then
						error("locked breed in catalogue: " .. offer.breedId)
					end
				end
			end
		end)

		T.it("the contract board only posts buyers whose own unlock requirement is met", function()
			local game = Helpers.newGame({ yen = 1e9 })
			game:unlock("sys.contracts")
			local buyers = game.sim.config.Buyers.byId
			for _ = 1, 8 do
				game:advance(90, 5)
				for _, offer in game.state.contracts.offers do
					local b = buyers[offer.buyerId]
					if not Requirements.met(game.state, b.unlock) then
						error("locked buyer posted: " .. offer.buyerId)
					end
				end
				for id in game.state.contracts.offers do
					game:cmd("Contracts.Decline", { offerId = id })
				end
			end
		end)

		T.it("side quests of a closed system cannot be claimed", function()
			local game = Helpers.newGame()
			for _, qid in { "butchery.1", "contracts.1", "staff.1", "breeding.1", "research.1", "retail.1", "legacy.1" } do
				local ok, code = game:cmd("Quests.Claim", { questId = qid })
				expect(ok).toBe(false)
				expect(code == "Locked" or code == "NotFound").toBe(true)
			end
		end)
	end)

	-- ============================================================================================
	T.describe("RT3 pass-only and paid benefits stay paid", function()
		T.it("without passes no pass modifier is active", function()
			local game = Helpers.newGame()
			expect(Herd.capacity(game.state)).toBe(game.sim.config.Balance.BASE_PEN_CAPACITY)
			expect(Mods.get(game.state, "auto.care", 0)).toBe(0)
			expect(Mods.get(game.state, "market.sellPrice", 1)).toBe(1)
		end)

		T.it("the paid Founder tag (starter pack) is not handed out by anything a non-buyer can earn", function()
			-- A veteran with Legacy Points walks the perk tree to the Crown perk "Empire Founder" and never buys
			-- the Founder's Crate. The leaderboard / social card show the paid tag from Products.FOUNDER_UNLOCK.
			local game = Helpers.newGame()
			game.state.prestige.points = 500
			game.state.prestige.earned = 500
			game.sim:prepare(game.state, game.now)
			local perks = game.sim.config.PrestigePerks.byId
			local function buy(id: string, rank: number)
				for _, req in perks[id].requires do
					buy(req.id, req.rank)
				end
				while (game.state.prestige.perks[id] or 0) < rank do
					cmdOk(game, "Prestige.BuyPerk", { perkId = id })
				end
			end
			buy("x_founder", 1)
			expect(Monetization.productCount(game.state, "starter_pack")).toBe(0)
			local Products = game.sim.config.Products
			if Unlocks.has(game.state, Products.FOUNDER_UNLOCK) then
				error("non-buyer holds the paid Founder tag flag " .. Products.FOUNDER_UNLOCK .. " (granted by perk x_founder)")
			end
		end)
	end)

	-- ============================================================================================
	T.describe("RT3 capacity limits hold under clever ordering", function()
		T.it("BuyCalf never fills the herd beyond capacity", function()
			local game = Helpers.newGame({ yen = 1e12 })
			local cap = Herd.capacity(game.state)
			for _ = 1, cap + 5 do
				local id = anyOffer(game)
				if id then
					game:cmd("Herd.BuyCalf", { offerId = id })
				end
				if count(game.state.herd.offers) == 0 then
					cmdOk(game, "Herd.RerollOffers", {})
				end
			end
			expect(Herd.count(game.state)).toBe(cap)
			local id = anyOffer(game)
			local ok, code = game:cmd("Herd.BuyCalf", { offerId = id })
			expect(ok).toBe(false)
			expect(code).toBe("Full")
		end)

		T.it("births into full pens go to the nursery, which never exceeds its cap, and ClaimCalf refuses when full", function()
			local game = Helpers.newGame({ yen = 1e9, unlockAll = true })
			setFacilities(game, { genetics_lab = 1 })
			local dam = addCow(game, { sex = "F", finished = true }) :: string
			local bull = addCow(game, { sex = "M", finished = true }) :: string
			local reg = cmdOk(game, "Breeding.RegisterSire", { cowId = bull })
			addCow(game, { sex = "F" }) -- pens (2) full again: dam + this calf
			expect(Herd.hasSpace(game.state, 1)).toBe(false)
			cmdOk(game, "Breeding.Start", { damId = dam, lotId = reg.lotId })
			game:advance(200, 5)
			local cap = game.sim.config.BreedingTuning.NURSERY_CAP
			expect(count(game.state.breeding.nursery)).toBe(1)
			-- pretend two more births already waited in the nursery
			local first = Util.sortedKeys(game.state.breeding.nursery)[1]
			game.sim:mutate(game.state, game.now, function(state, _ctx)
				for i = 1, cap - 1 do
					local c = Util.deepCopy(state.breeding.nursery[first])
					c.id = "nursery9000" .. i
					state.breeding.nursery[c.id] = c
				end
			end)
			cmdOk(game, "Breeding.Start", { damId = dam, lotId = reg.lotId })
			game:advance(200, 5)
			expect(count(game.state.breeding.nursery)).toBe(cap)
			expect(Herd.getCow(game.state, dam).lock).toBe("pregnant") -- birth waits
			local ok, code = game:cmd("Breeding.ClaimCalf", { nurseryId = first })
			expect(ok).toBe(false)
			expect(code).toBe("Full")
			expect(Herd.count(game.state) <= Herd.capacity(game.state)).toBe(true)
		end)

		T.it("the butchery queue never exceeds queueMax", function()
			local game = Helpers.newGame({ yen = 1e9, unlockAll = true })
			setFacilities(game, { pens = 6, butchery = 1 })
			local ids = {}
			for _ = 1, 10 do
				table.insert(ids, addCow(game, { finished = true }))
			end
			local max = Processing.queueMax(game.state)
			local accepted = 0
			for _, id in ids do
				local ok = game:cmd("Processing.Send", { cowId = id })
				if ok then
					accepted += 1
				end
			end
			expect(accepted).toBe(max)
			expect(Processing.queued(game.state) <= max).toBe(true)
		end)

		T.it("the research queue never exceeds its maximum", function()
			local game = Helpers.newGame({ yen = 1e13, unlockAll = true })
			setFacilities(game, { research_institute = 8 })
			for _, tech in game.sim.config.ResearchTree.list do
				game:cmd("Research.Start", { techId = tech.id })
			end
			expect(#game.state.research.queue).toBe(game.sim.config.ResearchTree.QUEUE_MAX)
		end)

		T.it("hire / dismiss loops never push a role beyond its cap", function()
			local game = Helpers.newGame({ yen = 1e12, unlockAll = true })
			setFacilities(game, { bunkhouse = 1 })
			local cfg = game.sim.config.StaffRoles
			for _ = 1, 6 do
				game:cmd("Staff.Hire", { roleId = "ranch_hand" })
				game:cmd("Staff.Hire", { roleId = "ranch_hand" })
				game:cmd("Staff.Dismiss", { roleId = "ranch_hand" })
			end
			game:cmd("Staff.Hire", { roleId = "ranch_hand" })
			game:cmd("Staff.Hire", { roleId = "ranch_hand" })
			expect(Staff.count(game.state, "ranch_hand") <= Staff.cap(game.state, "ranch_hand", cfg)).toBe(true)
			local ok, code = game:cmd("Staff.Hire", { roleId = "butcher" })
			expect(ok).toBe(false)
			expect(code).toBe("Requirements")
		end)

		T.it("accepted contracts never exceed the contract slots", function()
			local game = Helpers.newGame({ yen = 1e9, unlockAll = true })
			game:advance(3)
			for id in game.state.contracts.offers do
				game:cmd("Contracts.Accept", { offerId = id })
			end
			expect(count(game.state.contracts.active)).toBe(Contracts.slots(game.state))
			expect(count(game.state.contracts.active) < 4).toBe(true)
		end)

		T.it("the retail menu never exceeds its slots", function()
			local game = Helpers.newGame({ unlockAll = true })
			for _, cut in game.sim.config.Cuts.list do
				game:cmd("Retail.SetItem", { cutId = cut.id, on = true })
			end
			expect(count(game.state.retail.menu)).toBe(Retail.menuSlots(game.state))
		end)

		T.it("aging racks never exceed rack count or rack size", function()
			local game = Helpers.newGame({ unlockAll = true })
			setFacilities(game, { butchery = 1, cold_storage = 1 })
			addCuts(game, "ribeye", 4, 200)
			local max = Inventory.rackMaxKg(game.state)
			local ok0, code0 = game:cmd("Inventory.StartAging", { cutId = "ribeye", quality = 4, kg = max + 1 })
			expect(ok0).toBe(false)
			expect(code0).toBe("Limit")
			for _ = 1, Inventory.rackCount(game.state) + 3 do
				game:cmd("Inventory.StartAging", { cutId = "ribeye", quality = 4, kg = max })
			end
			expect(Inventory.racksInUse(game.state)).toBe(Inventory.rackCount(game.state))
			expect(Inventory.totalKg(game.state) <= Inventory.capacityKg(game.state) + 1e-6).toBe(true)
		end)

		T.it("cold storage never exceeds its capacity when the butchery finishes more than fits", function()
			local game = Helpers.newGame({ yen = 1e9, unlockAll = true })
			setFacilities(game, { pens = 4, butchery = 3 })
			addCuts(game, "brisket", 1, Inventory.capacityKg(game.state) - 5)
			for _ = 1, 3 do
				local id = addCow(game, { finished = true })
				game:cmd("Processing.Send", { cowId = id })
			end
			game:advance(400, 5)
			expect(Inventory.totalKg(game.state) <= Inventory.capacityKg(game.state) + 1e-6).toBe(true)
			expect(Processing.outputKg(game.state) > 0).toBe(true)
		end)

		T.it("Start / Cancel ordering cannot grow the straw bank past the player lot cap", function()
			local game = Helpers.newGame({ yen = 1e12, unlockAll = true })
			setFacilities(game, { genetics_lab = 8, pens = 6 })
			local T2 = game.sim.config.BreedingTuning
			local dams = {}
			for _ = 1, Breeding.slots(game.state, game.sim.config) do
				table.insert(dams, addCow(game, { sex = "F", finished = true }))
			end
			-- fill the bank to the cap with single-use lots
			game.sim:mutate(game.state, game.now, function(state, ctx)
				for _ = 1, T2.STRAW_LOT_CAP do
					ctx.emit("Rewards.StrawGranted", { breedId = "mizuho_black", quality = 0.5 })
				end
			end)
			for _, lot in game.state.breeding.straws do
				lot.uses = 1
			end
			local jobs = {}
			for _, dam in dams do
				-- use a single-use lot (it disappears), refill the freed slot from the catalogue, then cancel
				local lotId = Util.sortedKeys(game.state.breeding.straws)[1]
				local res = cmdOk(game, "Breeding.Start", { damId = dam, lotId = lotId })
				table.insert(jobs, res.jobId)
				local offer = game.state.breeding.catalogue[1]
				if offer == nil then
					cmdOk(game, "Breeding.RerollCatalogue", {})
					offer = game.state.breeding.catalogue[1]
				end
				cmdOk(game, "Breeding.BuyStraw", { offerId = offer.id })
			end
			for _, jobId in jobs do
				cmdOk(game, "Breeding.Cancel", { jobId = jobId })
			end
			local lots = count(game.state.breeding.straws)
			if lots > T2.STRAW_LOT_CAP then
				error(string.format("straw bank holds %d lots, cap %d", lots, T2.STRAW_LOT_CAP))
			end
		end)
	end)

	-- ============================================================================================
	T.describe("RT3 things in the wrong state cannot be operated on", function()
		T.it("a pregnant cow cannot be sold, sent, released, re-bred or registered", function()
			local game = Helpers.newGame({ yen = 1e9, unlockAll = true })
			setFacilities(game, { genetics_lab = 1, butchery = 1, pens = 2 })
			local dam = addCow(game, { sex = "F", finished = true }) :: string
			local bull = addCow(game, { sex = "M", finished = true }) :: string
			local reg = cmdOk(game, "Breeding.RegisterSire", { cowId = bull })
			cmdOk(game, "Breeding.Start", { damId = dam, lotId = reg.lotId })
			for _, c in {
				{ "Market.SellCow", { cowId = dam }, "Busy" },
				{ "Processing.Send", { cowId = dam }, "Busy" },
				{ "Herd.Release", { cowId = dam }, "Locked" },
				{ "Breeding.Start", { damId = dam, lotId = reg.lotId }, "Busy" },
			} do
				local ok, code = game:cmd(c[1], c[2])
				expect(ok).toBe(false)
				expect(code).toBe(c[3])
			end
			local okAll, codeAll = game:cmd("Market.SellAllFinished", nil) -- the dam is the only finished animal
			expect(okAll).toBe(false)
			expect(codeAll).toBe("NotReady")
			expect(Herd.getCow(game.state, dam)).never.toBeNil()
		end)

		T.it("automation (auto-sell, auto-butchery) never takes a pregnant or kept animal", function()
			local game = Helpers.newGame({ yen = 1e9, unlockAll = true })
			setFacilities(game, { bunkhouse = 1, butchery = 1, genetics_lab = 1, pens = 3 })
			cmdOk(game, "Staff.Hire", { roleId = "sales_agent" })
			cmdOk(game, "Staff.Hire", { roleId = "butcher" })
			local dam = addCow(game, { sex = "F", finished = true }) :: string
			local bull = addCow(game, { sex = "M", finished = true }) :: string
			local reg = cmdOk(game, "Breeding.RegisterSire", { cowId = bull })
			cmdOk(game, "Breeding.Start", { damId = dam, lotId = reg.lotId })
			local kept = addCow(game, { sex = "F", finished = true }) :: string
			cmdOk(game, "Herd.SetKeep", { cowId = kept, keep = true })
			local plain = addCow(game, { sex = "M", finished = true }) :: string
			game:advance(12)
			expect(Herd.getCow(game.state, plain)).toBeNil() -- automation is really running
			expect(Herd.getCow(game.state, dam)).never.toBeNil()
			expect(Herd.getCow(game.state, kept)).never.toBeNil()
		end)

		-- RTM round D: rewritten for the G5 round D design (design/specs/G5_Investment.md, StaffRoles.IDLE_WORKING_KEYS):
		-- an idle crew keeps the income switches (auto.sell / process / deliver) running unpaid so an empty wallet can
		-- refill. The exploit stays closed: an unpaid crew gives no bonus, owes nothing and never drives yen negative.
		T.it("staff that went idle for lack of wages stop every bonus and only keep the income switches", function()
			local game = Helpers.newGame({ yen = 1e9, unlockAll = true })
			setFacilities(game, { bunkhouse = 1 })
			local price0 = Mods.get(game.state, "market.auctionPrice", 1)
			cmdOk(game, "Staff.Hire", { roleId = "sales_agent" })
			game:advance(1)
			expect(Mods.get(game.state, "auto.sell", 0) > 0).toBe(true)
			expect(Mods.get(game.state, "market.auctionPrice", 1) > price0).toBe(true)
			game.state.wallet.yen = 0
			game:advance(70)
			expect(Staff.isIdle(game.state)).toBe(true)
			expect(Mods.get(game.state, "market.auctionPrice", 1)).toBe(price0)
			for _, key in Util.sortedKeys(game.sim.config.StaffRoles.IDLE_WORKING_KEYS) do
				expect(string.sub(key, 1, 5)).toBe("auto.")
			end
			expect(game.state.wallet.yen).toBe(0)
		end)

		T.it("meat owed to an accepted contract is never sold by the shop", function()
			local game = Helpers.newGame({ yen = 1e9, unlockAll = true })
			game:advance(3)
			local id = Util.sortedKeys(game.state.contracts.offers)[1]
			cmdOk(game, "Contracts.Accept", { offerId = id })
			local line = game.state.contracts.active[id].lines[1]
			addCuts(game, line.cutId, 5, line.kg)
			cmdOk(game, "Retail.SetItem", { cutId = line.cutId, on = true })
			game:advance(180, 5)
			expect(Inventory.amount(game.state, line.cutId, 5) >= line.kg - 1e-6).toBe(true)
		end)

		T.it("a prioritised research whose prerequisite is unfinished cannot complete first", function()
			local game = Helpers.newGame({ yen = 1e9, unlockAll = true })
			setFacilities(game, { research_institute = 1 })
			cmdOk(game, "Research.Start", { techId = "hus_gentle_handling" })
			cmdOk(game, "Research.Start", { techId = "hus_pasture_rotation" })
			cmdOk(game, "Research.Prioritize", { techId = "hus_pasture_rotation" })
			for _ = 1, 30 do
				game:advance(5, 5)
				if Research.isDone(game.state, "hus_pasture_rotation") then
					expect(Research.isDone(game.state, "hus_gentle_handling")).toBe(true)
				end
			end
		end)

		T.it("a nursery calf is claimed or released once", function()
			local game = Helpers.newGame({ yen = 1e9, unlockAll = true })
			setFacilities(game, { genetics_lab = 1 })
			local dam = addCow(game, { sex = "F", finished = true }) :: string
			local bull = addCow(game, { sex = "M", finished = true }) :: string
			local reg = cmdOk(game, "Breeding.RegisterSire", { cowId = bull })
			addCow(game, { sex = "F" })
			cmdOk(game, "Breeding.Start", { damId = dam, lotId = reg.lotId })
			game:advance(200, 5)
			local nid = Util.sortedKeys(game.state.breeding.nursery)[1]
			expect(nid).never.toBeNil()
			cmdOk(game, "Breeding.ReleaseCalf", { nurseryId = nid })
			local ok, code = game:cmd("Breeding.ClaimCalf", { nurseryId = nid })
			expect(ok).toBe(false)
			expect(code).toBe("NotFound")
			local ok2 = game:cmd("Breeding.ReleaseCalf", { nurseryId = nid })
			expect(ok2).toBe(false)
		end)

		T.it("calves cannot be bred, sold, butchered or registered as sires", function()
			local game = Helpers.newGame({ yen = 1e9, unlockAll = true })
			setFacilities(game, { genetics_lab = 1, butchery = 1 })
			local calfF = addCow(game, { sex = "F" }) :: string
			local calfM = addCow(game, { sex = "M" }) :: string
			game.sim:mutate(game.state, game.now, function(_state, ctx)
				ctx.emit("Rewards.StrawGranted", { breedId = "mizuho_black", quality = 0.5 })
			end)
			local lotId = Util.sortedKeys(game.state.breeding.straws)[1]
			for _, c in {
				{ "Breeding.Start", { damId = calfF, lotId = lotId }, "NotReady" },
				{ "Market.SellCow", { cowId = calfF }, "NotReady" },
				{ "Processing.Send", { cowId = calfF }, "NotReady" },
				{ "Breeding.RegisterSire", { cowId = calfM }, "NotReady" },
				{ "Breeding.Start", { damId = calfM, lotId = lotId }, "Invalid" },
			} do
				local ok, code = game:cmd(c[1], c[2])
				expect(ok).toBe(false)
				expect(code).toBe(c[3])
			end
		end)

		T.it("a cow sold or sent to the butchery is gone: every later command on its id is NotFound", function()
			local game = Helpers.newGame({ yen = 1e9, unlockAll = true })
			setFacilities(game, { butchery = 1 })
			local a = addCow(game, { finished = true }) :: string
			local b = addCow(game, { finished = true }) :: string
			cmdOk(game, "Market.SellCow", { cowId = a })
			cmdOk(game, "Processing.Send", { cowId = b })
			for _, id in { a, b } do
				for _, c in {
					{ "Market.SellCow", { cowId = id } },
					{ "Processing.Send", { cowId = id } },
					{ "Herd.Release", { cowId = id } },
					{ "Herd.Care", { cowId = id, actionId = "brush" } },
					{ "Herd.SetKeep", { cowId = id, keep = true } },
					{ "Herd.RerollName", { cowId = id } },
					{ "Herd.SetFeed", { cowId = id, feedId = "hay" } },
				} do
					local ok, code = game:cmd(c[1], c[2])
					expect(ok).toBe(false)
					expect(code).toBe("NotFound")
				end
			end
		end)

		T.it("ids of other kinds of objects are never accepted as cow ids (id guessing)", function()
			local game = richGame()
			local foreign = {}
			for id in game.state.herd.offers do
				table.insert(foreign, id)
			end
			for id in game.state.contracts.offers do
				table.insert(foreign, id)
			end
			for id in game.state.breeding.straws do
				table.insert(foreign, id)
			end
			for _, id in foreign do
				local ok, code = game:cmd("Market.SellCow", { cowId = id })
				expect(ok).toBe(false)
				expect(code).toBe("NotFound")
				local ok2 = game:cmd("Processing.Send", { cowId = id })
				expect(ok2).toBe(false)
			end
		end)

		T.it("a calf offer can be bought only once", function()
			local game = Helpers.newGame({ yen = 1e9 })
			local id = anyOffer(game) :: string
			cmdOk(game, "Herd.BuyCalf", { offerId = id })
			local ok, code = game:cmd("Herd.BuyCalf", { offerId = id })
			expect(ok).toBe(false)
			expect(code).toBe("NotFound")
			expect(Herd.count(game.state)).toBe(1)
		end)

		T.it("a breeding job can be cancelled once; cancelling never mints straw uses", function()
			local game = Helpers.newGame({ yen = 1e9, unlockAll = true })
			setFacilities(game, { genetics_lab = 1 })
			local dam = addCow(game, { sex = "F", finished = true }) :: string
			local bull = addCow(game, { sex = "M", finished = true }) :: string
			local reg = cmdOk(game, "Breeding.RegisterSire", { cowId = bull })
			local uses = reg.uses
			for _ = 1, 5 do
				local res = cmdOk(game, "Breeding.Start", { damId = dam, lotId = reg.lotId })
				cmdOk(game, "Breeding.Cancel", { jobId = res.jobId })
				local ok, code = game:cmd("Breeding.Cancel", { jobId = res.jobId })
				expect(ok).toBe(false)
				expect(code).toBe("NotFound")
			end
			local total = 0
			for _, lot in game.state.breeding.straws do
				total += lot.uses
			end
			expect(total).toBe(uses)
		end)

		T.it("a finished breeding cannot be cancelled for a free straw use", function()
			local game = Helpers.newGame({ yen = 1e9, unlockAll = true })
			setFacilities(game, { genetics_lab = 1, pens = 2 })
			local dam = addCow(game, { sex = "F", finished = true }) :: string
			local bull = addCow(game, { sex = "M", finished = true }) :: string
			local reg = cmdOk(game, "Breeding.RegisterSire", { cowId = bull })
			local res = cmdOk(game, "Breeding.Start", { damId = dam, lotId = reg.lotId })
			game:advance(200, 5)
			local ok, code = game:cmd("Breeding.Cancel", { jobId = res.jobId })
			expect(ok).toBe(false)
			expect(code).toBe("NotFound")
			expect(game.state.breeding.straws[reg.lotId].uses).toBe(reg.uses - 1)
		end)

		T.it("a contract offer can be accepted once, and a closed contract accepts no deliveries", function()
			local game = Helpers.newGame({ yen = 1e9, unlockAll = true })
			game:advance(3)
			local id = Util.sortedKeys(game.state.contracts.offers)[1]
			cmdOk(game, "Contracts.Accept", { offerId = id })
			local ok, code = game:cmd("Contracts.Accept", { offerId = id })
			expect(ok).toBe(false)
			expect(code).toBe("NotFound")
			cmdOk(game, "Contracts.Abandon", { contractId = id })
			local line = game.sim.config.Cuts.byId -- any stock
			addCuts(game, "ribeye", 5, 50)
			local ok2, code2 = game:cmd("Contracts.Deliver", { contractId = id })
			expect(ok2).toBe(false)
			expect(code2).toBe("NotFound")
			local ok3 = game:cmd("Contracts.Abandon", { contractId = id })
			expect(ok3).toBe(false)
			expect(line).never.toBeNil()
		end)

		T.it("an aged rack can be sold once", function()
			local game = Helpers.newGame({ unlockAll = true })
			setFacilities(game, { butchery = 1, cold_storage = 1 })
			addCuts(game, "ribeye", 4, 20)
			local r = cmdOk(game, "Inventory.StartAging", { cutId = "ribeye", quality = 4, kg = 10 })
			cmdOk(game, "Processing.SellAged", { rackId = r.rackId })
			local yen = game.state.wallet.yen
			local ok, code = game:cmd("Processing.SellAged", { rackId = r.rackId })
			expect(ok).toBe(false)
			expect(code).toBe("NotFound")
			expect(game.state.wallet.yen).toBe(yen)
		end)

		T.it("cuts cannot be sold beyond stock or at a quality the lot does not have", function()
			local game = Helpers.newGame({ unlockAll = true })
			addCuts(game, "ribeye", 3, 10)
			local ok, code = game:cmd("Processing.SellCuts", { cutId = "ribeye", quality = 3, kg = 10.5 })
			expect(ok).toBe(false)
			expect(code).toBe("Invalid")
			local ok2, code2 = game:cmd("Processing.SellCuts", { cutId = "ribeye", quality = 5 })
			expect(ok2).toBe(false)
			expect(code2).toBe("NotFound")
			expect(Inventory.amount(game.state, "ribeye", 3)).toBe(10)
		end)

		T.it("rewards are claimed once: quests, collection milestones, achievements, daily login, playtime gifts", function()
			local game = Helpers.newGame({ yen = 1e9 })
			cmdOk(game, "Herd.BuyCalf", { offerId = anyOffer(game) })
			game:advance(1)
			cmdOk(game, "Quests.Claim", { questId = "tut.first_calf" })
			local ok, code = game:cmd("Quests.Claim", { questId = "tut.first_calf" })
			expect(ok).toBe(false)
			expect(code).toBe("Invalid")
			cmdOk(game, "Daily.Claim", {})
			local ok2, code2 = game:cmd("Daily.Claim", {})
			expect(ok2).toBe(false)
			expect(code2).toBe("Cooldown")
			local okA = game:cmd("Achievements.Claim", { id = "cattle_buyer" })
			expect(okA).toBe(false)
			game:advance(301, 1)
			cmdOk(game, "Daily.ClaimPlaytime", { giftId = "play5" })
			local ok3, code3 = game:cmd("Daily.ClaimPlaytime", { giftId = "play5" })
			expect(ok3).toBe(false)
			expect(code3).toBe("Invalid")
		end)

		T.it("offline catch-up and time skips never fill playtime gifts", function()
			local game = Helpers.newGame()
			game:advance(2)
			game:offline(7200)
			game:fastForward(3600)
			local ok, code = game:cmd("Daily.ClaimPlaytime", { giftId = "play5" })
			expect(ok).toBe(false)
			expect(code).toBe("NotReady")
		end)

		T.it("research start / cancel loops never return more yen than was paid", function()
			local game = Helpers.newGame({ yen = 1e9, unlockAll = true })
			setFacilities(game, { research_institute = 1 })
			local yen = game.state.wallet.yen
			for _ = 1, 5 do
				cmdOk(game, "Research.Start", { techId = "hus_gentle_handling" })
				game:advance(10)
				cmdOk(game, "Research.Cancel", { techId = "hus_gentle_handling" })
			end
			expect(game.state.wallet.yen < yen).toBe(true)
			expect(Research.isDone(game.state, "hus_gentle_handling")).toBe(false)
		end)

		T.it("a care action cannot be repeated inside its cooldown", function()
			local game = Helpers.newGame({ yen = 1e6 })
			local cow = addCow(game) :: string
			cmdOk(game, "Herd.Care", { cowId = cow, actionId = "brush" })
			game:cmd("Herd.RerollName", { cowId = cow })
			game:cmd("Herd.SetFeed", { cowId = cow, feedId = "hay" })
			local ok, code = game:cmd("Herd.Care", { cowId = cow, actionId = "brush" })
			expect(ok).toBe(false)
			expect(code).toBe("Cooldown")
		end)
	end)

	-- ============================================================================================
	T.describe("RT3 free loops must not progress stat-driven rewards", function()
		T.it("the free starter calf cannot be bought and released in a loop to farm 'cows.bought' rewards", function()
			-- A broke rancher (¥0, empty pens) gets the starter for free; Release costs nothing and a new free
			-- starter is posted at once. Ten loops reach the Cattle Buyer bronze tier without spending a yen.
			local game = Helpers.newGame({ yen = 0 })
			for _ = 1, 10 do
				local offer = starterOffer(game)
				if offer == nil then
					break
				end
				local ok, res = game:cmd("Herd.BuyCalf", { offerId = offer })
				if not ok or res.price ~= 0 then
					break
				end
				cmdOk(game, "Herd.Release", { cowId = res.cowId })
			end
			game:advance(1)
			local before = game.state.wallet.yen
			local ok = game:cmd("Achievements.Claim", { id = "cattle_buyer" })
			if ok then
				error(string.format(
					"farmed cows.bought=%d with ¥0 spent and claimed Cattle Buyer for ¥%d",
					Stats.get(game.state, "cows.bought"),
					game.state.wallet.yen - before
				))
			end
		end)

		T.it("a Breeding Start / Cancel loop cannot farm 'breeding.started' rewards", function()
			local game = Helpers.newGame({ yen = 1e6, unlockAll = true })
			setFacilities(game, { genetics_lab = 1 })
			local dam = addCow(game, { sex = "F", finished = true }) :: string
			local bull = addCow(game, { sex = "M", finished = true }) :: string
			local reg = cmdOk(game, "Breeding.RegisterSire", { cowId = bull })
			local usesBefore = reg.uses
			for _ = 1, 5 do
				local res = cmdOk(game, "Breeding.Start", { damId = dam, lotId = reg.lotId })
				cmdOk(game, "Breeding.Cancel", { jobId = res.jobId })
			end
			game:advance(1)
			expect(game.state.breeding.straws[reg.lotId].uses).toBe(usesBefore) -- nothing consumed
			local before = game.state.wallet.yen
			local ok = game:cmd("Achievements.Claim", { id = "matchmaker" })
			if ok then
				error(string.format(
					"breeding.started=%d with zero straws used; Matchmaker claimed for ¥%d",
					Stats.get(game.state, "breeding.started"),
					game.state.wallet.yen - before
				))
			end
		end)
	end)

	-- ============================================================================================
	T.describe("RT3 Legacy reset and hostile saves", function()
		T.it("after a Legacy reset every system gate is closed again (no perks)", function()
			local game = richGame()
			expect(game:prestige()).toBe(true)
			game:events()
			for _, flag in Helpers.SYS_FLAGS do
				if flag ~= "sys.prestige" and Unlocks.has(game.state, flag) then
					error("still open after reset: " .. flag)
				end
			end
			local ok, code = game:cmd("Research.Start", { techId = "hus_gentle_handling" })
			expect(ok).toBe(false)
			expect(code).toBe("Locked")
			expect(Herd.count(game.state)).toBe(0)
			expect(Staff.total(game.state)).toBe(0)
			expect(count(game.state.contracts.active)).toBe(0)
		end)

		T.it("a save with non-true flag values does not open a gate", function()
			local game = Helpers.newGame({ yen = 1e9 })
			local save = game:copy()
			save.unlocks["sys.breeding"] = "yes"
			save.unlocks["sys.research"] = 1
			save.unlocks["sys.facilities"] = {}
			local state = game.sim:prepare(save, game.now)
			game.state = state
			for _, flag in { "sys.breeding", "sys.research", "sys.facilities" } do
				expect(Unlocks.has(state, flag)).toBe(false)
			end
			local ok, code = game:cmd("Research.Start", { techId = "hus_gentle_handling" })
			expect(ok).toBe(false)
			expect(code).toBe("Locked")
		end)

		T.it("a save over capacity cannot be used to buy, claim or birth more animals", function()
			local game = Helpers.newGame({ yen = 1e9 })
			for _ = 1, 2 do
				cmdOk(game, "Herd.BuyCalf", { offerId = anyOffer(game) })
			end
			local save = game:copy()
			local template = save.herd.cows[Util.sortedKeys(save.herd.cows)[1]]
			for i = 1, 4 do
				local c = Util.deepCopy(template)
				c.id = "c90000" .. i
				save.herd.cows[c.id] = c
			end
			game.state = game.sim:prepare(save, game.now)
			local n = Herd.count(game.state)
			local ok, code = game:cmd("Herd.BuyCalf", { offerId = anyOffer(game) })
			expect(ok).toBe(false)
			expect(code).toBe("Full")
			expect(Herd.count(game.state)).toBe(n)
		end)

		T.it("a save whose id counter lags behind existing ids never lets a new animal overwrite an old one", function()
			local game = Helpers.newGame({ yen = 1e9 })
			for _ = 1, 2 do
				cmdOk(game, "Herd.BuyCalf", { offerId = anyOffer(game) })
			end
			local save = game:copy()
			local ids = Util.sortedKeys(save.herd.cows)
			local survivor = ids[1]
			-- valid integer, but stale: it points at an id already in use (restored / migrated / hand-fixed save)
			save.meta.nextId = tonumber(string.sub(survivor, 2))
			game.state = game.sim:prepare(save, game.now)
			game:events()
			cmdOk(game, "Herd.Release", { cowId = ids[2] })
			local survivorName = game.state.herd.cows[survivor].name
			for i = 1, 40 do
				local offer = anyOffer(game)
				if offer == nil then
					cmdOk(game, "Herd.RerollOffers", {})
					offer = anyOffer(game)
				end
				local ok, res = game:cmd("Herd.BuyCalf", { offerId = offer })
				if ok then
					if Herd.count(game.state) ~= 2 or game.state.herd.cows[survivor].name ~= survivorName then
						error(string.format(
							"BuyCalf #%d issued id %s and overwrote existing cow %s (herd count %d)",
							i, res.cowId, survivor, Herd.count(game.state)
						))
					end
					cmdOk(game, "Herd.Release", { cowId = res.cowId })
				end
			end
		end)

		T.it("ids are never reused after removal in a normal game", function()
			local game = Helpers.newGame({ yen = 1e12 })
			local seen: { [string]: boolean } = {}
			for _ = 1, 20 do
				local offer = anyOffer(game)
				if offer == nil then
					cmdOk(game, "Herd.RerollOffers", {})
					offer = anyOffer(game)
				end
				local res = cmdOk(game, "Herd.BuyCalf", { offerId = offer })
				expect(seen[res.cowId]).toBeNil()
				seen[res.cowId] = true
				cmdOk(game, "Herd.Release", { cowId = res.cowId })
			end
		end)
	end)

	-- ============================================================================================
	-- RTM round D attack pass: round C taught the loaders to repair values (offer prices and genes, catalogue
	-- prices, perk tree order); these check the gates the repairs do not look at.
	T.describe("RT3 gates a loaded save cannot open", function()
		local function lockedBreed(game: any): any
			for _, b in game.sim.config.Breeds.list do
				if b.unlock ~= nil and not Unlocks.has(game.state, "breed." .. b.id) then
					return b
				end
			end
			return nil
		end

		T.it("a saved calf offer of a breed the ranch has not unlocked is not sold", function()
			local game = Helpers.newGame({ yen = 1e9 })
			local locked = lockedBreed(game)
			expect(locked).never.toBeNil()
			local save = game:copy()
			local offerId = nil
			for _, id in Util.sortedKeys(save.herd.offers) do
				if not save.herd.offers[id].starter then
					offerId = id
					break
				end
			end
			expect(offerId).never.toBeNil()
			save.herd.offers[offerId].breedId = locked.id
			game.state = game.sim:prepare(save, game.now)
			game:events()
			local offer = game.state.herd.offers[offerId]
			if offer ~= nil and offer.breedId == locked.id then
				local ok, res = game:cmd("Herd.BuyCalf", { offerId = offerId })
				if ok then
					error(string.format("a save's calf offer of locked breed %s survived the load and sold calf %s for %d yen", locked.id, tostring(res.cowId), res.price))
				end
			end
		end)

		T.it("a saved sire catalogue entry of a breed the ranch has not unlocked is not sold", function()
			local game = Helpers.newGame({ yen = 1e9 })
			game:unlock("sys.breeding")
			game:advance(2)
			local locked = lockedBreed(game)
			expect(locked).never.toBeNil()
			local save = game:copy()
			local entry = save.breeding.catalogue[1]
			expect(entry).never.toBeNil()
			entry.breedId = locked.id
			game.state = game.sim:prepare(save, game.now)
			game:events()
			for _, e in game.state.breeding.catalogue do
				if e.breedId == locked.id then
					local ok, res = game:cmd("Breeding.BuyStraw", { offerId = e.id })
					if ok then
						error(string.format("a save's catalogue entry of locked breed %s survived the load and sold straw lot %s for %s yen", locked.id, tostring(res.lotId), tostring(res.price)))
					end
				end
			end
		end)

		T.it("a save listing a research as finished without its prerequisites does not open that research", function()
			local game = Helpers.newGame({ yen = 1e9 })
			local tech = nil
			for _, t in game.sim.config.ResearchTree.list do
				if #t.prereqs > 0 and (tech == nil or t.tier > tech.tier) then
					tech = t
				end
			end
			expect(tech).never.toBeNil()
			local save = game:copy()
			save.research.done[tech.id] = true -- none of its prerequisites is done, no institute is built
			game.state = game.sim:prepare(save, game.now)
			game:events()
			if Research.isDone(game.state, tech.id) or Unlocks.has(game.state, "tech." .. tech.id) then
				error(string.format("tier-%d research %s loaded as finished (flag tech.%s granted) although its prerequisites %s were never researched", tech.tier, tech.id, tech.id, table.concat(tech.prereqs, ", ")))
			end
		end)
	end)

	-- RTM round H: the staged first session of round G (decisions D and E): lesson steps acknowledged by
	-- Quests.Claim, at most QuestDefs.EARLY_OFFERS.max claims offered at once in the first ten minutes (held
	-- items are display only: their claim commands are accepted), daily quests locked by QuestDefs.DAILY_GATE.
	T.describe("RT3 round H: the staged first session", function()
		local Quests = require("../../src/shared/Core/Systems/Quests")

		local function forkGame(game: any): any
			return setmetatable({ sim = game.sim, state = Util.deepCopy(game.state), now = game.now }, getmetatable(game))
		end

		T.it("a lesson step (ack) is acknowledged only while current, pays once and never skips a step", function()
			local game = Helpers.newGame({ seed = 71, yen = 1e6 })
			local tut = game.sim.config.QuestDefs.tutorial
			local lastAck = 0
			for i, q in tut.quests do
				if q.ack == true then
					lastAck = i
				end
			end
			assert(lastAck > 0, "setup: no lesson step in the tutorial")
			local paid: { [string]: number } = {}
			local claims = 0
			for _ = 1, lastAck + 2 do
				local prog = game.state.quests.lines[tut.id]
				if prog.idx > lastAck then
					break
				end
				-- every lesson step that is not the current one is refused and pays nothing
				for i, q in tut.quests do
					if q.ack == true and i ~= prog.idx then
						local w = game.state.wallet.yen
						local ok, code = game:cmd("Quests.Claim", { questId = q.id })
						if ok or game.state.wallet.yen ~= w then
							error(string.format("lesson step %s (index %d) claimed while step %d is current: %s, %+d yen", q.id, i, prog.idx, tostring(code), game.state.wallet.yen - w))
						end
						T.expect(game.state.quests.lines[tut.id].idx).toBe(prog.idx)
					end
				end
				local current = tut.quests[prog.idx]
				if current.ack ~= true then
					-- a regular step: the player does what it asks (credited as earned, server-side setup)
					game.sim:mutate(game.state, game.now, function(state, _ctx)
						for _, stat in current.objective.stats do
							Stats.inc(state, stat, current.objective.target)
						end
					end)
					game:advance(1)
				end
				local w = game.state.wallet.yen
				local res = cmdOk(game, "Quests.Claim", { questId = current.id })
				claims += 1
				paid[current.id] = (paid[current.id] or 0) + 1
				T.expect(game.state.wallet.yen - w).toBe(res.yen)
				-- the same step again: refused, nothing paid
				local w2 = game.state.wallet.yen
				local ok2 = game:cmd("Quests.Claim", { questId = current.id })
				T.expect(ok2).toBe(false)
				T.expect(game.state.wallet.yen).toBe(w2)
			end
			T.expect(game.state.quests.lines[tut.id].idx).toBe(lastAck + 1)
			for i = 1, lastAck do
				T.expect(paid[tut.quests[i].id]).toBe(1)
			end
			T.expect(claims).toBe(lastAck)
		end)

		T.it("in the first ten minutes a held claim is accepted once and pays exactly what it pays once offered", function()
			local game = Helpers.newGame({ seed = 72, yen = 0 })
			-- lifetime records from earlier play: three achievement tiers are ready, plus the login reward
			game.sim:mutate(game.state, game.now, function(state, _ctx)
				Stats.max(state, "cows.bought", 10)
				Stats.max(state, "cows.finished", 10)
				Stats.max(state, "care.actions", 100)
			end)
			game:advance(1)
			local offers = Quests.offers(game.state, game.sim.config, game.now)
			T.expect(offers.early).toBe(true)
			local held = Util.sortedKeys(offers.held)
			if #held == 0 then
				T.fail("setup: nothing is held (" .. #offers.offered .. " offered)")
			end
			local function claim(g: any, key: string): (boolean, any)
				if key == "login" then
					return g:cmd("Daily.Claim", {})
				elseif string.sub(key, 1, 4) == "ach:" then
					return g:cmd("Achievements.Claim", { id = string.sub(key, 5) })
				elseif string.sub(key, 1, 5) == "gift:" then
					return g:cmd("Daily.ClaimPlaytime", { giftId = string.sub(key, 6) })
				elseif string.sub(key, 1, 6) == "quest:" then
					return g:cmd("Quests.Claim", { questId = string.sub(key, 7) })
				end
				return g:cmd("Quests.Claim", { questId = key })
			end
			for _, key in held do
				-- A: claimed while held; B: claimed after every offered item was taken (so it is offered then)
				local a, b = forkGame(game), forkGame(game)
				for _, other in offers.offered do
					claim(b, other)
				end
				local wa = a.state.wallet.yen
				local okA, resA = claim(a, key)
				T.expect(okA).toBe(true)
				local paidA = a.state.wallet.yen - wa
				T.expect(paidA).toBe(resA.yen)
				local wa2 = a.state.wallet.yen
				T.expect((claim(a, key))).toBe(false)
				T.expect(a.state.wallet.yen).toBe(wa2)
				local wb = b.state.wallet.yen
				local okB = claim(b, key)
				T.expect(okB).toBe(true)
				if paidA ~= b.state.wallet.yen - wb then
					T.fail(string.format("%s paid %d while held but %d once offered", key, paidA, b.state.wallet.yen - wb))
				end
			end
		end)

		T.it("daily quests stay locked and gain no progress before the second sale and minute 6, whatever the order, a rejoin or a hostile save", function()
			local game = Helpers.newGame({ seed = 73, yen = 1e6 })
			local cfg = game.sim.config
			local defs = cfg.QuestDefs
			T.expect(Quests.dailyOpen(game.state, cfg, game.now)).toBe(false)
			local function expectLocked(g: any, label: string)
				for _, id in { "daily.1", "daily.2", "daily.3", "daily.bonus" } do
					local w = g.state.wallet.yen
					local ok, code = g:cmd("Quests.Claim", { questId = id })
					if ok or g.state.wallet.yen ~= w then
						error(string.format("%s: %s claimed while the daily quests are locked (%s)", label, id, tostring(code)))
					end
				end
				local okR = g:cmd("Quests.RerollDaily", { slot = 1 })
				T.expect(okR).toBe(false)
			end
			-- the player plays hard in the first minute: every daily objective's stats far beyond target
			local function playHard(g: any)
				g.sim:mutate(g.state, g.now, function(state, _ctx)
					for _, slot in state.quests.daily.slots do
						local def = defs.daily.byId[slot.id]
						for _, stat in def.stats do
							Stats.inc(state, stat, (slot.target or 1) * 3)
						end
					end
				end)
			end
			playHard(game)
			expectLocked(game, "minute 0, no sale")
			game:advance(2)
			-- one sale, then the attack in every order
			local cow1 = addCow(game, { sex = "F", finished = true }) :: string
			cmdOk(game, "Market.SellCow", { cowId = cow1 })
			playHard(game)
			expectLocked(game, "after one sale")
			-- a rejoin at the same instant, and saves with hostile slot fields
			local rejoin = forkGame(game)
			rejoin.sim:prepare(rejoin.state, rejoin.now)
			expectLocked(rejoin, "rejoin")
			for _, v in { true, 0, -1, 1e308, 0 / 0 } do
				local h = forkGame(game)
				for _, slot in h.state.quests.daily.slots do
					slot.done = v
					slot.target = if type(v) == "number" then v else 0
					slot.base = -1e308
				end
				h.sim:prepare(h.state, h.now)
				expectLocked(h, "hostile slots " .. tostring(v))
			end
			-- the second sale well before minute 6: still locked
			local cow2 = addCow(game, { sex = "F", finished = true }) :: string
			cmdOk(game, "Market.SellCow", { cowId = cow2 })
			playHard(game)
			expectLocked(game, "two sales at minute 0")
			-- minute 6: the quests open, and what was played while they were locked does not count
			game:advance(defs.DAILY_GATE.seconds + 5, 1)
			T.expect(Quests.dailyOpen(game.state, cfg, game.now)).toBe(true)
			for _, id in { "daily.1", "daily.2", "daily.3" } do
				local w = game.state.wallet.yen
				local ok, code = game:cmd("Quests.Claim", { questId = id })
				if ok then
					error(string.format("%s paid %d yen at the gate's opening from progress made while it was locked", id, game.state.wallet.yen - w))
				end
				T.expect(code).toBe("NotReady")
			end
		end)
	end)
end
