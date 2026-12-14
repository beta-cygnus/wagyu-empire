--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Research = require("../../src/shared/Core/Systems/Research")
local ResearchTree = require("../../src/shared/Config/ResearchTree")
local Stats = require("../../src/shared/Core/Stats")
local Mods = require("../../src/shared/Core/Mods")
local Unlocks = require("../../src/shared/Core/Unlocks")
local Wallet = require("../../src/shared/Core/Wallet")
local KitMath = require("../../src/client/UI/Kit/KitMath")

local T1 = "hus_gentle_handling" -- husbandry tier 1 (90 s)
local T2 = "hus_pasture_rotation" -- husbandry tier 2 (150 s), needs T1
local T3 = "hus_calf_scouting" -- husbandry tier 3, needs institute level 2

local function findEvent(events: { any }, name: string): any
	for _, e in events do
		if e.name == name then
			return e
		end
	end
	return nil
end

local function testCtx(game: any): any
	return {
		now = game.now,
		dt = 0,
		offline = false,
		server = true,
		rng = nil,
		config = game.sim.config,
		emit = function(_name: string, _payload: any) end,
	}
end

local function labGame(yen: number?, institute: number?): any
	local game = Helpers.newGame({ yen = yen or 1000000000 })
	game:unlock("sys.facilities")
	game:unlock("sys.research")
	local level = institute or 1
	game.state.facilities.levels.research_institute = level
	Stats.max(game.state, "facility.research_institute", level)
	Mods.invalidate(game.state)
	game:advance(1)
	return game
end

