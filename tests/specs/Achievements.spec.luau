--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Stats = require("../../src/shared/Core/Stats")
local Util = require("../../src/shared/Core/Util")
local Achievements = require("../../src/shared/Core/Systems/Achievements")
local AchievementDefs = require("../../src/shared/Config/AchievementDefs")
local QuestDefs = require("../../src/shared/Config/QuestDefs")
local Config = require("../../src/shared/Config/Config") :: any

local START = 86400 * 20000 + 3600

local function newGame(): any
	return Helpers.newGame({ seed = 9, now = START })
end

local function countEvents(events: { any }, name: string, id: string?): number
	local n = 0
	for _, e in events do
		if e.name == name and (id == nil or (e.payload and e.payload.id == id)) then
			n += 1
		end
	end
	return n
end

return function(T: TestKit.T)
	T.describe("AchievementDefs content", function()
		T.it("ships at least 45 achievements, most of them tiered", function()
			T.expect(#AchievementDefs.list >= 45).toBe(true)
			local tiered = 0
			local seen: { [string]: boolean } = {}
			local total = 0
			for i, def in AchievementDefs.list do
				T.expect(seen[def.id]).toBeNil()
				seen[def.id] = true
				T.expect(def.order).toBe(i)
				T.expect(AchievementDefs.byId[def.id]).toBe(def)
				T.expect(string.match(def.id, "^[%w_%-:%.]+$") ~= nil).toBe(true)
				T.expect(#def.stats >= 1).toBe(true)
				T.expect(#def.tiers >= 1).toBe(true)
				if #def.tiers == 3 then
					tiered += 1
				end
				for k = 2, #def.tiers do
					T.expect(def.tiers[k].target > def.tiers[k - 1].target).toBe(true)
				end
				total += #def.tiers
			end
			T.expect(tiered * 2 > #AchievementDefs.list).toBe(true)
			T.expect(AchievementDefs.TOTAL_TIERS).toBe(total)
		end)
	end)

	T.describe("Achievements", function()
		T.it("initialises an empty lifetime slice", function()
			local game = newGame()
			local a = game.state.achievements
			T.expect(Util.count(a.unlocked)).toBe(0)
			T.expect(Util.count(a.claimed)).toBe(0)
			T.expect(a.claimedTiers).toBe(0)
		end)

		T.it("unlocks tiers from lifetime stats and announces each tier", function()
			local game = newGame()
			Stats.inc(game.state, "cows.bought", 10)
			game:events()
			game:advance(1)
			T.expect(game.state.achievements.unlocked.cattle_buyer).toBe(1)
			local events = game:events()
			T.expect(countEvents(events, "Achievements.Unlocked", "cattle_buyer")).toBe(1)
			T.expect(Stats.get(game.state, "achievements.unlocked") >= 1).toBe(true)
			Stats.inc(game.state, "cows.sold", 1000)
			game:advance(1)
			T.expect(game.state.achievements.unlocked.going_once).toBe(3)
			T.expect(countEvents(game:events(), "Achievements.Unlocked", "going_once")).toBe(3)
		end)

		T.it("claims one tier per call, in order, and raises quests.rewardMult", function()
			local game = newGame()
			local ok0, code0 = game:cmd("Achievements.Claim", { id = "going_once" })
			T.expect(ok0).toBe(false)
			T.expect(code0).toBe("NotReady")
			Stats.inc(game.state, "cows.sold", 100)
			game:advance(1)
			local multBefore = game:mod("quests.rewardMult", 1)
			local yenBefore = game.state.wallet.yen
			local ok, res = game:cmd("Achievements.Claim", { id = "going_once" })
			T.expect(ok).toBe(true)
			T.expect(res.tier).toBe(1)
			T.expect(res.remaining).toBe(1)
			T.expect(game.state.wallet.yen > yenBefore).toBe(true)
			T.expect(game.state.achievements.claimed.going_once).toBe(1)
			T.expect(game.state.achievements.claimedTiers).toBe(1)
			T.expect(game:mod("quests.rewardMult", 1)).toBeCloseTo(multBefore + AchievementDefs.MOD_PER_TIER, 1e-6)
			local ok2, res2 = game:cmd("Achievements.Claim", { id = "going_once" })
			T.expect(ok2).toBe(true)
			T.expect(res2.tier).toBe(2)
			local ok3, code3 = game:cmd("Achievements.Claim", { id = "going_once" })
			T.expect(ok3).toBe(false)
			T.expect(code3).toBe("NotReady")
			Stats.inc(game.state, "cows.sold", 1000)
			T.expect((game:cmd("Achievements.Claim", { id = "going_once" }))).toBe(true)
			local ok4, code4 = game:cmd("Achievements.Claim", { id = "going_once" })
			T.expect(ok4).toBe(false)
			T.expect(code4).toBe("Invalid")
		end)

		T.it("latches and announces a tier reached in the same tick as the claim", function()
			local game = newGame()
			Stats.inc(game.state, "care.actions", 100)
			game:events()
			local ok = game:cmd("Achievements.Claim", { id = "gentle_hands" })
			T.expect(ok).toBe(true)
			T.expect(game.state.achievements.unlocked.gentle_hands).toBe(1)
			T.expect(countEvents(game:events(), "Achievements.Unlocked", "gentle_hands")).toBe(1)
		end)

		T.it("rejects hostile args", function()
			local game = newGame()
			local okNil, codeNil = game:cmd("Achievements.Claim", nil)
			T.expect(okNil).toBe(false)
			T.expect(codeNil).toBe("BadArgs")
			for _, args in { 3, {}, { id = 3 }, { id = "" }, { id = string.rep("z", 100) }, { id = 0 / 0 } } :: { any } do
				local ok, code = game:cmd("Achievements.Claim", args)
				T.expect(ok).toBe(false)
				T.expect(code).toBe("BadArgs")
			end
			local ok, code = game:cmd("Achievements.Claim", { id = "nope" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("NotFound")
		end)

		T.it("survives a Legacy reset", function()
			local game = newGame()
			Stats.inc(game.state, "cows.bought", 10)
			game:advance(1)
			game:cmd("Achievements.Claim", { id = "cattle_buyer" })
			game.sim:prestigeReset(game.state, game.now)
			T.expect(game.state.achievements.unlocked.cattle_buyer).toBe(1)
			T.expect(game.state.achievements.claimed.cattle_buyer).toBe(1)
			T.expect(game.state.achievements.claimedTiers).toBe(1)
		end)

		T.it("repairs corrupted data on load and is idempotent", function()
			local game = newGame()
			local a = game.state.achievements
			a.unlocked.bogus = 2
			a.unlocked.cattle_buyer = 7
			a.unlocked.going_once = 1.5
			a.claimed.cattle_buyer = 9
			a.claimed.finishing_school = 1
			a.claimedTiers = 999
			game.sim:prepare(game.state, game.now)
			a = game.state.achievements
			T.expect(a.unlocked.bogus).toBeNil()
			T.expect(a.unlocked.cattle_buyer).toBe(3)
			T.expect(a.unlocked.going_once).toBeNil()
			T.expect(a.claimed.cattle_buyer).toBe(3)
			-- a claim above the unlocked ledger is trusted (fail closed): unlocked is raised, the claim kept
			T.expect(a.claimed.finishing_school).toBe(1)
			T.expect(a.unlocked.finishing_school).toBe(1)
			T.expect(a.claimedTiers).toBe(4)
			local before = Util.deepCopy(a)
			game.sim:prepare(game.state, game.now)
			T.expect(game.state.achievements).toEqual(before)
		end)

		T.it("caps the reward bonus and reports claimable tiers", function()
			local game = newGame()
			T.expect(Achievements.bonusFor(game.sim.config, 100000)).toBe(AchievementDefs.MOD_CAP)
			T.expect(Achievements.bonusFor(game.sim.config, 0)).toBe(0)
			Stats.inc(game.state, "cows.finished", 100)
			T.expect(Achievements.claimable(game.state, game.sim.config) >= 2).toBe(true)
			game:advance(1)
			T.expect(game.state.derived.achievements.claimable >= 2).toBe(true)
			T.expect(game.state.derived.achievements.list.finishing_school.tier).toBe(2)
		end)
	end)

	T.describe("Achievement ledgers fail closed (round C)", function()
		local function claimedGame(): any
			local game = newGame()
			Stats.inc(game.state, "cows.finished", 100)
			game:advance(1)
			T.expect((game:cmd("Achievements.Claim", { id = "finishing_school" }))).toBe(true)
			T.expect(game.state.achievements.unlocked.finishing_school).toBe(2)
			return game
		end

		T.it("an unreadable claimed count is read as every unlocked tier claimed", function()
			for _, bad in { 0 / 0, "1", -1, 0.5, 0 } :: { any } do
				local game = claimedGame()
				game.state.achievements.claimed.finishing_school = bad
				game.sim:prepare(game.state, game.now)
				T.expect(game.state.achievements.claimed.finishing_school).toBe(2)
				local ok = game:cmd("Achievements.Claim", { id = "finishing_school" })
				T.expect(ok).toBe(false)
			end
		end)

		T.it("an unreadable claimed table becomes a copy of unlocked", function()
			local game = claimedGame()
			game.state.achievements.claimed = "garbage"
			game.sim:prepare(game.state, game.now)
			T.expect(game.state.achievements.claimed).toEqual(game.state.achievements.unlocked)
			T.expect(game.state.achievements.claimedTiers >= 2).toBe(true)
		end)

		T.it("a lost unlocked table is rebuilt silently and claims stay closed", function()
			local game = claimedGame()
			local unlockedStat = Stats.get(game.state, "achievements.unlocked")
			game.state.achievements.unlocked = nil
			game.sim:prepare(game.state, game.now)
			game:advance(1)
			T.expect(game.state.achievements.unlocked.finishing_school).toBe(2)
			T.expect(game.state.achievements.claimed.finishing_school).toBe(1)
			T.expect(Stats.get(game.state, "achievements.unlocked")).toBe(unlockedStat)
		end)
	end)

	T.describe("Rewards stay a top-up (round D, BH)", function()
		T.it("keeps every tier at or under the shared per-claim cap", function()
			T.expect(AchievementDefs.MAX_CLAIM_YEN_MINUTES).toBe(QuestDefs.MAX_CLAIM_YEN_MINUTES)
			for _, def in AchievementDefs.list do
				for _, tier in def.tiers do
					local m = tier.reward.yenMinutes or 0
					T.expect(m > 0 and m <= AchievementDefs.MAX_CLAIM_YEN_MINUTES).toBe(true)
				end
			end
		end)

		T.it("caps what a tier claim actually pays", function()
			local cfg = table.clone(Config) :: any
			cfg.AchievementDefs = table.clone(Config.AchievementDefs)
			cfg.AchievementDefs.MAX_CLAIM_YEN_MINUTES = 1
			local game = Helpers.newGame({ seed = 9, now = START, config = cfg })
			Stats.inc(game.state, "cows.sold", 100)
			game:advance(1)
			local yenBefore = game.state.wallet.yen
			local ok, res = game:cmd("Achievements.Claim", { id = "going_once" })
			T.expect(ok).toBe(true)
			T.expect(res.reward.yenMinutes).toBe(1)
			T.expect(game.state.wallet.yen - yenBefore).toBe(res.yen)
			local ok2, res2 = game:cmd("Achievements.Claim", { id = "going_once" })
			T.expect(ok2).toBe(true)
			T.expect(res2.reward.yenMinutes).toBe(1)
		end)
	end)

	T.describe("Round G additions", function()
		T.it("Mentor reads staff.trained and Legacy Builder reads prestige.perks", function()
			local mentor = AchievementDefs.byId.mentor
			local builder = AchievementDefs.byId.legacy_builder
			T.expect(mentor.stats).toEqual({ "staff.trained" })
			T.expect(builder.stats).toEqual({ "prestige.perks" })
			T.expect(#mentor.tiers).toBe(3)
			T.expect(#builder.tiers).toBe(3)
			local game = newGame()
			game:advance(700, 10) -- past the first-ten-minutes claim staging
			Stats.inc(game.state, "staff.trained", 5)
			Stats.inc(game.state, "prestige.perks", 10)
			game:advance(1)
			T.expect(game.state.achievements.unlocked.mentor).toBe(1)
			T.expect(game.state.achievements.unlocked.legacy_builder).toBe(2)
			T.expect(game.state.derived.achievements.list.mentor.ready).toBe(true)
			local ok, res = game:cmd("Achievements.Claim", { id = "legacy_builder" })
			T.expect(ok).toBe(true)
			T.expect(res.tier).toBe(1)
		end)

		T.it("holds achievements back while the first ten minutes stage the claims (decision E)", function()
			local game = newGame()
			Stats.inc(game.state, "cows.bought", 10)
			Stats.inc(game.state, "cows.finished", 10)
			Stats.inc(game.state, "cows.sold", 10)
			Stats.inc(game.state, "care.actions", 100)
			game:advance(2)
			local da = game.state.derived.achievements
			local ready, held = 0, 0
			for _, entry in da.list do
				if entry.ready then
					ready += 1
				end
				if entry.held then
					held += 1
					T.expect(entry.ready).toBe(false)
				end
			end
			T.expect(ready <= 3).toBe(true)
			T.expect(held >= 1).toBe(true)
			T.expect(da.claimable).toBe(ready)
			-- display only: a held tier can still be claimed and pays its normal reward
			local heldId: string? = nil
			for id, entry in da.list do
				if entry.held then
					heldId = id
				end
			end
			local ok, res = game:cmd("Achievements.Claim", { id = heldId :: string })
			T.expect(ok).toBe(true)
			T.expect(res.reward.yenMinutes).toBe(2)
		end)
	end)
end
