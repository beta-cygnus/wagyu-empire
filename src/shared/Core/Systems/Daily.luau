--!strict
-- Daily (G6b, layer L7): the 7-day login calendar (forgiving streak) and session playtime gifts.
--
-- * "Daily.Claim" pays today's calendar reward once per UTC day (Util.dayIndex). The streak continues when the
--   previous claim was at most 1 + GRACE_DAYS days ago, otherwise it restarts at 1. Completed weeks add
--   WEEK_BONUS per week (capped) to the yen parts, on top of "quests.rewardMult". Bumps stat "daily.streak" (max).
-- * Playtime gifts count ONLINE seconds only (steps with ctx.offline are ignored, so offline catch-up and time
--   skips never fill them). A gap of SESSION_GAP_SECONDS between online steps starts a new session, which resets
--   the session seconds and the claimed gifts. "Daily.ClaimPlaytime" { giftId } pays a reached gift once.
-- * Server clocks that disagree (round F, RT2): a claim day more than one day in the future is bounded back to
--   today on load, and that future day is remembered in login.aheadDays, so returning to the fast server does
--   not reopen the day it already paid (one claim per clock). Saves without the field load with an empty list.
-- * Lifetime: nothing resets on prestige.

local Types = require("../Types")
local Util = require("../Util")
local Stats = require("../Stats")
local Mods = require("../Mods")
local Rewards = require("../Lib/Rewards")
local DailyRewardsModule = require("../../Config/DailyRewards")

type State = Types.State
type Ctx = Types.Ctx
type Reward = DailyRewardsModule.Reward
type LoginDay = DailyRewardsModule.LoginDay
type PlaytimeGift = DailyRewardsModule.PlaytimeGift

export type DailyState = {
	login: {
		streak: number, -- claimed days in the current streak (0 = none)
		lastClaimDay: number, -- Util.dayIndex of the last claim; -1 = never
		best: number, -- longest streak ever
		aheadDays: { number }?, -- future claim days bounded back on load (fast-clock servers); already paid
	},
	playtime: {
		seconds: number, -- online seconds in the current session (0..PLAYTIME_CAP_SECONDS)
		lastAt: number, -- ctx.now of the last online step; 0 = never
		claimed: { [string]: boolean }, -- gift id -> true, this session
	},
}
export type LoginPreview = {
	day: number, -- calendar day 1..7 the next claim pays
	streak: number, -- streak after that claim
	continues: boolean, -- false when the claim restarts the streak
	weekMult: number, -- week bonus multiplier on yen parts
	reward: Reward, -- calendar reward with the week bonus applied (before quests.rewardMult)
}

local Daily: any = {}
Daily.name = "Daily"

local REWARD_MULT_MAX = 10
-- aheadDays bookkeeping: at most AHEAD_MAX entries (largest kept); entries older than AHEAD_KEEP_DAYS are dropped.
local AHEAD_MAX = 16
local AHEAD_KEEP_DAYS = 30

local function isFinite(x: any): boolean
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

local function isInt(x: any): boolean
	return isFinite(x) and x % 1 == 0
end

-- `capMinutes`: DailyRewards.MAX_CLAIM_YEN_MINUTES (round D, BH); nil when an injected config has none.
local function scaleReward(reward: Reward, mult: number, capMinutes: number?): Reward
	local out: Reward = table.clone(reward)
	if out.yen ~= nil then
		out.yen = math.max(0, math.floor(out.yen * mult + 0.5))
	end
	if out.yenMinutes ~= nil then
		out.yenMinutes = math.max(0, math.floor(out.yenMinutes * mult * 100 + 0.5) / 100)
		if isFinite(capMinutes) and (capMinutes :: number) >= 0 then
			out.yenMinutes = math.min(out.yenMinutes :: number, capMinutes :: number)
		end
	end
	return out
end

local function rewardMult(state: State): number
	local m = Mods.get(state, "quests.rewardMult", 1)
	if not isFinite(m) then
		return 1
	end
	return math.clamp(m, 0, REWARD_MULT_MAX)
end

local function lastClaimDayOf(state: State): number
	local d = state.daily
	if type(d) ~= "table" or type(d.login) ~= "table" or not isInt(d.login.lastClaimDay) then
		return -1
	end
	return d.login.lastClaimDay