return function(T: TestKit.T)
	T.describe("ResearchTree config", function()
		T.it("has at least 28 techs in four branches with valid prerequisites", function()
			T.expect(#ResearchTree.list >= 28).toBe(true)
			T.expect(#ResearchTree.branches).toBe(4)
			local perBranch: { [string]: number } = {}
			for _, tech in ResearchTree.list do
				T.expect(ResearchTree.branchById[tech.branch]).never.toBeNil()
				perBranch[tech.branch] = (perBranch[tech.branch] or 0) + 1
				T.expect(tech.cost > 0 and tech.duration > 0).toBe(true)
				T.expect(#tech.mods + #tech.unlocks > 0).toBe(true)
				T.expect(#tech.name > 0 and #tech.desc > 0).toBe(true)
				for _, p in tech.prereqs do
					local pre = ResearchTree.byId[p]
					T.expect(pre).never.toBeNil()
					T.expect(pre.tier <= tech.tier).toBe(true)
					T.expect(p).never.toBe(tech.id)
				end
			end
			for _, b in ResearchTree.branches do
				T.expect((perBranch[b.id] or 0) >= 7).toBe(true)
			end
		end)

		T.it("has no prerequisite cycles", function()
			local state: { [string]: number } = {}
			local function visit(id: string): boolean
				if state[id] == 1 then
					return false
				end
				if state[id] == 2 then
					return true
				end
				state[id] = 1
				for _, p in ResearchTree.byId[id].prereqs do
					if not visit(p) then
						return false
					end
				end
				state[id] = 2
				return true
			end
			for _, tech in ResearchTree.list do
				T.expect(visit(tech.id)).toBe(true)
			end
		end)

		T.it("has readable text for every unlock flag", function()
			for _, tech in ResearchTree.list do
				T.expect(type(tech.unlockText)).toBe("table")
				for _, flag in tech.unlocks do
					local text = tech.unlockText[flag]
					T.expect(type(text)).toBe("string")
					T.expect(#text > 0).toBe(true)
				end
			end
			T.expect(ResearchTree.unlockTextFor("sys.retail")).toBe("Unlocks the Farm Shop")
			T.expect(ResearchTree.unlockTextFor("feed.soy_corn")).toBe("Unlocks the Soy corn feed")
			T.expect(ResearchTree.unlockTextFor("perm.bigBarn")).toBe("New unlock: Big Barn")
			T.expect(ResearchTree.unlockTextFor("plain")).toBe("New unlock: Plain")
		end)
	end)

	T.describe("Research.Start", function()
		T.it("is locked without sys.research", function()
			local game = Helpers.newGame({ yen = 1000000000 })
			local ok, code = game:cmd("Research.Start", { techId = T1 })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Locked")
		end)

		T.it("queues a tech and charges its price", function()
			local game = labGame()
			game:events()
			local spent = Stats.get(game.state, "yen.spent")
			local ok, res = game:cmd("Research.Start", { techId = T1 })
			T.expect(ok).toBe(true)
			T.expect(res.position).toBe(1)
			T.expect(res.cost).toBe(ResearchTree.byId[T1].cost)
			-- round F: the price is parked (refundable), not yet spent
			T.expect(Stats.get(game.state, "yen.spent") - spent).toBe(0)
			T.expect(game.state.research.queue[1].paid).toBe(res.cost)
			T.expect(game.state.research.queue[1].parked).toBe(true)
			T.expect(Research.isQueued(game.state, T1)).toBe(true)
			T.expect(findEvent(game:events(), "Research.Queued")).never.toBeNil()
		end)

		T.it("completes after its duration, grants the flag and the modifiers", function()
			local game = labGame()
			local before = game:mod("cattle.stressGain", 1)
			game:cmd("Research.Start", { techId = T1 })
			game:events()
			game:advance(ResearchTree.byId[T1].duration - 5)
			T.expect(Research.isDone(game.state, T1)).toBe(false)
			game:advance(6)
			T.expect(Research.isDone(game.state, T1)).toBe(true)
			T.expect(Unlocks.has(game.state, "tech." .. T1)).toBe(true)
			T.expect(Stats.get(game.state, "research.completed")).toBe(1)
			T.expect(game:mod("cattle.stressGain", 1) < before).toBe(true)
			T.expect(#game.state.research.queue).toBe(0)
			local e = findEvent(game:events(), "Research.Completed")
			T.expect(e).never.toBeNil()
			T.expect(e.payload.techId).toBe(T1)
		end)

		T.it("allows queueing behind a queued prerequisite and runs them in order", function()
			local game = labGame()
			T.expect((game:cmd("Research.Start", { techId = T1 }))).toBe(true)
			local ok = game:cmd("Research.Start", { techId = T2 })
			T.expect(ok).toBe(true)
			game:advance(ResearchTree.byId[T1].duration + ResearchTree.byId[T2].duration + 2)
			T.expect(Research.isDone(game.state, T1)).toBe(true)
			T.expect(Research.isDone(game.state, T2)).toBe(true)
		end)

		T.it("rejects missing prerequisites and institute requirements", function()
			local game = labGame()
			local ok, code = game:cmd("Research.Start", { techId = T2 })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Requirements")
			game.state.research.done[T1] = true
			game.state.research.done[T2] = true
			local ok2, code2 = game:cmd("Research.Start", { techId = T3 })
			T.expect(ok2).toBe(false)
			T.expect(code2).toBe("Requirements")
		end)

		T.it("rejects duplicates, finished techs, a full queue and empty wallets", function()
			local game = labGame()
			game:cmd("Research.Start", { techId = T1 })
			local okDup, codeDup = game:cmd("Research.Start", { techId = T1 })
			T.expect(okDup).toBe(false)
			T.expect(codeDup).toBe("Busy")
			for _, id in { "nut_feed_ratios", "cra_knife_skills", "com_auction_savvy", T2 } do
				T.expect((game:cmd("Research.Start", { techId = id }))).toBe(true)
			end
			local okFull, codeFull = game:cmd("Research.Start", { techId = "nut_rice_straw" })
			T.expect(okFull).toBe(false)
			T.expect(codeFull).toBe("Full")

			local done = labGame()
			done.state.research.done[T1] = true
			local okDone, codeDone = done:cmd("Research.Start", { techId = T1 })
			T.expect(okDone).toBe(false)
			T.expect(codeDone).toBe("Invalid")

			local poor = labGame(0)
			local okPoor, codePoor = poor:cmd("Research.Start", { techId = T1 })
			T.expect(okPoor).toBe(false)
			T.expect(codePoor).toBe("InsufficientFunds")
			T.expect(#poor.state.research.queue).toBe(0)
			T.expect(Wallet.balance(poor.state) >= 0).toBe(true)
		end)

		T.it("rejects hostile args", function()
			local game = labGame()
			local bad: { any } = { {}, { techId = 3 }, { techId = "" }, { techId = string.rep("z", 999) }, { techId = 0 / 0 } }
			for _, args in bad do
				for _, cmd in { "Research.Start", "Research.Cancel", "Research.Prioritize" } do
					local ok, code = game:cmd(cmd, args)
					T.expect(ok).toBe(false)
					T.expect(code).toBe("BadArgs")
				end
			end
			local ok, code = game:cmd("Research.Start", { techId = "cold_fusion" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("NotFound")
		end)
	end)

	T.describe("Research.Cancel and Prioritize", function()
		T.it("refunds in full before work starts", function()
			local game = labGame()
			game:cmd("Research.Start", { techId = T1 })
			game:cmd("Research.Start", { techId = T2 })
			game:advance(5)
			local ok, res = game:cmd("Research.Cancel", { techId = T2 })
			T.expect(ok).toBe(true)
			T.expect(res.refund).toBe(ResearchTree.byId[T2].cost)
			T.expect(Research.isQueued(game.state, T2)).toBe(false)
			T.expect(Research.isQueued(game.state, T1)).toBe(true)
		end)

		T.it("refunds half once started and cascades to dependents", function()
			local game = labGame()
			game:cmd("Research.Start", { techId = T1 })
			game:cmd("Research.Start", { techId = T2 })
			game:advance(10)
			local balance = Wallet.balance(game.state)
			local ok, res = game:cmd("Research.Cancel", { techId = T1 })
			T.expect(ok).toBe(true)
			local expected = math.floor(ResearchTree.byId[T1].cost * 0.5 + 0.5) + ResearchTree.byId[T2].cost
			T.expect(res.refund).toBe(expected)
			T.expect(#res.cancelled).toBe(2)
			T.expect(#game.state.research.queue).toBe(0)
			T.expect(Wallet.balance(game.state) - balance).toBe(expected)
		end)

		T.it("cancelling something not queued is NotFound", function()
			local game = labGame()
			local ok, code = game:cmd("Research.Cancel", { techId = T1 })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("NotFound")
		end)

		T.it("prioritize moves a tech to the front", function()
			local game = labGame()
			game:cmd("Research.Start", { techId = T1 })
			game:cmd("Research.Start", { techId = "nut_feed_ratios" })
			local ok = game:cmd("Research.Prioritize", { techId = "nut_feed_ratios" })
			T.expect(ok).toBe(true)
			T.expect(game.state.research.queue[1].id).toBe("nut_feed_ratios")
			local ok2, code2 = game:cmd("Research.Prioritize", { techId = T2 })
			T.expect(ok2).toBe(false)
			T.expect(code2).toBe("NotFound")
		end)
	end)

	T.describe("Research timing", function()
		T.it("progresses the same for any step size, carrying leftover time", function()
			local a = labGame()
			local b = labGame()
			for _, g in { a, b } do
				g:cmd("Research.Start", { techId = T1 })
				g:cmd("Research.Start", { techId = T2 })
			end
			a:advance(200, 1)
			b:advance(200, 10)
			T.expect(Research.isDone(a.state, T1)).toBe(true)
			T.expect(Research.isDone(b.state, T1)).toBe(true)
			T.expect(a.state.research.queue[1].progress).toBeCloseTo(b.state.research.queue[1].progress, 0.01)
		end)

		T.it("runs two techs in parallel with two slots", function()
			local game = labGame(nil, 4) -- institute level 4 adds a research slot
			T.expect(Research.slots(game.state, game.sim.config)).toBe(2)
			game:cmd("Research.Start", { techId = T1 })
			game:cmd("Research.Start", { techId = "nut_feed_ratios" })
			local speed = Research.speed(game.state, game.sim.config)
			game:advance(math.ceil(90 / speed) + 1)
			T.expect(Research.isDone(game.state, T1)).toBe(true)
			T.expect(Research.isDone(game.state, "nut_feed_ratios")).toBe(true)
		end)

		T.it("exposes queue and tech status in state.derived", function()
			local game = labGame()
			game:cmd("Research.Start", { techId = T1 })
			game:advance(1)
			local d = game.state.derived.research
			T.expect(d.unlocked).toBe(true)
			T.expect(#d.queue).toBe(1)
			T.expect(d.queue[1].active).toBe(true)
			T.expect(d.techs[T1].status).toBe("queued")
			-- T2's prerequisite is queued, so T2 may be queued behind it; T3 needs institute level 2
			T.expect(d.techs[T2].status).toBe("available")
			T.expect(d.techs[T3].status).toBe("locked")
			T.expect(#d.techs[T3].missing > 0).toBe(true)
			T.expect(d.techs["nut_feed_ratios"].status).toBe("available")
			T.expect(d.total).toBe(#ResearchTree.list)
			for _, tech in ResearchTree.list do
				T.expect(type(d.techs[tech.id].unlockEffects)).toBe("table")
				T.expect(#d.techs[tech.id].unlockEffects).toBe(#tech.unlocks)
			end
		end)
	end)

	T.describe("Research lifecycle", function()
		T.it("init repairs junk, re-grants flags and is idempotent", function()
			local game = labGame()
			game.state.research = {
				done = { [T1] = true, ghost = true, [T2] = "yes" },
				queue = { { id = T2, progress = 1e9, paid = -5 }, { id = T2, progress = 0, paid = 1 }, "junk", { id = "nope" } },
			}
			local ctx = testCtx(game)
			Research.init(game.state, ctx)
			local r = game.state.research
			T.expect(r.done[T1]).toBe(true)
			T.expect(r.done.ghost).toBeNil()
			T.expect(r.done[T2]).toBeNil()
			T.expect(#r.queue).toBe(1)
			T.expect(r.queue[1].progress).toBe(ResearchTree.byId[T2].duration)
			T.expect(r.queue[1].paid).toBe(0)
			T.expect(Unlocks.has(game.state, "tech." .. T1)).toBe(true)
			local copy = { done = table.clone(r.done), queue = { table.clone(r.queue[1]) } }
			Research.init(game.state, ctx)
			T.expect(game.state.research).toEqual(copy)
		end)

		T.it("init clamps a loaded 'paid' to the tech's price so Cancel never refunds more than it cost", function()
			local game = labGame(0)
			game.state.research.queue = {
				{ id = T1, progress = 0, paid = 1e12 },
				{ id = T2, progress = 5, paid = 1e12 },
			}
			Research.init(game.state, testCtx(game))
			local q = game.state.research.queue
			T.expect(q[1].paid).toBe(ResearchTree.byId[T1].cost)
			T.expect(q[2].paid).toBe(ResearchTree.byId[T2].cost)
			local before = Wallet.balance(game.state)
			local ok, res = game:cmd("Research.Cancel", { techId = T1 })
			T.expect(ok).toBe(true)
			-- cancelling T1 also cancels T2 (depends on it): full T1 price + half of T2's (it had progress)
			local expected = ResearchTree.byId[T1].cost + math.floor(ResearchTree.byId[T2].cost * 0.5 + 0.5)
			T.expect(res.refund).toBe(expected)
			T.expect(Wallet.balance(game.state) - before).toBe(expected)
		end)

		T.it("resets on prestige", function()
			local game = labGame()
			game:cmd("Research.Start", { techId = T1 })
			game:advance(100)
			game.sim:prestigeReset(game.state, game.now)
			T.expect(Research.isDone(game.state, T1)).toBe(false)
			T.expect(#game.state.research.queue).toBe(0)
		end)

		T.it("is deterministic", function()
			local function run(): any
				local game = Helpers.newGame({ seed = 11, now = 3000000, yen = 900000000 })
				game:unlock("sys.research")
				game.state.facilities.levels.research_institute = 2
				Stats.max(game.state, "facility.research_institute", 2)
				Mods.invalidate(game.state)
				game:cmd("Research.Start", { techId = T1 })
				game:cmd("Research.Start", { techId = T2 })
				game:advance(400, 3)
				game:cmd("Research.Start", { techId = T3 })
				game:advance(100)
				return game.state
			end
			T.expect(run()).toEqual(run())
		end)
	end)

	T.describe("Research round D", function()
		T.it("uses only icons the real engine renders (no U+FE0F, no ZWJ, nothing newer than Unicode 12)", function()
			for _, tech in ResearchTree.list do
				T.expect(KitMath.glyphIssues(tech.icon)).toEqual({})
				T.expect(KitMath.glyphIssues(tech.name .. " " .. tech.desc)).toEqual({})
			end
			for _, b in ResearchTree.branches do
				T.expect(KitMath.glyphIssues(b.icon .. " " .. b.name .. " " .. b.desc)).toEqual({})
			end
		end)

		T.it("derive estimates each tech's yen/min and payback at the current income", function()
			local game = labGame()
			game.state.wallet.incomeEma = 100000 -- test setup: 100k yen/min
			Research.derive(game.state, testCtx(game))
			local d = game.state.derived.research
			T.expect(d.incomePerMin).toBe(100000)
			-- Auction Savvy: +5% auction prices at 70% of income through auction = 3,500 yen/min
			local savvy = d.techs.com_auction_savvy
			T.expect(savvy.gainPerMin).toBe(3500)
			T.expect(savvy.paybackMin).toBeCloseTo(math.round(ResearchTree.byId.com_auction_savvy.cost / 3500 * 10) / 10, 0.01)
			-- Cold Chain adds storage only: not priced in yen/min, so no payback
			T.expect(d.techs.cra_cold_chain.gainPerMin).toBe(0)
			T.expect(d.techs.cra_cold_chain.paybackMin).toBeNil()
		end)
	end)

	T.describe("Research round F", function()
		T.it("a queued price counts as spent only when the tech finishes", function()
			local game = labGame()
			local spent = Stats.get(game.state, "yen.spent")
			local runSpent = Stats.getRun(game.state, "yen.spent")
			local balance = Wallet.balance(game.state)
			T.expect((game:cmd("Research.Start", { techId = T1 }))).toBe(true)
			T.expect(balance - Wallet.balance(game.state)).toBe(ResearchTree.byId[T1].cost)
			T.expect(Stats.get(game.state, "yen.spent")).toBe(spent)
			game:advance(ResearchTree.byId[T1].duration + 2)
			T.expect(Research.isDone(game.state, T1)).toBe(true)
			T.expect(Stats.get(game.state, "yen.spent") - spent).toBe(ResearchTree.byId[T1].cost)
			T.expect(Stats.getRun(game.state, "yen.spent") - runSpent).toBe(ResearchTree.byId[T1].cost)
		end)

		T.it("a cancel counts only the yen it keeps (half of a started tech, nothing of an unstarted one)", function()
			local game = labGame()
			local spent = Stats.get(game.state, "yen.spent")
			game:cmd("Research.Start", { techId = T1 })
			game:cmd("Research.Start", { techId = T2 })
			game:advance(10) -- T1 has progress, T2 (waiting for T1) has none
			local ok, res = game:cmd("Research.Cancel", { techId = T1 })
			T.expect(ok).toBe(true)
			local c1, c2 = ResearchTree.byId[T1].cost, ResearchTree.byId[T2].cost
			T.expect(res.refund).toBe(math.floor(c1 * 0.5 + 0.5) + c2)
			T.expect(Stats.get(game.state, "yen.spent") - spent).toBe(c1 + c2 - res.refund)
			-- an unstarted cancel changes nothing
			local mid = Stats.get(game.state, "yen.spent")
			game:cmd("Research.Start", { techId = "nut_feed_ratios" })
			game:cmd("Research.Start", { techId = "cra_knife_skills" })
			T.expect((game:cmd("Research.Cancel", { techId = "cra_knife_skills" }))).toBe(true)
			T.expect(Stats.get(game.state, "yen.spent")).toBe(mid)
		end)

		T.it("queue-and-cancel cannot reach a spend achievement (Big Spender) without spending", function()
			local game = labGame()
			local target = nil
			for _, def in game.sim.config.AchievementDefs.list do
				if def.id == "big_spender" then
					target = def.tiers[1].target
				end
			end
			T.expect(target).never.toBeNil()
			-- one yen short of the first tier, then park far more than one yen in the queue
			Stats.inc(game.state, "yen.spent", target - 1 - Stats.get(game.state, "yen.spent"))
			for _, id in { T1, "nut_feed_ratios", "cra_knife_skills", "com_auction_savvy" } do
				T.expect((game:cmd("Research.Start", { techId = id }))).toBe(true)
			end
			game:advance(1, 1)
			T.expect(Stats.get(game.state, "yen.spent")).toBe(target - 1)
			local ok, code = game:cmd("Achievements.Claim", { id = "big_spender" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("NotReady")
			for _, id in { "com_auction_savvy", "cra_knife_skills", "nut_feed_ratios" } do
				game:cmd("Research.Cancel", { techId = id })
			end
			-- finishing the remaining tech really spends its price: now the tier is earned
			game:advance(ResearchTree.byId[T1].duration + 2)
			T.expect(Research.isDone(game.state, T1)).toBe(true)
			T.expect(Stats.get(game.state, "yen.spent")).toBe(target - 1 + ResearchTree.byId[T1].cost)
			T.expect((game:cmd("Achievements.Claim", { id = "big_spender" }))).toBe(true)
		end)

		T.it("a Legacy reset forfeits the queue: its parked prices join lifetime yen.spent", function()
			local game = labGame()
			local spent = Stats.get(game.state, "yen.spent")
			game:cmd("Research.Start", { techId = T1 })
			game.sim:prestigeReset(game.state, game.now)
			T.expect(Stats.get(game.state, "yen.spent") - spent).toBe(ResearchTree.byId[T1].cost)
			T.expect(#game.state.research.queue).toBe(0)
		end)

		T.it("loads a save queued before round F (no 'parked' field) with the old accounting, never twice", function()
			local c1 = ResearchTree.byId[T1].cost
			local cN = ResearchTree.byId.nut_feed_ratios.cost
			local game = labGame()
			-- the old Start charged the price AND counted it in yen.spent at once
			Stats.inc(game.state, "yen.spent", c1 + cN)
			game.state.research.queue = { { id = T1, progress = 0, paid = c1 }, { id = "nut_feed_ratios", progress = 0, paid = cN } }
			local save = game:copy()
			game.state = game.sim:prepare(save, game.now)
			game:events()
			T.expect(game.state.research.queue[1].parked).toBeNil()
			local spent = Stats.get(game.state, "yen.spent")
			local balance = Wallet.balance(game.state)
			-- cancel an old item: full refund, taken back off yen.spent (as before round F)
			local ok, res = game:cmd("Research.Cancel", { techId = "nut_feed_ratios" })
			T.expect(ok).toBe(true)
			T.expect(res.refund).toBe(cN)
			T.expect(Wallet.balance(game.state) - balance).toBe(cN)
			T.expect(spent - Stats.get(game.state, "yen.spent")).toBe(cN)
			-- finish an old item: already counted, so yen.spent does not move again
			local before = Stats.get(game.state, "yen.spent")
			game:advance(ResearchTree.byId[T1].duration + 2)
			T.expect(Research.isDone(game.state, T1)).toBe(true)
			T.expect(Stats.get(game.state, "yen.spent")).toBe(before)
		end)

		T.it("a save listing a finished tech without its prerequisites loads it as not researched", function()
			local game = labGame(nil, 2)
			local save = game:copy()
			save.research.done[T2] = true -- T1 (its prerequisite) was never finished
			save.research.done[T3] = true -- builds on T2
			save.unlocks["tech." .. T2] = true -- a stale flag must not survive either
			game.state = game.sim:prepare(save, game.now)
			game:events()
			T.expect(Research.isDone(game.state, T2)).toBe(false)
			T.expect(Research.isDone(game.state, T3)).toBe(false)
			T.expect(Unlocks.has(game.state, "tech." .. T2)).toBe(false)
			T.expect(Unlocks.has(game.state, "tech." .. T3)).toBe(false)
			game:advance(1)
			T.expect(game.state.derived.research.techs[T2].status).toBe("locked")
			-- a consistent chain loads unchanged
			local ok = labGame(nil, 2)
			local good = ok:copy()
			good.research.done[T1] = true
			good.research.done[T2] = true
			ok.state = ok.sim:prepare(good, ok.now)
			T.expect(Research.isDone(ok.state, T1)).toBe(true)
			T.expect(Research.isDone(ok.state, T2)).toBe(true)
			T.expect(Unlocks.has(ok.state, "tech." .. T2)).toBe(true)
		end)
	end)
end
