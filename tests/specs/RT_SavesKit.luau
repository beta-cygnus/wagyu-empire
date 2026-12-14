--!strict
-- RT4 red team, lens "Saves": shared kit of RT_Saves.spec.luau and the RT_SavesFuzz<Stage>.spec.luau files
-- (split by RTM in round D so a team can run the part it needs; every file used to rebuild the same stage
-- saves). Not a spec: tests/run.luau only discovers *.spec.luau. Stage saves and baselines are built lazily
-- per stage and cached in this module, so files run together in one process share them.
--
-- RT4 red team, lens "Saves": hostile, broken, old and newer saves.
--
-- A save can be anything: an old version, half-written, edited by an exploiter or corrupted. Whatever is
-- loaded, sim:prepare must not crash, must repair to a state in which a full step and every command work,
-- and must not turn garbage into wealth. The fuzzer below starts from real saves taken at several stages of a
-- bot-like run (fresh, early, mid, late, after a Legacy reset), mutates them deterministically (seeded with the
-- project's Rng) and, for each mutant, checks:
--   * prepare + offline catch-up do not throw and record no hook error;
--   * PLAY_SECONDS (half an hour; it was one hour before round D) of online steps does not throw and records no
--     simulation error;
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
-- Online play after each load. RTM round D: half an hour instead of one hour (the hour was 94 % of the file's
-- run time). 1,800 s still covers every periodic timer of the config at least once: calf offers 180 s,
-- contracts 75 s, sire catalogue 900 s, research tiers up to 1,500 s, full dry-aging 1,200 s, gestation up to
-- 540 s, income spreading 900 s, session gap 1,800 s. Baselines play the same span, so the gain checks compare
-- like with like.
local PLAY_SECONDS = 1800
local PLAY_STEP = 600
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
local STAGES: { [string]: Stage } = {}
local LATE_STATE: any = nil -- the late ranch's live state, the legacy stage resets a copy of it

local STAGE_ORDER = { "fresh", "early", "mid", "late", "legacy" }

-- Builds one stage save (the same bot runs and seeds as before round D; each stage is independent except
-- legacy, which starts from the late ranch).
local function buildStage(name: string): Stage
	local cached = STAGES[name]
	if cached then
		return cached
	end
	local stage: Stage
	if name == "fresh" then
		local g0 = Helpers.newGame({ seed = 101, strict = false })
		stage = { name = "fresh", save = persisted(g0) }
	elseif name == "early" then
		-- early: 6 minutes of attentive play
		local g1 = Helpers.newGame({ seed = 202, strict = false })
		botRun(g1, 360, false)
		stage = { name = "early", save = persisted(g1) }
	elseif name == "mid" then
		-- mid: 20 minutes, a little pocket money so the facilities chain moves
		local g2 = Helpers.newGame({ seed = 303, strict = false })
		botRun(g2, 300, false)
		g2:give(200000)
		botRun(g2, 900, false)
		stage = { name = "mid", save = persisted(g2) }
	elseif name == "late" then
		-- late: every system open and populated (staff, research, contracts, butchery, cold storage, retail,
		-- breeding, boosts) by a rich player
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
		stage = { name = "late", save = persisted(g3) }
		LATE_STATE = g3.state
	elseif name == "legacy" then
		-- after a Legacy reset of the late ranch
		buildStage("late")
		local g4 = Helpers.newGame({ seed = 404, strict = false })
		g4.state = Util.deepCopy(LATE_STATE)
		g4.sim:prepare(g4.state, g4.now)
		g4:prestige()
		botRun(g4, 120, false)
		stage = { name = "legacy", save = persisted(g4) }
	else
		error("no stage " .. tostring(name))
	end
	STAGES[name] = stage
	return stage
end

local function buildStages(): { Stage }
	local list: { Stage } = {}
	for _, name in STAGE_ORDER do
		table.insert(list, buildStage(name))
	end
	return list
end

local function stageNamed(name: string): Stage
	return buildStage(name)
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

-- Loads a persisted save like the server does (prepare, then offline catch-up of 2 minutes), plays PLAY_SECONDS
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
	for _ = 1, PLAY_SECONDS // PLAY_STEP do
		now += PLAY_STEP
		ok, err = pcall(SIM.step, SIM, st, PLAY_STEP, now)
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
		out.fail = "non-finite after the online play: " .. bad
		return out
	end
	if not (st.wallet.yen >= 0 and st.wallet.yen <= YEN_MAX) then
		out.fail = "wallet out of range: " .. tostring(st.wallet.yen)
		return out
	end
	-- save -> load -> save -> load must converge after one load
	local okS, s1 = pcall(Util.deepCopy, st)
	if not okS then
		out.fail = "state not copyable (cycle?) after the online play: " .. tostring(s1)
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
			table.insert(failures, tag .. string.format("earned %.0f in %d s of play vs %.0f unmutated", r.earned, PLAY_SECONDS, base.earned))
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
		-- RTM round H: an attacker claims the current step of every line whatever `ready` says. Since round G a
		-- staged claim shows ready = false (held) and a lesson step (ack) is claimable before it shows ready; both
		-- are accepted by the server, so skipping them left part of every ledger untested.
		local dq = st.derived and st.derived.quests
		if dq and type(dq.tutorial) == "table" and dq.tutorial.questId ~= nil then
			progressed = try("Quests.Claim", { questId = dq.tutorial.questId }) or progressed
		end
		if dq and type(dq.lines) == "table" then
			for _, lid in keysOf(dq.lines) do
				local e = dq.lines[lid]
				if type(e) == "table" and e.questId ~= nil then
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
		-- RTM round H: DailyRewards.playtime is { list, byId }; iterating the table itself sent giftId = nil
		-- (BadArgs), so no playtime gift was ever claimed and the playtime ledger test attacked an empty ledger.
		local gifts = cfg.DailyRewards.playtime
		for _, g in (if type(gifts) == "table" and type(gifts.list) == "table" then gifts.list else gifts) do
			progressed = try("Daily.ClaimPlaytime", { giftId = g.id }) or progressed
		end
		if not progressed then
			break
		end
	end
	return gained
end


-- One test per mutation class for one stage save (the fuzzer of RT_Saves before round D, split per stage).
local function fuzzSpec(T: any, stageName: string)
	T.describe("RT4 saves: fuzzer", function()
		for _, class in CLASS_ORDER do
			T.it(string.format("%s save, %s mutations: load, play, battery, reload hold and nothing is gained", stageName, class), function()
				local n = if stageName == "fresh" then math.min(1, MUTANTS_PER_TEST) else MUTANTS_PER_TEST
				expectNoFailures(fuzz(stageNamed(stageName), class, n))
			end)
		end
	end)
end

return {
	TestKit = TestKit,
	Helpers = Helpers,
	Sim = Sim,
	Util = Util,
	Rng = Rng,
	Validate = Validate,
	Migrations = Migrations,
	Stats = Stats,
	Mods = Mods,
	Balance = Balance,
	Reputation = Reputation,
	HOUR = HOUR,
	PLAY_SECONDS = PLAY_SECONDS,
	YEN_MAX = YEN_MAX,
	FUZZ_SEED = FUZZ_SEED,
	MUTANTS_PER_TEST = MUTANTS_PER_TEST,
	GAIN_REL = GAIN_REL,
	GAIN_ABS = GAIN_ABS,
	DEBUG = DEBUG,
	SIM = SIM,
	HUGE = HUGE,
	finite = finite,
	keysOf = keysOf,
	firstKey = firstKey,
	rawCopy = rawCopy,
	firstNonFinite = firstNonFinite,
	stat = stat,
	botTick = botTick,
	botRun = botRun,
	persisted = persisted,
	STAGE_ORDER = STAGE_ORDER,
	buildStage = buildStage,
	buildStages = buildStages,
	stageNamed = stageNamed,
	batteryArgs = batteryArgs,
	runBattery = runBattery,
	stripForCompare = stripForCompare,
	exercise = exercise,
	baseline = baseline,
	collectPaths = collectPaths,
	deepNest = deepNest,
	MUTATORS = MUTATORS,
	CLASS_ORDER = CLASS_ORDER,
	mutate = mutate,
	allowedYen = allowedYen,
	fuzz = fuzz,
	expectNoFailures = expectNoFailures,
	load = load,
	hostileCmd = hostileCmd,
	claimAll = claimAll,
	fuzzSpec = fuzzSpec,
}
