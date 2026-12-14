--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Stats = require("../../src/shared/Core/Stats")
local Util = require("../../src/shared/Core/Util")
local Daily = require("../../src/shared/Core/Systems/Daily")
local DailyRewards = require("../../src/shared/Config/DailyRewards")
local QuestDefs = require("../../src/shared/Config/QuestDefs")
local Config = require("../../src/shared/Config/Config") :: any

local DAY = 86400
local START = DAY * 20000 + 3600

local function newGame(): any
	return Helpers.newGame({ seed = 4, now = START })
end

local function hasEvent(events: { any }, name: string, pred: ((any) -> boolean)?): boolean
	for _, e in events do
		if e.name == name and (pred == nil or pred(e.payload or {})) then
			return true
		end
	end
	return false
end

return function(T: TestKit.T)
	T.describe("DailyRewards content", function()
		T.it("has a seven-day calendar with escalating rewards and four playtime gifts", function()
			T.expect(#DailyRewards.list).toBe(7)
			for i, d in DailyRewards.list do
				T.expect(d.day).toBe(i)
				if i > 1 then
					T.expect((d.reward.yenMinutes or 0) >= (DailyRewards.list[i - 1].reward.yenMinutes or 0)).toBe(true)
				end
			end
			local secs = {}
			for _, g in DailyRewards.playtime.list do
				table.insert(secs, g.seconds)
			end
			T.expect(secs).toEqual({ 300, 900, 1800, 3600 })
		end)
	end)

	T.describe("Daily login", function()
		T.it("initialises the slice", function()
			local game = newGame()
			local d = game.state.daily
			T.expect(d.login.streak).toBe(0)
			T.expect(d.login.lastClaimDay).toBe(-1)
			T.expect(Daily.canClaim(game.state, game.now)).toBe(true)
		end)

		T.it("claims once per UTC day and grows the streak", function()
			local game = newGame()
			local yenBefore = game.state.wallet.yen
			local ok, res = game:cmd("Daily.Claim", {})
			T.expect(ok).toBe(true)
			T.expect(res.day).toBe(1)
			T.expect(res.streak).toBe(1)
			T.expect(game.state.wallet.yen > yenBefore).toBe(true)
			T.expect(Stats.get(game.state, "daily.streak")).toBe(1)
			T.expect(hasEvent(game:events(), "Daily.Claimed")).toBe(true)
			local ok2, code2 = game:cmd("Daily.Claim", {})
			T.expect(ok2).toBe(false)
			T.expect(code2).toBe("Cooldown")
			T.expect(Daily.canClaim(game.state, game.now)).toBe(false)
			game.now += DAY
			local ok3, res3 = game:cmd("Daily.Claim")
			T.expect(ok3).toBe(true)
			T.expect(res3.day).toBe(2)
			T.expect(res3.streak).toBe(2)
		end)

		T.it("forgives one missed day but not two", function()
			local game = newGame()
			game:cmd("Daily.Claim", {})
			game.now += 2 * DAY -- one missed day
			local ok, res = game:cmd("Daily.Claim", {})
			T.expect(ok).toBe(true)
			T.expect(res.streak).toBe(2)
			T.expect(res.continued).toBe(true)
			game.now += 3 * DAY -- two missed days
			local ok2, res2 = game:cmd("Daily.Claim", {})
			T.expect(ok2).toBe(true)
			T.expect(res2.streak).toBe(1)
			T.expect(res2.continued).toBe(false)
			T.expect(Stats.get(game.state, "daily.streak")).toBe(2)
			T.expect(game.state.daily.login.best).toBe(2)
		end)

		T.it("wraps the calendar after seven days with a week bonus", function()
			local game = newGame()
			for _ = 1, 7 do
				T.expect((game:cmd("Daily.Claim", {}))).toBe(true)
				game.now += DAY
			end
			local preview = Daily.preview(game.state, game.sim.config, game.now)
			T.expect(preview.day).toBe(1)
			T.expect(preview.streak).toBe(8)
			T.expect(preview.weekMult).toBeCloseTo(1 + DailyRewards.WEEK_BONUS)
			T.expect(preview.reward.yenMinutes).toBeCloseTo((DailyRewards.list[1].reward.yenMinutes :: number) * preview.weekMult, 0.01)
			local ok, res = game:cmd("Daily.Claim", {})
			T.expect(ok).toBe(true)
			T.expect(res.day).toBe(1)
			T.expect(Stats.get(game.state, "daily.streak")).toBe(8)
		end)

		T.it("rejects hostile args and repairs a skewed save", function()
			local game = newGame()
			local ok, code = game:cmd("Daily.Claim", 5)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("BadArgs")
			game.state.daily.login.lastClaimDay = Util.dayIndex(game.now) + 50
			game.state.daily.login.streak = -3
			game.sim:prepare(game.state, game.now)
			T.expect(game.state.daily.login.lastClaimDay).toBe(Util.dayIndex(game.now))
			T.expect(game.state.daily.login.streak).toBe(0)
			local before = Util.deepCopy(game.state.daily)
			game.sim:prepare(game.state, game.now)
			T.expect(game.state.daily.login).toEqual(before.login)
		end)
	end)

	T.describe("Playtime gifts", function()
		T.it("unlocks gifts with online time and pays each once per session", function()
			local game = newGame()
			game:advance(290)
			local ok0, code0 = game:cmd("Daily.ClaimPlaytime", { giftId = "play5" })
			T.expect(ok0).toBe(false)
			T.expect(code0).toBe("NotReady")
			game:events()
			game:advance(15)
			T.expect(hasEvent(game:events(), "Daily.PlaytimeReady", function(p)
				return p.giftId == "play5"
			end)).toBe(true)
			local ok, res = game:cmd("Daily.ClaimPlaytime", { giftId = "play5" })
			T.expect(ok).toBe(true)
			T.expect(res.giftId).toBe("play5")
			local ok2, code2 = game:cmd("Daily.ClaimPlaytime", { giftId = "play5" })
			T.expect(ok2).toBe(false)
			T.expect(code2).toBe("Invalid")
			T.expect(game.state.derived.daily.gifts.play5.claimed).toBe(true)
		end)

		T.it("starts a new session after a long gap", function()
			local game = newGame()
			game:advance(305)
			T.expect((game:cmd("Daily.ClaimPlaytime", { giftId = "play5" }))).toBe(true)
			game.now += DailyRewards.SESSION_GAP_SECONDS + 60
			game:advance(1)
			T.expect(game.state.daily.playtime.seconds <= 2).toBe(true)
			T.expect(game.state.daily.playtime.claimed.play5).toBeNil()
		end)

		T.it("ignores offline time", function()
			local game = newGame()
			game:advance(10)
			local before = game.state.daily.playtime.seconds
			game.sim:fastForward(game.state, 1800, game.now)
			T.expect(game.state.daily.playtime.seconds).toBe(before)
		end)

		T.it("keeps the session and its claimed gifts through a time skip", function()
			-- sim:fastForward leaves ctx.now where it is: the session gap (a real-world gate on the clock)
			-- must not see the skipped time, and the gift counter (dt in online steps) must not fill.
			local game = newGame()
			game:advance(305)
			T.expect((game:cmd("Daily.ClaimPlaytime", { giftId = "play5" }))).toBe(true)
			game.sim:fastForward(game.state, 7200, game.now)
			game:advance(10)
			T.expect(game.state.daily.playtime.seconds).toBeCloseTo(315, 1e-6)
			T.expect(game.state.daily.playtime.claimed.play5).toBe(true)
			local ok, code = game:cmd("Daily.ClaimPlaytime", { giftId = "play15" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("NotReady")
		end)

		T.it("is robust to the step size", function()
			local a = newGame()
			local b = newGame()
			a:advance(600, 1)
			b:advance(600, 10)
			T.expect(a.state.daily.playtime.seconds).toBeCloseTo(b.state.daily.playtime.seconds, 1e-6)
		end)

		T.it("rejects hostile gift args", function()
			local game = newGame()
			for _, args in { 1, {}, { giftId = 4 }, { giftId = "" }, { giftId = string.rep("p", 300) } } :: { any } do
				local ok, code = game:cmd("Daily.ClaimPlaytime", args)
				T.expect(ok).toBe(false)
				T.expect(code).toBe("BadArgs")
			end
			local okNil, codeNil = game:cmd("Daily.ClaimPlaytime", nil)
			T.expect(okNil).toBe(false)
			T.expect(codeNil).toBe("BadArgs")
			local ok, code = game:cmd("Daily.ClaimPlaytime", { giftId = "play999" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("NotFound")
		end)
	end)

	T.describe("Daily ledgers fail closed (round C)", function()
		T.it("a server a few seconds behind midnight does not reopen today's login claim", function()
			local dayStart = (20001) * DAY
			local game = Helpers.newGame({ seed = 4, now = dayStart + 5 })
			T.expect((game.sim:command(game.state, "Daily.Claim", {}, dayStart + 5, nil))).toBe(true)
			local streak = game.state.daily.login.streak
			game.sim:prepare(game.state, dayStart - 5) -- slow server: still yesterday there
			T.expect(game.state.daily.login.lastClaimDay).toBe(20001)
			T.expect(Daily.canClaim(game.state, dayStart - 5)).toBe(false)
			game.sim:prepare(game.state, dayStart + 20)
			local ok, code = game.sim:command(game.state, "Daily.Claim", {}, dayStart + 20, nil)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Cooldown")
			T.expect(game.state.daily.login.streak).toBe(streak)
		end)

		T.it("bounds a clearly broken future claim day to today", function()
			local game = newGame()
			T.expect((game:cmd("Daily.Claim", {}))).toBe(true)
			game.state.daily.login.lastClaimDay = 20000 + 50
			game.sim:prepare(game.state, START)
			T.expect(game.state.daily.login.lastClaimDay).toBe(20000)
			local ok = game.sim:command(game.state, "Daily.Claim", {}, START + DAY, nil)
			T.expect(ok).toBe(true)
		end)

		T.it("reads an unreadable claim day on a ranch that has claimed as claimed today", function()
			for _, bad in { 0 / 0, "x", -1, 2.5, 0, -7 } :: { any } do
				local game = newGame()
				T.expect((game:cmd("Daily.Claim", {}))).toBe(true)
				local yen = game.state.wallet.yen
				game.state.daily.login.lastClaimDay = bad
				game.sim:prepare(game.state, START + 60)
				T.expect(game.state.daily.login.lastClaimDay).toBe(20000)
				local ok, code = game.sim:command(game.state, "Daily.Claim", {}, START + 60, nil)
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Cooldown")
				T.expect(game.state.wallet.yen).toBe(yen)
			end
		end)

		T.it("keeps -1 for a ranch that never claimed", function()
			local game = newGame()
			game.state.daily.login.lastClaimDay = "x"
			game.sim:prepare(game.state, START)
			T.expect(game.state.daily.login.lastClaimDay).toBe(-1)
			T.expect((game:cmd("Daily.Claim", {}))).toBe(true)
		end)

		T.it("an unreadable playtime ledger counts reached gifts as claimed", function()
			local game = newGame()
			local first = DailyRewards.playtime.list[1]
			game:advance(first.seconds + 30, 5)
			game.state.daily.playtime.claimed = "garbage"
			game.sim:prepare(game.state, game.now)
			local ok, code = game:cmd("Daily.ClaimPlaytime", { giftId = first.id })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Invalid")
			local last = DailyRewards.playtime.list[#DailyRewards.playtime.list]
			T.expect(game.state.daily.playtime.claimed[last.id]).toBeNil()
		end)
	end)

	T.describe("Rewards stay a top-up (round D, BH)", function()
		T.it("keeps every login day and gift at or under the shared per-claim cap", function()
			T.expect(DailyRewards.MAX_CLAIM_YEN_MINUTES).toBe(QuestDefs.MAX_CLAIM_YEN_MINUTES)
			for _, d in DailyRewards.list do
				T.expect((d.reward.yenMinutes or 0) <= DailyRewards.MAX_CLAIM_YEN_MINUTES).toBe(true)
			end
			for _, g in DailyRewards.playtime.list do
				T.expect((g.reward.yenMinutes or 0) <= DailyRewards.MAX_CLAIM_YEN_MINUTES).toBe(true)
			end
		end)

		T.it("caps the week bonus of a long streak at the per-claim cap", function()
			local game = newGame()
			local today = Util.dayIndex(game.now)
			game.state.daily.login.streak = 7 * DailyRewards.WEEK_BONUS_MAX_WEEKS + 6
			game.state.daily.login.lastClaimDay = today - 1
			local preview = Daily.preview(game.state, game.sim.config, game.now)
			T.expect(preview.day).toBe(7)
			T.expect(preview.weekMult > 1).toBe(true)
			T.expect(preview.reward.yenMinutes).toBe(DailyRewards.MAX_CLAIM_YEN_MINUTES)
			local ok, res = game:cmd("Daily.Claim", {})
			T.expect(ok).toBe(true)
			T.expect(res.reward.yenMinutes <= DailyRewards.MAX_CLAIM_YEN_MINUTES).toBe(true)
		end)

		T.it("caps what a login claim and a playtime gift actually pay", function()
			local cfg = table.clone(Config) :: any
			cfg.DailyRewards = table.clone(Config.DailyRewards)
			cfg.DailyRewards.MAX_CLAIM_YEN_MINUTES = 1
			local game = Helpers.newGame({ seed = 4, now = START, config = cfg })
			local yenBefore = game.state.wallet.yen
			local ok, res = game:cmd("Daily.Claim", {})
			T.expect(ok).toBe(true)
			T.expect(res.reward.yenMinutes).toBe(1)
			T.expect(game.state.wallet.yen - yenBefore).toBe(res.yen)
			game.state.daily.playtime.seconds = 3600
			local ok2, res2 = game:cmd("Daily.ClaimPlaytime", { giftId = "play60" })
			T.expect(ok2).toBe(true)
			T.expect(res2.reward.yenMinutes).toBe(1)
		end)
	end)

	T.describe("Server clocks that disagree (round F, RT2)", function()
		T.it("a login paid on a fast server and bounded back on a correct one stays paid on the fast server", function()
			local game = newGame()
			local fast = START + 2 * DAY
			T.expect((game.sim:command(game.state, "Daily.Claim", {}, fast, nil))).toBe(true)
			game.sim:prepare(game.state, START + 60)
			T.expect(game.state.daily.login.lastClaimDay).toBe(20000)
			T.expect(table.find(game.state.daily.login.aheadDays, 20002) ~= nil).toBe(true)
			T.expect(Daily.canClaim(game.state, START + 60)).toBe(false)
			game.sim:prepare(game.state, fast + 120)
			T.expect(Daily.canClaim(game.state, fast + 120)).toBe(false)
			T.expect(game.state.derived.daily.claimedToday).toBe(true)
			local ok, code = game.sim:command(game.state, "Daily.Claim", {}, fast + 120, nil)
			T.expect(ok).toBe(false)
			T.expect(code).toBe("Cooldown")
			T.expect(Stats.get(game.state, "daily.claims")).toBe(1)
		end)

		T.it("hopping six times between a +2 day and a correct clock pays at most once per clock", function()
			local game = newGame()
			local paid = 0
			for i = 1, 6 do
				local t = if i % 2 == 1 then START + 2 * DAY + i * 60 else START + i * 60
				game.sim:prepare(game.state, t)
				if (game.sim:command(game.state, "Daily.Claim", {}, t + 1, nil)) then
					paid += 1
				end
			end
			T.expect(paid <= 2).toBe(true)
			T.expect(Stats.get(game.state, "daily.claims")).toBe(paid)
		end)

		T.it("the remembered day blocks only itself: the real calendar goes on and the streak survives it", function()
			local game = newGame()
			T.expect((game.sim:command(game.state, "Daily.Claim", {}, START + 2 * DAY, nil))).toBe(true)
			game.sim:prepare(game.state, START + 60) -- correct clock: bounds 20002 back to 20000 and remembers it
			game.sim:prepare(game.state, START + DAY)
			T.expect((game.sim:command(game.state, "Daily.Claim", {}, START + DAY, nil))).toBe(true)
			game.sim:prepare(game.state, START + 2 * DAY)
			T.expect((game.sim:command(game.state, "Daily.Claim", {}, START + 2 * DAY, nil))).toBe(false)
			game.sim:prepare(game.state, START + 3 * DAY)
			local ok, res = game.sim:command(game.state, "Daily.Claim", {}, START + 3 * DAY, nil)
			T.expect(ok).toBe(true)
			T.expect(res.continued).toBe(true) -- one blocked day is a missed day, which the grace day forgives
			-- entries older than 30 days are dropped on load
			game.sim:prepare(game.state, START + 40 * DAY)
			T.expect(#game.state.daily.login.aheadDays).toBe(0)
		end)

		T.it("loads a save written before round F (no aheadDays) and tolerates an unreadable list", function()
			local game = newGame()
			T.expect((game:cmd("Daily.Claim", {}))).toBe(true)
			local old = Util.deepCopy(game.state)
			old.daily.login.aheadDays = nil
			game.sim:prepare(old, START + 60)
			T.expect(type(old.daily.login.aheadDays)).toBe("table")
			T.expect(#old.daily.login.aheadDays).toBe(0)
			T.expect(Daily.canClaim(old, START + 60)).toBe(false)
			T.expect(Daily.canClaim(old, START + DAY)).toBe(true)
			for _, bad in { "x" :: any, 5, { 0 / 0, "20001", 2.5, math.huge }, { 20001, 20001, 20001 } } do
				local st = Util.deepCopy(game.state)
				st.daily.login.aheadDays = bad
				game.sim:prepare(st, START + 60)
				T.expect(type(st.daily.login.aheadDays)).toBe("table")
				T.expect(#st.daily.login.aheadDays <= 1).toBe(true)
				T.expect(Daily.canClaim(st, START + 60)).toBe(false)
			end
			-- at most 16 remembered days
			local st = Util.deepCopy(game.state)
			local many = {}
			for k = 1, 40 do
				table.insert(many, 20000 + k)
			end
			st.daily.login.aheadDays = many
			game.sim:prepare(st, START + 60)
			T.expect(#st.daily.login.aheadDays).toBe(16)
			T.expect(st.daily.login.aheadDays[16]).toBe(20040)
		end)
	end)

	T.describe("Playtime gifts are counted (round F, MAINT)", function()
		T.it("the achievement Gift Unwrapper reads daily.gifts, the stat every playtime-gift claim bumps", function()
			local Achievements = require("../../src/shared/Config/AchievementDefs") :: any
			local def = Achievements.byId.gift_unwrapper
			T.expect(def ~= nil).toBe(true)
			T.expect(def.stats[1]).toBe("daily.gifts")
			local game = newGame()
			game:advance(DailyRewards.playtime.list[1].seconds + 1, 10)
			local ok = game:cmd("Daily.ClaimPlaytime", { giftId = DailyRewards.playtime.list[1].id })
			T.expect(ok).toBe(true)
			T.expect(Stats.get(game.state, "daily.gifts")).toBe(1)
		end)
	end)

	T.describe("First-ten-minutes claim staging (round G, decision E)", function()
		T.it("never holds the login gift and holds a playtime gift while three claims are offered", function()
			local game = newGame()
			Stats.inc(game.state, "cows.bought", 3) -- tutorial step 1 and the side quest ranch.1
			Stats.inc(game.state, "care.actions", 30) -- the side quest care.1
			game:advance(DailyRewards.playtime.list[1].seconds + 2, 1)
			local d = game.state.derived.daily
			T.expect(d.canClaim).toBe(true)
			local gift = d.gifts[DailyRewards.playtime.list[1].id]
			T.expect(gift.held).toBe(true)
			T.expect(gift.ready).toBe(false)
			T.expect(d.giftsReady).toBe(0)
			-- claiming the offered login gift and the side quests lets the gift through on the next tick
			T.expect((game:cmd("Daily.Claim", {}))).toBe(true)
			T.expect((game:cmd("Quests.Claim", { questId = "ranch.1" }))).toBe(true)
			T.expect((game:cmd("Quests.Claim", { questId = "care.1" }))).toBe(true)
			game:advance(1)
			game:advance(1)
			local d2 = game.state.derived.daily
			T.expect(d2.gifts[DailyRewards.playtime.list[1].id].ready).toBe(true)
			T.expect(d2.giftsReady).toBe(1)
		end)
	end)
end