end

-- True when `day` was already paid on a server whose clock was ahead (login.aheadDays).
local function paidAhead(state: State, day: number): boolean
	local d = state.daily
	if type(d) ~= "table" or type(d.login) ~= "table" or type(d.login.aheadDays) ~= "table" then
		return false
	end
	return table.find(d.login.aheadDays, day) ~= nil
end

-- The last claim day as today's clock sees it: a day already paid on a fast server counts as claimed today.
local function effectiveLast(state: State, today: number): number
	local last = lastClaimDayOf(state)
	if last < today and paidAhead(state, today) then
		return today
	end
	return last
end

-- Repairs an aheadDays list in place: integers only, unique, not older than today - AHEAD_KEEP_DAYS, at most
-- AHEAD_MAX entries (the largest are kept), ascending. Returns the list.
local function cleanAhead(list: any, today: number): { number }
	local seen: { [number]: boolean } = {}
	local out: { number } = {}
	if type(list) == "table" then
		for _, v in list do
			if isInt(v) and v >= today - AHEAD_KEEP_DAYS and not seen[v] then
				seen[v] = true
				table.insert(out, v)
			end
		end
	end
	table.sort(out)
	while #out > AHEAD_MAX do
		table.remove(out, 1)
	end
	return out
end

-- True when today's login reward has not been claimed yet.
function Daily.canClaim(state: State, now: number): boolean
	local today = Util.dayIndex(now)
	return effectiveLast(state, today) < today
end

-- What the next login claim would pay (valid whether or not it can be claimed today).
function Daily.preview(state: State, config: any, now: number): LoginPreview
	local defs = config.DailyRewards
	local today = Util.dayIndex(now)
	local last = effectiveLast(state, today)
	local streak = 0
	local d = state.daily
	if type(d) == "table" and type(d.login) == "table" and isInt(d.login.streak) then
		streak = d.login.streak
	end
	local continues = last >= 0 and streak > 0 and (today - last) <= 1 + defs.GRACE_DAYS
	local nextStreak = if continues then math.min(defs.STREAK_CAP, streak + 1) else 1
	if last >= today then
		-- already claimed today: preview tomorrow's claim
		nextStreak = math.min(defs.STREAK_CAP, math.max(1, streak + 1))
		continues = streak > 0
	end
	local count = #defs.list
	local day = ((nextStreak - 1) % count) + 1
	local week = (nextStreak - 1) // count
	local weekMult = 1 + math.min(week, defs.WEEK_BONUS_MAX_WEEKS) * defs.WEEK_BONUS
	local entry: LoginDay = defs.list[day]
	return {
		day = day,
		streak = nextStreak,
		continues = continues,
		weekMult = weekMult,
		reward = scaleReward(entry.reward, weekMult, defs.MAX_CLAIM_YEN_MINUTES),
	}
end

