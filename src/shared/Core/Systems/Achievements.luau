--!strict
-- Achievements (G6b, layer L7): lifetime, tiered achievements driven by LIFETIME stats (Stats.get).
--
-- * Tiers unlock automatically in `step` (latched in `unlocked`, announced with "Achievements.Unlocked"
--   { id, tier } and counted in the stat "achievements.unlocked").
-- * Rewards are paid only by the explicit command "Achievements.Claim" { id } (one tier per call, lowest
--   unclaimed first) through Rewards.grant, scaled by "quests.rewardMult".
-- * Every claimed tier contributes AchievementDefs.MOD_PER_TIER to "quests.rewardMult" (pct, capped at MOD_CAP).
-- * Nothing here resets on prestige.

local Types = require("../Types")
local Stats = require("../Stats")
local Mods = require("../Mods")
local Rewards = require("../Lib/Rewards")
local AchievementDefsModule = require("../../Config/AchievementDefs")

type State = Types.State
type Ctx = Types.Ctx
type AchievementDef = AchievementDefsModule.AchievementDef
type Reward = AchievementDefsModule.Reward

export type AchievementsState = {
	unlocked: { [string]: number }, -- id -> tiers reached (absent = 0), latched
	claimed: { [string]: number }, -- id -> tiers claimed (absent = 0), <= unlocked
	claimedTiers: number, -- sum of `claimed` (re-summed in init); drives the modifier
}

local Achievements: any = {}
Achievements.name = "Achievements"

local REWARD_MULT_MAX = 10

local function isFinite(x: any): boolean
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

local function isInt(x: any): boolean
	return isFinite(x) and x % 1 == 0
end

-- Sum of the lifetime values of the achievement's stats.
function Achievements.value(state: State, def: AchievementDef): number
	local total = 0
	for _, key in def.stats do
		local v = Stats.get(state, key)
		if isFinite(v) then
			total += v
		end
	end
	return math.max(0, total)
end

local function reachedTier(def: AchievementDef, value: number, from: number): number
	local t = from
	while t < #def.tiers and value >= def.tiers[t + 1].target do
		t += 1
	end
	return t
end

-- `capMinutes`: AchievementDefs.MAX_CLAIM_YEN_MINUTES (round D, BH); nil when an injected config has none.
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

-- Reward-multiplier bonus contributed by `claimedTiers` claimed tiers.
function Achievements.bonusFor(config: any, claimedTiers: number): number
	local defs = config.AchievementDefs
	return math.min(defs.MOD_CAP, math.max(0, claimedTiers) * defs.MOD_PER_TIER)
end

-- Number of tiers that are unlocked (or reachable right now) but not claimed yet.
function Achievements.claimable(state: State, config: any): number
	local a = state.achievements
	if type(a) ~= "table" then
		return 0
	end
	local n = 0
	for _, def: AchievementDef in config.AchievementDefs.list do
		local u = a.unlocked[def.id] or 0
		local live = reachedTier(def, Achievements.value(state, def), u)
		n += math.max(0, live - (a.claimed[def.id] or 0))
	end
	return n
end

-- Ledger repair FAILS CLOSED (RT4): an unreadable claimed count (NaN, which sanitize turns into 0, a string,
-- a fraction, a negative) is set to the unlocked tier count, an unreadable `claimed` table becomes a copy of
-- `unlocked`, and a claimed count above `unlocked` raises `unlocked` instead of being dropped. A lost or
-- unreadable `unlocked` entry is rebuilt silently from the live stat value (no second stat bump or toast).
-- Only a genuinely new slice (no slice and no "achievements.claimed" history) starts empty.
local function ensureSlice(state: State, defs: any): any
	local fresh = type(state.achievements) ~= "table"
	local a: any = if fresh then {} else state.achievements
	state.achievements = a
	local claimedStat = Stats.get(state, "achievements.claimed")
	local history = not fresh or (isFinite(claimedStat) and claimedStat > 0)

	local unlockedReadable = type(a.unlocked) == "table"
	if not unlockedReadable then
		a.unlocked = {}
	end
	local unlocked = a.unlocked
	local drop = {}
	for id, n in unlocked do
		local def: AchievementDef? = if type(id) == "string" then defs.byId[id] else nil
		if def == nil then
			table.insert(drop, id)
		elseif not isInt(n) or n <= 0 then
			local t = reachedTier(def, Achievements.value(state, def), 0)
			unlocked[id] = if t > 0 then t else false -- false: removed below
		elseif n > #def.tiers then
			unlocked[id] = #def.tiers
		end
	end
	for id, n in unlocked do
		if n == false then
			table.insert(drop, id)
		end
	end
	for _, id in drop do
		unlocked[id] = nil
	end
	if not unlockedReadable and history then
		for _, def: AchievementDef in defs.list do
			local t = reachedTier(def, Achievements.value(state, def), 0)
			if t > 0 then
				unlocked[def.id] = t
			end
		end
	end

	if type(a.claimed) ~= "table" then
		a.claimed = {}
		if history then
			for id, n in unlocked do
				a.claimed[id] = n -- unreadable ledger: every unlocked tier counts as claimed
			end
		end
	end
	local claimed = a.claimed
	table.clear(drop)
	for id, c in claimed do
		local def: AchievementDef? = if type(id) == "string" then defs.byId[id] else nil
		if def == nil then
			table.insert(drop, id)
		elseif not isInt(c) or c <= 0 then
			claimed[id] = unlocked[id] or false -- unreadable count: assume every unlocked tier claimed
		elseif c > #def.tiers then
			claimed[id] = #def.tiers
		end
	end
	for id, c in claimed do
		if c == false then
			table.insert(drop, id)
		end
	end
	for _, id in drop do
		claimed[id] = nil
	end
	local total = 0
	for id, c in claimed do
		if c > (unlocked[id] or 0) then
			unlocked[id] = c -- the unlocked ledger lost entries: trust the claims, never reopen them
		end
		total += c
	end
	a.claimedTiers = total
	return a
