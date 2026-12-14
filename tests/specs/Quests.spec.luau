--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Stats = require("../../src/shared/Core/Stats")
local Util = require("../../src/shared/Core/Util")
local Quests = require("../../src/shared/Core/Systems/Quests")
local QuestDefs = require("../../src/shared/Config/QuestDefs")
local Config = require("../../src/shared/Config/Config") :: any
local Rewards = require("../../src/shared/Core/Lib/Rewards")

local DAY = 86400
local START = DAY * 20000 + 3600 -- one hour into a UTC day

-- The real config with the round-G early-game gates switched off (no daily gate, no first-ten-minutes claim
-- staging), so the rule specs below can claim dailies on a brand-new ranch. The gates have their own specs
-- ("Early game pacing (round G)"), which use the real config.
local function openConfig(): any
	local cfg = table.clone(Config) :: any
	cfg.QuestDefs = table.clone(Config.QuestDefs)
	cfg.QuestDefs.DAILY_GATE = nil
	cfg.QuestDefs.EARLY_OFFERS = nil
	return cfg
end

local function newGame(seed: number?): any
	return Helpers.newGame({ seed = seed or 11, now = START, config = openConfig() })
end

local function hasEvent(events: { any }, name: string, pred: ((any) -> boolean)?): boolean
	for _, e in events do
		if e.name == name and (pred == nil or pred(e.payload or {})) then
			return true
		end
	end
	return false
end

local function countEvents(events: { any }, name: string): number
	local n = 0
	for _, e in events do
		if e.name == name then
			n += 1
		end
	end
	return n
end

-- Makes daily slot `key` ready by bumping its first stat by its target.
local function completeSlot(game: any, key: string)
	local slot = game.state.quests.daily.slots[key]
	local def = QuestDefs.daily.byId[slot.id]
	Stats.inc(game.state, def.stats[1], slot.target)
end