local function ensureSlice(state: State, ctx: Ctx): any
	local defs = ctx.config.DailyRewards
	local d = state.daily
	if type(d) ~= "table" then
		d = {}
		state.daily = d
	end
	if type(d.login) ~= "table" then
		d.login = {}
	end
	local login = d.login
	if not isInt(login.streak) then
		login.streak = 0
	end
	login.streak = math.clamp(login.streak, 0, defs.STREAK_CAP)
	local today = Util.dayIndex(ctx.now)
	login.aheadDays = cleanAhead(login.aheadDays, today)
	-- The claim day is a ledger and FAILS CLOSED (RT4): on a ranch that has claimed before (stat daily.claims),
	-- an unreadable day (NaN/string/fraction, -1, or a day before the ranch was created, which is where a
	-- sanitized NaN lands) is read as "claimed today". -1 stays only for a ranch that never claimed.
	local claims = Stats.get(state, "daily.claims")
	local claimedBefore = isFinite(claims) and claims > 0
	local last = login.lastClaimDay
	local readable = isInt(last) and last >= -1
	if readable and last >= 0 then
		local meta = state.meta
		local created = if type(meta) == "table" then meta.createdAt else nil
		if isFinite(created) and created > 0 and last < Util.dayIndex(created) - 1 then
			readable = false
		end
	end
	if not readable or (last == -1 and claimedBefore) then
		login.lastClaimDay = if claimedBefore then today else -1
	elseif last > today + 1 then
		-- Clearly broken future day (fast clock): bound the lock to today. A day only ONE ahead is kept: it is
		-- a server whose clock is a little behind midnight, and rewriting it would reopen today's claim (RT2).
		-- The bounded day is remembered as paid, so hopping back to the fast server cannot claim it again.
		login.lastClaimDay = today
		if table.find(login.aheadDays, last) == nil then
			table.insert(login.aheadDays, last)
			login.aheadDays = cleanAhead(login.aheadDays, today)
		end
	end
	if login.lastClaimDay < 0 then
		login.streak = 0
	end
	if not isInt(login.best) then
		login.best = 0
	end
	login.best = math.clamp(math.max(login.best, login.streak), 0, defs.STREAK_CAP)

	if type(d.playtime) ~= "table" then
		d.playtime = {}
	end
	local pt = d.playtime
	if not isFinite(pt.seconds) then
		pt.seconds = 0
	end
	pt.seconds = math.clamp(pt.seconds, 0, defs.PLAYTIME_CAP_SECONDS)
	if not isFinite(pt.lastAt) or pt.lastAt < 0 then
		pt.lastAt = 0
	end
	if type(pt.claimed) ~= "table" then
		-- unreadable gift ledger: every gift this session has already reached counts as claimed (fail closed)
		pt.claimed = {}
		for _, gift: PlaytimeGift in defs.playtime.list do
			if pt.seconds >= gift.seconds then
				pt.claimed[gift.id] = true
			end
		end
	end
	local drop = {}
	for id, v in pt.claimed do
		if type(id) ~= "string" or defs.playtime.byId[id] == nil then
			table.insert(drop, id)
		elseif v ~= true then
			pt.claimed[id] = true -- unreadable flag of a known gift: assume claimed
		end
	end
	for _, id in drop do
		pt.claimed[id] = nil
	end
	return d
end

local function writeDerived(state: State, config: any, now: number)
	local d = state.daily
	local derived = state.derived
	if type(d) ~= "table" or type(derived) ~= "table" then
		return
	end
	local defs = config.DailyRewards
	local today = Util.dayIndex(now)
	local last = effectiveLast(state, today)
	-- Round G (decision E): while the first-ten-minutes staging is active (derived.quests.offers, written by
	-- Quests), only gifts on its `offered` list show as ready; the others are `held` (display only). The login
	-- gift is always offered by that ordering, so `canClaim` is unchanged.
	local offers = if type(derived.quests) == "table" then derived.quests.offers else nil
	local staged = type(offers) == "table" and offers.early == true and type(offers.offered) == "table"
	local offered: { [string]: boolean } = {}
	if staged then
		for _, key in offers.offered do
			if type(key) == "string" then
				offered[key] = true
			end
		end
	end
	local gifts = {}
	local giftsReady = 0
	for _, gift: PlaytimeGift in defs.playtime.list do
		local claimed = d.playtime.claimed[gift.id] == true
		local fact = not claimed and d.playtime.seconds >= gift.seconds
		local held = fact and staged and offered["gift:" .. gift.id] ~= true
		local ready = fact and not held
		if ready then
			giftsReady += 1
		end
		gifts[gift.id] = {
			claimed = claimed,
			ready = ready,
			held = held,
			remaining = math.max(0, gift.seconds - d.playtime.seconds),
		}
	end
	local preview = Daily.preview(state, config, now)
	derived.daily = {
		today = today,
		canClaim = last < today,
		claimedToday = last >= today,
		streak = d.login.streak,
		best = d.login.best,
		streakAlive = last >= 0 and (today - last) <= 1 + defs.GRACE_DAYS,
		next = preview,
		sessionSeconds = d.playtime.seconds,
		gifts = gifts,
		giftsReady = giftsReady,
	}
end

local function grant(state: State, ctx: Ctx, reward: Reward, reason: string): (number, number)
	local granted = Rewards.grant(state, reward, reason, ctx)
	local yen = if type(granted) == "table" and isFinite(granted.yen) then granted.yen else 0
	local rep = if type(granted) == "table" and isFinite(granted.rep) then granted.rep else 0
	return yen, rep
