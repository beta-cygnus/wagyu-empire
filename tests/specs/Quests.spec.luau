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

local function newGame(seed: number?): any
	return Helpers.newGame({ seed = seed or 11, now = START })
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
		T.it("tells the player to finish more cattle when a tutorial facility level needs them", function()
			local Facilities = require("../../src/shared/Config/Facilities") :: any
			local steps = QuestDefs.tutorial.quests
			local guaranteed = 0
			local checked = 0
			for _, q in steps do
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
						checked += 1
						T.expect(string.find(string.lower(q.desc), "finish", 1, true) ~= nil).toBe(true)
					end
				end
				if stat == "cows.finished" or stat == "cows.sold" then
					guaranteed = math.max(guaranteed, q.objective.target)
				end
			end
			T.expect(checked >= 1).toBe(true)
			T.expect(string.find(QuestDefs.quests["tut.more_pens"].desc, "second animal", 1, true) ~= nil).toBe(true)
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
			T.expect(QuestDefs.quests["tut.first_calf"].reward.yenMinutes).toBeCloseTo(0.25, 1e-9)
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
			local cfg = table.clone(Config) :: any
			cfg.QuestDefs = table.clone(Config.QuestDefs)
			cfg.QuestDefs.MAX_CLAIM_YEN_MINUTES = 0.1
			local game = Helpers.newGame({ seed = 11, now = START, config = cfg })
			Stats.inc(game.state, "cows.bought", 1)
			game:advance(1)
			local rate = Rewards.incomeRate(game.state, cfg)
			local yenBefore = game.state.wallet.yen
			local ok, res = game:cmd("Quests.Claim", { questId = "tut.first_calf" })
			T.expect(ok).toBe(true)
			T.expect(res.reward.yenMinutes).toBeCloseTo(0.1, 1e-9)
			T.expect(math.abs(res.yen - 0.1 * rate) <= 1).toBe(true)
			T.expect(game.state.wallet.yen - yenBefore).toBe(res.yen)
		end)

		T.it("caps the daily bonus claim", function()
			local cfg = table.clone(Config) :: any
			cfg.QuestDefs = table.clone(Config.QuestDefs)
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
end
