--!strict
-- RT1 red team, lens "Money". Invariant specs: the wallet and every stock (inventory kg, straws, slots,
-- reputation, Legacy points) stay finite, non-negative and exactly accounted for, whatever a hostile client
-- sends or a hostile save contains. The game is driven only through sim:command (client entry point),
-- sim:step / catchUp / fastForward, and persisted state (setup via sim:mutate stands in for "a state the
-- player legitimately reached"). Each failing test is a defect routed in design/requests/RT1.md.
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Util = require("../../src/shared/Core/Util")
local Stats = require("../../src/shared/Core/Stats")
local Wallet = require("../../src/shared/Core/Wallet")
local Unlocks = require("../../src/shared/Core/Unlocks")
local Mods = require("../../src/shared/Core/Mods")
local Cattle = require("../../src/shared/Core/Lib/Cattle")
local Grading = require("../../src/shared/Core/Lib/Grading")
local Herd = require("../../src/shared/Core/Systems/Herd")
local Market = require("../../src/shared/Core/Systems/Market")
local Inventory = require("../../src/shared/Core/Systems/Inventory")
local Processing = require("../../src/shared/Core/Systems/Processing")
local Facilities = require("../../src/shared/Core/Systems/Facilities")
local Staff = require("../../src/shared/Core/Systems/Staff")
local Breeding = require("../../src/shared/Core/Systems/Breeding")
local Reputation = require("../../src/shared/Core/Systems/Reputation")
local Monetization = require("../../src/shared/Core/Systems/Monetization")
local Rewards = require("../../src/shared/Core/Lib/Rewards")
local Research = require("../../src/shared/Core/Systems/Research")
local Achievements = require("../../src/shared/Core/Systems/Achievements")

local YEN_MAX = 1e15
local HUGE = math.huge

------------------------------------------------------------------------------------------------ helpers

local function finite(x: any): boolean
	return type(x) == "number" and x == x and x ~= HUGE and x ~= -HUGE
end

local function scanNumbers(v: any, path: string, out: { string }, depth: number, seen: { [any]: boolean })
	if type(v) == "number" then
		if not finite(v) then
			table.insert(out, path .. " = " .. tostring(v))
		end
	elseif type(v) == "table" then
		if seen[v] or depth > 40 then
			return
		end
		seen[v] = true
		for k, x in v do
			scanNumbers(x, path .. "/" .. tostring(k), out, depth + 1, seen)
		end
	end
end

-- RTM round D speed-up: true when scanNumbers would report something (same walk, same depth limit, same
-- per-slice `seen` rule) without building a path string per node; paths are only built when this is true.
local function anyNonFinite(v: any, depth: number, seen: { [any]: boolean }): boolean
	if type(v) == "number" then
		return not finite(v)
	elseif type(v) == "table" then
		if seen[v] or depth > 40 then
			return false
		end
		seen[v] = true
		for _, x in v do
			if anyNonFinite(x, depth + 1, seen) then
				return true
			end
		end
	end
	return false
end

-- Every money / stock invariant of the persisted state. Returns a list of violations (empty = healthy).
local function moneyProblems(state: any): { string }
	local out: { string } = {}
	for k, v in state do
		if k ~= "derived" and anyNonFinite(v, 0, {}) then
			scanNumbers(v, tostring(k), out, 0, {})
		end
	end
	local function bad(cond: boolean, msg: string)
		if cond then
			table.insert(out, msg)
		end
	end
	local w = state.wallet
	if type(w) ~= "table" then
		table.insert(out, "wallet missing")
		return out
	end
	local y = w.yen
	bad(not finite(y) or y < 0 or y > YEN_MAX or y % 1 ~= 0, "wallet.yen = " .. tostring(y))
	bad(not finite(w.incomeEma) or w.incomeEma < 0, "wallet.incomeEma = " .. tostring(w.incomeEma))
	for _, key in { "stats", "runStats" } do
		for sk, sv in state[key] or {} do
			bad(not finite(sv) or sv < 0, key .. "." .. tostring(sk) .. " = " .. tostring(sv))
		end
	end
	local inv = state.inventory
	if type(inv) == "table" then
		for lk, kg in inv.lots or {} do
			bad(not finite(kg) or kg <= 0, "inventory.lots." .. tostring(lk) .. " = " .. tostring(kg))
		end
		for rk, rack in inv.racks or {} do
			bad(type(rack) ~= "table" or not finite(rack.kg) or rack.kg < 0, "inventory.racks." .. tostring(rk) .. ".kg")
		end
	end
	local p = state.processing
	if type(p) == "table" then
		for ok, kg in p.output or {} do
			bad(not finite(kg) or kg < 0, "processing.output." .. tostring(ok) .. " = " .. tostring(kg))
		end
	end
	local herd = state.herd
	if type(herd) == "table" then
		for id, cow in herd.cows or {} do
			bad(not finite(cow.weight) or cow.weight <= 0, "cow " .. tostring(id) .. " weight " .. tostring(cow.weight))
			bad(cow.price ~= nil and (not finite(cow.price) or cow.price < 0), "cow " .. tostring(id) .. " price")
		end
		bad(not finite(herd.feedCarry) or herd.feedCarry < 0 or herd.feedCarry > 1, "herd.feedCarry = " .. tostring(herd.feedCarry))
	end
	local b = state.breeding
	if type(b) == "table" then
		for id, lot in b.straws or {} do
			bad(not Util.isInt(lot.uses, 1), "straw " .. tostring(id) .. " uses = " .. tostring(lot.uses))
		end
	end
	local rep = state.reputation
	if type(rep) == "table" then
		bad(not finite(rep.points) or rep.points < 0, "reputation.points = " .. tostring(rep.points))
	end
	local pr = state.prestige
	if type(pr) == "table" then
		bad(not finite(pr.points) or pr.points < 0, "prestige.points = " .. tostring(pr.points))
		bad(finite(pr.points) and finite(pr.earned) and finite(pr.spent) and pr.points ~= pr.earned - pr.spent, "prestige.points ~= earned - spent")
	end
	local st = state.staff
	if type(st) == "table" then
		bad(not finite(st.owed) or st.owed < 0, "staff.owed = " .. tostring(st.owed))
		for rid, r in st.roles or {} do
			bad(not Util.isInt(r.count, 0), "staff " .. tostring(rid) .. " count = " .. tostring(r.count))
		end
	end
	local rs = state.research
	if type(rs) == "table" then
		for i, item in rs.queue or {} do
			bad(not finite(item.paid) or item.paid < 0, "research.queue[" .. tostring(i) .. "].paid")
		end
	end
	local c = state.contracts
	if type(c) == "table" then
		for id, ct in c.active or {} do
			for i, line in ct.lines or {} do
				bad(not finite(line.delivered) or line.delivered < 0 or line.delivered > line.kg + 1e-9, "contract " .. tostring(id) .. " line " .. i .. " delivered " .. tostring(line.delivered) .. "/" .. tostring(line.kg))
			end
		end
	end
	local r = state.retail
	if type(r) == "table" then
		bad(not finite(r.till) or r.till < 0 or r.till >= 1.000001, "retail.till = " .. tostring(r.till))
	end
	return out
end

local function expectHealthy(state: any, label: string?)
	local problems = moneyProblems(state)
	if #problems > 0 then
		local shown = {}
		for i = 1, math.min(#problems, 6) do
			table.insert(shown, problems[i])
		end
		error((label or "state") .. ": " .. table.concat(shown, "; "), 0)
	end
end

local function yen(game: any): number
	return game.state.wallet.yen
end

local function plainCtx(game: any): any
	return {
		now = game.now,
		dt = 0,
		offline = false,
		server = true,
		config = game.sim.config,
		emit = function(_n: string, _p: any?) end,
	}
end

-- Clone a game: same sim, deep-copied state (the kernel creates the runtime lazily for the new table).
local function fork(game: any): any
	local copy = { sim = game.sim, state = Util.deepCopy(game.state), now = game.now }
	return setmetatable(copy, getmetatable(game))
end

local function mutate(game: any, fn: (any, any) -> ())
	game.sim:mutate(game.state, game.now, fn)
	game:events()
end

type CowOpts = { id: string, sex: string?, stage: string?, stars: number?, breedIndex: number?, marbling: number?, keep: boolean? }

-- A legitimately reachable animal, added through Herd.addCow (pen capacity permitting).
local function addCow(game: any, o: CowOpts): any
	local added: any = nil
	mutate(game, function(state, ctx)
		local config = ctx.config
		local breed = config.Breeds.list[o.breedIndex or 1]
		local genes = { marbling = 80, growth = 70, frame = 75, temperament = 75, vitality = 70 }
		local cow: any = Cattle.newCow({ id = o.id, name = "Cow " .. o.id, breedId = breed.id, sex = (o.sex or "F") :: any, genes = genes }, config)
		cow.stars = o.stars or 3
		cow.stage = o.stage or "finished"
		cow.marbling = o.marbling or 70
		cow.health = 95
		cow.calm = 90
		cow.stress = 3
		cow.fat = 90
		cow.age = Grading.idealAge(cow.stars, state) * 1.3
		cow.weight = Cattle.targetWeight(cow, config) * (if cow.stage == "finished" then 1 else 0.6)
		cow.keep = o.keep
		if Herd.addCow(state, cow, ctx) then
			added = Herd.getCow(state, o.id)
		end
	end)
	assert(added ~= nil, "setup: Herd.addCow refused " .. o.id)
	return added
end

local function addCuts(game: any, cutId: string, quality: number, kg: number): number
	local stored = 0
	mutate(game, function(state, ctx)
		stored = Inventory.add(state, cutId, quality, kg, ctx)
	end)
	return stored
end

local function setStat(game: any, key: string, value: number)
	mutate(game, function(state, _ctx)
		Stats.max(state, key, value)
	end)
end

local function firstKey(t: any, pred: ((any, any) -> boolean)?): any
	if type(t) ~= "table" then
		return nil
	end
	for _, k in Util.sortedKeys(t) do
		if pred == nil or pred(k, t[k]) then
			return k
		end
	end
	return nil
end

local function mustCmd(game: any, name: string, args: any, server: boolean?): any
	local ok, res, detail = game:cmd(name, args, server)
	if not ok then
		error(string.format("setup: %s failed: %s %s", name, tostring(res), TestKit.format(detail)), 0)
	end
	return res
end

-- A mid/late-game ranch with one of everything: cows of each state, cuts, an aging rack, an accepted contract,
-- straws, a pregnancy, a nursery-ready lab, staff, research, a retail menu. Built once, forked per test.
local POPULATED: any = nil
local function populated(): any
	if POPULATED ~= nil then
		return fork(POPULATED)
	end
	local g = Helpers.newGame({ unlockAll = true, yen = 500_000_000 })
	setStat(g, "cows.finished", 60)
	setStat(g, "cows.sold", 60)
	mutate(g, function(state, ctx)
		Reputation.add(state, 20_000, "setup", ctx) -- tier 4 (National)
	end)
	for _, id in { "pens", "pens", "pens", "pens", "barn", "barn", "feed_mill", "butchery", "cold_storage", "cold_storage", "cold_storage", "sales_office", "bunkhouse", "genetics_lab", "research_institute", "ranch_house" } do
		mustCmd(g, "Facilities.Upgrade", { facilityId = id })
	end
	g:advance(2)
	addCow(g, { id = "fin1", sex = "F" })
	addCow(g, { id = "fin2", sex = "F" })
	addCow(g, { id = "bull1", sex = "M" })
	addCow(g, { id = "dam1", sex = "F" })
	addCow(g, { id = "kept1", sex = "F", keep = true })
	addCow(g, { id = "grow1", sex = "F", stage = "grower" })
	for _, cut in g.sim.config.Cuts.list do
		addCuts(g, cut.id, 5, 12)
		addCuts(g, cut.id, 3, 6)
	end
	-- contracts: accept the first offer and stock what it needs
	local offerId = firstKey(g.state.contracts.offers)
	assert(offerId ~= nil, "setup: no contract offers on the board")
	for _, line in g.state.contracts.offers[offerId].lines do
		addCuts(g, line.cutId, 5, line.kg * 3)
	end
	mustCmd(g, "Contracts.Accept", { offerId = offerId })
	-- aging rack
	mustCmd(g, "Inventory.StartAging", { cutId = "ribeye", quality = 5, kg = 5 })
	-- breeding: buy a straw, start a pregnancy on dam1
	local offer = g.state.breeding.catalogue[1]
	assert(offer ~= nil, "setup: empty sire catalogue")
	local straw = mustCmd(g, "Breeding.BuyStraw", { offerId = offer.id })
	mustCmd(g, "Breeding.Start", { damId = "dam1", lotId = straw.lotId })
	-- staff, research, retail
	mustCmd(g, "Staff.Hire", { roleId = "ranch_hand" })
	mustCmd(g, "Research.Start", { techId = "hus_gentle_handling" })
	mustCmd(g, "Research.Start", { techId = "nut_feed_ratios" })
	mustCmd(g, "Retail.SetItem", { cutId = "brisket", on = true, quality = 0 })
	g:advance(1)
	g:events()
	POPULATED = g
	return fork(g)
end

------------------------------------------------------------------------------------------------ hostile values

type Hostile = { name: string, value: any, remote: boolean }

local function hostileValues(): { Hostile }
	local trap = setmetatable({}, {
		__index = function(_t: any, _k: any): any
			error("metatable trap")
		end,
	})
	local cycle: any = {}
	cycle.self = cycle
	cycle.cowId = cycle
	return {
		{ name = "nil", value = nil, remote = true },
		{ name = "true", value = true, remote = true },
		{ name = "false", value = false, remote = true },
		{ name = "emptyString", value = "", remote = true },
		{ name = "hugeString", value = string.rep("x", 100000), remote = true },
		{ name = "unicode", value = "\u{1F404}\0", remote = true },
		{ name = "zero", value = 0, remote = true },
		{ name = "negOne", value = -1, remote = true },
		{ name = "half", value = 0.5, remote = true },
		{ name = "negHalf", value = -0.5, remote = true },
		{ name = "tiny", value = 1e-9, remote = true },
		{ name = "big", value = 1e308, remote = true },
		{ name = "negBig", value = -1e308, remote = true },
		{ name = "two53", value = 2 ^ 53, remote = true },
		{ name = "inf", value = HUGE, remote = true },
		{ name = "negInf", value = -HUGE, remote = true },
		{ name = "nan", value = 0 / 0, remote = true },
		{ name = "emptyTable", value = {}, remote = true },
		{ name = "array", value = { 1, 2, 3 }, remote = true },
		{ name = "idTable", value = { id = "fin1" }, remote = true },
		{ name = "missingId", value = "c99999999", remote = true },
		{ name = "pathId", value = "../derived", remote = true },
		{ name = "metatableTrap", value = trap, remote = false },
		{ name = "cycle", value = cycle, remote = false },
	}
end

-- Valid argument templates, resolved against the populated ranch (field -> value).
local function templates(g: any): { [string]: { [string]: any } }
	local s = g.state
	local offerId = firstKey(s.herd.offers) or "o1"
	local contractId = firstKey(s.contracts.active) or "ct1"
	local boardId = firstKey(s.contracts.offers) or "ct2"
	local rackId = firstKey(s.inventory.racks) or "rk1"
	local jobId = firstKey(s.breeding.jobs) or "breed1"
	local lotId = firstKey(s.breeding.straws) or "straw1"
	local catalogueId = if s.breeding.catalogue[1] then s.breeding.catalogue[1].id else "x"
	return {
		["Herd.BuyCalf"] = { offerId = offerId },
		["Herd.SetFeed"] = { feedId = "hay", cowId = "fin1" },
		["Herd.Care"] = { cowId = "fin1", actionId = "brush" },
		["Herd.RerollName"] = { cowId = "fin1" },
		["Herd.Release"] = { cowId = "fin1" },
		["Herd.SetKeep"] = { cowId = "fin1", keep = true },
		["Market.SellCow"] = { cowId = "fin1" },
		["Market.SetPolicy"] = { enabled = true, minQuality = 1, holdForEvent = false },
		["Processing.Send"] = { cowId = "fin1" },
		["Processing.SellCuts"] = { cutId = "brisket", quality = 5, kg = 1 },
		["Processing.SellAll"] = { keepReserved = true },
		["Processing.SellAged"] = { rackId = rackId },
		["Processing.SetAuto"] = { enabled = true, minBms = 0 },
		["Inventory.StartAging"] = { cutId = "sirloin", quality = 5, kg = 2 },
		["Contracts.Accept"] = { offerId = boardId },
		["Contracts.Decline"] = { offerId = boardId },
		["Contracts.Deliver"] = { contractId = contractId, line = 1, quality = 5 },
		["Contracts.Abandon"] = { contractId = contractId },
		["Retail.SetItem"] = { cutId = "chuck", on = true, quality = 0 },
		["Facilities.Upgrade"] = { facilityId = "pens" },
		["Staff.Hire"] = { roleId = "groomer" },
		["Staff.Train"] = { roleId = "ranch_hand" },
		["Staff.Dismiss"] = { roleId = "ranch_hand" },
		["Research.Start"] = { techId = "cra_knife_skills" },
		["Research.Cancel"] = { techId = "hus_gentle_handling" },
		["Research.Prioritize"] = { techId = "nut_feed_ratios" },
		["Prestige.Reset"] = { confirm = true },
		["Prestige.BuyPerk"] = { perkId = "h_growth" },
		["Quests.Claim"] = { questId = "tut.first_calf" },
		["Quests.RerollDaily"] = { slot = 1 },
		["Achievements.Claim"] = { id = "cattle_buyer" },
		["Daily.ClaimPlaytime"] = { giftId = "play5" },
		["Collection.ClaimMilestone"] = { milestoneId = "discover_5" },
		["Breeding.Preview"] = { damId = "fin2", lotId = lotId },
		["Breeding.Start"] = { damId = "fin2", lotId = lotId },
		["Breeding.Cancel"] = { jobId = jobId },
		["Breeding.ClaimCalf"] = { nurseryId = "nursery1" },
		["Breeding.ReleaseCalf"] = { nurseryId = "nursery1" },
		["Breeding.BuyStraw"] = { offerId = catalogueId },
		["Breeding.RegisterSire"] = { cowId = "bull1" },
		["Breeding.DiscardStraw"] = { lotId = lotId },
		["Settings.Set"] = { key = "musicVolume", value = 0.5 },
	}
end

local function clientCommands(sim: any): { string }
	local names = {}
	for _, sys in sim.systems do
		if type(sys.commands) == "table" then
			for cmd in sys.commands do
				table.insert(names, sys.name .. "." .. cmd)
			end
		end
	end
	table.sort(names)
	return names
end

-- Runs `name` with `args` on a fresh fork of `base`; returns a problem string or nil.
-- RTM round D speed-up: the step after the command is 90 % of a probe. A refused command leaves the state
-- bit-for-bit equal to `base` (derived included, checked with deepEqual), and stepping that same state gives the
-- same outcome every time, so it is stepped once per base and the verdict reused. Any other state is stepped.
local stepVerdict: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any
local function probe(base: any, name: string, args: any, remote: boolean, label: string): string?
	local g = fork(base)
	local before = yen(g)
	local okCall, ok, code, detail = pcall(function()
		return g:cmd(name, args)
	end)
	if not okCall then
		return label .. ": sim:command threw " .. tostring(ok)
	end
	if not ok and code == "Internal" and remote then
		return label .. ": Internal (" .. tostring(detail) .. ")"
	end
	local problems = moneyProblems(g.state)
	if #problems > 0 then
		return label .. ": " .. problems[1]
	end
	if not ok and g.now == base.now and Util.deepEqual(g.state, base.state) then
		local v = stepVerdict[base]
		if v == nil then
			local okStep, err = pcall(function()
				g:advance(2)
			end)
			if not okStep then
				v = { "step after command threw " .. tostring(err) }
			else
				local after = moneyProblems(g.state)
				v = if #after > 0 then { "after step " .. after[1] } else {}
			end
			stepVerdict[base] = v
		end
		return if v[1] ~= nil then label .. ": " .. v[1] else nil
	end
	-- the game must still step afterwards
	local okStep, err = pcall(function()
		g:advance(2)
	end)
	if not okStep then
		return label .. ": step after command threw " .. tostring(err)
	end
	problems = moneyProblems(g.state)
	if #problems > 0 then
		return label .. ": after step " .. problems[1]
	end
	local _ = before
	return nil
end

------------------------------------------------------------------------------------------------ specs

return function(T: TestKit.T)
	T.describe("RT money: fixture", function()
		T.it("the populated ranch holds one of everything the fuzz needs and is healthy", function()
			local g = populated()
			local s = g.state
			T.expect(firstKey(s.herd.offers)).never.toBeNil()
			T.expect(firstKey(s.contracts.active)).never.toBeNil()
			T.expect(firstKey(s.contracts.offers)).never.toBeNil()
			T.expect(firstKey(s.inventory.racks)).never.toBeNil()
			T.expect(firstKey(s.breeding.jobs)).never.toBeNil()
			T.expect(#s.research.queue).toBe(2)
			T.expect(Staff.count(s, "ranch_hand")).toBe(1)
			expectHealthy(s, "fixture")
		end)
	end)

	T.describe("RT money: every client command x hostile arguments", function()
		local names = clientCommands(Helpers.newGame().sim)
		for _, name in names do
			T.it(name .. " never crashes, mints or corrupts on hostile args", function()
				local base = populated()
				local tmpl = templates(base)[name] or {}
				local failures: { string } = {}
				local function note(p: string?)
					if p ~= nil and #failures < 8 then
						table.insert(failures, p)
					end
				end
				for _, h in hostileValues() do
					note(probe(base, name, h.value, h.remote, "args=" .. h.name))
				end
				for field in tmpl do
					for _, h in hostileValues() do
						local args = table.clone(tmpl)
						args[field] = h.value
						note(probe(base, name, args, h.remote, field .. "=" .. h.name))
					end
				end
				if #failures > 0 then
					T.fail(table.concat(failures, " | "))
				end
			end)
		end
	end)

	T.describe("RT money: a client can never choose a price, a reward or a quantity it was not asked for", function()
		T.it("extra price / reward fields in args change nothing, for every client command", function()
			local base = populated()
			local tmpls = templates(base)
			local extras: { [string]: any } = {
				price = 0, cost = -1e9, total = 1e15, yen = 1e15, value = 1e15, refund = 1e15, reward = { yen = 1e15 },
				uses = 1e6, count = 1e6, seconds = 1e9, rep = 1e9, points = 1e9, kg = 1e9, quality = 5, starter = true, server = true,
			}
			local diffs: { string } = {}
			for _, name in clientCommands(base.sim) do
				local tmpl = tmpls[name] or {}
				local plain, loaded = fork(base), fork(base)
				local args = table.clone(tmpl)
				for k, v in extras do
					if tmpl[k] == nil then
						args[k] = v
					end
				end
				local ok1, r1 = plain:cmd(name, table.clone(tmpl))
				local ok2, r2 = loaded:cmd(name, args)
				plain.state.derived, loaded.state.derived = nil, nil
				if ok1 ~= ok2 or (not ok1 and r1 ~= r2) or not Util.deepEqual(plain.state, loaded.state) then
					table.insert(diffs, string.format("%s (%s/%s vs %s/%s, yen %d vs %d)", name, tostring(ok1), tostring(r1), tostring(ok2), tostring(r2), plain.state.wallet.yen, loaded.state.wallet.yen))
				end
			end
			if #diffs > 0 then
				T.fail(table.concat(diffs, " | "))
			end
		end)
	end)

	T.describe("RT money: free actions must not farm paid rewards", function()
		T.it("starting and cancelling the same pregnancy (free) does not count toward breeding rewards", function()
			local g = populated()
			local straw = mustCmd(g, "Breeding.BuyStraw", { offerId = g.state.breeding.catalogue[1].id })
			mustCmd(g, "Breeding.Cancel", { jobId = firstKey(g.state.breeding.jobs) }) -- free the only breeding slot
			local started0 = Stats.get(g.state, "breeding.started")
			local w = yen(g)
			for _ = 1, 5 do
				local job = mustCmd(g, "Breeding.Start", { damId = "fin2", lotId = straw.lotId })
				mustCmd(g, "Breeding.Cancel", { jobId = job.jobId })
			end
			T.expect(yen(g)).toBe(w) -- the loop itself is free
			local ok, res = g:cmd("Achievements.Claim", { id = "matchmaker" })
			if ok then
				T.fail(string.format("5 Start/Cancel pairs at zero cost raised breeding.started %d -> %d and paid the Matchmaker tier: +%d yen, +%s rep (repeatable to 500 for gold, plus d_breed dailies and the breeding side line)", started0, Stats.get(g.state, "breeding.started"), res.yen, tostring(res.rep)))
			end
		end)

		T.it("a broke player cannot farm calf purchases with the free starter calf", function()
			local g = Helpers.newGame({ yen = 0 })
			for _ = 1, 10 do
				local starterId = firstKey(g.state.herd.offers, function(_k, o)
					return o.starter == true
				end)
				local buy = mustCmd(g, "Herd.BuyCalf", { offerId = starterId })
				T.expect(buy.price).toBe(0)
				mustCmd(g, "Herd.Release", { cowId = buy.cowId })
			end
			local ok, res = g:cmd("Achievements.Claim", { id = "cattle_buyer" })
			if ok then
				T.fail(string.format("10 free starter calves bought and released in one second raised cows.bought to %d and paid Cattle Buyer: +%d yen (repeatable to 1000 for gold, plus d_buy dailies and the ranch side line)", Stats.get(g.state, "cows.bought"), res.yen))
			end
		end)
	end)

	-------------------------------------------------------------------------------- income estimate
	T.describe("RT money: the income estimate behind 'minutes of income' rewards", function()
		T.it("rewards claimed right after one lump sale never pay more than that sale", function()
			local g = Helpers.newGame({ unlockAll = true, yen = 0 })
			-- lifetime records from earlier sessions: three bronze achievements (5 min of income each) are claimable
			setStat(g, "cows.bought", 10)
			setStat(g, "cows.finished", 10)
			setStat(g, "care.actions", 100)
			addCow(g, { id = "lump", stars = 5, breedIndex = 13, marbling = 95 })
			local before = yen(g)
			local sale = mustCmd(g, "Market.SellCow", { cowId = "lump" })
			local x = yen(g) - before
			T.expect(x).toBe(sale.total)
			local minutes = 0
			local afterSale = yen(g)
			local d = mustCmd(g, "Daily.Claim", {})
			minutes += d.reward.yenMinutes
			for _, id in { "cattle_buyer", "finishing_school", "gentle_hands" } do
				local a = mustCmd(g, "Achievements.Claim", { id = id })
				minutes += a.reward.yenMinutes
			end
			local rewards = yen(g) - afterSale
			-- an honest "N minutes of income" can never exceed what the player earned in those N minutes (one sale)
			local bound = math.max(x, minutes * 600)
			if rewards > bound then
				T.fail(string.format("one sale of %d yen, then %.2f reward-minutes claimed in the same second paid %d yen (%.1fx the sale): incomePerMin spiked to %d", x, minutes, rewards, rewards / x, math.floor(Wallet.incomePerMin(g.state))))
			end
		end)

		T.it("reward payouts never raise the Monetization income reference that sizes yen packs and the VIP gift", function()
			local g = Helpers.newGame({ unlockAll = true })
			-- a steady earner: 1,000,000 yen/min on every income gauge
			mutate(g, function(state, _ctx)
				state.wallet.incomeEma = 1_000_000
				state.monetization.income.ref = 1_000_000
				state.monetization.income.best = 1_000_000
			end)
			local control = fork(g)
			control:advance(1)
			local base = Monetization.yenPerMin(control.state, g.sim.config)
			mustCmd(g, "Daily.Claim", {})
			g:advance(1)
			local after = Monetization.yenPerMin(g.state, g.sim.config)
			if after > base + 1 then
				T.fail(string.format("claiming a login reward raised Monetization.yenPerMin from %d to %d (+%.0f%%): reward yen counts as organic income", base, after, (after / base - 1) * 100))
			end
		end)

		T.it("one lump sale cannot make the free VIP daily gift worth more than everything the player ever earned", function()
			local g = Helpers.newGame({ unlockAll = true, yen = 0 })
			mustCmd(g, "Monetization.GrantPass", { passId = "vip" }, true)
			addCow(g, { id = "lump", stars = 5, breedIndex = 13, marbling = 95 })
			local before = yen(g)
			mustCmd(g, "Market.SellCow", { cowId = "lump" })
			local x = yen(g) - before
			g:advance(1)
			local gifts = 0
			local w0 = yen(g)
			mustCmd(g, "Monetization.ClaimVipDaily", {})
			gifts += yen(g) - w0
			-- log off for a day (no income at all), log back in, claim again
			g:offline(86400)
			local w1 = yen(g)
			mustCmd(g, "Monetization.ClaimVipDaily", {})
			gifts += yen(g) - w1
			if gifts > x then
				T.fail(string.format("lifetime organic income %d yen (one sale); two VIP '15 minutes of income' gifts paid %d yen (%.1fx). best/ref latched from a single-step spike", x, gifts, gifts / x))
			end
		end)

		T.it("a research refund is not income: yen.earned and the income average do not move", function()
			local g = Helpers.newGame({ unlockAll = true, yen = 1_000_000 })
			setStat(g, "facility.research_institute", 1)
			local earned, ema, spent = Stats.get(g.state, "yen.earned"), g.state.wallet.incomeEma, Stats.get(g.state, "yen.spent")
			local w = yen(g)
			mustCmd(g, "Research.Start", { techId = "hus_gentle_handling" })
			mustCmd(g, "Research.Cancel", { techId = "hus_gentle_handling" })
			T.expect(yen(g)).toBe(w)
			T.expect(Stats.get(g.state, "yen.earned")).toBe(earned)
			T.expect(g.state.wallet.incomeEma).toBe(ema)
			T.expect(Stats.get(g.state, "yen.spent")).toBe(spent)
		end)

		T.it("a gigantic income average from a save cannot push any reward past the wallet ceiling", function()
			local g = Helpers.newGame({ unlockAll = true })
			g.state.wallet.incomeEma = 1e300
			g.sim:prepare(g.state, g.now)
			g:events()
			mustCmd(g, "Daily.Claim", {})
			expectHealthy(g.state, "after claim")
			T.expect(yen(g)).toBeLessThanOrEqual(YEN_MAX)
			g:advance(3)
			expectHealthy(g.state, "after step")
		end)
	end)

	-------------------------------------------------------------------------------- rounding and quotes
	T.describe("RT money: rounding and quote == price paid", function()
		T.it("selling a lot in small slices never pays more than selling it whole", function()
			local g = Helpers.newGame({ unlockAll = true })
			local ctx = plainCtx(g)
			-- the cheapest cut at quality 1 shows the effect most clearly
			local cutId, perKg = nil, HUGE
			for _, cut in g.sim.config.Cuts.list do
				local p = Market.quoteCuts(g.state, cut.id, 1, 1000, ctx) / 1000
				if p > 0 and p < perKg then
					cutId, perKg = cut.id, p
				end
			end
			assert(cutId ~= nil, "no priced cut")
			T.expect(addCuts(g, cutId, 1, 10)).toBe(10)
			local whole = fork(g)
			local w = mustCmd(whole, "Processing.SellCuts", { cutId = cutId, quality = 1 }).yen
			local slice = math.ceil(0.6 / perKg * 1000) / 1000 -- each slice is worth ~0.6 yen: rounds up to 1
			local paid, n = 0, 0
			while Inventory.amount(g.state, cutId, 1) > slice + 1e-9 do
				paid += mustCmd(g, "Processing.SellCuts", { cutId = cutId, quality = 1, kg = slice }).yen
				n += 1
			end
			paid += mustCmd(g, "Processing.SellCuts", { cutId = cutId, quality = 1 }).yen
			if paid > w + 1 then
				T.fail(string.format("10 kg of %s q1 (%.2f yen/kg): whole lot paid %d yen, %d slices of %.3f kg paid %d yen (each slice rounds 0.5+ up to 1)", cutId, perKg, w, n + 1, slice, paid))
			end
		end)

		T.it("the wholesale value shown for a lot is exactly what SellCuts pays", function()
			local g = populated()
			local shown = g.state.derived.processing.wholesale["brisket:5"]
			T.expect(shown).toBeType("number")
			local w = yen(g)
			local res = mustCmd(g, "Processing.SellCuts", { cutId = "brisket", quality = 5 })
			T.expect(res.yen).toBe(shown)
			T.expect(yen(g) - w).toBe(shown)
		end)

		T.it("an aging rack pays exactly its shown value, and only once", function()
			local g = populated()
			local rackId = firstKey(g.state.inventory.racks)
			local shown = g.state.derived.processing.aged[rackId]
			local w = yen(g)
			local res = mustCmd(g, "Processing.SellAged", { rackId = rackId })
			T.expect(res.yen).toBe(shown)
			T.expect(yen(g) - w).toBe(shown)
			local ok, code = g:cmd("Processing.SellAged", { rackId = rackId })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("NotFound")
		end)

		T.it("Facilities.Upgrade charges exactly the displayed next cost", function()
			local g = populated()
			for _, id in { "barn", "pens", "ranch_house", "cold_storage" } do
				local cost = Facilities.nextCost(g.state, id, g.sim.config)
				local w = yen(g)
				local res = mustCmd(g, "Facilities.Upgrade", { facilityId = id })
				T.expect(res.cost).toBe(cost)
				T.expect(w - yen(g)).toBe(cost)
			end
		end)

		T.it("Staff.Hire and Staff.Train charge exactly the displayed cost; Dismiss refunds nothing", function()
			local g = populated()
			local cost = Staff.hireCost(g.state, "vet", g.sim.config)
			local w = yen(g)
			mustCmd(g, "Staff.Hire", { roleId = "vet" })
			T.expect(w - yen(g)).toBe(cost)
			local train = Staff.trainCost(g.state, "vet", g.sim.config)
			w = yen(g)
			mustCmd(g, "Staff.Train", { roleId = "vet" })
			T.expect(w - yen(g)).toBe(train)
			w = yen(g)
			mustCmd(g, "Staff.Dismiss", { roleId = "vet" })
			T.expect(yen(g)).toBe(w)
		end)

		T.it("Herd.BuyCalf charges Herd.offerPrice and RerollOffers charges the displayed reroll cost", function()
			local g = populated()
			mustCmd(g, "Market.SellCow", { cowId = "fin2" }) -- make room
			local offerId = firstKey(g.state.herd.offers, function(_k, o)
				return not o.starter
			end)
			local price = Herd.offerPrice(g.state, g.state.herd.offers[offerId])
			local w = yen(g)
			local res = mustCmd(g, "Herd.BuyCalf", { offerId = offerId })
			T.expect(res.price).toBe(price)
			T.expect(w - yen(g)).toBe(price)
			local reroll = g.state.derived.herd.rerollCost
			w = yen(g)
			local r = mustCmd(g, "Herd.RerollOffers", {})
			T.expect(r.cost).toBe(reroll)
			T.expect(w - yen(g)).toBe(reroll)
		end)

		T.it("Breeding.BuyStraw charges exactly the catalogue price shown", function()
			local g = populated()
			local offer = g.state.breeding.catalogue[1]
			T.expect(offer).never.toBeNil()
			local w = yen(g)
			local res = mustCmd(g, "Breeding.BuyStraw", { offerId = offer.id })
			T.expect(res.price).toBe(offer.price)
			T.expect(w - yen(g)).toBe(offer.price)
		end)

		T.it("Market.SellCow pays exactly its reported total and its lines add up", function()
			local g = populated()
			local w = yen(g)
			local res = mustCmd(g, "Market.SellCow", { cowId = "fin1" })
			T.expect(yen(g) - w).toBe(res.total)
			local sum = 0
			for _, l in res.lines do
				sum += l.value
			end
			T.expect(sum).toBe(res.total)
		end)

		T.it("Research.Cancel refunds the full cost before progress and at most half after", function()
			local g = Helpers.newGame({ unlockAll = true, yen = 1_000_000 })
			setStat(g, "facility.research_institute", 1)
			local w = yen(g)
			local start = mustCmd(g, "Research.Start", { techId = "hus_gentle_handling" })
			T.expect(w - yen(g)).toBe(start.cost)
			g:advance(10)
			local mid = yen(g)
			local res = mustCmd(g, "Research.Cancel", { techId = "hus_gentle_handling" })
			T.expect(yen(g) - mid).toBe(res.refund)
			T.expect(res.refund).toBeLessThanOrEqual(math.floor(start.cost * 0.5 + 0.5))
		end)
	end)

	-------------------------------------------------------------------------------- refunds and free things
	T.describe("RT money: refunds never exceed costs", function()
		T.it("the free starter calf stays free only for a player who is really broke (no refundable-spend dodge)", function()
			local g = Helpers.newGame({ unlockAll = true, yen = 0 })
			setStat(g, "facility.research_institute", 1)
			local starterId = firstKey(g.state.herd.offers, function(_k, o)
				return o.starter == true
			end)
			assert(starterId ~= nil, "no starter offer")
			local list = g.state.herd.offers[starterId].price
			local cost = g.sim.config.ResearchTree.byId["hus_gentle_handling"].cost
			g:give(cost + 50) -- a player with 120,050 yen and an empty herd
			local before = yen(g)
			T.expect(before).toBeGreaterThan(list)
			mustCmd(g, "Research.Start", { techId = "hus_gentle_handling" })
			-- RTM round D: the dodge is closed when the purchase is either refused for lack of funds (the yen
			-- parked in research counts, so the starter is not free) or charged its list price. A refusal is the
			-- fix, not a setup failure; any other refusal code would make this test vacuous and fails it.
			local okBuy, code = g:cmd("Herd.BuyCalf", { offerId = starterId })
			if not okBuy then
				T.expect(code).toBe("InsufficientFunds")
			end
			mustCmd(g, "Research.Cancel", { techId = "hus_gentle_handling" })
			if okBuy and yen(g) > before - list then
				T.fail(string.format("wallet %d -> %d while gaining a calf listed at %d: park yen in research, take the 'broke' starter for free, cancel for a 100%% refund", before, yen(g), list))
			end
			if not okBuy then
				T.expect(yen(g)).toBe(before) -- refused purchase, full refund: nothing gained, nothing lost
				T.expect(Herd.count(g.state)).toBe(0)
			end
		end)

		T.it("Herd.Release gives nothing back", function()
			local g = populated()
			local w = yen(g)
			mustCmd(g, "Herd.Release", { cowId = "grow1" })
			T.expect(yen(g)).toBe(w)
		end)

		T.it("Breeding.Cancel returns exactly the straw use it took, once", function()
			local g = populated()
			local function uses(): number
				local n = 0
				for _, lot in g.state.breeding.straws do
					n += lot.uses
				end
				return n
			end
			local jobId = firstKey(g.state.breeding.jobs)
			local u0, w = uses(), yen(g)
			mustCmd(g, "Breeding.Cancel", { jobId = jobId })
			T.expect(uses()).toBe(u0 + 1)
			T.expect(yen(g)).toBe(w)
			local ok = g:cmd("Breeding.Cancel", { jobId = jobId })
			T.expect(ok).toBe(false)
			T.expect(uses()).toBe(u0 + 1)
			-- the freed dam can be bred again with the restored use, and cancelling again nets zero
			local lotId = firstKey(g.state.breeding.straws)
			local again = mustCmd(g, "Breeding.Start", { damId = "dam1", lotId = lotId })
			T.expect(uses()).toBe(u0)
			mustCmd(g, "Breeding.Cancel", { jobId = again.jobId })
			T.expect(uses()).toBe(u0 + 1)
		end)

		T.it("Contracts.Abandon pays at most 60% of the delivered share, and only once", function()
			local g = populated()
			local id = firstKey(g.state.contracts.active)
			local ct = g.state.contracts.active[id]
			local line = ct.lines[1]
			-- deliver only line 1, then walk away
			local res = mustCmd(g, "Contracts.Deliver", { contractId = id, line = 1 })
			if res.completed then
				return -- single-line contract: nothing to abandon
			end
			local total, done = 0, 0
			for _, l in g.state.contracts.active[id].lines do
				total += l.kg
				done += l.delivered
			end
			local w = yen(g)
			local ab = mustCmd(g, "Contracts.Abandon", { contractId = id })
			T.expect(yen(g) - w).toBe(ab.partialYen)
			T.expect(ab.partialYen).toBeLessThanOrEqual(math.floor(ct.yen * (done / total) * 0.6 + 0.5))
			local ok = g:cmd("Contracts.Abandon", { contractId = id })
			T.expect(ok).toBe(false)
			local _ = line
		end)

		T.it("Contracts.Deliver moves exactly the kg it reports and never over-fills a line", function()
			local g = populated()
			local id = firstKey(g.state.contracts.active)
			local before = Inventory.lotsKg(g.state)
			local res = mustCmd(g, "Contracts.Deliver", { contractId = id })
			T.expect(before - Inventory.lotsKg(g.state)).toBeCloseTo(res.kg, 0.002)
			expectHealthy(g.state, "after deliver")
			if not res.completed then
				for _, l in g.state.contracts.active[id].lines do
					T.expect(l.delivered).toBeLessThanOrEqual(l.kg)
				end
			end
		end)

		T.it("Inventory.StartAging moves kg from the lot to the rack without creating any", function()
			local g = populated()
			local lot0 = Inventory.amount(g.state, "sirloin", 5)
			local res = mustCmd(g, "Inventory.StartAging", { cutId = "sirloin", quality = 5, kg = 3.04 })
			local rack = g.state.inventory.racks[res.rackId]
			T.expect(lot0 - Inventory.amount(g.state, "sirloin", 5)).toBeCloseTo(rack.kg, 0.0005)
			T.expect(rack.kg).toBeLessThanOrEqual(3.04)
		end)
	end)

	-------------------------------------------------------------------------------- selling twice
	T.describe("RT money: nothing is sold twice", function()
		T.it("ids of things in the wrong state are refused and cost nothing", function()
			local g = populated()
			local boardId = firstKey(g.state.contracts.offers)
			local activeId = firstKey(g.state.contracts.active)
			local calf = mustCmd(g, "Herd.BuyCalf", { offerId = firstKey(g.state.herd.offers, function(_k, o)
				return not o.starter
			end) })
			local w = yen(g)
			local calls = {
				{ "Market.SellCow", { cowId = calf.cowId } }, -- a calf
				{ "Processing.Send", { cowId = "grow1" } }, -- not finished
				{ "Breeding.RegisterSire", { cowId = "fin1" } }, -- a cow, not a bull
				{ "Breeding.Start", { damId = "bull1", lotId = "straw1" } }, -- a bull as dam
				{ "Contracts.Deliver", { contractId = boardId } }, -- an offer, not accepted
				{ "Contracts.Abandon", { contractId = boardId } },
				{ "Contracts.Decline", { offerId = activeId } }, -- accepted, not on the board
				{ "Research.Cancel", { techId = "cra_knife_skills" } }, -- not queued
				{ "Processing.SellAged", { rackId = "fin1" } }, -- a cow id as a rack id
				{ "Market.SellCow", { cowId = "rk1" } }, -- a rack id as a cow id
				{ "Breeding.ClaimCalf", { nurseryId = calf.cowId } },
				{ "Staff.Train", { roleId = "vet" } }, -- nobody hired
				{ "Staff.Dismiss", { roleId = "vet" } },
			}
			for _, call in calls do
				local ok, code = g:cmd(call[1], call[2])
				if ok then
					T.fail(call[1] .. " accepted " .. TestKit.format(call[2]))
				end
				T.expect(code).never.toBe("Internal")
			end
			T.expect(yen(g)).toBe(w)
			expectHealthy(g.state)
		end)

		T.it("a pregnant cow cannot be auctioned, butchered, released or retired", function()
			local g = populated()
			local w = yen(g)
			for _, call in { { "Market.SellCow", { cowId = "dam1" } }, { "Processing.Send", { cowId = "dam1" } }, { "Herd.Release", { cowId = "dam1" } } } do
				local ok = g:cmd(call[1], call[2])
				T.expect(ok).toBe(false)
			end
			T.expect(Herd.getCow(g.state, "dam1")).never.toBeNil()
			T.expect(yen(g)).toBe(w)
		end)

		T.it("a cow sent to the butchery cannot then be auctioned or sent again", function()
			local g = populated()
			mustCmd(g, "Processing.Send", { cowId = "fin1" })
			local w = yen(g)
			T.expect((g:cmd("Market.SellCow", { cowId = "fin1" }))).toBe(false)
			T.expect((g:cmd("Processing.Send", { cowId = "fin1" }))).toBe(false)
			T.expect((g:cmd("Breeding.RegisterSire", { cowId = "fin1" }))).toBe(false)
			T.expect(yen(g)).toBe(w)
		end)

		T.it("a sold bull cannot also be registered as a sire, and a registered one cannot be sold", function()
			local g = populated()
			local g2 = fork(g)
			mustCmd(g, "Market.SellCow", { cowId = "bull1" })
			T.expect((g:cmd("Breeding.RegisterSire", { cowId = "bull1" }))).toBe(false)
			mustCmd(g2, "Breeding.RegisterSire", { cowId = "bull1" })
			T.expect((g2:cmd("Market.SellCow", { cowId = "bull1" }))).toBe(false)
			T.expect((g2:cmd("Processing.Send", { cowId = "bull1" }))).toBe(false)
		end)

		T.it("a declined offer cannot be accepted and an accepted one cannot be accepted twice", function()
			local g = populated()
			local ids = Util.sortedKeys(g.state.contracts.offers)
			mustCmd(g, "Contracts.Decline", { offerId = ids[1] })
			T.expect((g:cmd("Contracts.Accept", { offerId = ids[1] }))).toBe(false)
			if ids[2] ~= nil then
				local ok = g:cmd("Contracts.Accept", { offerId = ids[2] })
				if ok then
					T.expect((g:cmd("Contracts.Accept", { offerId = ids[2] }))).toBe(false)
				end
			end
		end)

		T.it("SellAllFinished skips kept and locked cows and pays exactly its reported total", function()
			local g = populated()
			local w = yen(g)
			local res = mustCmd(g, "Market.SellAllFinished", {})
			T.expect(yen(g) - w).toBe(res.total)
			T.expect(Herd.getCow(g.state, "kept1")).never.toBeNil()
			T.expect(Herd.getCow(g.state, "dam1")).never.toBeNil()
			for _, s in res.sales do
				T.expect(s.cowId ~= "kept1" and s.cowId ~= "dam1").toBe(true)
			end
		end)

		T.it("retail never sells meat owed to an accepted contract", function()
			local g = populated()
			local id = firstKey(g.state.contracts.active)
			local line = g.state.contracts.active[id].lines[1]
			local owed = line.kg - line.delivered
			-- leave exactly what the contract still needs of that cut, then put it on the menu and trade for a while
			mutate(g, function(state, _ctx)
				for q = 1, 5 do
					state.inventory.lots[Inventory.key(line.cutId, q)] = nil
				end
				state.inventory.lots[Inventory.key(line.cutId, 5)] = owed
			end)
			mustCmd(g, "Retail.ClearMenu", {})
			mustCmd(g, "Retail.SetItem", { cutId = line.cutId, on = true, quality = 0 })
			local soldBefore = g.state.retail.sold[line.cutId] or 0
			g:advance(60)
			T.expect(g.state.retail.sold[line.cutId] or 0).toBe(soldBefore)
			local res = mustCmd(g, "Contracts.Deliver", { contractId = id, line = 1 })
			T.expect(res.kg).toBeCloseTo(owed, 0.002)
		end)
	end)

	-------------------------------------------------------------------------------- claims
	T.describe("RT money: every reward is claimable once", function()
		T.it("a tutorial quest pays once", function()
			local g = Helpers.newGame({})
			local starterId = firstKey(g.state.herd.offers, function(_k, o)
				return o.starter == true
			end)
			mustCmd(g, "Herd.BuyCalf", { offerId = starterId })
			mustCmd(g, "Quests.Claim", { questId = "tut.first_calf" })
			local w = yen(g)
			local ok, code = g:cmd("Quests.Claim", { questId = "tut.first_calf" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Invalid")
			T.expect(yen(g)).toBe(w)
		end)

		T.it("the login reward pays once per day", function()
			local g = Helpers.newGame({})
			mustCmd(g, "Daily.Claim", {})
			local w = yen(g)
			local ok, code = g:cmd("Daily.Claim", {})
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Cooldown")
			T.expect(yen(g)).toBe(w)
		end)

		T.it("a playtime gift pays once per session", function()
			local g = Helpers.newGame({})
			g:advance(301)
			mustCmd(g, "Daily.ClaimPlaytime", { giftId = "play5" })
			local w = yen(g)
			T.expect((g:cmd("Daily.ClaimPlaytime", { giftId = "play5" }))).toBe(false)
			g:advance(5)
			T.expect((g:cmd("Daily.ClaimPlaytime", { giftId = "play5" }))).toBe(false)
			T.expect(yen(g) - w).toBeLessThanOrEqual(0)
		end)

		T.it("each achievement tier pays once", function()
			local g = Helpers.newGame({})
			setStat(g, "cows.bought", 10)
			mustCmd(g, "Achievements.Claim", { id = "cattle_buyer" })
			local w = yen(g)
			T.expect((g:cmd("Achievements.Claim", { id = "cattle_buyer" }))).toBe(false)
			T.expect(yen(g)).toBe(w)
		end)

		T.it("a collection milestone pays once", function()
			local g = Helpers.newGame({ unlockAll = true })
			g:advance(2)
			mustCmd(g, "Collection.ClaimMilestone", { milestoneId = "discover_5" })
			local w = yen(g)
			local ok, code = g:cmd("Collection.ClaimMilestone", { milestoneId = "discover_5" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Invalid")
			T.expect(yen(g)).toBe(w)
		end)

		T.it("the VIP daily gift pays once per day", function()
			local g = Helpers.newGame({})
			mustCmd(g, "Monetization.GrantPass", { passId = "vip" }, true)
			mustCmd(g, "Monetization.ClaimVipDaily", {})
			local w = yen(g)
			T.expect((g:cmd("Monetization.ClaimVipDaily", {}))).toBe(false)
			T.expect(yen(g)).toBe(w)
		end)

		T.it("a Legacy reset cannot be repeated without earning the threshold again", function()
			local g = Helpers.newGame({ unlockAll = true })
			mutate(g, function(state, ctx)
				Reputation.add(state, 20_000, "setup", ctx)
				Stats.inc(state, "yen.earned", 2e9)
			end)
			mustCmd(g, "Prestige.Reset", { confirm = true })
			g:events()
			local lp = g.state.prestige.points
			T.expect(lp).toBeGreaterThan(0)
			local ok = g:cmd("Prestige.Reset", { confirm = true })
			T.expect(ok).toBe(false)
			T.expect(g.state.prestige.points).toBe(lp)
			expectHealthy(g.state, "after reset")
		end)

		T.it("Legacy perks cannot be bought on credit", function()
			local g = Helpers.newGame({})
			local ok = g:cmd("Prestige.BuyPerk", { perkId = "h_growth" })
			T.expect(ok).toBe(false)
			T.expect(g.state.prestige.points).toBe(0)
			expectHealthy(g.state)
		end)
	end)

	-------------------------------------------------------------------------------- extreme numbers
	T.describe("RT money: extreme numbers and hostile saves", function()
		T.it("at the wallet ceiling sales keep yen finite, whole and capped, and the game still steps", function()
			local g = populated()
			g.state.wallet.yen = YEN_MAX - 7
			mustCmd(g, "Market.SellCow", { cowId = "fin1" })
			mustCmd(g, "Processing.SellAll", {})
			T.expect(yen(g)).toBe(YEN_MAX)
			g:advance(5)
			expectHealthy(g.state, "after step at the ceiling")
			mustCmd(g, "Facilities.Upgrade", { facilityId = "barn" })
			expectHealthy(g.state, "after spending at the ceiling")
		end)

		T.it("reputation at its ceiling stays capped and finite through sales, butchery and contracts", function()
			local g = populated()
			g.state.reputation.points = 1e9
			g.sim:prepare(g.state, g.now)
			g:events()
			mustCmd(g, "Market.SellCow", { cowId = "fin1" })
			mustCmd(g, "Processing.Send", { cowId = "fin2" })
			mustCmd(g, "Contracts.Deliver", { contractId = firstKey(g.state.contracts.active) })
			g:advance(3)
			T.expect(g.state.reputation.points).toBeLessThanOrEqual(1e9)
			expectHealthy(g.state, "at the reputation ceiling")
		end)

		T.it("astronomical lifetime earnings give finite, capped Legacy points and the game still steps", function()
			local g = Helpers.newGame({ unlockAll = true })
			mutate(g, function(state, ctx)
				Reputation.add(state, 20_000, "setup", ctx)
				Stats.inc(state, "yen.earned", 1e300)
			end)
			local ok, preview = g:cmd("Prestige.Preview", nil)
			T.expect(ok).toBe(true)
			T.expect(finite(preview.points)).toBe(true)
			mustCmd(g, "Prestige.Reset", { confirm = true })
			g:advance(3)
			expectHealthy(g.state, "after reset")
			T.expect(g.state.prestige.points).toBeLessThanOrEqual(1e9)
		end)

		T.it("a hostile save with NaN, inf and negatives in every stock loads healthy and keeps stepping", function()
			local g = populated()
			local s = g.state
			s.wallet.yen = -5
			s.wallet.incomeEma = 0 / 0
			s.stats["yen.earned"] = HUGE
			s.runStats["cows.sold"] = -HUGE
			local lotKey = firstKey(s.inventory.lots)
			s.inventory.lots[lotKey] = -10
			local rackId = firstKey(s.inventory.racks)
			s.inventory.racks[rackId].kg = -3
			local lotId = firstKey(s.breeding.straws)
			if lotId then
				s.breeding.straws[lotId].uses = -2
			end
			s.reputation.points = -100
			s.prestige.points = 1e308
			s.prestige.earned = -1
			s.staff.owed = 0 / 0
			s.staff.roles.ranch_hand.count = -3
			s.research.queue[1].paid = -1e9
			local ctId = firstKey(s.contracts.active)
			s.contracts.active[ctId].lines[1].delivered = 1e9
			s.retail.till = -1e9
			s.herd.feedCarry = -1e9
			s.herd.cows.fin1.weight = -50
			s.herd.cows.fin1.price = -1e6
			g.sim:prepare(s, g.now)
			g:events()
			expectHealthy(s, "after prepare")
			g:advance(3)
			expectHealthy(s, "after step")
		end)

		T.it("a negative stock in a save can never be sold for money", function()
			local g = populated()
			g.state.inventory.lots["tongue:4"] = -1000
			g.sim:prepare(g.state, g.now)
			g:events()
			local w = yen(g)
			local ok = g:cmd("Processing.SellCuts", { cutId = "tongue", quality = 4, kg = 1 })
			if ok then
				T.expect(yen(g)).toBeGreaterThanOrEqual(w)
			end
			mustCmd(g, "Processing.SellAll", {})
			expectHealthy(g.state, "after SellAll")
		end)

		T.it("two hours of time skip on a fully running ranch keep every stock finite and non-negative", function()
			local g = populated()
			mustCmd(g, "Staff.Hire", { roleId = "sales_agent" })
			g:fastForward(7200)
			expectHealthy(g.state, "after fastForward")
			g:advance(2)
			expectHealthy(g.state, "after step")
		end)

		T.it("offline catch-up from a hostile lastSeen stays healthy", function()
			local g = populated()
			g.state.meta.lastSeen = -1e308
			g.sim:catchUp(g.state, g.now)
			expectHealthy(g.state, "after catchUp")
			g.state.meta.lastSeen = 0 / 0
			g.sim:catchUp(g.state, g.now)
			expectHealthy(g.state, "after NaN catchUp")
			g:advance(2)
			expectHealthy(g.state, "after step")
		end)

		T.it("wages and feed never push a nearly empty wallet negative or fractional", function()
			local g = populated()
			mustCmd(g, "Staff.Hire", { roleId = "groomer" })
			g.state.wallet.yen = 37
			g:advance(120)
			expectHealthy(g.state, "after two broke minutes")
			T.expect(yen(g)).toBeGreaterThanOrEqual(0)
		end)

		T.it("a billion-yen calf market and every purchase at the ceiling stay whole and finite", function()
			local g = populated()
			g.state.wallet.yen = YEN_MAX
			for _, call in {
				{ "Herd.RerollOffers", {} },
				{ "Breeding.RerollCatalogue", {} },
				{ "Staff.Hire", { roleId = "groomer" } },
				{ "Research.Start", { techId = "com_auction_savvy" } },
			} do
				g:cmd(call[1], call[2])
				expectHealthy(g.state, call[1])
			end
		end)
	end)

	-------------------------------------------------------------------------------- round D attack pass
	-- RTM round D: attacks on the fixes of rounds B and C (the starter rescue that counts parked research,
	-- Wallet.refund taking a refund back off yen.spent, the slow income reference that caps minute rewards).
	T.describe("RT money: round D attacks on the round B/C fixes", function()
		T.it("the free starter calf is not free for a player whose wealth sits in cold storage", function()
			local g = Helpers.newGame({ unlockAll = true, yen = 0 })
			local starterId = firstKey(g.state.herd.offers, function(_k, o)
				return o.starter == true
			end)
			assert(starterId ~= nil, "no starter offer")
			local list = g.state.herd.offers[starterId].price
			-- an empty herd and an empty wallet, but 20 kg of A5 ribeye in storage (one sale away from yen)
			T.expect(addCuts(g, "ribeye", 5, 20)).toBe(20)
			local value = Market.quoteCuts(g.state, "ribeye", 5, 20, plainCtx(g))
			T.expect(value).toBeGreaterThan(list)
			local before = yen(g)
			local okBuy, code = g:cmd("Herd.BuyCalf", { offerId = starterId })
			if not okBuy then
				T.expect(code).toBe("InsufficientFunds")
			end
			local sold = mustCmd(g, "Processing.SellCuts", { cutId = "ribeye", quality = 5 })
			if okBuy and yen(g) > before + sold.yen - list then
				T.fail(string.format("the 'broke' starter calf (list %d) was free for a player holding %d yen of A5 ribeye: bought for 0, then sold the meat for %d (Herd.rescueActive counts only research)", list, value, sold.yen))
			end
		end)

		T.it("parking yen in research cannot complete a spend objective (Big Spender) without spending", function()
			local g = Helpers.newGame({ unlockAll = true, yen = 0 })
			mutate(g, function(state, _ctx)
				state.facilities.levels.research_institute = 8
				Mods.invalidate(state)
			end)
			g.sim:prepare(g.state, g.now)
			g:events()
			local bigSpender = g.sim.config.AchievementDefs.byId.big_spender
			assert(bigSpender ~= nil, "no big_spender achievement")
			local target = bigSpender.tiers[1].target
			g.state.wallet.yen = target * 5
			local w0 = yen(g)
			local spent0 = Stats.get(g.state, "yen.spent")
			local claims0 = Stats.get(g.state, "achievements.claimed")
			-- round F rule: a queued (refundable) research price is parked, not spent, so the attack is staged by
			-- the queued prices themselves, not by yen.spent
			local started: { string } = {}
			local queuedYen = 0
			for _, tech in g.sim.config.ResearchTree.list do
				if queuedYen >= target then
					break
				end
				local before = yen(g)
				if (g:cmd("Research.Start", { techId = tech.id })) then
					table.insert(started, tech.id)
					queuedYen += before - yen(g)
				end
			end
			assert(queuedYen >= target, string.format("could not queue %d yen of research (only %d): the attack was not staged", target, queuedYen))
			-- while the research is only queued, the spend objective is neither complete nor claimable
			local a = g.state.achievements
			local unlocked = if type(a) == "table" and type(a.unlocked) == "table" then a.unlocked.big_spender or 0 else 0
			local spentQueued = Stats.get(g.state, "yen.spent")
			local value = Achievements.value(g.state, bigSpender)
			local w1 = yen(g)
			local ok, code = g:cmd("Achievements.Claim", { id = "big_spender" })
			local reward = yen(g) - w1
			if ok or value >= target or unlocked > 0 then
				T.fail(string.format("queued %d techs (%d yen parked, nothing finished): Big Spender value %d of %d (yen.spent %d -> %d), unlocked tier %d, claim %s (+%d yen); parked research must not count as spending", #started, queuedYen, value, target, spent0, spentQueued, unlocked, if ok then "accepted" else tostring(code), reward))
			end
			T.expect(code).toBe("NotReady")
			for i = #started, 1, -1 do
				if Research.isQueued(g.state, started[i]) then
					g:cmd("Research.Cancel", { techId = started[i] })
				end
			end
			T.expect(#g.state.research.queue).toBe(0)
			-- after the full cancel: no net yen, no achievement reward held, and still nothing to claim
			T.expect(yen(g) <= w0).toBe(true)
			local claimed = if type(a) == "table" and type(a.claimed) == "table" then a.claimed.big_spender or 0 else 0
			T.expect(claimed).toBe(0)
			T.expect(Stats.get(g.state, "achievements.claimed")).toBe(claims0)
			T.expect((g:cmd("Achievements.Claim", { id = "big_spender" }))).toBe(false)
			T.expect(Stats.get(g.state, "yen.spent") <= spent0).toBe(true)
		end)

		T.it("reward minutes claimed a few minutes after one lump sale never pay more than that sale", function()
			local g = Helpers.newGame({ unlockAll = true, yen = 0 })
			mustCmd(g, "Monetization.GrantPass", { passId = "vip" }, true)
			setStat(g, "cows.bought", 10)
			setStat(g, "cows.finished", 10)
			setStat(g, "care.actions", 100)
			addCow(g, { id = "lump", stars = 5, breedIndex = 13, marbling = 95 })
			local before = yen(g)
			mustCmd(g, "Market.SellCow", { cowId = "lump" })
			local x = yen(g) - before
			-- no other income at all; the fast average peaks a few minutes after the sale, when the claim-in-
			-- the-same-second guard of round B no longer applies
			g:advance(480, 1)
			local w = yen(g)
			local minutes = 0
			local d = mustCmd(g, "Daily.Claim", {})
			minutes += d.reward.yenMinutes
			for _, id in { "cattle_buyer", "finishing_school", "gentle_hands" } do
				local a = mustCmd(g, "Achievements.Claim", { id = id })
				minutes += a.reward.yenMinutes
			end
			mustCmd(g, "Monetization.ClaimVipDaily", {})
			minutes += g.sim.config.Products.VIP_DAILY_YEN_MINUTES
			local rewards = yen(g) - w
			local bound = math.max(x, minutes * g.sim.config.Balance.REWARD_MIN_INCOME_PER_MIN)
			if rewards > bound then
				T.fail(string.format("one sale of %d yen, 8 minutes later %.1f reward-minutes (login, 3 achievements, VIP gift) paid %d yen (%.2fx the only income of the last 8 minutes)", x, minutes, rewards, rewards / x))
			end
		end)
	end)

	-------------------------------------------------------------------------------- round H attack pass
	-- RTM round H: the reward window of round G (Rewards.windowBudget / Monetization.rewardBudget: minute-priced
	-- rewards in the 30-minute window never pay more than the organic income earned in it; Monetization.notePaid
	-- records them in state.monetization.income.paid, a ring rotating with income.win).
	T.describe("RT money: round H attacks on the reward window", function()
		local function floorPerMin(g: any): number
			return g.sim.config.Balance.REWARD_MIN_INCOME_PER_MIN
		end

		-- a ranch whose only organic income is one lump sale, `after` online seconds ago; returns the sale total
		local function lumpRanch(after: number): (any, number)
			local g = Helpers.newGame({ unlockAll = true, yen = 0 })
			mustCmd(g, "Monetization.GrantPass", { passId = "vip" }, true)
			setStat(g, "cows.bought", 10)
			setStat(g, "cows.finished", 10)
			setStat(g, "care.actions", 100)
			addCow(g, { id = "lump", stars = 5, breedIndex = 13, marbling = 95 })
			local before = yen(g)
			mustCmd(g, "Market.SellCow", { cowId = "lump" })
			local x = yen(g) - before
			g:advance(after, 1)
			return g, x
		end

		T.it("a hostile reward ledger (income.paid) in a save never re-opens spent reward budget", function()
			local g = lumpRanch(60)
			local cfg = g.sim.config
			local open0 = Monetization.rewardBudget(g.state, cfg)
			T.expect(open0).toBeGreaterThan(0)
			mustCmd(g, "Monetization.ClaimVipDaily", {})
			mustCmd(g, "Daily.Claim", {})
			local spent = Monetization.rewardBudget(g.state, cfg) :: number
			T.expect(spent).toBeLessThan(open0)
			local n = #g.state.monetization.income.paid
			local function ring(v: any, len: number?): { any }
				local t = {}
				for i = 1, len or n do
					t[i] = v
				end
				return t
			end
			local oneNegative = ring(0)
			oneNegative[1] = -1e15
			local variants: { [string]: any } = {
				negatives = ring(-1e15),
				oneNegative = oneNegative,
				nan = ring(0 / 0),
				inf = ring(HUGE),
				negInf = ring(-HUGE),
				short = ring(0, 1),
				long = ring(0, n + 3),
				strings = ring("0"),
				tables = ring({}),
				string = "garbage",
				number = -5,
			}
			local failures = {}
			for _, name in Util.sortedKeys(variants) do
				local h = fork(g)
				h.state.monetization.income.paid = variants[name]
				h.sim:prepare(h.state, h.now)
				h:events()
				local b = Monetization.rewardBudget(h.state, cfg)
				local w = Rewards.windowBudget(h.state, cfg)
				if b == nil or b > spent + 1 or (w ~= nil and w > spent + 1) then
					table.insert(failures, string.format("%s: budget %s / %s (spent ledger left %d)", name, tostring(b), tostring(w), spent))
				end
				expectHealthy(h.state, "paid=" .. name)
			end
			if #failures > 0 then
				T.fail("a hostile income.paid re-opened reward budget: " .. table.concat(failures, "; "))
			end
		end)

		T.it("reward claims straddling the window's bucket turns never pay one sale twice", function()
			local g, x = lumpRanch(1)
			local cfg = g.sim.config
			local P = cfg.Products
			local bucket = P.INCOME_BUCKET_SECONDS
			local span = P.INCOME_WINDOW_BUCKETS * bucket
			local w0 = yen(g)
			local minutes = 0
			local claims = {
				function()
					mustCmd(g, "Monetization.ClaimVipDaily", {})
					minutes += P.VIP_DAILY_YEN_MINUTES
				end,
				function()
					minutes += mustCmd(g, "Daily.Claim", {}).reward.yenMinutes or 0
				end,
				function()
					minutes += mustCmd(g, "Achievements.Claim", { id = "cattle_buyer" }).reward.yenMinutes or 0
				end,
				function()
					minutes += mustCmd(g, "Achievements.Claim", { id = "finishing_school" }).reward.yenMinutes or 0
				end,
				function()
					minutes += mustCmd(g, "Achievements.Claim", { id = "gentle_hands" }).reward.yenMinutes or 0
				end,
			}
			-- just before and just after a bucket turns, and around the moment the sale's bucket leaves the window
			local at = { bucket - 2, bucket + 2, span - 2, span + 2, span + bucket + 2 }
			local t = 1
			for i, when in at do
				g:advance(when - t, 1)
				t = when
				claims[i]()
			end
			local rewards = yen(g) - w0
			local bound = x + minutes * floorPerMin(g)
			if rewards > bound + #at then
				T.fail(string.format("one sale of %d yen; %d claims (%.1f reward-minutes) placed around the window's bucket turns paid %d yen, more than the sale plus the per-minute floor (%d)", x, #at, minutes, rewards, bound))
			end
		end)

		T.it("with no organic income at all, every reward claim pays at most its per-minute floor", function()
			local g = Helpers.newGame({ unlockAll = true, yen = 0 })
			mustCmd(g, "Monetization.GrantPass", { passId = "vip" }, true)
			setStat(g, "cows.bought", 10)
			setStat(g, "cows.finished", 10)
			setStat(g, "care.actions", 100)
			-- a fast income average from the kernel that the window never saw (no sale at all)
			mutate(g, function(state, _ctx)
				state.wallet.incomeEma = 1_000_000
			end)
			g:advance(30, 1)
			local floor = floorPerMin(g)
			local failures = {}
			local function check(label: string, fn: () -> any, minutes: number?)
				local w = yen(g)
				local res = fn()
				local paid = yen(g) - w
				local m = minutes or (res.reward and res.reward.yenMinutes) or 0
				local flatYen = (res.reward and res.reward.yen) or 0
				if paid > flatYen + m * floor + 1 then
					table.insert(failures, string.format("%s paid %d (flat %d + %.1f min x %d)", label, paid, flatYen, m, floor))
				end
			end
			check("VIP gift", function()
				return mustCmd(g, "Monetization.ClaimVipDaily", {})
			end, g.sim.config.Products.VIP_DAILY_YEN_MINUTES)
			check("login", function()
				return mustCmd(g, "Daily.Claim", {})
			end)
			for _, id in { "cattle_buyer", "finishing_school", "gentle_hands" } do
				check(id, function()
					return mustCmd(g, "Achievements.Claim", { id = id })
				end)
			end
			if #failures > 0 then
				T.fail("zero organic income, yet rewards paid above the floor: " .. table.concat(failures, "; "))
			end
		end)

		T.it("a purchased yen pack, a pass and the VIP gift never count as organic income for the reward window", function()
			local g = lumpRanch(60)
			local cfg = g.sim.config
			local organic0 = Monetization.organicEarned(g.state)
			local budget0 = Monetization.rewardBudget(g.state, cfg) :: number
			for i, productId in { "yen_s", "yen_xl" } do
				mustCmd(g, "Monetization.GrantProduct", { productId = productId, purchaseId = "rt-h-" .. i }, true)
			end
			mustCmd(g, "Monetization.GrantPass", { passId = "big_ranch" }, true)
			g:advance(30, 1)
			T.expect(Monetization.organicEarned(g.state)).toBe(organic0)
			T.expect(Monetization.rewardBudget(g.state, cfg) :: number).toBeLessThanOrEqual(budget0)
			local w = yen(g)
			mustCmd(g, "Monetization.ClaimVipDaily", {})
			local gift = yen(g) - w
			g:advance(30, 1)
			T.expect(Monetization.organicEarned(g.state)).toBe(organic0)
			T.expect(Monetization.rewardBudget(g.state, cfg) :: number).toBeLessThanOrEqual(math.max(0, budget0 - gift) + 1)
		end)

		T.it("a Legacy reset clears the reward window and its ledger together: rewards right after it pay the floor", function()
			local g = lumpRanch(60)
			local cfg = g.sim.config
			mutate(g, function(state, ctx)
				Reputation.add(state, 20_000, "setup", ctx)
				Stats.inc(state, "yen.earned", 2e9)
			end)
			T.expect(Monetization.rewardBudget(g.state, cfg) :: number).toBeGreaterThan(0)
			mustCmd(g, "Prestige.Reset", { confirm = true })
			g:events()
			g:advance(1)
			T.expect(Monetization.rewardBudget(g.state, cfg)).toBe(0)
			T.expect(Rewards.minutesYen(g.state, 10, cfg)).toBe(10 * floorPerMin(g))
			local w = yen(g)
			mustCmd(g, "Monetization.ClaimVipDaily", {})
			T.expect(yen(g) - w).toBeLessThanOrEqual(cfg.Products.VIP_DAILY_YEN_MINUTES * floorPerMin(g))
		end)
	end)
end