end

local function cmdClaim(state: State, args: any, ctx: Ctx): (boolean, any)
	if args ~= nil and type(args) ~= "table" then
		return false, "BadArgs"
	end
	local d = state.daily
	if type(d) ~= "table" then
		return false, "NotFound"
	end
	if not Daily.canClaim(state, ctx.now) then
		return false, "Cooldown"
	end
	local preview = Daily.preview(state, ctx.config, ctx.now)

	-- mutate
	local reward = scaleReward(preview.reward, rewardMult(state), ctx.config.DailyRewards.MAX_CLAIM_YEN_MINUTES)
	local yen, rep = grant(state, ctx, reward, "daily:login:day" .. tostring(preview.day))
	d.login.streak = preview.streak
	d.login.lastClaimDay = Util.dayIndex(ctx.now)
	d.login.best = math.max(d.login.best, preview.streak)
	Stats.max(state, "daily.streak", preview.streak)
	Stats.inc(state, "daily.claims", 1)
	ctx.emit("Daily.Claimed", {
		day = preview.day,
		streak = preview.streak,
		continued = preview.continues,
		yen = yen,
		rep = rep,
	})
	writeDerived(state, ctx.config, ctx.now)
	return true, { day = preview.day, streak = preview.streak, continued = preview.continues, reward = reward, yen = yen, rep = rep }
end

local function cmdClaimPlaytime(state: State, args: any, ctx: Ctx): (boolean, any)
	if type(args) ~= "table" then
		return false, "BadArgs"
	end
	local giftId = args.giftId
	if type(giftId) ~= "string" or #giftId == 0 or #giftId > 64 then
		return false, "BadArgs"
	end
	local defs = ctx.config.DailyRewards
	local gift: PlaytimeGift? = defs.playtime.byId[giftId]
	if gift == nil then
		return false, "NotFound"
	end
	local d = state.daily
	if type(d) ~= "table" then
		return false, "NotFound"
	end
	if d.playtime.claimed[giftId] == true then
		return false, "Invalid"
	end
	if d.playtime.seconds < gift.seconds then
		return false, "NotReady"
	end

	-- mutate
	local reward = scaleReward(gift.reward, rewardMult(state), defs.MAX_CLAIM_YEN_MINUTES)
	local yen, rep = grant(state, ctx, reward, "daily:playtime:" .. giftId)
	d.playtime.claimed[giftId] = true
	Stats.inc(state, "daily.gifts", 1)
	ctx.emit("Daily.PlaytimeClaimed", { giftId = giftId, yen = yen, rep = rep })
	writeDerived(state, ctx.config, ctx.now)
	return true, { giftId = giftId, reward = reward, yen = yen, rep = rep }
end

function Daily.init(state: State, ctx: Ctx)
	ensureSlice(state, ctx)
end

function Daily.derive(state: State, ctx: Ctx)
	writeDerived(state, ctx.config, ctx.now)
end

function Daily.step(state: State, dt: number, ctx: Ctx)
	if ctx.offline then
		return
	end
	local d = state.daily
	if type(d) ~= "table" then
		return
	end
	local defs = ctx.config.DailyRewards
	local pt = d.playtime
	local now = ctx.now
	if pt.lastAt <= 0 or now - pt.lastAt > defs.SESSION_GAP_SECONDS or now < pt.lastAt - 60 then
		pt.seconds = 0
		table.clear(pt.claimed)
	end
	local prev = pt.seconds
	local add = if isFinite(dt) and dt > 0 then dt else 0
	pt.seconds = math.min(defs.PLAYTIME_CAP_SECONDS, prev + add)
	pt.lastAt = now
	for _, gift: PlaytimeGift in defs.playtime.list do
		if prev < gift.seconds and pt.seconds >= gift.seconds and not pt.claimed[gift.id] then
			ctx.emit("Daily.PlaytimeReady", { giftId = gift.id })
		end
	end
	writeDerived(state, ctx.config, now)
end

Daily.commands = {
	Claim = cmdClaim,
	ClaimPlaytime = cmdClaimPlaytime,
}

return Daily
