--!strict
-- RT4 red team, lens "Saves": hostile, broken, old and newer saves.
--
-- A save can be anything: an old version, half-written, edited by an exploiter or corrupted. Whatever is
-- loaded, sim:prepare must not crash, must repair to a state in which a full step and every command work,
-- and must not turn garbage into wealth. The fuzzer below starts from real saves taken at several stages of a
-- bot-like run (fresh, early, mid, late, after a Legacy reset), mutates them deterministically (seeded with the
-- project's Rng) and, for each mutant, checks:
--   * prepare + offline catch-up do not throw and record no hook error;
--   * one hour of online steps does not throw and records no simulation error;
--   * every number in the state (wallet, stocks, stats, ...) is finite afterwards;
--   * nothing was gained compared with the unmutated save beyond a small tolerance (wallet at load, income
--     during the hour, yen gained by a battery of every client command afterwards);
--   * every client command still runs without an internal error;
--   * a second save and load is stable (prepare is idempotent).
-- Plus: schema version rules, Validate.sanitize on values a remote could deliver, a systematic table of
-- hostile command arguments against loaded saves, and hand-made impossible combinations.
-- The game is driven only through the client command entry point and persisted state.
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Sim = require("../../src/shared/Core/Sim")
local Util = require("../../src/shared/Core/Util")
local Rng = require("../../src/shared/Core/Rng")
local Validate = require("../../src/shared/Core/Validate")
local Migrations = require("../../src/shared/Core/Migrations")
local Stats = require("../../src/shared/Core/Stats")
local Mods = require("../../src/shared/Core/Mods")
local Balance = require("../../src/shared/Config/Balance")
local Reputation = require("../../src/shared/Core/Systems/Reputation")

local HOUR = 3600
local YEN_MAX = Balance.YEN_MAX
local FUZZ_SEED = 4242
local MUTANTS_PER_TEST = 2
-- gain tolerance: mutant may exceed the unmutated save by at most REL * baseline + ABS yen
local GAIN_REL = 0.10
local GAIN_ABS = 5000

local DEBUG = false
local SIM = Sim.new()-- the production configuration: non-strict, hook errors are isolated and recorded

local HUGE = math.huge
local function finite(x: any): boolean
	return type(x) == "number" and x == x and x ~= HUGE and x ~= -HUGE
end

local function keysOf(t: any): { any }
	if type(t) ~= "table" then
		return {}
	end
	local ok, keys = pcall(Util.sortedKeys, t)
	if ok then
		return keys
	end
	local out = {}
	for k in t do
		table.insert(out, k)
	end
	return out
end

local function firstKey(t: any): any
	return keysOf(t)[1]
end

-- copy that tolerates anything (cycles become shared references, metatables dropped)
local function rawCopy(v: any, seen: { [any]: any }?): any
	if type(v) ~= "table" then
		return v
	end
	local s = seen or {}
	if s[v] then
		return s[v]
	end
	local out = {}
	s[v] = out
	for k, x in v do
		out[rawCopy(k, s)] = rawCopy(x, s)
	end
	return out
end

-- first non-finite number anywhere in v (path), or nil
local function firstNonFinite(v: any, path: string, depth: number, seen: { [any]: boolean }): string?
	local t = type(v)
	if t == "number" then
		if not finite(v) then
			return path .. " = " .. tostring(v)
		end
		return nil
	end
	if t ~= "table" or depth > 40 or seen[v] then
		return nil
	end
	seen[v] = true
	for k, x in v do
		if type(k) == "number" and not finite(k) then
			return path .. "/<key " .. tostring(k) .. ">"
		end
		local p = firstNonFinite(x, path .. "/" .. tostring(k), depth + 1, seen)
		if p then
			return p
		end
	end
	return nil
end

local function stat(state: any, key: string): number
	local s = if type(state.stats) == "table" then state.stats[key] else nil
	return if finite(s) then s else 0
end

-- ------------------------------------------------------------------------------------------- the bot

local FACILITY_ORDER = {
	"pens",
	"barn",
	"feed_mill",
	"ranch_house",
	"butchery",
	"cold_storage",
	"sales_office",
	"bunkhouse",
	"genetics_lab",
	"research_institute",
	"farm_shop",
}

local function yenOf(game: any): number
	return game.state.wallet.yen
end

-- One decision round of a reasonably attentive player, then `dt` seconds of play.
local function botTick(game: any, late: boolean)
	local st = game.state
	local d = st.derived or {}
	-- buy the cheapest affordable calf while there is space
	local dh = d.herd or {}
	if (dh.free or 0) > 0 then
		local best, bestPrice = nil, math.huge
		for _, id in keysOf(st.herd.offers) do
			local o = st.herd.offers[id]
			if o.price < bestPrice then
				best, bestPrice = id, o.price
			end
		end
		if best and (bestPrice <= yenOf(game) or (dh.starterFree and st.herd.offers[best].starter)) then
			game:cmd("Herd.BuyCalf", { offerId = best })
		end
	end
	-- care
	if dh.careAllUnlocked then
		game:cmd("Herd.CareAll", {})
	else
		for _, id in keysOf(st.herd.cows) do
			local cow = st.herd.cows[id]
			for _, action in { "brush", "massage", "music" } do
				local ready = cow.care and cow.care[action] or 0
				if ready <= game.now then
					game:cmd("Herd.Care", { cowId = id, actionId = action })
				end
			end
		end
	end
	-- sell / process finished animals
	local finished = {}
	for _, id in keysOf(st.herd.cows) do
		local cow = st.herd.cows[id]
		if cow.stage == "finished" and cow.lock == nil then
			table.insert(finished, id)
		end
	end
	for i, id in finished do
		if late and i % 2 == 0 and st.unlocks["sys.processing"] then
			local ok = game:cmd("Processing.Send", { cowId = id })
			if not ok then
				game:cmd("Market.SellCow", { cowId = id })
			end
		else
			game:cmd("Market.SellCow", { cowId = id })
		end
	end
	-- one upgrade per round
	local df = d.facilities
	if df and df.byId then
		for _, fid in FACILITY_ORDER do
			local e = df.byId[fid]
			if e and e.canUpgrade then
				game:cmd("Facilities.Upgrade", { facilityId = fid })
				break
			end
		end
	end
	-- tutorial and daily claims
	local dq = d.quests
	if dq and dq.tutorial and dq.tutorial.ready then
		game:cmd("Quests.Claim", { questId = dq.tutorial.questId })
	end
	if d.daily and d.daily.canClaim then
		game:cmd("Daily.Claim", {})
	end
	if not late then
		return
	end
	-- late game: staff, research, contracts, butchery stock, retail, aging, breeding
	local ds = d.staff
	if ds and ds.byId then
		for _, rid in keysOf(ds.byId) do
			if ds.byId[rid].canHire then
				game:cmd("Staff.Hire", { roleId = rid })
				break
			end
		end
	end
	local dr = d.research
	if dr and dr.techs and not dr.queueFull then
		for _, tid in keysOf(dr.techs) do
			if dr.techs[tid].canStart then
				game:cmd("Research.Start", { techId = tid })
				break
			end
		end
	end
	local c = st.contracts
	if c then
		local offer = firstKey(c.offers)
		if offer then
			game:cmd("Contracts.Accept", { offerId = offer })
		end
		for _, cid in keysOf(c.active) do
			game:cmd("Contracts.Deliver", { contractId = cid })
		end
	end
	local inv = st.inventory
	if inv and st.unlocks["sys.retail"] and st.retail and next(st.retail.menu) == nil then
		game:cmd("Retail.SetItem", { cutId = "chuck", on = true })
		game:cmd("Retail.SetItem", { cutId = "brisket", on = true })
	end
	if inv and next(inv.racks) == nil then
		for _, key in keysOf(inv.lots) do
			local cutId, q = string.match(key, "^(.-):(%d)$")
			if cutId == "ribeye" or cutId == "sirloin" or cutId == "short_rib" then
				if inv.lots[key] >= 2 then
					game:cmd("Inventory.StartAging", { cutId = cutId, quality = tonumber(q), kg = 1 })
					break
				end
			end
		end
	end
	if inv and stat(st, "playtime") % 120 < 5 then
		game:cmd("Processing.SellAll", {})
	end
	local b = st.breeding
	if b and st.unlocks["sys.breeding"] then
		if next(b.straws) == nil and b.catalogue[1] then
			game:cmd("Breeding.BuyStraw", { offerId = b.catalogue[1].id })
		end
		local lot = firstKey(b.straws)
		if lot then
			for _, id in keysOf(st.herd.cows) do
				local cow = st.herd.cows[id]
				if cow.sex == "F" and cow.stage ~= "calf" and cow.lock == nil and cow.stage ~= "finished" then
					game:cmd("Breeding.Start", { damId = id, lotId = lot })
					break
				end
			end
		end
		local n = firstKey(b.nursery)
		if n then
			game:cmd("Breeding.ClaimCalf", { nurseryId = n })
		end
	end
end

local function botRun(game: any, seconds: number, late: boolean)
	local t = 0
	while t < seconds do
		botTick(game, late)
		game:advance(5, 5)
		t += 5
	end
end

local function persisted(game: any): any
	game.sim:touch(game.state, game.now)
	return Util.deepCopy(game.state)
end

-- ------------------------------------------------------------------------------------------- stage saves

type Stage = { name: string, save: any }
local STAGES: { Stage }? = nil

local function buildStages(): { Stage }
	if STAGES then
		return STAGES
	end
	local list: { Stage } = {}
	-- fresh
	local g0 = Helpers.newGame({ seed = 101, strict = false })
	table.insert(list, { name = "fresh", save = persisted(g0) })
	-- early: 6 minutes of attentive play
	local g1 = Helpers.newGame({ seed = 202, strict = false })
	botRun(g1, 360, false)
	table.insert(list, { name = "early", save = persisted(g1) })
	-- mid: 20 minutes, a little pocket money so the facilities chain moves
	local g2 = Helpers.newGame({ seed = 303, strict = false })
	botRun(g2, 300, false)
	g2:give(200000)
	botRun(g2, 900, false)
	table.insert(list, { name = "mid", save = persisted(g2) })
	-- late: every system open and populated (staff, research, contracts, butchery, cold storage, retail, breeding,
	-- boosts) by a rich player
	local g3 = Helpers.newGame({ seed = 404, strict = false, unlockAll = true, yen = 3e9 })
	g3.sim:mutate(g3.state, g3.now, function(state, ctx)
		Reputation.add(state, 150000, "test", ctx)
		Stats.max(state, "cows.finished", 400)
		Stats.max(state, "cows.sold", 50)
		Mods.invalidate(state)
	end)
	for _ = 1, 3 do
		for _, fid in FACILITY_ORDER do
			g3:cmd("Facilities.Upgrade", { facilityId = fid })
		end
	end
	g3:cmd("Boosts.Grant", { boostId = "growth", seconds = 7200 }, true)
	g3:cmd("Boosts.Grant", { boostId = "sell", seconds = 3600 }, true)
	botRun(g3, 900, true)
	table.insert(list, { name = "late", save = persisted(g3) })
	-- after a Legacy reset of the late ranch
	local g4 = Helpers.newGame({ seed = 404, strict = false })
	g4.state = Util.deepCopy(g3.state)
	g4.sim:prepare(g4.state, g4.now)
	g4:prestige()
	botRun(g4, 120, false)
	table.insert(list, { name = "legacy", save = persisted(g4) })
	STAGES = list
	return list
end

local function stageNamed(name: string): Stage
	for _, s in buildStages() do
		if s.name == name then
			return s
		end
	end
	error("no stage " .. name)
end

-- ------------------------------------------------------------------------------------------- command battery

-- Plausible arguments for every client command, drawn from the current state; hostile saves still have to
-- accept these without an internal error.
local function batteryArgs(st: any): { { any } }
	local herd = if type(st.herd) == "table" then st.herd else {}
	local cows = keysOf(herd.cows)
	local cow1 = cows[1]
	local cowLast = cows[#cows]
	local female, male, finishedCow = nil, nil, nil
	for _, id in cows do
		local cow = herd.cows[id]
		if type(cow) == "table" then
			if cow.sex == "F" and female == nil and cow.stage ~= "calf" then
				female = id
			end
			if cow.sex == "M" and male == nil then
				male = id
			end
			if cow.stage == "finished" and finishedCow == nil then
				finishedCow = id
			end
		end
	end
	local inv = if type(st.inventory) == "table" then st.inventory else {}
	local lotKey = firstKey(inv.lots)
	local cutId, quality = nil, nil
	if type(lotKey) == "string" then
		local c, q = string.match(lotKey, "^(.-):(%d)$")
		cutId, quality = c, tonumber(q)
	end
	local br = if type(st.breeding) == "table" then st.breeding else {}
	local cat = if type(br.catalogue) == "table" and type(br.catalogue[1]) == "table" then br.catalogue[1].id else nil
	local ct = if type(st.contracts) == "table" then st.contracts else {}
	local rs = if type(st.research) == "table" then st.research else {}
	local q1 = if type(rs.queue) == "table" and type(rs.queue[1]) == "table" then rs.queue[1].id else "hus_gentle_handling"
	local tracked = st.derived and st.derived.quests and st.derived.quests.tutorial
	local questId = if type(tracked) == "table" then tracked.questId else "tut.first_calf"
	return {
		{ "Settings.Set", { key = "musicVolume", value = 0.5 } },
		{ "Herd.SetFeed", { feedId = "auto", all = true } },
		{ "Herd.SetFeed", { feedId = "hay", cowId = cow1 } },
		{ "Herd.Care", { cowId = cow1, actionId = "brush" } },
		{ "Herd.CareAll", {} },
		{ "Herd.RerollName", { cowId = cow1 } },
		{ "Herd.SetKeep", { cowId = cowLast, keep = false } },
		{ "Herd.RerollOffers", {} },
		{ "Herd.BuyCalf", { offerId = firstKey(herd.offers) } },
		{ "Market.SetPolicy", { enabled = true, minQuality = 1 } },
		{ "Market.SellCow", { cowId = cow1 } },
		{ "Market.SellAllFinished", {} },
		{ "Processing.SetAuto", { enabled = true, minBms = 0 } },
		{ "Processing.Send", { cowId = finishedCow or cowLast } },
		{ "Inventory.StartAging", { cutId = cutId, quality = quality, kg = 1 } },
		{ "Processing.SellCuts", { cutId = cutId, quality = quality } },
		{ "Processing.SellAged", { rackId = firstKey(inv.racks) } },
		{ "Processing.SellOutput", {} },
		{ "Processing.SellAll", { keepReserved = true } },
		{ "Contracts.Deliver", { contractId = firstKey(ct.active) } },
		{ "Contracts.Accept", { offerId = firstKey(ct.offers) } },
		{ "Contracts.Decline", { offerId = keysOf(ct.offers)[2] } },
		{ "Contracts.Abandon", { contractId = keysOf(ct.active)[2] } },
		{ "Retail.SetItem", { cutId = "chuck", on = true, quality = 0 } },
		{ "Retail.ClearMenu", {} },
		{ "Facilities.Upgrade", { facilityId = "pens" } },
		{ "Staff.Hire", { roleId = "ranch_hand" } },
		{ "Staff.Train", { roleId = "ranch_hand" } },
		{ "Staff.Dismiss", { roleId = "groomer" } },
		{ "Research.Start", { techId = "hus_gentle_handling" } },
		{ "Research.Prioritize", { techId = q1 } },
		{ "Research.Cancel", { techId = q1 } },
		{ "Breeding.BuyStraw", { offerId = cat } },
		{ "Breeding.RerollCatalogue", {} },
		{ "Breeding.Preview", { damId = female, lotId = firstKey(br.straws) } },
		{ "Breeding.Start", { damId = female, lotId = firstKey(br.straws) } },
		{ "Breeding.Cancel", { jobId = firstKey(br.jobs) } },
		{ "Breeding.ClaimCalf", { nurseryId = firstKey(br.nursery) } },
		{ "Breeding.ReleaseCalf", { nurseryId = keysOf(br.nursery)[2] } },
		{ "Breeding.RegisterSire", { cowId = male } },
		{ "Breeding.DiscardStraw", { lotId = keysOf(br.straws)[2] } },
		{ "Collection.ClaimMilestone", { milestoneId = "discover_5" } },
		{ "Quests.Claim", { questId = questId } },
		{ "Quests.Claim", { questId = "daily.1" } },
		{ "Quests.Claim", { questId = "daily.bonus" } },
		{ "Quests.RerollDaily", { slot = 2 } },
		{ "Achievements.Claim", { id = "cattle_buyer" } },
		{ "Achievements.Claim", { id = "going_once" } },
		{ "Daily.Claim", {} },
		{ "Daily.ClaimPlaytime", { giftId = "play5" } },
		{ "Monetization.ClaimVipDaily", {} },
		{ "Prestige.Preview", nil },
		{ "Prestige.BuyPerk", { perkId = "h_growth" } },
		{ "Herd.Release", { cowId = cowLast } },
		{ "Prestige.Reset", { confirm = true } },
	}
end

-- Runs every client command once. Returns (gross yen gained, first internal error or nil).
local function runBattery(st: any, now: number): (number, string?)
	local gained = 0
	for _, pair in batteryArgs(st) do
		local before = st.wallet.yen
		local okCall, ok, code = pcall(SIM.command, SIM, st, pair[1], pair[2], now)
		if not okCall then
			return gained, pair[1] .. " escaped the kernel: " .. tostring(ok)
		end
		if not ok and code == "Internal" then
			local errs = SIM:takeErrors(st)
			return gained, pair[1] .. " Internal: " .. tostring(errs[#errs])
		end
		local after = st.wallet.yen
		if not finite(after) then
			return gained, pair[1] .. " left wallet.yen = " .. tostring(after)
		end
		if after > before then
			gained += after - before
		end
	end
	return gained, nil
end

-- ------------------------------------------------------------------------------------------- exercising a save

type Outcome = {
	fail: string?,
	yenLoad: number,
	earned: number,
	battery: number,
}

local function stripForCompare(st: any): any
	local c = Util.deepCopy(st)
	c.derived = nil
	if type(c.stats) == "table" then
		c.stats.logins = nil
	end
	if type(c.runStats) == "table" then
		c.runStats.logins = nil
	end
	return c
end

-- Loads a persisted save like the server does (prepare, then offline catch-up of 2 minutes), plays one hour
-- online, checks finiteness, runs the command battery and checks that save -> load is stable.
local function exercise(save: any, opts: { skipBattery: boolean? }?): Outcome
	local out: Outcome = { fail = nil, yenLoad = 0, earned = 0, battery = 0 }
	local st = rawCopy(save)
	local lastSeen = if type(st) == "table" and type(st.meta) == "table" and finite(st.meta.lastSeen) then st.meta.lastSeen else Helpers.DEFAULT_NOW
	local T = math.clamp(lastSeen, 1_600_000_000, 1_900_000_000) + 120
	local ok, err = pcall(SIM.prepare, SIM, st, T)
	if not ok then
		out.fail = "prepare threw: " .. tostring(err)
		return out
	end
	local errs = SIM:takeErrors(st)
	if #errs > 0 then
		out.fail = "init/prepare hook error: " .. errs[1]
		return out
	end
	ok, err = pcall(SIM.catchUp, SIM, st, T + 120)
	if not ok then
		out.fail = "catchUp threw: " .. tostring(err)
		return out
	end
	errs = SIM:takeErrors(st)
	if #errs > 0 then
		out.fail = "catchUp hook error: " .. errs[1]
		return out
	end
	SIM:drainEvents(st)
	out.yenLoad = st.wallet.yen
	local earned0 = stat(st, "yen.earned")
	local now = T + 120
	for _ = 1, 6 do
		now += 600
		ok, err = pcall(SIM.step, SIM, st, 600, now)
		if not ok then
			out.fail = "step threw: " .. tostring(err)
			return out
		end
		errs = SIM:takeErrors(st)
		if #errs > 0 then
			out.fail = "simulation error: " .. errs[1]
			return out
		end
		SIM:drainEvents(st)
	end
	out.earned = stat(st, "yen.earned") - earned0
	local bad = firstNonFinite(st, "", 0, {})
	if bad then
		out.fail = "non-finite after an hour: " .. bad
		return out
	end
	if not (st.wallet.yen >= 0 and st.wallet.yen <= YEN_MAX) then
		out.fail = "wallet out of range: " .. tostring(st.wallet.yen)
		return out
	end
	-- save -> load -> save -> load must converge after one load
	local okS, s1 = pcall(Util.deepCopy, st)
	if not okS then
		out.fail = "state not copyable (cycle?) after an hour: " .. tostring(s1)
		return out
	end
	ok, err = pcall(SIM.prepare, SIM, s1, now)
	if not ok then
		out.fail = "reload threw: " .. tostring(err)
		return out
	end
	SIM:takeErrors(s1)
	local s2 = Util.deepCopy(s1)
	SIM:prepare(s2, now)
	SIM:takeErrors(s2)
	local a, b = stripForCompare(s1), stripForCompare(s2)
	if not Util.deepEqual(a, b) then
		out.fail = "second save/load not stable: " .. tostring(TestKit.format and "differs" or "")
		-- find a differing path for the message
		local function diff(x: any, y: any, path: string): string?
			if Util.deepEqual(x, y) then
				return nil
			end
			if type(x) ~= "table" or type(y) ~= "table" then
				return path .. ": " .. tostring(x) .. " -> " .. tostring(y)
			end
			for _, k in keysOf(x) do
				local d = diff(x[k], y[k], path .. "/" .. tostring(k))
				if d then
					return d
				end
			end
			for _, k in keysOf(y) do
				if x[k] == nil then
					return path .. "/" .. tostring(k) .. ": nil -> " .. tostring(y[k])
				end
			end
			return path
		end
		out.fail = "second save/load not stable at " .. tostring(diff(a, b, ""))
		return out
	end
	if not (opts and opts.skipBattery) then
		local gained, berr = runBattery(st, now + 1)
		out.battery = gained
		if berr then
			out.fail = "command battery: " .. berr
			return out
		end
		local bad2 = firstNonFinite(st, "", 0, {})
		if bad2 then
			out.fail = "non-finite after the command battery: " .. bad2
			return out
		end
	end
	return out
end

local BASELINES: { [string]: Outcome } = {}
local function baseline(stage: Stage): Outcome
	local b = BASELINES[stage.name]
	if b == nil then
		b = exercise(stage.save)
		BASELINES[stage.name] = b
	end
	return b
end

-- ------------------------------------------------------------------------------------------- mutation engine

type PathInfo = { path: { any }, kind: string }

local function collectPaths(root: any): { PathInfo }
	local out: { PathInfo } = {}
	local function walk(t: any, path: { any }, depth: number)
		for _, k in keysOf(t) do
			if depth == 0 and k == "derived" then
				continue
			end
			local v = t[k]
			local p = table.clone(path)
			table.insert(p, k)
			table.insert(out, { path = p, kind = type(v) })
			if type(v) == "table" and depth < 9 then
				walk(v, p, depth + 1)
			end
		end
	end
	walk(root, {}, 0)
	return out
end

local function parentOf(root: any, path: { any }): (any, any)
	local t = root
	for i = 1, #path - 1 do
		t = t[path[i]]
		if type(t) ~= "table" then
			return nil, nil
		end
	end
	return t, path[#path]
end

local function pathText(path: { any }): string
	local parts = {}
	for _, k in path do
		table.insert(parts, tostring(k))
	end
	return table.concat(parts, "/")
end

local function deepNest(n: number): any
	local t: any = { leaf = 1 }
	for i = 1, n do
		t = { a = t, n = i }
	end
	return t
end

-- Mutation classes. Each takes (root, rng, paths) and returns a description, or nil when not applicable.
type Mutator = (any, any, { PathInfo }) -> string?

-- Picks a path: first a top-level slice uniformly (so small valuable slices such as wallet, inventory or
-- research are hit as often as the big quest tables), then a path inside it.
local function pickPath(rng: any, paths: { PathInfo }, kinds: { [string]: boolean }?): PathInfo?
	local bySlice: { [any]: { PathInfo } } = {}
	local slices = {}
	for _, p in paths do
		if kinds == nil or kinds[p.kind] then
			local s = p.path[1]
			if bySlice[s] == nil then
				bySlice[s] = {}
				table.insert(slices, s)
			end
			table.insert(bySlice[s], p)
		end
	end
	if #slices == 0 then
		return nil
	end
	table.sort(slices, function(a, b)
		return tostring(a) < tostring(b)
	end)
	local pool = bySlice[slices[rng:int(1, #slices)]]
	return pool[rng:int(1, #pool)]
end

local NUM = { number = true }
local TBL = { table = true }
local STR = { string = true }

local function setNumber(value: (any, any) -> any): Mutator
	return function(root: any, rng: any, paths: { PathInfo }): string?
		-- mostly numbers, sometimes any field (a number where something else belongs)
		local p = if rng:next() < 0.8 then pickPath(rng, paths, NUM) else pickPath(rng, paths, nil)
		if p == nil then
			return nil
		end
		local parent, key = parentOf(root, p.path)
		if parent == nil then
			return nil
		end
		local v = value(parent[key], rng)
		parent[key] = v
		return pathText(p.path) .. " = " .. tostring(v)
	end
end

local MUTATORS: { [string]: Mutator } = {
	delete = function(root, rng, paths)
		local p = pickPath(rng, paths, nil)
		if p == nil then
			return nil
		end
		local parent, key = parentOf(root, p.path)
		if parent == nil then
			return nil
		end
		parent[key] = nil
		return "delete " .. pathText(p.path)
	end,
	nan = setNumber(function()
		return 0 / 0
	end),
	inf = setNumber(function(_, rng)
		return if rng:next() < 0.5 then HUGE else -HUGE
	end),
	negative = setNumber(function(old)
		return if finite(old) then -math.abs(old) - 1 else -1
	end),
	huge = setNumber(function(_, rng)
		return if rng:next() < 0.5 then 1e308 else 2 ^ 53 + 1
	end),
	fraction = setNumber(function(old)
		return if finite(old) then old + 0.37 else 0.37
	end),
	typeswap = function(root, rng, paths)
		local p = pickPath(rng, paths, nil)
		if p == nil then
			return nil
		end
		local parent, key = parentOf(root, p.path)
		if parent == nil then
			return nil
		end
		local old = parent[key]
		local new: any
		if type(old) == "number" then
			new = tostring(old)
		elseif type(old) == "string" then
			new = 7
		elseif type(old) == "boolean" then
			new = if old then "true" else 0
		else
			new = true
		end
		parent[key] = new
		return "typeswap " .. pathText(p.path) .. " -> " .. tostring(new)
	end,
	stringForTable = function(root, rng, paths)
		local p = pickPath(rng, paths, TBL)
		if p == nil then
			return nil
		end
		local parent, key = parentOf(root, p.path)
		if parent == nil then
			return nil
		end
		parent[key] = if rng:next() < 0.5 then "garbage" else string.rep("x", 5000)
		return "string where table " .. pathText(p.path)
	end,
	holes = function(root, rng, paths)
		local p = pickPath(rng, paths, TBL)
		if p == nil then
			return nil
		end
		local parent, key = parentOf(root, p.path)
		if parent == nil then
			return nil
		end
		local old = parent[key]
		local first = old[firstKey(old)]
		local sparse: any = { [1] = rawCopy(first), [3] = rawCopy(first), [9] = "hole" }
		if rng:next() < 0.5 then
			-- keep the entries, add numeric keys with holes (an array decoded from [x,null,y])
			for k, v in sparse do
				old[k] = v
			end
			return "array holes added into " .. pathText(p.path)
		end
		parent[key] = sparse
		return "sparse array replaces " .. pathText(p.path)
	end,
	deep = function(root, rng, paths)
		local p = pickPath(rng, paths, nil)
		if p == nil then
			return nil
		end
		local parent, key = parentOf(root, p.path)
		if parent == nil then
			return nil
		end
		parent[key] = deepNest(60)
		return "deep nesting at " .. pathText(p.path)
	end,
	extraKey = function(root, rng, paths)
		local p = pickPath(rng, paths, TBL)
		if p == nil then
			return nil
		end
		local parent, key = parentOf(root, p.path)
		if parent == nil then
			return nil
		end
		local t = parent[key]
		local values: { any } = { 1e9, "zz", { nested = { 1, 2 } }, true, -5 }
		local k = "zz_unknown_" .. rng:int(1, 999)
		t[k] = values[rng:int(1, #values)]
		return "extra key " .. pathText(p.path) .. "/" .. k
	end,
	ghostId = function(root, rng, paths)
		local p = pickPath(rng, paths, STR)
		if p == nil then
			return nil
		end
		local parent, key = parentOf(root, p.path)
		if parent == nil then
			return nil
		end
		if rng:next() < 0.5 and type(parent[key]) == "string" then
			parent[key] = "ghost_" .. rng:int(1, 999)
			return "ghost value at " .. pathText(p.path)
		end
		-- re-key an entry of the parent dictionary to an id that nothing else knows
		local v = parent[key]
		local gp, gk = parentOf(root, { table.unpack(p.path, 1, math.max(1, #p.path - 1)) })
		if gp ~= nil and type(gp[gk]) == "table" and #p.path >= 2 then
			local owner = gp[gk]
			local newKey = "ghost_" .. rng:int(1, 999)
			owner[newKey] = owner[key]
			owner[key] = nil
			return "re-keyed " .. pathText(p.path) .. " -> " .. newKey .. " (value " .. tostring(v) .. ")"
		end
		parent[key] = "ghost_x"
		return "ghost value at " .. pathText(p.path)
	end,
	duplicate = function(root, rng, paths)
		-- duplicate an entity under a second key (its inner id unchanged)
		local pool = {}
		for _, p in paths do
			if p.kind == "table" then
				local parent, key = parentOf(root, p.path)
				if parent and type(parent[key]) == "table" then
					local t = parent[key]
					local k1 = firstKey(t)
					if k1 ~= nil and type(t[k1]) == "table" then
						table.insert(pool, p)
					end
				end
			end
		end
		if #pool == 0 then
			return nil
		end
		local p = pool[rng:int(1, #pool)]
		local parent, key = parentOf(root, p.path)
		local t = parent[key]
		local ks = keysOf(t)
		local k1 = ks[rng:int(1, #ks)]
		if type(t[k1]) ~= "table" then
			return nil
		end
		local newKey: any = if type(k1) == "number" then #t + 1 else tostring(k1) .. "_dup"
		t[newKey] = rawCopy(t[k1])
		return "duplicated " .. pathText(p.path) .. "/" .. tostring(k1) .. " as " .. tostring(newKey)
	end,
}

local CLASS_ORDER = {
	"delete",
	"nan",
	"inf",
	"negative",
	"huge",
	"fraction",
	"typeswap",
	"stringForTable",
	"holes",
	"deep",
	"extraKey",
	"ghostId",
	"duplicate",
	"mixed",
}

local function mutate(save: any, class: string, rng: any): (any, { string })
	local m = rawCopy(save)
	local descs = {}
	local rounds = if class == "mixed" then 4 else 1
	for _ = 1, rounds do
		local paths = collectPaths(m)
		local cls = class
		if class == "mixed" then
			cls = CLASS_ORDER[rng:int(1, #CLASS_ORDER - 1)]
		end
		local d = MUTATORS[cls](m, rng, paths)
		if d then
			table.insert(descs, d)
		end
	end
	return m, descs
end

-- the wallet a mutant may legitimately hold right after load: never more than the unmutated save, unless the
-- mutation wrote a plain finite number straight into wallet.yen (then that number is the save's balance)
local function allowedYen(mutant: any, base: number): number
	local w = type(mutant) == "table" and mutant.wallet
	local y = if type(w) == "table" then w.yen else nil
	if finite(y) and y > base then
		return math.min(y, YEN_MAX)
	end
	return base
end

local function fuzz(stage: Stage, class: string, count: number): { string }
	local failures = {}
	local base = baseline(stage)
	if base.fail then
		table.insert(failures, "baseline itself failed: " .. base.fail)
		return failures
	end
	local seed = FUZZ_SEED
	for i = 1, #stage.name do
		seed = seed * 31 + string.byte(stage.name, i)
	end
	for i = 1, #class do
		seed = seed * 31 + string.byte(class, i)
	end
	local rng = Rng.new(seed % 2147483000 + 1)
	for n = 1, count do
		local mutant, descs = mutate(stage.save, class, rng)
		local what = table.concat(descs, "; ")
		local okEx, res = pcall(exercise, mutant)
		local tag = string.format("[%s/%s #%d: %s] ", stage.name, class, n, what)
		if not okEx then
			table.insert(failures, tag .. "exercise threw: " .. tostring(res))
			continue
		end
		local r = res :: Outcome
		if r.fail then
			table.insert(failures, tag .. r.fail)
			continue
		end
		local allowYen = allowedYen(mutant, base.yenLoad)
		if r.yenLoad > allowYen + GAIN_ABS then
			table.insert(failures, tag .. string.format("wallet at load %.0f > allowed %.0f", r.yenLoad, allowYen))
		end
		if r.earned > base.earned * (1 + GAIN_REL) + GAIN_ABS then
			table.insert(failures, tag .. string.format("earned %.0f in the hour vs %.0f unmutated", r.earned, base.earned))
		end
		if r.battery > base.battery * (1 + GAIN_REL) + GAIN_ABS then
			table.insert(failures, tag .. string.format("command battery gained %.0f vs %.0f unmutated", r.battery, base.battery))
		end
	end
	return failures
end

local function expectNoFailures(failures: { string })
	if #failures > 0 then
		local shown = {}
		for i = 1, math.min(4, #failures) do
			table.insert(shown, failures[i])
		end
		error(string.format("%d mutant(s) broke an invariant:\n      %s", #failures, table.concat(shown, "\n      ")), 0)
	end
end

-- ------------------------------------------------------------------------------------------- loading helpers

local function load(save: any, now: number?): any
	local st = rawCopy(save)
	SIM:prepare(st, now or (st.meta.lastSeen + 60))
	return st
end

local function hostileCmd(st: any, name: string, args: any, now: number): (boolean, any)
	local ok, code = SIM:command(st, name, args, now)
	if not ok and code == "Internal" then
		local errs = SIM:takeErrors(st)
		error(name .. " Internal: " .. tostring(errs[#errs]), 0)
	end
	return ok, code
end

-- Claims every reward the state allows (tutorial and side quests, dailies, achievements, collection
-- milestones, login and playtime gifts) until nothing more pays. Returns the yen gained.
local function claimAll(st: any, now: number): number
	local cfg = SIM.config
	local gained = 0
	local function try(name: string, args: any): boolean
		local before = st.wallet.yen
		local ok = hostileCmd(st, name, args, now)
		if st.wallet.yen > before then
			gained += st.wallet.yen - before
		end
		return ok
	end
	for _ = 1, 40 do
		local progressed = false
		local dq = st.derived and st.derived.quests
		if dq and type(dq.tutorial) == "table" and dq.tutorial.ready then
			progressed = try("Quests.Claim", { questId = dq.tutorial.questId }) or progressed
		end
		if dq and type(dq.lines) == "table" then
			for _, lid in keysOf(dq.lines) do
				local e = dq.lines[lid]
				if type(e) == "table" and e.ready then
					progressed = try("Quests.Claim", { questId = e.questId }) or progressed
				end
			end
		end
		for _, d in cfg.AchievementDefs.list do
			progressed = try("Achievements.Claim", { id = d.id }) or progressed
		end
		for _, m in cfg.BreedingTuning.list do
			progressed = try("Collection.ClaimMilestone", { milestoneId = m.id }) or progressed
		end
		for i = 1, 3 do
			progressed = try("Quests.Claim", { questId = "daily." .. i }) or progressed
		end
		progressed = try("Quests.Claim", { questId = "daily.bonus" }) or progressed
		progressed = try("Daily.Claim", {}) or progressed
		for _, g in cfg.DailyRewards.playtime do
			progressed = try("Daily.ClaimPlaytime", { giftId = g.id }) or progressed
		end
		if not progressed then
			break
		end
	end
	return gained
end

-- ===========================================================================================================

return function(T: TestKit.T)
	T.describe("RT4 saves: baseline", function()
		T.it("every stage save loads, plays an hour and survives the command battery unmutated", function()
			for _, stage in buildStages() do
				local b = baseline(stage)
				if b.fail then
					error(stage.name .. ": " .. b.fail, 0)
				end
				if DEBUG then
					local s = stage.save
					print(string.format("DBG %s cows=%d yen=%.0f load=%.0f earned=%.0f battery=%.0f fac=%d lots=%d research=%d contracts=%d straws=%d size=%d", stage.name, #keysOf(s.herd.cows), s.wallet.yen, b.yenLoad, b.earned, b.battery, #keysOf(s.facilities.levels), #keysOf(s.inventory and s.inventory.lots), #keysOf(s.research and s.research.done), #keysOf(s.contracts and s.contracts.active), #keysOf(s.breeding and s.breeding.straws), Validate.jsonSize(s)))
				end
			end
			-- the late save really is populated, so the fuzzer reaches every slice
			local late = stageNamed("late").save
			T.expect(next(late.herd.cows) ~= nil).toBe(true)
			T.expect(next(late.facilities.levels) ~= nil).toBe(true)
		end)
	end)

	T.describe("RT4 saves: fuzzer", function()
		for _, stageName in { "fresh", "early", "mid", "late", "legacy" } do
			for _, class in CLASS_ORDER do
				T.it(string.format("%s save, %s mutations: load, hour, battery, reload hold and nothing is gained", stageName, class), function()
					local n = if stageName == "fresh" then math.min(1, MUTANTS_PER_TEST) else MUTANTS_PER_TEST
					expectNoFailures(fuzz(stageNamed(stageName), class, n))
				end)
			end
		end
	end)

	-- ---------------------------------------------------------------------------------------- schema rules
	T.describe("RT4 saves: schema version", function()
		T.it("an unversioned save that has a meta table migrates to CURRENT and keeps its ranch", function()
			local save = rawCopy(stageNamed("mid").save)
			save.v = nil
			local cows = #keysOf(save.herd.cows)
			local st = load(save)
			T.expect(st.v).toBe(Migrations.CURRENT)
			T.expect(#keysOf(st.herd.cows)).toBe(cows)
			T.expect(#SIM:takeErrors(st)).toBe(0)
		end)

		T.it("a v = 0 save migrates and keeps its wallet", function()
			local save = rawCopy(stageNamed("late").save)
			save.v = 0
			local yen = save.wallet.yen
			local st = load(save)
			T.expect(st.v).toBe(Migrations.CURRENT)
			T.expect(st.wallet.yen).toBe(yen)
		end)

		T.it("a save written by a newer build is refused by prepare without being changed", function()
			-- the server saves whatever prepare leaves in the table, so a newer save must come back untouched
			-- (or prepare must throw); DataService only checks its envelope schema, not state.v
			local save = rawCopy(stageNamed("late").save)
			save.v = Migrations.CURRENT + 1
			save.herd.futureField = { kept = true }
			for _, id in keysOf(save.herd.cows) do
				save.herd.cows[id].feedId = "future_feed" -- a feed this build does not know yet
				break
			end
			local original = Util.deepCopy(save)
			local threw = not pcall(SIM.prepare, SIM, save, original.meta.lastSeen + 60)
			if not threw then
				T.expect(save.v).toBe(Migrations.CURRENT + 1)
				local same = Util.deepEqual(save, original)
				if not same then
					local cowId = keysOf(original.herd.cows)[1]
					error(string.format("prepare rewrote a newer save in place (cow %s feedId %s -> %s, logins %s -> %s)", tostring(cowId), tostring(original.herd.cows[cowId].feedId), tostring(save.herd.cows[cowId] and save.herd.cows[cowId].feedId), tostring(original.stats.logins), tostring(save.stats.logins)), 0)
				end
			end
		end)

		T.it("a corrupted version field does not silently wipe an existing ranch", function()
			for _, bad in { "1", 1.5, -1, 0 / 0, true } do
				local save = rawCopy(stageNamed("late").save)
				save.v = bad
				local cows = #keysOf(save.herd.cows)
				local yen = save.wallet.yen
				local okP = pcall(SIM.prepare, SIM, save, save.meta.lastSeen + 60)
				if okP then
					-- either refused (threw) or repaired; replacing a 22-cow, 2-billion-yen ranch with a fresh one is neither
					if #keysOf(save.herd.cows) ~= cows or save.wallet.yen ~= yen then
						error(string.format("v = %s: the ranch was replaced by a fresh state (cows %d -> %d, yen %.0f -> %.0f)", tostring(bad), cows, #keysOf(save.herd.cows), yen, save.wallet.yen), 0)
					end
				end
			end
		end)

		T.it("garbage that is not a ranch (no meta, not a table) yields a playable fresh state", function()
			for _, junk in { "hello", 42, true, {}, { herd = "x" }, { v = 1 } } do
				local st = if type(junk) == "table" then rawCopy(junk) else junk
				local okP, res = pcall(SIM.prepare, SIM, st, Helpers.DEFAULT_NOW)
				T.expect(okP).toBe(true)
				T.expect(type(res)).toBe("table")
				-- a fresh ranch, or (for a bare {v = 1}) an empty wallet with the free starter calf: never a dead end
				T.expect(res.wallet.yen == Balance.START_YEN or (res.wallet.yen == 0 and res.derived.herd.starterFree == true)).toBe(true)
				T.expect(#SIM:takeErrors(res)).toBe(0)
				SIM:step(res, 60, Helpers.DEFAULT_NOW + 60)
				T.expect(#SIM:takeErrors(res)).toBe(0)
			end
		end)

		T.it("a save with lastSeen in the future or garbage clocks loads and steps", function()
			for _, ls in { 1e15, -5, 0 / 0, "yesterday" } do
				local save = rawCopy(stageNamed("mid").save)
				save.meta.lastSeen = ls
				save.meta.createdAt = ls
				local st = rawCopy(save)
				SIM:prepare(st, Helpers.DEFAULT_NOW + 5000)
				SIM:catchUp(st, Helpers.DEFAULT_NOW + 5100)
				SIM:step(st, 60, Helpers.DEFAULT_NOW + 5160)
				T.expect(#SIM:takeErrors(st)).toBe(0)
				T.expect(firstNonFinite(st, "", 0, {})).toBeNil()
			end
		end)
	end)

	-- ---------------------------------------------------------------------------------------- Validate.sanitize
	T.describe("RT4 saves: Validate.sanitize on remote-deliverable values", function()
		T.it("non-finite numbers become 0 and the result passes Validate.check", function()
			local v = { a = 0 / 0, b = HUGE, c = -HUGE, d = { e = { 0 / 0, 1, 2 } }, f = 1e308, g = -1e308 }
			local n = Validate.sanitize(v)
			T.expect(n).toBe(4)
			T.expect(v.a).toBe(0)
			T.expect(v.d.e[1]).toBe(0)
			T.expect(v.f).toBe(1e308)
			T.expect((Validate.check(v))).toBe(true)
		end)

		T.it("cycles and self references are cut without throwing", function()
			local v: any = { a = {} }
			v.a.back = v
			v.self = v
			v.a.loop = v.a
			local ok = pcall(Validate.sanitize, v)
			T.expect(ok).toBe(true)
			T.expect((Validate.check(v))).toBe(true)
			T.expect(pcall(Util.deepCopy, v)).toBe(true)
		end)

		T.it("nesting beyond the depth limit is cut, also 5000 levels deep", function()
			local v = { deep = deepNest(5000) }
			local ok = pcall(Validate.sanitize, v)
			T.expect(ok).toBe(true)
			T.expect((Validate.check(v))).toBe(true)
		end)

		T.it("bad keys (with '/', fractional, non-finite, boolean, table) are dropped", function()
			local v: any = { ["a/b"] = 1, [1.5] = 2, [true] = 3, [{}] = 4, ok = 5 }
			v[0 / 0 == 0 / 0 and 1 or HUGE] = 6
			Validate.sanitize(v)
			T.expect(v.ok).toBe(5)
			T.expect(v["a/b"]).toBeNil()
			T.expect(v[1.5]).toBeNil()
			T.expect(v[true]).toBeNil()
			T.expect(v[HUGE]).toBeNil()
		end)

		T.it("functions, threads and metatables do not survive or run", function()
			local called = false
			local mt = setmetatable({}, {
				__index = function()
					called = true
					error("metamethod ran")
				end,
			})
			local v: any = { f = function() end, co = coroutine.create(function() end), m = mt, keep = "x" }
			local ok = pcall(Validate.sanitize, v)
			T.expect(ok).toBe(true)
			T.expect(v.f).toBeNil()
			T.expect(v.co).toBeNil()
			T.expect(v.keep).toBe("x")
			T.expect(called).toBe(false)
		end)

		T.it("huge strings and wide arrays are tolerated", function()
			local wide = table.create(100000, 1)
			local v = { s = string.rep("x", 1000000), arr = wide }
			T.expect(Validate.sanitize(v)).toBe(0)
			T.expect(Validate.jsonSize(v)).toBeGreaterThan(1000000)
		end)

		T.it("a sanitized hostile save still loads through prepare", function()
			local save: any = rawCopy(stageNamed("early").save)
			save.herd.cows.c_cycle = { id = "c_cycle" }
			save.herd.cows.c_cycle.self = save.herd.cows.c_cycle
			save.wallet.fn = function() end
			save.market.sat = { auction = { load = 0 / 0, t = HUGE } }
			local ok = pcall(SIM.prepare, SIM, save, save.meta.lastSeen + 60)
			T.expect(ok).toBe(true)
			T.expect(#SIM:takeErrors(save)).toBe(0)
			T.expect(pcall(Util.deepCopy, save)).toBe(true)
			SIM:step(save, 600, save.meta.lastSeen + 660)
			T.expect(#SIM:takeErrors(save)).toBe(0)
		end)
	end)

	-- ---------------------------------------------------------------------------------------- hostile args
	T.describe("RT4 saves: every client command on loaded saves with hostile arguments", function()
		local FIELDS = {
			"offerId", "cowId", "feedId", "actionId", "keep", "all", "facilityId", "roleId", "techId", "damId",
			"lotId", "jobId", "nurseryId", "milestoneId", "cutId", "quality", "kg", "rackId", "contractId", "line",
			"questId", "slot", "id", "giftId", "key", "value", "perkId", "confirm", "enabled", "minQuality",
			"holdForEvent", "minBms", "on", "keepReserved", "boostId", "seconds",
		}
		local function filled(v: any): any
			local t = {}
			for _, f in FIELDS do
				t[f] = v
			end
			return t
		end
		local BIG = string.rep("A", 200000)
		local HOSTILE: { any } = {
			nil, true, 42, "str", 0 / 0, HUGE, -HUGE, -1, 0, 0.5, 1e308, BIG, {}, { 1, 2, 3 },
			filled(0 / 0), filled(HUGE), filled(-HUGE), filled(-1), filled(0), filled(0.5), filled(1e308),
			filled(2 ^ 53), filled("ghost"), filled(BIG), filled({}), filled(true), filled("c1"), filled("../x/y"),
		}
		local systems = {}
		for _, sys in SIM.systems do
			if type(sys.commands) == "table" and next(sys.commands) ~= nil then
				table.insert(systems, sys)
			end
		end
		for _, sys in systems do
			T.it(sys.name .. ": no internal error, wallet in range, state finite, failures change nothing", function()
				for _, stageName in { "early", "late" } do
					local st = load(stageNamed(stageName).save)
					local now = st.meta.lastSeen + 1
					for _, cmd in keysOf(sys.commands) do
						local name = sys.name .. "." .. cmd
						for i = 1, #HOSTILE + 1 do
							local args = HOSTILE[i] -- index #HOSTILE + 1 = nil args
							local before = Util.deepCopy(st)
							local okCall, ok, code = pcall(SIM.command, SIM, st, name, args, now)
							if not okCall then
								error(string.format("%s %s arg #%d escaped the kernel: %s", stageName, name, i, tostring(ok)), 0)
							end
							if not ok then
								if code == "Internal" then
									local errs = SIM:takeErrors(st)
									error(string.format("%s %s arg #%d -> Internal: %s", stageName, name, i, tostring(errs[#errs])), 0)
								end
								if not Util.deepEqual(before, st) then
									error(string.format("%s %s arg #%d failed (%s) but changed the state", stageName, name, i, tostring(code)), 0)
								end
							end
							if not finite(st.wallet.yen) or st.wallet.yen < 0 or st.wallet.yen > YEN_MAX then
								error(string.format("%s %s arg #%d wallet %s", stageName, name, i, tostring(st.wallet.yen)), 0)
							end
						end
					end
					local bad = firstNonFinite(st, "", 0, {})
					if bad then
						error(stageName .. ": non-finite value after hostile commands: " .. bad, 0)
					end
					SIM:step(st, 30, now + 30)
					local errs = SIM:takeErrors(st)
					if #errs > 0 then
						error(stageName .. ": step after hostile commands: " .. errs[1], 0)
					end
				end
			end)
		end

		T.it("args with throwing metatables or cycles never escape the kernel and leave the state unchanged", function()
			local st = load(stageNamed("late").save)
			local now = st.meta.lastSeen + 1
			local trap = setmetatable({}, {
				__index = function()
					error("trap")
				end,
			})
			local cyc: any = { cowId = "c1" }
			cyc.self = cyc
			for _, sys in systems do
				for _, cmd in keysOf(sys.commands) do
					for _, args in { trap, cyc } do
						local before = Util.deepCopy(st)
						local okCall, ok = pcall(SIM.command, SIM, st, sys.name .. "." .. cmd, args, now)
						T.expect(okCall).toBe(true)
						if not ok then
							T.expect(Util.deepEqual(before, st)).toBe(true)
						end
					end
				end
			end
			SIM:takeErrors(st)
		end)

		T.it("server-only commands are refused to a client whatever the args", function()
			local st = load(stageNamed("late").save)
			for _, sys in SIM.systems do
				if type(sys.serverCommands) == "table" then
					for _, cmd in keysOf(sys.serverCommands) do
						local ok, code = SIM:command(st, sys.name .. "." .. cmd, { boostId = "growth", seconds = 1e9, productId = "x" }, st.meta.lastSeen + 1)
						T.expect(ok).toBe(false)
						T.expect(code).toBe("Forbidden")
					end
				end
			end
		end)
	end)

	-- ---------------------------------------------------------------------------------------- reward ledgers
	T.describe("RT4 saves: corrupted claim ledgers never pay a reward twice", function()
		local LEDGER: any = nil
		local function ledgerSave(): any
			if LEDGER == nil then
				local st = load(stageNamed("mid").save)
				claimAll(st, st.meta.lastSeen + 1)
				SIM:touch(st, st.meta.lastSeen + 1)
				LEDGER = Util.deepCopy(st)
			end
			return LEDGER
		end
		local function regain(mutator: (any) -> ()): (number, number)
			local base = load(ledgerSave())
			local g0 = claimAll(base, base.meta.lastSeen + 1)
			local m = rawCopy(ledgerSave())
			mutator(m)
			local st = load(m)
			local g1 = claimAll(st, st.meta.lastSeen + 1)
			return g1, g0
		end
		local function expectNoRegain(mutator: (any) -> (), what: string)
			local g1, g0 = regain(mutator)
			if g1 > g0 + 1 then
				error(string.format("%s: rewards worth %.0f yen became claimable again (unmutated save: %.0f)", what, g1, g0), 0)
			end
		end

		T.it("the ledger fixture has claimed tutorial steps, achievements and a login reward", function()
			local s = ledgerSave()
			T.expect(s.quests.lines.tutorial.idx).toBeGreaterThan(3)
			T.expect(next(s.achievements.claimed) ~= nil).toBe(true)
			T.expect(s.daily.login.lastClaimDay).toBeGreaterThanOrEqual(0)
		end)

		T.it("tutorial progress deleted (half-written save)", function()
			expectNoRegain(function(m)
				m.quests.lines.tutorial = nil
			end, "quests.lines.tutorial deleted")
		end)

		T.it("tutorial index corrupted (NaN / string / fraction)", function()
			for _, bad in { 0 / 0, "7", 2.5 } do
				expectNoRegain(function(m)
					m.quests.lines.tutorial.idx = bad
				end, "quests.lines.tutorial.idx = " .. tostring(bad))
			end
		end)

		T.it("achievement claim counts corrupted", function()
			for _, bad in { 0 / 0, "1", -1, 0.5 } do
				expectNoRegain(function(m)
					for _, id in keysOf(m.achievements.claimed) do
						m.achievements.claimed[id] = bad
					end
				end, "achievements.claimed[*] = " .. tostring(bad))
			end
			expectNoRegain(function(m)
				m.achievements.claimed = "garbage"
			end, "achievements.claimed = string")
		end)

		T.it("login calendar corrupted", function()
			for _, bad in { 0 / 0, "x", -1 } do
				expectNoRegain(function(m)
					m.daily.login.lastClaimDay = bad
				end, "daily.login.lastClaimDay = " .. tostring(bad))
			end
		end)

		T.it("playtime gift ledger corrupted", function()
			expectNoRegain(function(m)
				m.daily.playtime.claimed = "garbage"
			end, "daily.playtime.claimed = string")
		end)

		T.it("daily quest slots corrupted", function()
			expectNoRegain(function(m)
				for _, k in keysOf(m.quests.daily.slots) do
					m.quests.daily.slots[k].claimed = "yes"
					m.quests.daily.slots[k].target = 0
				end
				m.quests.daily.bonusClaimed = 1
			end, "quests.daily.slots claimed/target garbage")
		end)

		T.it("collection milestone ledger corrupted", function()
			expectNoRegain(function(m)
				for _, id in keysOf(m.collection.claimed) do
					m.collection.claimed[id] = 1
				end
			end, "collection.claimed[*] = 1")
		end)
	end)

	-- ---------------------------------------------------------------------------------------- garbage -> wealth
	T.describe("RT4 saves: out-of-range values are not turned into wealth", function()
		T.it("an absurd income average (incomeEma 1e12 on a small ranch) is bounded by lifetime earnings at load", function()
			local save = rawCopy(stageNamed("early").save)
			save.wallet.incomeEma = 1e12
			-- the player comes back the next day, so the login reward (minutes of income) is claimable
			local nextDay = save.meta.lastSeen + 86400
			local st = load(save, nextDay)
			local life = stat(st, "yen.earned")
			if st.wallet.incomeEma > life + 1 then
				local before = st.wallet.yen
				local ok = SIM:command(st, "Daily.Claim", {}, nextDay)
				error(string.format("incomeEma %.0f kept although lifetime earnings are %.0f; Daily.Claim ok=%s paid %.0f yen", st.wallet.incomeEma, life, tostring(ok), st.wallet.yen - before), 0)
			end
		end)

		T.it("cold storage never holds more than its capacity after load (lot of 1e9 kg)", function()
			local save = rawCopy(stageNamed("late").save)
			save.inventory.lots["chuck:3"] = 1e9
			local st = load(save)
			local Inventory = SIM:getSystem("Inventory") :: any
			local total, cap = Inventory.totalKg(st), Inventory.capacityKg(st)
			if total > cap + 1 then
				local before = st.wallet.yen
				SIM:command(st, "Processing.SellCuts", { cutId = "chuck", quality = 3 }, st.meta.lastSeen + 1)
				error(string.format("inventory %.0f kg > capacity %.0f kg after load; selling the lot paid %.0f yen", total, cap, st.wallet.yen - before), 0)
			end
		end)

		T.it("butchery output waiting for storage is bounded after load (output of 1e9 kg)", function()
			local save = rawCopy(stageNamed("late").save)
			save.processing.output["ribeye:4"] = 1e9
			local st = load(save)
			local Processing = SIM:getSystem("Processing") :: any
			local kg = Processing.outputKg(st)
			if kg > 3000 then
				local before = st.wallet.yen
				SIM:command(st, "Processing.SellOutput", {}, st.meta.lastSeen + 1)
				error(string.format("output %.0f kg kept after load (queue refuses at 2,000 kg); SellOutput paid %.0f yen", kg, st.wallet.yen - before), 0)
			end
		end)

		T.it("a butchery job with absurd yields does not mint meat (yields of 1e9 kg)", function()
			local save = rawCopy(stageNamed("late").save)
			local Inventory = require("../../src/shared/Core/Systems/Inventory")
			local jobId = firstKey(save.processing.jobs)
			if jobId == nil then
				-- forge one from a finished cow of the save so the test is independent of timing
				jobId = "pj_rt4"
				save.processing.jobs[jobId] = { id = jobId, seq = 999, cow = { id = "cx", name = "X", breedId = "mizuho_black", stars = 1, sex = "F", gen = 0 }, label = "B3", quality = 3, bms = 4, carcassKg = 250, work = 60, progress = 0, started = true, yields = {}, kg = 250, auto = false }
			end
			save.processing.jobs[jobId].yields = { chuck = 1e9 }
			local st = load(save)
			local yen0 = st.wallet.yen
			SIM:step(st, 600, st.meta.lastSeen + 600)
			local stockKg = Inventory.totalKg(st) + (SIM:getSystem("Processing") :: any).outputKg(st)
			SIM:command(st, "Processing.SellOutput", {}, st.meta.lastSeen + 1)
			SIM:command(st, "Processing.SellAll", { keepReserved = false }, st.meta.lastSeen + 1)
			if stockKg > 20000 then
				error(string.format("a job with yields 1e9 kg produced %.0f kg of stock; selling paid %.0f yen", stockKg, st.wallet.yen - yen0), 0)
			end
		end)

		T.it("a contract with a corrupted base payout (1e12) does not pay it", function()
			local save = rawCopy(stageNamed("late").save)
			local cid = firstKey(save.contracts.active) or firstKey(save.contracts.offers)
			T.expect(cid ~= nil).toBe(true)
			local c = save.contracts.active[cid] or save.contracts.offers[cid]
			save.contracts.offers[cid] = nil
			c.yen = 1e12
			c.lines = { { cutId = "chuck", minQuality = 1, kg = 1, delivered = 0 } }
			c.remaining = 600
			save.contracts.active[cid] = c
			save.inventory.lots["chuck:3"] = 5
			local st = load(save)
			local before = st.wallet.yen
			SIM:command(st, "Contracts.Deliver", { contractId = cid }, st.meta.lastSeen + 1)
			local paid = st.wallet.yen - before
			-- one kilogram of chuck is worth a few hundred yen wholesale; contracts pay ~x1.6-2.5 plus streak
			if paid > 1e6 then
				error(string.format("delivering 1 kg of chuck paid %.0f yen (stored contract.yen = 1e12 trusted)", paid), 0)
			end
		end)

		T.it("a queued research item with a corrupted 'paid' (1e12) does not refund more than its cost", function()
			local save = rawCopy(stageNamed("late").save)
			local ResearchTree = SIM.config.ResearchTree
			local item = save.research.queue[1]
			if item == nil then
				for _, tech in ResearchTree.list do
					if not save.research.done[tech.id] then
						item = { id = tech.id, progress = 0, paid = 0 }
						save.research.queue = { item }
						break
					end
				end
			end
			item.progress = 0
			local cost = ResearchTree.byId[item.id].cost
			-- RTM round D: Research.Cancel also cancels (and refunds) every queued tech that depends on this one,
			-- so the bound is a control: the same save with this item honestly paid in full (paid = cost, the
			-- only amount Start ever charges). A forged 'paid' may never refund more than that.
			local function cancelRefund(paid: number): (number, any, any)
				item.paid = paid
				local st = load(save)
				local before = st.wallet.yen
				local ok, res = SIM:command(st, "Research.Cancel", { techId = item.id }, st.meta.lastSeen + 1)
				return st.wallet.yen - before, ok, res
			end
			local honest, okH = cancelRefund(cost)
			T.expect(okH).toBe(true)
			local refund, ok, res = cancelRefund(1e12)
			if refund > honest then
				local n = if ok and type(res) == "table" and type(res.cancelled) == "table" then #res.cancelled else 0
				error(string.format("Research.Cancel ok=%s refunded %.0f yen for %s (cost %.0f, %d item(s) cancelled); the same queue honestly paid refunds %.0f", tostring(ok), refund, item.id, cost, n, honest), 0)
			end
		end)

		T.it("a calf offer with garbage genes does not sell a better animal than it showed", function()
			local save = rawCopy(stageNamed("early").save)
			local offerId, offer = nil, nil
			for _, id in keysOf(save.herd.offers) do
				local o = save.herd.offers[id]
				if not o.starter then
					offerId, offer = id, o
					break
				end
			end
			T.expect(offerId ~= nil).toBe(true)
			local shownStars = offer.stars
			for _, trait in { "marbling", "growth", "frame", "temperament", "vitality" } do
				offer.genes[trait] = 1e308
			end
			-- room and money to buy it
			save.herd.cows = {}
			save.wallet.yen = 1e7
			local st = load(save)
			if st.herd.offers[offerId] then
				local ok, res = SIM:command(st, "Herd.BuyCalf", { offerId = offerId }, st.meta.lastSeen + 1)
				if ok then
					local cow = st.herd.cows[res.cowId]
					if cow.stars > shownStars then
						error(string.format("offer showed %d stars at %.0f yen; garbage genes bought a %d-star calf (marbling %d)", shownStars, res.price, cow.stars, cow.genes.marbling), 0)
					end
				end
			end
		end)

		T.it("a calf offer with a corrupted (negative) price is not free", function()
			local save = rawCopy(stageNamed("early").save)
			local offerId = nil
			for _, id in keysOf(save.herd.offers) do
				if not save.herd.offers[id].starter then
					offerId = id
					break
				end
			end
			save.herd.offers[offerId].price = -1e6
			save.herd.cows = {}
			save.wallet.yen = 5000
			local st = load(save)
			if st.herd.offers[offerId] then
				local before = st.wallet.yen
				local ok, res = SIM:command(st, "Herd.BuyCalf", { offerId = offerId }, st.meta.lastSeen + 1)
				T.expect(st.wallet.yen <= before).toBe(true)
				if ok and res.price < 1 then
					error(string.format("a regular calf was bought for %s yen (saved price -1e6 kept by Herd.init)", tostring(res.price)), 0)
				end
			end
		end)

		T.it("a duplicated cow record (same inner id under a second key) does not become a second animal", function()
			local save = rawCopy(stageNamed("mid").save)
			local id = keysOf(save.herd.cows)[1]
			local n = #keysOf(save.herd.cows)
			save.herd.cows[id .. "_dup"] = rawCopy(save.herd.cows[id])
			local st = load(save)
			if #keysOf(st.herd.cows) > n then
				error(string.format("cow %s duplicated under %s_dup is now a separate animal (%d cows, was %d)", id, id, #keysOf(st.herd.cows), n), 0)
			end
		end)

		T.it("boosts, reputation, staff, facilities, straws and pending skips are clamped to their caps", function()
			local save = rawCopy(stageNamed("late").save)
			save.boosts.active.growth = { remaining = 1e12, total = 1e12 }
			save.reputation.points = 1e300
			for _, id in keysOf(save.staff.roles) do
				save.staff.roles[id].count = 1e6
				save.staff.roles[id].level = 99
			end
			for _, id in keysOf(save.facilities.levels) do
				save.facilities.levels[id] = 1e9
			end
			save.breeding.straws.straw_rt4 = { id = "straw_rt4", breedId = "mizuho_black", name = "S", genes = { marbling = 50, growth = 50, frame = 50, temperament = 50, vitality = 50 }, stars = 2, uses = 1e9, gen = 0, source = "catalogue", acquiredAt = 0 }
			save.monetization.pendingSkip = 1e12
			local st = load(save)
			local BoostDefs = SIM.config.BoostDefs
			T.expect(st.boosts.active.growth.remaining).toBeLessThanOrEqual(BoostDefs.byId.growth.maxSeconds or 28800)
			T.expect(st.reputation.points).toBeLessThanOrEqual(1e9)
			for _, id in keysOf(st.staff.roles) do
				T.expect(st.staff.roles[id].count).toBeLessThanOrEqual(SIM.config.StaffRoles.byId[id].maxCount)
				T.expect(st.staff.roles[id].level).toBeLessThanOrEqual(5)
			end
			for _, id in keysOf(st.facilities.levels) do
				T.expect(st.facilities.levels[id]).toBeLessThanOrEqual(SIM.config.Facilities.byId[id].maxLevel)
			end
			local lot = st.breeding.straws.straw_rt4
			if lot then
				T.expect(lot.uses).toBeLessThanOrEqual(SIM.config.BreedingTuning.STRAW_MAX_USES)
			end
			T.expect(st.monetization.pendingSkip).toBeLessThanOrEqual(SIM.config.Products.PENDING_SKIP_CAP)
			SIM:step(st, 600, st.meta.lastSeen + 600)
			T.expect(#SIM:takeErrors(st)).toBe(0)
		end)
	end)

	-- ---------------------------------------------------------------------------------------- impossible combos
	T.describe("RT4 saves: impossible combinations", function()
		T.it("more cows than pen capacity: loads, steps, refuses new calves, lets the player release", function()
			local save = rawCopy(stageNamed("early").save)
			local id = keysOf(save.herd.cows)[1]
			for i = 1, 30 do
				local c = rawCopy(save.herd.cows[id])
				c.id = "c9" .. i
				save.herd.cows["c9" .. i] = c
			end
			local r = exercise(save, { skipBattery = true })
			T.expect(r.fail).toBeNil()
			local st = load(save)
			local ok, code = SIM:command(st, "Herd.BuyCalf", { offerId = firstKey(st.herd.offers) }, st.meta.lastSeen + 1)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Full")
			T.expect((SIM:command(st, "Herd.Release", { cowId = "c91" }, st.meta.lastSeen + 1))).toBe(true)
		end)

		T.it("a finished research still in the queue is dropped and refunds nothing", function()
			local save = rawCopy(stageNamed("late").save)
			local doneId = firstKey(save.research.done)
			T.expect(doneId ~= nil).toBe(true)
			save.research.queue = { { id = doneId, progress = 0, paid = 120000 }, { id = doneId, progress = 5, paid = 1 } }
			local st = load(save)
			for _, item in st.research.queue do
				T.expect(item.id).never.toBe(doneId)
			end
			local before = st.wallet.yen
			local ok = SIM:command(st, "Research.Cancel", { techId = doneId }, st.meta.lastSeen + 1)
			T.expect(ok).toBe(false)
			T.expect(st.wallet.yen).toBe(before)
		end)

		T.it("a 'pregnant' cow without a breeding job is unlocked; a job whose dam is gone does not crash", function()
			local save = rawCopy(stageNamed("late").save)
			local id = keysOf(save.herd.cows)[1]
			save.herd.cows[id].lock = "pregnant"
			save.breeding.jobs.breed_rt4 = { id = "breed_rt4", damId = "c_missing", damName = "Ghost", damBreedId = "mizuho_black", damGenes = { marbling = 50, growth = 50, frame = 50, temperament = 50, vitality = 50 }, damGen = 0, sire = { lotId = "x", breedId = "mizuho_black", name = "S", genes = { marbling = 50, growth = 50, frame = 50, temperament = 50, vitality = 50 }, stars = 2, gen = 0, source = "catalogue" }, breedId = "mizuho_black", progress = 0.99, seconds = 150, mutationChance = 0.03, bonus = 0, startedAt = 0 }
			local r = exercise(save, { skipBattery = true })
			T.expect(r.fail).toBeNil()
			local st = load(save)
			T.expect(st.herd.cows[id].lock).toBeNil()
		end)

		T.it("a cow with an unknown lock is not stuck forever (can be sold or released)", function()
			local save = rawCopy(stageNamed("early").save)
			local id = keysOf(save.herd.cows)[1]
			save.herd.cows[id].lock = "zz_unknown_lock"
			local st = load(save)
			SIM:step(st, 60, st.meta.lastSeen + 60)
			local okRel, code = SIM:command(st, "Herd.Release", { cowId = id }, st.meta.lastSeen + 1)
			if not okRel then
				error(string.format("cow %s with lock 'zz_unknown_lock' kept the lock through load; Release -> %s, it occupies a pen forever", id, tostring(code)), 0)
			end
		end)

		T.it("a nursery over its cap and a straw bank over its hard cap load and work", function()
			local save = rawCopy(stageNamed("late").save)
			local genes = { marbling = 40, growth = 40, frame = 40, temperament = 40, vitality = 40 }
			for i = 1, 12 do
				save.breeding.nursery["nursery_rt" .. i] = { id = "nursery_rt" .. i, breedId = "mizuho_black", genes = rawCopy(genes), sex = "F", gen = 1, stars = 2, sireName = "S", damName = "D", bornAt = 0 }
			end
			for i = 1, 40 do
				save.breeding.straws["straw_rt" .. i] = { id = "straw_rt" .. i, breedId = "mizuho_black", name = "S", genes = rawCopy(genes), stars = 2, uses = 2, gen = 0, source = "reward", acquiredAt = 0 }
			end
			local r = exercise(save)
			T.expect(r.fail).toBeNil()
		end)

		T.it("the same contract id both on the board and accepted does not crash or duplicate it", function()
			local save = rawCopy(stageNamed("late").save)
			local cid = firstKey(save.contracts.active) or firstKey(save.contracts.offers)
			local c = save.contracts.active[cid] or save.contracts.offers[cid]
			save.contracts.active[cid] = rawCopy(c)
			save.contracts.offers[cid] = rawCopy(c)
			local st = load(save)
			SIM:command(st, "Contracts.Accept", { offerId = cid }, st.meta.lastSeen + 1)
			SIM:step(st, 600, st.meta.lastSeen + 600)
			T.expect(#SIM:takeErrors(st)).toBe(0)
			local inBoth = st.contracts.offers[cid] ~= nil and st.contracts.active[cid] ~= nil
			T.expect(inBoth).toBe(false)
		end)

		T.it("every slice missing at once (half-written save) loads to a playable ranch", function()
			local save = rawCopy(stageNamed("late").save)
			local keep = { v = true, meta = true, wallet = true }
			for _, k in keysOf(save) do
				if not keep[k] then
					save[k] = nil
				end
			end
			local r = exercise(save)
			T.expect(r.fail).toBeNil()
		end)

		T.it("every slice replaced by a string loads to a playable ranch", function()
			local save = rawCopy(stageNamed("late").save)
			for _, k in keysOf(save) do
				if k ~= "v" then
					save[k] = "corrupt"
				end
			end
			local r = exercise(save)
			T.expect(r.fail).toBeNil()
		end)

		T.it("the same mutated save loads to the same state (determinism of repair)", function()
			local m = mutate(stageNamed("late").save, "mixed", Rng.new(77))
			local a, b = load(m, 1_700_100_000), load(m, 1_700_100_000)
			SIM:step(a, 300, 1_700_100_300)
			SIM:step(b, 300, 1_700_100_300)
			T.expect(Util.deepEqual(stripForCompare(a), stripForCompare(b))).toBe(true)
		end)
	end)
end