return function(T: TestKit.T)
	T.describe("QuestDefs content", function()
		T.it("has a tutorial of at least 22 ordered steps with hints and rewards", function()
			local steps = QuestDefs.tutorial.quests
			T.expect(#steps >= 22).toBe(true)
			for i, q in steps do
				T.expect(q.index).toBe(i)
				T.expect(q.lineId).toBe("tutorial")
				T.expect(#q.title > 0).toBe(true)
				T.expect(#q.desc > 0).toBe(true)
				T.expect(q.objective.target > 0).toBe(true)
				T.expect(q.hint ~= nil).toBe(true)
				local hint = q.hint :: any
				T.expect(string.sub(hint.hintId, 1, #hint.screen + 1)).toBe(hint.screen .. ".")
				T.expect(q.reward.yenMinutes ~= nil or q.reward.rep ~= nil).toBe(true)
				T.expect(string.find(string.lower(hint.screen), "store", 1, true)).toBeNil()
			end
		end)

		T.it("starts the tutorial with three quick herd steps", function()
			local steps = QuestDefs.tutorial.quests
			T.expect(steps[1].objective.stats[1]).toBe("cows.bought")
			T.expect(steps[1].objective.target).toBe(1)
			T.expect(steps[2].objective.stats[1]).toBe("care.actions")
			T.expect(steps[3].objective.stats[1]).toBe("cows.bought")
			T.expect(steps[3].objective.target).toBe(2)
		end)

		-- Round E (G5): Pens level 2 needs 2 finished animals this run. A tutorial facility step whose level
		-- needs more finished cattle than the earlier steps guarantee must tell the player to finish more.
		-- Round G (E1): the Pens expansion now comes right after a second sale, so its requirement is already met
		-- when the step starts; no tutorial facility step may need more finished cattle than its predecessors
		-- guarantee unless it says so.
		T.it("never points at a facility level the earlier steps have not unlocked (round G, E1)", function()
			local Facilities = require("../../src/shared/Config/Facilities") :: any
			local guaranteed = 0
			local checkedPens = false
			for _, q in QuestDefs.tutorial.quests do
				local stat = q.objective.stats[1]
				local facilityId = string.match(stat, "^facility%.(.+)$")
				local def = facilityId and Facilities.byId[facilityId]
				if def and def.levels then
					local needed = 0
					for level = 1, math.min(q.objective.target, #def.levels) do
						local req = def.levels[level].requirement
						local n = req and req.run and req.run["cows.finished"]
						if type(n) == "number" and n > needed then
							needed = n
						end
					end
					if needed > guaranteed then
						T.expect(string.find(string.lower(q.desc), "finish", 1, true) ~= nil).toBe(true)
					end
					if q.id == "tut.more_pens" then
						checkedPens = true
						T.expect(needed <= guaranteed).toBe(true)
					end
				end
				if stat == "cows.finished" or stat == "cows.sold" then
					guaranteed = math.max(guaranteed, q.objective.target)
				end
			end
			T.expect(checkedPens).toBe(true)
			-- the first sale calls out only the Pens (decision E)
			local up = QuestDefs.quests["tut.first_upgrade"]
			T.expect(up.objective.stats[1]).toBe("facility.pens")
			T.expect((up.hint :: any).hintId).toBe("Facilities.pens")
			T.expect(QuestDefs.tutorial.quests[up.index - 1].id).toBe("tut.first_sale")
		end)

		T.it("has at least thirty side quests and eighteen dailies with unique valid ids", function()
			local side = 0
			local seen: { [string]: boolean } = {}
			for _, line in QuestDefs.list do
				T.expect(QuestDefs.byId[line.id]).toBe(line)
				for _, q in line.quests do
					T.expect(seen[q.id]).toBeNil()
					seen[q.id] = true
					T.expect(string.match(q.id, "^[%w_%-:%.]+$") ~= nil).toBe(true)
					T.expect(QuestDefs.quests[q.id]).toBe(q)
					if line.kind == "side" then
						side += 1
					end
				end
			end
			T.expect(side >= 30).toBe(true)
			T.expect(#QuestDefs.daily.list >= 18).toBe(true)
			local free = 0
			for _, d in QuestDefs.daily.list do
				T.expect(#d.targets).toBe(QuestDefs.MAX_STAGE)
				for i = 2, #d.targets do
					T.expect(d.targets[i] >= d.targets[i - 1]).toBe(true)
				end
				T.expect(string.find(d.desc, "{n}", 1, true) ~= nil).toBe(true)
				if d.requirement == nil then
					free += 1
				end
			end
			T.expect(free >= QuestDefs.DAILY_COUNT + 1).toBe(true)
		end)
	end)

	T.describe("Quests slice", function()
		T.it("initialises the tutorial line and today's three daily quests", function()
			local game = newGame()
			local q = game.state.quests
			T.expect(q.lines.tutorial.idx).toBe(1)
			T.expect(q.lines.ranch ~= nil).toBe(true)
			T.expect(q.lines.auction).toBeNil()
			T.expect(q.daily.day).toBe(Util.dayIndex(START))
			T.expect(Util.count(q.daily.slots)).toBe(3)
			for _, key in { "1", "2", "3" } do
				local slot = q.daily.slots[key]
				T.expect(QuestDefs.daily.byId[slot.id].requirement).toBeNil()
				T.expect(slot.claimed).toBe(false)
			end
		end)

		T.it("is idempotent and repairs corrupted data", function()
			local game = newGame()
			local q = game.state.quests
			q.lines.bogus = { idx = 1, base = 0, done = false }
			q.lines.tutorial.idx = 999
			q.lines.ranch.base = 0 / 0
			q.daily.slots["7"] = { id = "d_sell", target = 1, base = 0, done = false, claimed = false }
			q.daily.slots["1"].id = "nope"
			q.daily.rerolls = -5
			game.sim:prepare(game.state, game.now)
			q = game.state.quests
			T.expect(q.lines.bogus).toBeNil()
			T.expect(q.lines.tutorial.idx).toBe(#QuestDefs.tutorial.quests + 1)
			T.expect(q.lines.ranch.base).toBe(0)
			T.expect(q.daily.slots["7"]).toBeNil()
			T.expect(q.daily.slots["1"]).toBeNil()
			T.expect(q.daily.rerolls).toBe(0)
			local before = Util.deepCopy(game.state.quests)
			game.sim:prepare(game.state, game.now)
			T.expect(game.state.quests).toEqual(before)
		end)

		T.it("rebuilds a partial slice from an old save", function()
			local game = newGame()
			game.state.quests = { lines = {} }
			game.sim:prepare(game.state, game.now)
			T.expect(game.state.quests.lines.tutorial.idx).toBe(1)
			T.expect(Util.count(game.state.quests.daily.slots)).toBe(3)
		end)
	end)

	T.describe("Quests.Claim (lines)", function()
		T.it("detects completion, then pays only on claim", function()
			local game = newGame()
			local ok, code = game:cmd("Quests.Claim", { questId = "tut.first_calf" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("NotReady")
			Stats.inc(game.state, "cows.bought", 1)
			game:events()
			game:advance(1)
			local events = game:events()
			T.expect(hasEvent(events, "Quests.Completed", function(p)
				return p.questId == "tut.first_calf"
			end)).toBe(true)
			T.expect(game.state.quests.lines.tutorial.done).toBe(true)
			local yenBefore = game.state.wallet.yen
			local ok2, res = game:cmd("Quests.Claim", { questId = "tut.first_calf" })
			T.expect(ok2).toBe(true)
			T.expect(res.questId).toBe("tut.first_calf")
			T.expect(res.nextId).toBe("tut.first_care")
			T.expect(game.state.wallet.yen > yenBefore).toBe(true)
			T.expect(game.state.quests.lines.tutorial.idx).toBe(2)
			T.expect(Stats.get(game.state, "quests.completed")).toBe(1)
			T.expect(Stats.get(game.state, "quests.tutorial")).toBe(1)
			T.expect(hasEvent(game:events(), "Quests.Claimed")).toBe(true)
			local ok3, code3 = game:cmd("Quests.Claim", { questId = "tut.first_calf" })
			T.expect(ok3).toBe(false)
			T.expect(code3).toBe("Invalid")
		end)

		T.it("allows claiming in the same tick the objective is met", function()
			local game = newGame()
			Stats.inc(game.state, "cows.bought", 1)
			local ok = game:cmd("Quests.Claim", { questId = "tut.first_calf" })
			T.expect(ok).toBe(true)
		end)

		T.it("refuses a later step of the chain", function()
			local game = newGame()
			Stats.inc(game.state, "cows.bought", 2)
			local ok, code = game:cmd("Quests.Claim", { questId = "tut.second_calf" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Locked")
		end)

		T.it("completes the next step immediately when already met", function()
			local game = newGame()
			Stats.inc(game.state, "cows.bought", 1)
			Stats.inc(game.state, "care.actions", 3)
			game:events()
			local ok = game:cmd("Quests.Claim", { questId = "tut.first_calf" })
			T.expect(ok).toBe(true)
			T.expect(game.state.quests.lines.tutorial.done).toBe(true)
			T.expect(hasEvent(game:events(), "Quests.Completed", function(p)
				return p.questId == "tut.first_care"
			end)).toBe(true)
		end)

		T.it("measures gain objectives from when the quest became current", function()
			local game = newGame()
			Stats.inc(game.state, "cows.bought", 2)
			game:advance(1)
			local ok, code = game:cmd("Quests.Claim", { questId = "ranch.1" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("NotReady")
			Stats.inc(game.state, "cows.bought", 1)
			local ok2 = game:cmd("Quests.Claim", { questId = "ranch.1" })
			T.expect(ok2).toBe(true)
			T.expect(Stats.get(game.state, "quests.side")).toBe(1)
			local prog = game.state.quests.lines.ranch
			T.expect(prog.idx).toBe(2)
			T.expect(prog.base).toBe(Stats.get(game.state, "cows.finished"))
		end)

		T.it("activates side lines when their system unlocks", function()
			local game = newGame()
			T.expect(game.state.quests.lines.butchery).toBeNil()
			local ok, code = game:cmd("Quests.Claim", { questId = "butchery.1" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Locked")
			game:unlock("sys.processing")
			game:advance(1)
			T.expect(game.state.quests.lines.butchery.idx).toBe(1)
		end)

		T.it("rejects hostile args", function()
			local game = newGame()
			local nilOk, nilCode = game:cmd("Quests.Claim", nil)
			T.expect(nilOk).toBe(false)
			T.expect(nilCode).toBe("BadArgs")
			for _, args in { 5, "x", {}, { questId = 5 }, { questId = "" }, { questId = string.rep("a", 200) }, { questId = 0 / 0 } } :: { any } do
				local ok, code = game:cmd("Quests.Claim", args)
				T.expect(ok).toBe(false)
				T.expect(code).toBe("BadArgs")
			end
			local ok, code = game:cmd("Quests.Claim", { questId = "nope" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("NotFound")
			local ok2, code2 = game:cmd("Quests.Claim", { questId = "daily.9" })
			T.expect(ok2).toBe(false)
			T.expect(code2).toBe("NotFound")
		end)
	end)

	T.describe("Daily quests", function()
		T.it("claims dailies and the all-three bonus", function()
			local game = newGame()
			local ok0, code0 = game:cmd("Quests.Claim", { questId = "daily.1" })
			T.expect(ok0).toBe(false)
			T.expect(code0).toBe("NotReady")
			local okB, codeB = game:cmd("Quests.Claim", { questId = "daily.bonus" })
			T.expect(okB).toBe(false)
			T.expect(codeB).toBe("NotReady")
			for _, key in { "1", "2", "3" } do
				completeSlot(game, key)
			end
			game:events()
			game:advance(1)
			T.expect(countEvents(game:events(), "Quests.Completed") >= 3).toBe(true)
			for _, key in { "1", "2", "3" } do
				local ok = game:cmd("Quests.Claim", { questId = "daily." .. key })
				T.expect(ok).toBe(true)
			end
			T.expect(Stats.get(game.state, "daily.completed")).toBe(3)
			local okAgain, codeAgain = game:cmd("Quests.Claim", { questId = "daily.2" })
			T.expect(okAgain).toBe(false)
			T.expect(codeAgain).toBe("Invalid")
			local ok, res = game:cmd("Quests.Claim", { questId = "daily.bonus" })
			T.expect(ok).toBe(true)
			T.expect(res.kind).toBe("dailyBonus")
			T.expect(game.state.quests.daily.bonusClaimed).toBe(true)
			local ok2, code2 = game:cmd("Quests.Claim", { questId = "daily.bonus" })
			T.expect(ok2).toBe(false)
			T.expect(code2).toBe("Invalid")
		end)

		T.it("redraws on a new UTC day", function()
			local game = newGame()
			completeSlot(game, "1")
			game:cmd("Quests.Claim", { questId = "daily.1" })
			game:events()
			game.now += DAY
			game:advance(1)
			local q = game.state.quests
			T.expect(q.daily.day).toBe(Util.dayIndex(game.now))
			T.expect(q.daily.bonusClaimed).toBe(false)
			T.expect(q.daily.rerolls).toBe(0)
			T.expect(q.daily.slots["1"].claimed).toBe(false)
			T.expect(hasEvent(game:events(), "Quests.DailyRefreshed")).toBe(true)
		end)

		T.it("keeps the daily draw on the real clock during a time skip but still tracks progress", function()
			-- sim:fastForward does not advance ctx.now: the UTC-day reset is a real-world gate and must not
			-- fire, while stat gains made during the skip still complete the drawn quests.
			local game = newGame()
			game:events()
			local q = game.state.quests
			local day = q.daily.day
			local id1 = q.daily.slots["1"].id
			completeSlot(game, "1")
			game.sim:fastForward(game.state, 7200, game.now)
			T.expect(q.daily.day).toBe(day)
			T.expect(q.daily.slots["1"].id).toBe(id1)
			T.expect(q.daily.slots["1"].done).toBe(true)
			local events = game:events()
			T.expect(hasEvent(events, "Quests.DailyRefreshed")).toBe(false)
			T.expect(hasEvent(events, "Quests.Completed", function(p)
				return p.questId == "daily.1"
			end)).toBe(true)
		end)

		T.it("draws deterministically for the same seed", function()
			local a = newGame(42)
			local b = newGame(42)
			for _ = 1, 4 do
				a.now += DAY
				b.now += DAY
				a:advance(1)
				b:advance(1)
				T.expect(a.state.quests.daily).toEqual(b.state.quests.daily)
			end
		end)

		T.it("never repeats a daily on the same day", function()
			local game = newGame(3)
			for _ = 1, 6 do
				local slots = game.state.quests.daily.slots
				T.expect(slots["1"].id ~= slots["2"].id).toBe(true)
				T.expect(slots["1"].id ~= slots["3"].id).toBe(true)
				T.expect(slots["2"].id ~= slots["3"].id).toBe(true)
				game.now += DAY
				game:advance(1)
			end
		end)

		T.it("scales targets with the player stage", function()
			local game = newGame()
			T.expect(Quests.stage(game.state, game.sim.config)).toBe(1)
			game:unlock("sys.facilities")
			game:unlock("sys.processing")
			T.expect(Quests.stage(game.state, game.sim.config)).toBe(3)
			game.now += DAY
			game:advance(1)
			local daily = game.state.quests.daily
			T.expect(daily.stage).toBe(3)
			for _, slot in daily.slots do
				T.expect(slot.target).toBe(QuestDefs.daily.byId[slot.id].targets[3])
			end
		end)

		T.it("re-rolls once per day into a different quest", function()
			local game = newGame()
			local old = game.state.quests.daily.slots["2"].id
			local ok, res = game:cmd("Quests.RerollDaily", { slot = 2 })
			T.expect(ok).toBe(true)
			local slots = game.state.quests.daily.slots
			T.expect(slots["2"].id).never.toBe(old)
			T.expect(slots["2"].id ~= slots["1"].id and slots["2"].id ~= slots["3"].id).toBe(true)
			T.expect(res.dailyId).toBe(slots["2"].id)
			local ok2, code2 = game:cmd("Quests.RerollDaily", { slot = 1 })
			T.expect(ok2).toBe(false)
			T.expect(code2).toBe("Limit")
		end)

		T.it("refuses to re-roll a finished daily and hostile slots", function()
			local game = newGame()
			completeSlot(game, "1")
			game:advance(1)
			local ok, code = game:cmd("Quests.RerollDaily", { slot = 1 })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Invalid")
			for _, args in { 7, {}, { slot = 0 }, { slot = 4 }, { slot = 1.5 }, { slot = 0 / 0 }, { slot = "1" }, { slot = math.huge } } :: { any } do
				local ok2, code2 = game:cmd("Quests.RerollDaily", args)
				T.expect(ok2).toBe(false)
				T.expect(code2).toBe("BadArgs")
			end
		end)
	end)

	T.describe("Quests lifecycle", function()
		T.it("restarts run lines on prestige but keeps the tutorial", function()
			local game = newGame()
			Stats.inc(game.state, "cows.bought", 3)
			T.expect((game:cmd("Quests.Claim", { questId = "tut.first_calf" }))).toBe(true)
			T.expect((game:cmd("Quests.Claim", { questId = "ranch.1" }))).toBe(true)
			game.sim:prestigeReset(game.state, game.now)
			local q = game.state.quests
			T.expect(q.lines.tutorial.idx).toBe(2)
			T.expect(q.lines.ranch.idx).toBe(1)
			T.expect(q.lines.ranch.base).toBe(Stats.get(game.state, "cows.bought"))
		end)

		T.it("writes derived progress and the HUD tracker", function()
			local game = newGame()
			game:advance(1)
			local dq = game.state.derived.quests
			T.expect(dq.tutorial.questId).toBe("tut.first_calf")
			T.expect(dq.tutorial.ready).toBe(false)
			T.expect(dq.daily.slots["1"].text ~= "").toBe(true)
			local tracked = Quests.tracked(game.state, game.sim.config)
			T.expect(tracked ~= nil).toBe(true)
			T.expect((tracked :: any).id).toBe("tut.first_calf")
			T.expect((tracked :: any).isTutorial).toBe(true)
		end)

		T.it("is robust to the step size", function()
			local a = newGame(5)
			local b = newGame(5)
			Stats.inc(a.state, "cows.bought", 1)
			Stats.inc(b.state, "cows.bought", 1)
			a:advance(600, 1)
			b:advance(600, 10)
			T.expect(a.state.quests.lines.tutorial).toEqual(b.state.quests.lines.tutorial)
			T.expect(a.state.quests.daily.slots).toEqual(b.state.quests.daily.slots)
		end)

		T.it("scales rewards by a multiplier", function()
			local scaled = Quests.scaleReward({ yen = 100, yenMinutes = 3, rep = 5 }, 1.5)
			T.expect(scaled.yen).toBe(150)
			T.expect(scaled.yenMinutes).toBeCloseTo(4.5)
			T.expect(scaled.rep).toBe(5)
		end)
	end)

	T.describe("Quest ledgers fail closed (round C)", function()
		local function tutorialGame(): any
			local game = newGame()
			Stats.inc(game.state, "cows.bought", 1)
			Stats.inc(game.state, "care.actions", 3)
			game:advance(1)
			T.expect((game:cmd("Quests.Claim", { questId = "tut.first_calf" }))).toBe(true)
			T.expect((game:cmd("Quests.Claim", { questId = "tut.first_care" }))).toBe(true)
			T.expect(game.state.quests.lines.tutorial.idx).toBe(3)
			return game
		end

		T.it("a deleted or unreadable tutorial record is rebuilt from the lifetime claim count", function()
			local mutators: { (any) -> () } = {
				function(q)
					q.lines.tutorial = nil
				end,
				function(q)
					q.lines.tutorial = "garbage"
				end,
				function(q)
					q.lines.tutorial.idx = 0 / 0
				end,
				function(q)
					q.lines.tutorial.idx = "7"
				end,
				function(q)
					q.lines.tutorial.idx = 2.5
				end,
				function(q)
					q.lines.tutorial.idx = 1
				end,
				function(q)
					q.lines = nil
					q.started = nil
				end,
			}
			for _, mutate in mutators do
				local game = tutorialGame()
				local yen = game.state.wallet.yen
				mutate(game.state.quests)
				game.sim:prepare(game.state, game.now)
				game:advance(1)
				T.expect(game.state.quests.lines.tutorial.idx).toBe(3)
				local ok, code = game:cmd("Quests.Claim", { questId = "tut.first_calf" })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Invalid")
				T.expect(game.state.wallet.yen <= yen).toBe(true)
			end
		end)

		T.it("a lost side-line record skips quests that are already met without paying", function()
			local game = Helpers.newGame({ seed = 11, now = START, unlockAll = true })
			game:advance(1)
			T.expect(game.state.quests.lines.ranch ~= nil).toBe(true)
			local first = QuestDefs.byId.ranch.quests[1]
			Stats.inc(game.state, first.objective.stats[1], first.objective.target)
			game:advance(1)
			T.expect((game:cmd("Quests.Claim", { questId = first.id }))).toBe(true)
			for _, bad in { "delete", "x" } do
				if bad == "delete" then
					game.state.quests.lines.ranch = nil
				else
					game.state.quests.lines.ranch.idx = bad
				end
				game.sim:prepare(game.state, game.now)
				game:advance(1)
				T.expect(game.state.quests.lines.ranch.idx >= 2).toBe(true)
				local ok = game:cmd("Quests.Claim", { questId = first.id })
				T.expect(ok).toBe(false)
			end
		end)

		T.it("unreadable daily claim flags, targets and bonus fail closed", function()
			local game = newGame()
			game:advance(1)
			completeSlot(game, "1")
			game:advance(1)
			T.expect((game:cmd("Quests.Claim", { questId = "daily.1" }))).toBe(true)
			local q = game.state.quests.daily
			local targets = {}
			for key, slot in q.slots do
				targets[key] = slot.target
				slot.claimed = "yes"
				slot.target = 0
			end
			q.bonusClaimed = 1
			game.sim:prepare(game.state, game.now)
			q = game.state.quests.daily
			for key, slot in q.slots do
				T.expect(slot.claimed).toBe(true)
				T.expect(slot.target).toBe(targets[key])
			end
			T.expect(q.bonusClaimed).toBe(true)
			for key in q.slots do
				T.expect((game:cmd("Quests.Claim", { questId = "daily." .. key }))).toBe(false)
			end
			T.expect((game:cmd("Quests.Claim", { questId = "daily.bonus" }))).toBe(false)
		end)

		T.it("an unreadable draw day on a ranch with daily history keeps today's slots", function()
			local game = newGame()
			game:advance(1)
			completeSlot(game, "1")
			game:advance(1)
			T.expect((game:cmd("Quests.Claim", { questId = "daily.1" }))).toBe(true)
			local slots = Util.deepCopy(game.state.quests.daily.slots)
			game.state.quests.daily.day = "x"
			game.sim:prepare(game.state, game.now)
			T.expect(game.state.quests.daily.day).toBe(Util.dayIndex(game.now))
			T.expect(game.state.quests.daily.slots).toEqual(slots)
		end)

		T.it("a clock that reads an earlier day never redraws today's claimed dailies", function()
			local game = newGame()
			game:advance(1)
			completeSlot(game, "1")
			game:advance(1)
			T.expect((game:cmd("Quests.Claim", { questId = "daily.1" }))).toBe(true)
			local before = Util.deepCopy(game.state.quests.daily)
			game.sim:step(game.state, 1, START - 4000) -- previous UTC day on a slow server
			game.sim:step(game.state, 1, game.now + 2)
			T.expect(game.state.quests.daily.day).toBe(before.day)
			T.expect(game.state.quests.daily.slots["1"].claimed).toBe(true)
			T.expect(game.state.quests.daily.slots["1"].id).toBe(before.slots["1"].id)
			T.expect((game:cmd("Quests.Claim", { questId = "daily.1" }))).toBe(false)
			-- the next real day still redraws
			game.sim:step(game.state, 1, START + DAY)
			T.expect(game.state.quests.daily.day).toBe(Util.dayIndex(START + DAY))
		end)
	end)

	T.describe("Rewards stay a top-up (round D, BH)", function()
		T.it("pays line quests a quarter of the authored minutes and never more than the per-claim cap", function()
			local cap = QuestDefs.MAX_CLAIM_YEN_MINUTES
			T.expect(QuestDefs.LINE_YEN_SCALE).toBe(0.25)
			T.expect(cap).toBe(15)
			-- round G (BAL, decision F): first-session tutorial steps pay TUTORIAL_EARLY_YEN_SCALE on top
			T.expect(QuestDefs.TUTORIAL_EARLY_YEN_SCALE).toBe(0.4)
			T.expect(QuestDefs.quests["tut.first_calf"].reward.yenMinutes).toBeCloseTo(0.1, 1e-9)
			T.expect(QuestDefs.quests["tut.sell_cuts"].reward.yenMinutes).toBeCloseTo(0.8, 1e-9)
			T.expect(QuestDefs.quests["tut.sales_office"].reward.yenMinutes).toBeCloseTo(2.5, 1e-9)
			T.expect(QuestDefs.quests["tut.first_legacy"].reward.yenMinutes).toBeCloseTo(15, 1e-9)
			T.expect(QuestDefs.quests["care.4"].reward.yenMinutes).toBeCloseTo(6.25, 1e-9)
			local count = 0
			for _, q in QuestDefs.quests do
				local m = q.reward.yenMinutes or 0
				T.expect(m >= 0 and m <= cap).toBe(true)
				count += 1
			end
			T.expect(count >= 52).toBe(true)
			T.expect((QuestDefs.DAILY_BONUS.yenMinutes or 0) <= cap).toBe(true)
		end)

		T.it("clamps scaled yenMinutes to the cap only when one is given", function()
			T.expect(Quests.scaleReward({ yenMinutes = 12 }, 2, 15).yenMinutes).toBe(15)
			T.expect(Quests.scaleReward({ yenMinutes = 12 }, 2).yenMinutes).toBe(24)
			T.expect(Quests.scaleReward({ yenMinutes = 4, rep = 9 }, 1.5, 15).yenMinutes).toBeCloseTo(6, 1e-9)
		end)

		T.it("caps what a line-quest claim actually pays", function()
			local cfg = openConfig()
			cfg.QuestDefs.MAX_CLAIM_YEN_MINUTES = 0.05
			local game = Helpers.newGame({ seed = 11, now = START, config = cfg })
			Stats.inc(game.state, "cows.bought", 1)
			game:advance(1)
			local rate = Rewards.incomeRate(game.state, cfg)
			local yenBefore = game.state.wallet.yen
			local ok, res = game:cmd("Quests.Claim", { questId = "tut.first_calf" })
			T.expect(ok).toBe(true)
			T.expect(res.reward.yenMinutes).toBeCloseTo(0.05, 1e-9)
			T.expect(math.abs(res.yen - 0.05 * rate) <= 1).toBe(true)
			T.expect(game.state.wallet.yen - yenBefore).toBe(res.yen)
		end)

		T.it("caps the daily bonus claim", function()
			local cfg = openConfig()
			cfg.QuestDefs.MAX_CLAIM_YEN_MINUTES = 0.5
			local game = Helpers.newGame({ seed = 11, now = START, config = cfg })
			game:advance(1)
			for n = 1, 3 do
				local slot = game.state.quests.daily.slots[tostring(n)]
				slot.done = true
				slot.claimed = true
			end
			local ok, res = game:cmd("Quests.Claim", { questId = "daily.bonus" })
			T.expect(ok).toBe(true)
			T.expect(res.reward.yenMinutes).toBeCloseTo(0.5, 1e-9)
		end)
	end)

	T.describe("Server clocks that disagree (round F, RT2)", function()
		T.it("a daily set played on a fast server is not redrawn when the player hops back to it", function()
			local game = newGame()
			local fast = START + 2 * DAY
			game.sim:step(game.state, 1, fast)
			T.expect(game.state.quests.daily.day).toBe(20002)
			local slot = game.state.quests.daily.slots["1"]
			Stats.inc(game.state, QuestDefs.daily.byId[slot.id].stats[1], slot.target)
			game.sim:step(game.state, 1, fast + 1)
			T.expect((game.sim:command(game.state, "Quests.Claim", { questId = "daily.1" }, fast + 2, nil))).toBe(true)
			-- a correct server bounds the draw day back to today and remembers the fast day
			game.sim:prepare(game.state, START + 60)
			T.expect(game.state.quests.daily.day).toBe(20000)
			T.expect(table.find(game.state.quests.daily.aheadDays, 20002) ~= nil).toBe(true)
			T.expect((game.sim:command(game.state, "Quests.Claim", { questId = "daily.1" }, START + 61, nil))).toBe(false)
			-- back on the fast server: no new draw, nothing claimable
			local before = Util.deepCopy(game.state.quests.daily.slots)
			game.sim:prepare(game.state, fast + 120)
			game.sim:step(game.state, 1, fast + 121)
			T.expect(game.state.quests.daily.day).toBe(20000)
			for key, s in game.state.quests.daily.slots do
				T.expect(s.id).toBe(before[key].id)
				local def = QuestDefs.daily.byId[s.id]
				Stats.inc(game.state, def.stats[1], s.target * 10)
			end
			game.sim:step(game.state, 1, fast + 122)
			for _, key in { "1", "2", "3" } do
				T.expect((game.sim:command(game.state, "Quests.Claim", { questId = "daily." .. key }, fast + 123, nil))).toBe(false)
			end
			-- the real calendar goes on: the next real day draws, the remembered day itself does not
			game.sim:step(game.state, 1, START + DAY)
			T.expect(game.state.quests.daily.day).toBe(20001)
			game.sim:step(game.state, 1, START + 2 * DAY)
			T.expect(game.state.quests.daily.day).toBe(20001)
			game.sim:step(game.state, 1, START + 3 * DAY)
			T.expect(game.state.quests.daily.day).toBe(20003)
		end)

		T.it("loads a save written before round F (no aheadDays) and tolerates an unreadable list", function()
			local game = newGame()
			game:advance(1)
			local old = Util.deepCopy(game.state)
			old.quests.daily.aheadDays = nil
			game.sim:prepare(old, START + 60)
			T.expect(type(old.quests.daily.aheadDays)).toBe("table")
			T.expect(#old.quests.daily.aheadDays).toBe(0)
			T.expect(old.quests.daily.day).toBe(20000)
			for _, bad in { "x" :: any, 7, { 0 / 0, "20002", 2.5 } } do
				local st = Util.deepCopy(game.state)
				st.quests.daily.aheadDays = bad
				game.sim:prepare(st, START + 60)
				T.expect(type(st.quests.daily.aheadDays)).toBe("table")
				T.expect(#st.quests.daily.aheadDays).toBe(0)
			end
		end)
	end)

	T.describe("Better Feed needs the player's own choice (round F, E1)", function()
		T.it("feed spending alone does not complete the step; a successful Herd.SetFeed does", function()
			local game = Helpers.newGame({ seed = 7, now = START, yen = 1e6 })
			local def = QuestDefs.quests["tut.better_feed"]
			T.expect(def.objective.stats[1]).toBe("feed.changes")
			local prog = game.state.quests.lines.tutorial
			prog.idx = def.index
			prog.done = false
			prog.base = 0
			Stats.inc(game.state, "feed.yen", 5000)
			game:advance(1)
			local _, _, done = Quests.progress(game.state, game.sim.config, "tut.better_feed")
			T.expect(done).toBe(false)
			T.expect((game:cmd("Quests.Claim", { questId = "tut.better_feed" }))).toBe(false)
			local ids = {}
			for id in game.state.herd.offers do
				table.insert(ids, id)
			end
			table.sort(ids)
			local okBuy, bought = game:cmd("Herd.BuyCalf", { offerId = ids[1] })
			T.expect(okBuy).toBe(true)
			game:cmd("Herd.SetFeed", { cowId = "c999999", feedId = "auto" }) -- refused: not a choice
			game:advance(1)
			T.expect(Stats.get(game.state, "feed.changes")).toBe(0)
			T.expect((game:cmd("Herd.SetFeed", { cowId = bought.cowId, feedId = "auto" }))).toBe(true)
			game:advance(1)
			T.expect(Stats.get(game.state, "feed.changes")).toBe(1)
			T.expect((game:cmd("Quests.Claim", { questId = "tut.better_feed" }))).toBe(true)
		end)
	end)

	---------------------------------------------------------------------------------------------- round G
	-- Real config (daily gate and claim staging on).
	local function realGame(seed: number?, opts: any?): any
		local o = opts or {}
		return Helpers.newGame({ seed = seed or 11, now = o.now or START, yen = o.yen, unlockAll = o.unlockAll })
	end

	local function setTutorialStep(game: any, questId: string)
		local quest = QuestDefs.quests[questId]
		local prog = game.state.quests.lines.tutorial
		prog.idx = quest.index
		prog.done = false
		prog.base = Stats.get(game.state, "playtime")
	end

	local function cheapestOffer(game: any): string?
		local best, bestPrice = nil, math.huge
		for id, offer in game.state.herd.offers do
			local price = if type(offer) == "table" and type(offer.price) == "number" then offer.price else 0
			if price < bestPrice or (price == bestPrice and best ~= nil and id < best) then
				best, bestPrice = id, price
			end
		end
		return best
	end

	local function readyCount(game: any): number
		local d = game.state.derived
		local n = 0
		for _, entry in d.quests.lines do
			if entry.ready then
				n += 1
			end
		end
		for _, slot in d.quests.daily.slots do
			if slot.ready and not slot.claimed then
				n += 1
			end
		end
		if d.quests.daily.bonusReady then
			n += 1
		end
		for _, entry in d.achievements.list do
			if entry.ready then
				n += 1
			end
		end
		for _, gift in d.daily.gifts do
			if gift.ready then
				n += 1
			end
		end
		if d.daily.canClaim then
			n += 1
		end
		return n
	end

	T.describe("Daily rewards and tutorial yen (round G, BAL)", function()
		T.it("scales daily-quest minutes by DAILY_YEN_SCALE and pays a 5-minute bonus", function()
			T.expect(QuestDefs.DAILY_YEN_SCALE).toBe(0.4)
			T.expect(QuestDefs.daily.byId.d_earn.minutes).toBeCloseTo(4, 1e-9)
			T.expect(QuestDefs.daily.byId.d_sell.minutes).toBeCloseTo(3.2, 1e-9)
			T.expect(QuestDefs.daily.byId.d_research.minutes).toBeCloseTo(5.6, 1e-9)
			T.expect(QuestDefs.DAILY_BONUS.yenMinutes).toBe(5)
			local r = Quests.dailyReward(Config, "d_earn", 5) :: any
			T.expect(r.yenMinutes).toBeCloseTo(4 * 1.48, 1e-9)
		end)

		T.it("cuts only the first-session tutorial steps", function()
			local cutEnd = QuestDefs.quests["tut.sell_cuts"].index
			for i, q in QuestDefs.tutorial.quests do
				local m = q.reward.yenMinutes or 0
				if i <= cutEnd then
					T.expect(m <= 0.8 + 1e-9).toBe(true)
				end
			end
			T.expect(QuestDefs.quests["tut.first_sale"].reward.yenMinutes).toBeCloseTo(0.4, 1e-9)
			T.expect(QuestDefs.quests["tut.first_contract"].reward.yenMinutes).toBeCloseTo(2.5, 1e-9)
			T.expect(QuestDefs.quests["ranch.1"].reward.yenMinutes).toBeCloseTo(0.75, 1e-9)
		end)
	end)

	T.describe("Guided first minutes (round G, decision D)", function()
		T.it("inserts lesson steps between the first calves and the first sale, keeping the old order", function()
			local order = {}
			for i, q in QuestDefs.tutorial.quests do
				order[q.id] = i
			end
			-- every version-1 step still exists, in the same relative order
			local last = 0
			for _, id in QuestDefs.TUTORIAL_V1_ORDER do
				T.expect(order[id] ~= nil).toBe(true)
				T.expect(order[id] > last).toBe(true)
				last = order[id]
			end
			T.expect(#QuestDefs.tutorial.quests).toBe(#QuestDefs.TUTORIAL_V1_ORDER + 5)
			local between = {}
			for i = order["tut.second_calf"] + 1, order["tut.first_sale"] - 1 do
				table.insert(between, QuestDefs.tutorial.quests[i].id)
			end
			T.expect(between).toEqual({
				"tut.inspect_calf", "tut.better_feed", "tut.care_effect", "tut.market_prices", "tut.grade_check",
				"tut.first_finish",
			})
			-- the new steps pay no yen; lessons are acknowledged by a claim or complete on the online fallback
			for _, id in { "tut.inspect_calf", "tut.care_effect", "tut.market_prices", "tut.grade_check", "tut.second_sale" } do
				local q = QuestDefs.quests[id]
				T.expect(q.reward.yenMinutes).toBeNil()
				T.expect(q.reward.yen).toBeNil()
				T.expect((q.reward.rep or 0) <= 5).toBe(true)
			end
			for _, id in { "tut.inspect_calf", "tut.market_prices", "tut.grade_check" } do
				local q = QuestDefs.quests[id]
				T.expect(q.ack).toBe(true)
				T.expect(q.objective.mode).toBe("gain")
				T.expect(q.objective.stats[1]).toBe("playtime")
				T.expect(q.objective.target <= 30).toBe(true)
			end
			T.expect((QuestDefs.quests["tut.inspect_calf"].hint :: any).hintId).toBe("CowDetail.Genes.marbling")
			T.expect((QuestDefs.quests["tut.market_prices"].hint :: any).hintId).toBe("Market.TabPrices")
			T.expect((QuestDefs.quests["tut.grade_check"].hint :: any).hintId).toBe("CowDetail.Grade")
		end)

		T.it("leaves no stretch longer than 30 s without a guided action from the first calves to the first sale", function()
			local game = realGame(11)
			local cfg = game.sim.config
			local function claimTutorial(): string?
				local t = game.state.derived.quests.tutorial
				if t and t.ready and (game:cmd("Quests.Claim", { questId = t.questId })) then
					return t.questId
				end
				return nil
			end
			local function careAny(): boolean
				for id in game.state.herd.cows do
					for _, action in cfg.CareActions.list do
						if (game:cmd("Herd.Care", { cowId = id, actionId = action.id })) then
							return true
						end
					end
				end
				return false
			end
			-- the first three steps (first three minutes)
			T.expect((game:cmd("Herd.BuyCalf", { offerId = cheapestOffer(game) }))).toBe(true)
			game:advance(1)
			T.expect(claimTutorial()).toBe("tut.first_calf")
			for _ = 1, 3 do
				T.expect(careAny()).toBe(true)
			end
			game:advance(1)
			T.expect(claimTutorial()).toBe("tut.first_care")
			T.expect((game:cmd("Herd.BuyCalf", { offerId = cheapestOffer(game) }))).toBe(true)
			game:advance(1)
			T.expect(claimTutorial()).toBe("tut.second_calf")
			T.expect(game.now - START <= 180).toBe(true)

			-- from here a bot follows the guide but never presses "Got it" on a lesson (worst-case client)
			local lastAction = game.now
			local longest = 0
			local soldAt: number? = nil
			for _ = 1, 900 do
				local t = game.state.derived.quests.tutorial
				local step = if t then t.questId else ""
				local acted = false
				if claimTutorial() == "tut.first_sale" then
					soldAt = game.now
					acted = true
				elseif step == "tut.better_feed" then
					local cowId = next(game.state.herd.cows)
					acted = (game:cmd("Herd.SetFeed", { cowId = cowId, feedId = "auto" })) == true
				elseif step == "tut.care_effect" or step == "tut.first_finish" then
					acted = careAny()
				elseif step == "tut.first_sale" then
					acted = (game:cmd("Market.SellAllFinished", {})) == true
				end
				if t and t.ready then
					acted = true -- a claim is offered right now
				end
				if acted then
					longest = math.max(longest, game.now - lastAction)
					lastAction = game.now
				end
				if soldAt then
					break
				end
				game:advance(1)
			end
			T.expect(soldAt ~= nil).toBe(true)
			T.expect(longest <= 30).toBe(true)
		end)

		T.it("a lesson step is acknowledged by claiming it while current, and pays reputation only", function()
			local game = realGame(11)
			setTutorialStep(game, "tut.inspect_calf")
			game:advance(1)
			local dt = game.state.derived.quests.tutorial
			T.expect(dt.questId).toBe("tut.inspect_calf")
			T.expect(dt.ack).toBe(true)
			T.expect(dt.ready).toBe(false) -- the overlay points at the element, with "Got it"
			-- only the current lesson: a later lesson and an ordinary step cannot be acknowledged early
			local _, c1 = game:cmd("Quests.Claim", { questId = "tut.market_prices" })
			T.expect(c1).toBe("Locked")
			game:events()
			local yen = game.state.wallet.yen
			local okC, claim = game:cmd("Quests.Claim", { questId = "tut.inspect_calf" })
			T.expect(okC).toBe(true)
			T.expect(hasEvent(game:events(), "Quests.Completed", function(p)
				return p.questId == "tut.inspect_calf"
			end)).toBe(true)
			T.expect(claim.yen).toBe(0)
			T.expect(claim.rep > 0).toBe(true)
			T.expect(game.state.wallet.yen).toBe(yen)
			T.expect(claim.nextId).toBe("tut.better_feed")
			local _, again = game:cmd("Quests.Claim", { questId = "tut.inspect_calf" })
			T.expect(again).toBe("Invalid")
			-- the next step is a real action: claiming it before the feed choice is refused
			local _, c2 = game:cmd("Quests.Claim", { questId = "tut.better_feed" })
			T.expect(c2).toBe("NotReady")
		end)

		T.it("a lesson step completes by itself after the online fallback, never from time away", function()
			local game = realGame(11)
			setTutorialStep(game, "tut.market_prices")
			game:offline(3600)
			local _, _, ready = Quests.progress(game.state, game.sim.config, "tut.market_prices")
			T.expect(ready).toBe(false)
			game:advance(QuestDefs.ACK_FALLBACK_SECONDS + 2, 1)
			local _, _, ready2 = Quests.progress(game.state, game.sim.config, "tut.market_prices")
			T.expect(ready2).toBe(true)
		end)
	end)

	T.describe("Early game pacing (round G, decision E)", function()
		T.it("keeps daily quests closed until the second sale and minute 6, then counts from the opening", function()
			local game = realGame(11)
			local q = game.state.quests
			-- the set is drawn as before (same ctx.rng use as an ungated ranch) ...
			local open = newGame(11)
			T.expect(Util.count(q.daily.slots)).toBe(3)
			for key, slot in q.daily.slots do
				T.expect(slot.id).toBe(open.state.quests.daily.slots[key].id)
			end
			-- ... but locked
			game:advance(1)
			T.expect(game.state.derived.quests.daily.locked).toBe(true)
			T.expect(game.state.derived.quests.daily.unlock.soldNeeded).toBe(2)
			for key, slot in q.daily.slots do
				Stats.inc(game.state, QuestDefs.daily.byId[slot.id].stats[1], slot.target * 5)
			end
			game:advance(1)
			local ok, code = game:cmd("Quests.Claim", { questId = "daily.1" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Locked")
			local _, rcode = game:cmd("Quests.RerollDaily", { slot = 1 })
			T.expect(rcode).toBe("Locked")
			-- two sales, but the ranch is not 6 minutes old yet
			Stats.inc(game.state, "cows.sold", 2)
			game:advance(1)
			T.expect(Quests.dailyOpen(game.state, game.sim.config, game.now)).toBe(false)
			game:advance(360, 5)
			T.expect(Quests.dailyOpen(game.state, game.sim.config, game.now)).toBe(true)
			T.expect(game.state.derived.quests.daily.locked).toBe(false)
			-- progress made while closed does not count
			T.expect((game:cmd("Quests.Claim", { questId = "daily.1" }))).toBe(false)
			completeSlot(game, "1")
			game:advance(1)
			T.expect((game:cmd("Quests.Claim", { questId = "daily.1" }))).toBe(true)
		end)

		T.it("opens immediately for a ranch past its first session (Butchery built or a Legacy done)", function()
			local game = realGame(11, { unlockAll = true })
			game:advance(1)
			T.expect(Quests.dailyOpen(game.state, game.sim.config, game.now)).toBe(true)
			local vet = realGame(12)
			Stats.inc(vet.state, "prestige.count", 1)
			T.expect(Quests.dailyOpen(vet.state, vet.sim.config, vet.now)).toBe(true)
			local fresh = realGame(13)
			T.expect(Quests.dailyOpen(fresh.state, fresh.sim.config, fresh.now)).toBe(false)
		end)

		T.it("never offers more than three claims at once in the first ten minutes", function()
			local game = realGame(11)
			Stats.inc(game.state, "cows.bought", 12) -- tutorial step 1, ranch.1, cattle_buyer
			Stats.inc(game.state, "care.actions", 120) -- care.1, gentle_hands
			Stats.inc(game.state, "cows.finished", 12) -- finishing_school
			game:advance(301, 1) -- play5 gift
			local offers = game.state.derived.quests.offers
			T.expect(offers.early).toBe(true)
			T.expect(#offers.offered).toBe(3)
			T.expect(#offers.held >= 3).toBe(true)
			T.expect(offers.offered[1]).toBe("quest:tut.first_calf")
			T.expect(offers.offered[2]).toBe("login")
			T.expect(readyCount(game) <= 3).toBe(true)
			T.expect(game.state.derived.daily.canClaim).toBe(true)
			T.expect(game.state.derived.achievements.list.cattle_buyer.held).toBe(true)
			T.expect(game.state.derived.achievements.list.cattle_buyer.ready).toBe(false)
			-- claiming frees a slot for the next item in line
			T.expect((game:cmd("Quests.Claim", { questId = "tut.first_calf" }))).toBe(true)
			T.expect((game:cmd("Daily.Claim", {}))).toBe(true)
			game:advance(1)
			T.expect(readyCount(game) <= 3).toBe(true)
			T.expect(#game.state.derived.quests.offers.offered).toBe(3)
			-- a held claim is presentation only: the command still pays the same reward
			T.expect((game:cmd("Achievements.Claim", { id = "cattle_buyer" }))).toBe(true)
			-- after ten minutes everything is offered
			game:advance(600, 10)
			T.expect(game.state.derived.quests.offers.early).toBe(false)
			T.expect(#game.state.derived.quests.offers.held).toBe(0)
			T.expect(game.state.derived.achievements.list.finishing_school.ready).toBe(true)
		end)

		T.it("offers the side quest the tutorial asks for before anything else", function()
			local game = realGame(11)
			Stats.inc(game.state, "cows.bought", 12)
			Stats.inc(game.state, "care.actions", 120)
			setTutorialStep(game, "tut.quest_board")
			game:advance(1)
			local offers = game.state.derived.quests.offers
			T.expect(offers.early).toBe(true)
			T.expect(offers.offered[1]).toBe("quest:ranch.1")
			T.expect(offers.offered[2]).toBe("login")
			T.expect(game.state.derived.quests.lines.ranch.ready).toBe(true)
		end)
	end)

	T.describe("Tutorial order versions (round G, save compatibility)", function()
		local function oldSave(idx: any, claims: number): any
			local game = realGame(11)
			game:advance(1)
			local st = Util.deepCopy(game.state)
			st.quests.tutorialVersion = nil
			st.quests.lines.tutorial = { idx = idx, base = 0, done = false }
			st.stats["quests.tutorial"] = claims
			return game, st
		end

		T.it("maps a save on the version-1 order by quest id and credits the inserted steps it passed", function()
			local game, st = oldSave(9, 8) -- version 1 step 9 = tut.quest_board
			game.sim:prepare(st, START + 60)
			T.expect(st.quests.tutorialVersion).toBe(QuestDefs.TUTORIAL_VERSION)
			T.expect(st.quests.lines.tutorial.idx).toBe(QuestDefs.quests["tut.quest_board"].index)
			T.expect(Stats.get(st, "quests.tutorial")).toBe(QuestDefs.quests["tut.quest_board"].index - 1)
			local again = Util.deepCopy(st)
			game.sim:prepare(again, START + 120)
			T.expect(again.quests.lines.tutorial.idx).toBe(st.quests.lines.tutorial.idx)
			T.expect(Stats.get(again, "quests.tutorial")).toBe(Stats.get(st, "quests.tutorial"))
		end)

		T.it("keeps a finished tutorial finished and the Graduate achievement reachable", function()
			local game, st = oldSave(31, 30)
			game.sim:prepare(st, START + 60)
			T.expect(st.quests.lines.tutorial.idx).toBe(#QuestDefs.tutorial.quests + 1)
			T.expect(Stats.get(st, "quests.tutorial")).toBe(#QuestDefs.tutorial.quests)
		end)

		T.it("rebuilds an unreadable old record from the claim ledger, and leaves a save that never started alone", function()
			local game, st = oldSave(0 / 0, 10) -- ten claims on version 1: the next step was tut.five_sold
			game.sim:prepare(st, START + 60)
			T.expect(st.quests.lines.tutorial.idx).toBe(QuestDefs.quests["tut.five_sold"].index)
			local game2, st2 = oldSave(1, 0)
			game2.sim:prepare(st2, START + 60)
			T.expect(st2.quests.lines.tutorial.idx).toBe(1)
			T.expect(Stats.get(st2, "quests.tutorial")).toBe(0)
		end)
	end)

	T.describe("No tutorial step asks for something the game refuses (round H, ORCH)", function()
		-- What a step's own text tells the player about a refusal: "save" covers the price (the Upgrade button
		-- shows it); nothing in a step text announces a hidden level requirement or a locked system.
		local function stepExplains(questId: string, code: string): boolean
			local desc = string.lower(QuestDefs.quests[questId].desc)
			if code == "InsufficientFunds" then
				return string.find(desc, "save", 1, true) ~= nil
			end
			return false
		end

		local function walkFirstSession(seed: number)
			local game = realGame(seed)
			local cfg = game.sim.config
			local finalIdx = QuestDefs.quests["tut.five_sold"].index
			local refusedFor: { [string]: number } = {} -- questId -> seconds current while refused, unexplained
			local longest: { [string]: number } = {} -- questId -> longest continuous unexplained refusal
			local refusedCode: { [string]: string } = {}
			local facilitySteps: { [string]: boolean } = {}
			local function careAny(): boolean
				for id in game.state.herd.cows do
					for _, action in cfg.CareActions.list do
						if (game:cmd("Herd.Care", { cowId = id, actionId = action.id })) then
							return true
						end
					end
				end
				return false
			end
			for _ = 1, 5400 do
				local prog = game.state.quests.lines.tutorial
				if prog.idx > finalIdx then
					break
				end
				local t = game.state.derived.quests.tutorial
				local step = if t then t.questId else ""
				-- a guided player: claims (and presses "Got it" on lessons), sells, keeps calves and does the step
				if t and (t.ready or t.ack) then
					game:cmd("Quests.Claim", { questId = step })
				end
				game:cmd("Market.SellAllFinished", {})
				local q = QuestDefs.quests[step]
				local stat = if q then q.objective.stats[1] else ""
				local facilityId = if string.sub(stat, 1, 9) == "facility." then string.sub(stat, 10) else nil
				local refusedNow: string? = nil
				if facilityId and q then
					facilitySteps[step] = true
					local ok, code = game:cmd("Facilities.Upgrade", { facilityId = facilityId })
					if not ok and not stepExplains(step, code) then
						refusedNow = code
					end
				end
				-- keep earning: buy calves into free pens, but not while saving for the step's building
				if facilityId == nil or Util.count(game.state.herd.cows) == 0 then
					game:cmd("Herd.BuyCalf", { offerId = cheapestOffer(game) })
				end
				if step == "tut.better_feed" then
					game:cmd("Herd.SetFeed", { cowId = next(game.state.herd.cows), feedId = "auto" })
				elseif step == "tut.first_care" or step == "tut.care_effect" then
					careAny()
				elseif step == "tut.quest_board" then
					for _, entry in game.state.derived.quests.lines do
						if entry.ready and entry.questId then
							game:cmd("Quests.Claim", { questId = entry.questId })
						end
					end
				elseif step == "tut.daily_gift" then
					game:cmd("Daily.Claim", {})
				end
				if refusedNow then
					refusedFor[step] = (refusedFor[step] or 0) + 1
					refusedCode[step] = refusedNow
					longest[step] = math.max(longest[step] or 0, refusedFor[step])
				elseif step ~= "" then
					refusedFor[step] = 0
				end
				game:advance(1)
			end
			-- the walk reached the end of the first session and met both Pens steps on the way
			T.expect(game.state.quests.lines.tutorial.idx > finalIdx).toBe(true)
			T.expect(facilitySteps["tut.first_upgrade"]).toBe(true)
			T.expect(facilitySteps["tut.more_pens"]).toBe(true)
			for questId, secs in longest do
				if secs > 30 then
					error(string.format("seed %d: %s was current %d s while Facilities.Upgrade refused it (%s)", seed, questId, secs, refusedCode[questId] or "?"))
				end
			end
		end

		T.it("every facility step of the first session is doable when it is current (no hidden refusal over 30 s)", function()
			-- several seeds: calf offers, star ratings and finishing times differ (E1 saw a slow 2-star second calf)
			for _, seed in { 11, 5, 29, 404 } do
				walkFirstSession(seed)
			end
		end)

		T.it("each Pens step comes after the steps that meet its level requirement", function()
			local pens = (Config.Facilities :: any).byId.pens
			for _, id in { "tut.first_upgrade", "tut.more_pens" } do
				local q = QuestDefs.quests[id]
				local req = pens.levels[q.objective.target].requirement
				local need = if req and req.run then (req.run["cows.finished"] or 0) else 0
				-- the latest earlier step that guarantees finished cattle this run (sold implies finished)
				local guaranteed = 0
				for i = 1, q.index - 1 do
					local o = QuestDefs.tutorial.quests[i].objective
					local s = o.stats[1]
					if o.mode == "reach" and #o.stats == 1 and (s == "cows.finished" or s == "cows.sold") and (o.scope or "run") == "run" then
						guaranteed = math.max(guaranteed, o.target)
					end
				end
				T.expect(guaranteed >= need).toBe(true)
			end
		end)
	end)
end