end

local function latch(state: State, ctx: Ctx, def: AchievementDef, a: any): number
	local u = a.unlocked[def.id] or 0
	if u >= #def.tiers then
		return u
	end
	local t = reachedTier(def, Achievements.value(state, def), u)
	if t > u then
		a.unlocked[def.id] = t
		for k = u + 1, t do
			Stats.inc(state, "achievements.unlocked", 1)
			ctx.emit("Achievements.Unlocked", { id = def.id, tier = k })
		end
	end
	return t
end

local function writeDerived(state: State, config: any)
	local a = state.achievements
	local derived = state.derived
	if type(a) ~= "table" or type(derived) ~= "table" then
		return
	end
	local defs = config.AchievementDefs
	-- Round G (decision E): while the first-ten-minutes staging is active (derived.quests.offers, written by
	-- Quests), only achievements on its `offered` list show as ready; the others are `held` (display only).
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
	local entries = {}
	local unlockedTiers = 0
	local claimable = 0
	for _, def: AchievementDef in defs.list do
		local u = a.unlocked[def.id] or 0
		local c = a.claimed[def.id] or 0
		local value = Achievements.value(state, def)
		local nextTier = def.tiers[u + 1]
		local fact = c < u
		local held = fact and staged and offered["ach:" .. def.id] ~= true
		unlockedTiers += u
		if not held then
			claimable += math.max(0, u - c)
		end
		entries[def.id] = {
			tier = u,
			claimed = c,
			value = if nextTier then math.min(value, nextTier.target) else value,
			target = if nextTier then nextTier.target else def.tiers[#def.tiers].target,
			ready = fact and not held,
			held = held,
			complete = u >= #def.tiers,
		}
	end
	derived.achievements = {
		unlockedTiers = unlockedTiers,
		claimedTiers = a.claimedTiers,
		totalTiers = defs.TOTAL_TIERS,
		claimable = claimable,
		bonusPct = Achievements.bonusFor(config, a.claimedTiers),
		list = entries,
	}
end

local function cmdClaim(state: State, args: any, ctx: Ctx): (boolean, any)
	if type(args) ~= "table" then
		return false, "BadArgs"
	end
	local id = args.id
	if type(id) ~= "string" or #id == 0 or #id > 64 then
		return false, "BadArgs"
	end
	local defs = ctx.config.AchievementDefs
	local def: AchievementDef? = defs.byId[id]
	if def == nil then
		return false, "NotFound"
	end
	local a = state.achievements
	if type(a) ~= "table" then
		return false, "NotFound"
	end
	local c = a.claimed[id] or 0
	if c >= #def.tiers then
		return false, "Invalid" -- everything claimed already
	end
	local u = a.unlocked[id] or 0
	local live = reachedTier(def, Achievements.value(state, def), u)
	if c >= live then
		return false, "NotReady"
	end

	-- mutate
	latch(state, ctx, def, a)
	local tier = c + 1
	local reward = scaleReward(def.tiers[tier].reward, rewardMult(state), defs.MAX_CLAIM_YEN_MINUTES)
	local granted = Rewards.grant(state, reward, "achievement:" .. id .. ":" .. tostring(tier), ctx)
	local yen = if type(granted) == "table" and isFinite(granted.yen) then granted.yen else 0
	local rep = if type(granted) == "table" and isFinite(granted.rep) then granted.rep else 0
	a.claimed[id] = tier
	a.claimedTiers += 1
	Stats.inc(state, "achievements.claimed", 1)
	Mods.invalidate(state)
	ctx.emit("Achievements.Claimed", { id = id, tier = tier, yen = yen, rep = rep })
	writeDerived(state, ctx.config)
	return true, { id = id, tier = tier, reward = reward, yen = yen, rep = rep, remaining = math.max(0, live - tier) }
end

function Achievements.init(state: State, ctx: Ctx)
	ensureSlice(state, ctx.config.AchievementDefs)
end

function Achievements.contribute(state: State, add: Types.ModAdder, ctx: Ctx)
	local a = state.achievements
	if type(a) ~= "table" or not isFinite(a.claimedTiers) then
		return
	end
	local bonus = Achievements.bonusFor(ctx.config, a.claimedTiers)
	if bonus > 0 then
		add("quests.rewardMult", "pct", bonus)
	end
end

function Achievements.derive(state: State, ctx: Ctx)
	writeDerived(state, ctx.config)
end

function Achievements.step(state: State, _dt: number, ctx: Ctx)
	local a = state.achievements
	if type(a) ~= "table" then
		return
	end
	for _, def: AchievementDef in ctx.config.AchievementDefs.list do
		latch(state, ctx, def, a)
	end
	if not ctx.offline then
		writeDerived(state, ctx.config)
	end
end

Achievements.commands = {
	Claim = cmdClaim,
}

return Achievements
