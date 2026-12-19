--!strict
-- Quests (G6b, layer L7): the tutorial chain, side-quest lines and the three daily quests.
--
-- Progress is purely stat-driven (GAME_FRAME §8). Completion is detected in `step` (latched into the slice and
-- announced with "Quests.Completed"); the reward is only paid by the explicit command "Quests.Claim", so the
-- client can celebrate. Rewards go through Rewards.grant, scaled by the modifier "quests.rewardMult".
--
-- Claim ids: a line quest id from Config.QuestDefs.quests ("tut.first_calf", "ranch.2", ...), "daily.1" ..
-- "daily.3" for today's daily quests, and "daily.bonus" for the all-three bonus.
-- Design notes:
--   * Lines are sequential: only the quest at `idx` is current. "gain" objectives capture the LIFE value of their
--     stats when they become current (so prestige cannot rewind them); "reach" objectives read run or life values.
--   * Lines with scope "run" are deleted on prestige and re-activate (from quest 1) when their requirement is met.
--   * Daily quests are drawn with ctx.rng in `init` or the first `step` of a new UTC day
--     (Util.dayIndex), from the pool entries whose requirement is met, weighted, without repeats; targets and
--     rewards scale with the player stage (1 + number of held STAGE_FLAGS).
--   * Server clocks that disagree (round F, RT2): a draw day more than one day ahead is bounded back to today on
--     load and remembered in daily.aheadDays; a later day listed there is never redrawn (its set was already
--     played on the fast server), so hopping between clocks pays each clock's set once. Old saves: empty list.
--   * Stat "feed.changes" (round F, E1) is bumped here from the event "Herd.FeedChanged" (a successful
--     Herd.SetFeed, the player's own feed choice); the tutorial step "Better Feed" reads it.
--   * Round G (decisions D and E):
--     - Lesson steps (QuestDef.ack) are acknowledged by claiming them while current ("Got it" in the tutorial
--       overlay sends Quests.Claim; derived entry `ack = true`), or complete by themselves after
--       QuestDefs.ACK_FALLBACK_SECONDS of online play (their objective), so nothing stalls. No new command.
--     - Daily quests are gated (QuestDefs.DAILY_GATE, Quests.dailyOpen): while closed, today's set is drawn as
--       before (same ctx.rng use) but held at zero progress and cannot be claimed or re-rolled ("Locked").
--     - First-ten-minutes staging (QuestDefs.EARLY_OFFERS, Quests.offers): at most N claims are offered at once
--       across quests, achievements and the daily gifts. It is presentation: held items show ready = false and
--       held = true in derived (Achievements and Daily read derived.quests.offers); a claim command for a held
--       item is still accepted, since it pays exactly the same reward a moment earlier.
--     - The tutorial order is versioned (state.quests.tutorialVersion; QuestDefs.TUTORIAL_V1_ORDER): a save on
--       the old order is mapped by quest id, and the inserted steps it has already passed are credited to the
--       stat "quests.tutorial" (the claim ledger) without paying anything.

local Types = require("../Types")
local Util = require("../Util")
local Stats = require("../Stats")
local Mods = require("../Mods")
local Unlocks = require("../Unlocks")
local Requirements = require("../Requirements")
local Rewards = require("../Lib/Rewards")
local Format = require("../Lib/Format")
local QuestDefsModule = require("../../Config/QuestDefs")

type State = Types.State
type Ctx = Types.Ctx
type QuestDef = QuestDefsModule.QuestDef
type QuestLine = QuestDefsModule.QuestLine
type DailyQuestDef = QuestDefsModule.DailyQuestDef
type Objective = QuestDefsModule.Objective
type Reward = QuestDefsModule.Reward

export type LineProgress = {
	idx: number, -- 1 .. #line.quests + 1 (#quests + 1 = line finished)
	base: number, -- life-stat sum captured when the current quest became current ("gain" objectives)
	done: boolean, -- current quest's objective met (latched)
}
export type DailySlot = {
	id: string, -- QuestDefs.daily.byId key
	target: number, -- frozen at draw
	base: number, -- life-stat sum at draw
	done: boolean,
	claimed: boolean,
}
export type DailyState = {
	day: number, -- Util.dayIndex of the current draw; -1 = never drawn
	stage: number, -- 1..MAX_STAGE, stage used for the draw (targets and rewards)
	slots: { [string]: DailySlot }, -- keys "1".."3"
	bonusClaimed: boolean,
	rerolls: number, -- used today
	aheadDays: { number }?, -- future draw days bounded back on load (fast-clock servers); never redrawn
}
export type QuestsState = {
	lines: { [string]: LineProgress },
	started: { [string]: boolean }, -- lines ever activated (run lines cleared on prestige); repairs lost records
	daily: DailyState,
	tutorialVersion: number?, -- QuestDefs.TUTORIAL_VERSION the tutorial idx refers to (absent = version 1)
}
export type Offers = {
	early: boolean, -- the first-ten-minutes staging is active
	limit: number, -- claims offered at once while early (0 = no limit)
	offered: { string }, -- ready claim keys in offer order
	held: { [string]: boolean }, -- ready claim keys not offered yet
}
export type TrackedQuest = {
	id: string,
	title: string,
	progress: number,
	target: number,
	claimable: boolean,
	isTutorial: boolean,
}

local Quests: any = {}
Quests.name = "Quests"

local SLOT_KEYS = { "1", "2", "3", "4", "5", "6", "7", "8", "9" }
local DAY_SECONDS = 86400

---------------------------------------------------------------------------------------------- helpers

local function isFinite(x: any): boolean
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

local function isInt(x: any): boolean
	return isFinite(x) and x % 1 == 0
end

local function sortedKeys(dict: { [any]: any }): { string }
	local out = {}
	for k in dict do
		if type(k) == "string" then
			table.insert(out, k)
		end
	end
	table.sort(out)
	return out
end

local function slotCount(defs: any): number
	local n = defs.DAILY_COUNT
	if not isInt(n) then
		return 3
	end
	return math.clamp(n, 1, #SLOT_KEYS)
end

local function statSum(state: State, stats: { string }, life: boolean): number
	local total = 0
	for _, key in stats do
		local v = if life then Stats.get(state, key) else Stats.getRun(state, key)
		if isFinite(v) then
			total += v
		end
	end
	return total
end

-- Current progress value of an objective (uncapped, >= 0).
local function objectiveValue(state: State, obj: Objective, base: number): number
	if obj.mode == "gain" then
		return math.max(0, statSum(state, obj.stats, true) - base)
	end
	return math.max(0, statSum(state, obj.stats, obj.scope == "life"))
end

local function baseFor(state: State, obj: Objective): number
	if obj.mode == "gain" then
		return statSum(state, obj.stats, true)
	end
	return 0
end

local function formatAmount(unit: string?, n: number): string
	if unit == "yen" then
		return Format.yen(n)
	elseif unit == "kg" then
		return Format.kg(n)
	end
	return Format.number(n)
end

local function today(ctxNow: number): number
	return Util.dayIndex(ctxNow)
end

local function rewardMultOf(state: State, defs: any): number
	local m = Mods.get(state, "quests.rewardMult", 1)
	if not isFinite(m) then
		return 1
	end
	local cap = if isFinite(defs.REWARD_MULT_MAX) then defs.REWARD_MULT_MAX else 10
	return math.clamp(m, 0, cap)
end

-- Copy of `reward` with yen / yenMinutes multiplied by `mult` (rep, boosts and the rest unchanged).
-- `capMinutes` (optional, additive round D): the scaled yenMinutes never exceed it (QuestDefs.MAX_CLAIM_YEN_MINUTES
-- on every claim, so one claim stays a top-up of at most that many minutes of income).
function Quests.scaleReward(reward: Reward, mult: number, capMinutes: number?): Reward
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

-- The per-claim yenMinutes cap of the quest config (nil = uncapped, for configs injected by tests without it).
local function claimCapOf(defs: any): number?
	local cap = defs.MAX_CLAIM_YEN_MINUTES
	if isFinite(cap) and cap >= 0 then
		return cap
	end
	return nil
end

-- Player stage 1..MAX_STAGE = 1 + number of QuestDefs.STAGE_FLAGS held.
function Quests.stage(state: State, config: any): number
	local defs = config.QuestDefs
	local n = 1
	for _, flag in defs.STAGE_FLAGS do
		if Unlocks.has(state, flag) then
			n += 1
		end
	end
	return math.clamp(n, 1, defs.MAX_STAGE or 9)
end

-- Unscaled reward of a daily quest at a stage (before quests.rewardMult).
function Quests.dailyReward(config: any, dailyId: string, stage: number): Reward?
	local defs = config.QuestDefs
	local def: DailyQuestDef? = defs.daily.byId[dailyId]
	if def == nil then
		return nil
	end
	local growth = 1 + (defs.DAILY_STAGE_REWARD_GROWTH or 0) * (math.clamp(stage, 1, defs.MAX_STAGE or 9) - 1)
	local reward: Reward = { yenMinutes = math.floor(def.minutes * growth * 100 + 0.5) / 100 }
	if def.rep > 0 then
		reward.rep = math.floor(def.rep * growth + 0.5)
	end
	return reward
end

-- Display text of a daily quest with its target filled in.
function Quests.dailyText(config: any, dailyId: string, target: number): string
	local def: DailyQuestDef? = config.QuestDefs.daily.byId[dailyId]
	if def == nil then
		return ""
	end
	local amount = formatAmount(def.unit, target)
	local text = string.gsub(def.desc, "{n}", function()
		return amount
	end)
	return text
end

local function dailyTarget(def: DailyQuestDef, stage: number): number
	local n = #def.targets
	if n == 0 then
		return 1
	end
	local t = def.targets[math.clamp(stage, 1, n)]
	if not isFinite(t) then
		return 1
	end
	return math.max(1, math.floor(t))
end

local function makeSlot(state: State, def: DailyQuestDef, stage: number): DailySlot
	return {
		id = def.id,
		target = dailyTarget(def, stage),
		base = statSum(state, def.stats, true),
		done = false,
		claimed = false,
	}
end

local function eligibleDailies(state: State, defs: any, exclude: { [string]: boolean }?): { DailyQuestDef }
	local out = {}
	for _, def: DailyQuestDef in defs.daily.list do
		if (exclude == nil or not exclude[def.id]) and Requirements.met(state, def.requirement) then
			table.insert(out, def)
		end
	end
	return out
end

local function weightOf(def: DailyQuestDef): number
	local w = def.weight
	if not isFinite(w) or w <= 0 then
		return 0.0001
	end
	return w
end

local function drawDaily(state: State, ctx: Ctx, defs: any, q: any, day: number, emit: boolean)
	local stage = Quests.stage(state, ctx.config)
	local pool = eligibleDailies(state, defs, nil)
	local slots: { [string]: DailySlot } = {}
	for i = 1, slotCount(defs) do
		if #pool == 0 then
			break
		end
		local pick = ctx.rng:weighted(pool, weightOf)
		local at = table.find(pool, pick)
		if at then
			table.remove(pool, at)
		end
		slots[SLOT_KEYS[i]] = makeSlot(state, pick, stage)
	end
	q.daily.day = day
	q.daily.stage = stage
	q.daily.slots = slots
	q.daily.bonusClaimed = false
	q.daily.rerolls = 0
	if emit then
		ctx.emit("Quests.DailyRefreshed", { day = day, stage = stage })
	end
end

-- aheadDays bookkeeping (see header): at most AHEAD_MAX entries (largest kept), none older than AHEAD_KEEP_DAYS.
local AHEAD_MAX = 16
local AHEAD_KEEP_DAYS = 30

local function cleanAhead(list: any, d: number): { number }
	local seen: { [number]: boolean } = {}
	local out: { number } = {}
	if type(list) == "table" then
		for _, v in list do
			if isInt(v) and v >= d - AHEAD_KEEP_DAYS and not seen[v] then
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

local function refreshDaily(state: State, ctx: Ctx, defs: any, q: any, emit: boolean)
	-- Monotonic (RT2): only a LATER UTC day redraws. A clock that reads an earlier day (server hop, wobble
	-- across midnight) keeps the current draw untouched, so claimed slots never reopen on the same day.
	-- A day already played on a fast-clock server (daily.aheadDays) is not redrawn either.
	local d = today(ctx.now)
	local ahead = q.daily.aheadDays
	if d > q.daily.day and not (type(ahead) == "table" and table.find(ahead, d) ~= nil) then
		drawDaily(state, ctx, defs, q, d, emit)
	end
end

---------------------------------------------------------------------------------------------- early game (round G)

local function lifeAtLeastZero(state: State, key: string): number
	local v = Stats.get(state, key)
	return if isFinite(v) and v > 0 then v else 0
end

-- Ranch age in seconds: the larger of online play (stat "playtime") and wall time since meta.createdAt.
local function ranchAge(state: State, now: number): number
	local age = lifeAtLeastZero(state, "playtime")
	local meta = state.meta
	local created = if type(meta) == "table" then meta.createdAt else nil
	if isFinite(created) and created > 0 and isFinite(now) and now > created then
		age = math.max(age, now - created)
	end
	return age
end

-- A ranch past its first session: a Legacy reset done, or one of DAILY_GATE.openFlags held.
local function pastFirstSession(state: State, defs: any): boolean
	if lifeAtLeastZero(state, "prestige.count") >= 1 then
		return true
	end
	local gate = defs.DAILY_GATE
	local flags = if type(gate) == "table" then gate.openFlags else nil
	if type(flags) == "table" then
		for _, flag in flags do
			if type(flag) == "string" and Unlocks.has(state, flag) then
				return true
			end
		end
	end
	return false
end

local function gateOpen(state: State, defs: any, now: number): boolean
	local gate = defs.DAILY_GATE
	if type(gate) ~= "table" or pastFirstSession(state, defs) then
		return true
	end
	local sold = if isFinite(gate.sold) then gate.sold else 0
	local seconds = if isFinite(gate.seconds) then gate.seconds else 0
	return lifeAtLeastZero(state, "cows.sold") >= sold and ranchAge(state, now) >= seconds
end

-- True when daily quests can progress and be claimed (decision E: the later of the second sale and minute 6).
function Quests.dailyOpen(state: State, config: any, now: number): boolean
	return gateOpen(state, config.QuestDefs, now)
end

-- While the gate is closed, today's unclaimed slots stay at zero progress: their base follows the stats.
local function holdLockedDaily(state: State, defs: any, q: any)
	for i = 1, slotCount(defs) do
		local slot = q.daily.slots[SLOT_KEYS[i]]
		if slot ~= nil and not slot.claimed then
			local def: DailyQuestDef? = defs.daily.byId[slot.id]
			if def ~= nil then
				slot.base = statSum(state, def.stats, true)
				slot.done = false
			end
		end
	end
end

local function earlyWindow(state: State, defs: any, now: number): (boolean, number)
	local early = defs.EARLY_OFFERS
	if type(early) ~= "table" or not isFinite(early.seconds) or not isFinite(early.max) or early.max < 1 then
		return false, 0
	end
	if pastFirstSession(state, defs) or ranchAge(state, now) >= early.seconds then
		return false, 0
	end
	return true, math.floor(early.max)
end

local function loginReady(state: State, now: number): boolean
	local d = state.daily
	if type(d) ~= "table" or type(d.login) ~= "table" or not isInt(d.login.lastClaimDay) then
		return false
	end
	local today = Util.dayIndex(now)
	if d.login.lastClaimDay >= today then
		return false
	end
	local ahead = d.login.aheadDays
	return not (type(ahead) == "table" and table.find(ahead, today) ~= nil)
end

local function lineReady(state: State, line: QuestLine, prog: any): QuestDef?
	if type(prog) ~= "table" or not isInt(prog.idx) then
		return nil
	end
	local quest = line.quests[prog.idx]
	if quest ~= nil and (prog.done == true or objectiveValue(state, quest.objective, prog.base) >= quest.objective.target) then
		return quest
	end
	return nil
end

-- Every reward claim that is ready right now, in offer order, and which of them the first-ten-minutes staging
-- holds back. Keys: "quest:<questId>", "daily.<N>", "daily.bonus", "login", "gift:<giftId>", "ach:<id>".
-- Reads the Achievements and Daily slices (latched values only) and their configs; display only.
function Quests.offers(state: State, config: any, now: number): Offers
	local defs = config.QuestDefs
	local out: Offers = { early = false, limit = 0, offered = {}, held = {} }
	local q = state.quests
	if type(q) ~= "table" or type(q.lines) ~= "table" then
		return out
	end
	local order: { string } = {}
	local seen: { [string]: boolean } = {}
	local function push(key: string)
		if not seen[key] then
			seen[key] = true
			table.insert(order, key)
		end
	end

	-- the tutorial step first; when it is not ready, the item it asks for comes next
	local focusSide = false
	local tutorial: QuestLine = defs.tutorial
	local tProg = q.lines[tutorial.id]
	local tReady = lineReady(state, tutorial, tProg)
	if tReady ~= nil then
		push("quest:" .. tReady.id)
	elseif type(tProg) == "table" and isInt(tProg.idx) and tutorial.quests[tProg.idx] ~= nil then
		for _, stat in tutorial.quests[tProg.idx].objective.stats do
			if stat == "quests.side" then
				focusSide = true
			end
		end
	end
	local side: { string } = {}
	for _, line: QuestLine in defs.list do
		if line.kind ~= "tutorial" then
			local quest = lineReady(state, line, q.lines[line.id])
			if quest ~= nil then
				table.insert(side, "quest:" .. quest.id)
			end
		end
	end
	if focusSide and side[1] ~= nil then
		push(side[1])
	end
	if loginReady(state, now) then
		push("login")
	end
	for _, key in side do
		push(key)
	end

	local dr = config.DailyRewards
	local d = state.daily
	if type(dr) == "table" and type(dr.playtime) == "table" and type(d) == "table" and type(d.playtime) == "table" then
		local pt = d.playtime
		local claimed = if type(pt.claimed) == "table" then pt.claimed else {}
		if isFinite(pt.seconds) then
			for _, gift in dr.playtime.list do
				if pt.seconds >= gift.seconds and claimed[gift.id] ~= true then
					push("gift:" .. gift.id)
				end
			end
		end
	end

	local daily = q.daily
	if type(daily) == "table" and type(daily.slots) == "table" and daily.day == today(now) and gateOpen(state, defs, now) then
		local total, allClaimed = 0, true
		for i = 1, slotCount(defs) do
			local key = SLOT_KEYS[i]
			local slot = daily.slots[key]
			local def: DailyQuestDef? = if type(slot) == "table" then defs.daily.byId[slot.id] else nil
			if slot ~= nil and def ~= nil then
				total += 1
				if not slot.claimed then
					allClaimed = false
					if slot.done or statSum(state, def.stats, true) - slot.base >= slot.target then
						push("daily." .. key)
					end
				end
			end
		end
		if total > 0 and allClaimed and daily.bonusClaimed == false then
			push("daily.bonus")
		end
	end

	local ad = config.AchievementDefs
	local a = state.achievements
	if type(ad) == "table" and type(a) == "table" and type(a.unlocked) == "table" and type(a.claimed) == "table" then
		for _, def in ad.list do
			local u = a.unlocked[def.id]
			local c = a.claimed[def.id] or 0
			if isInt(u) and isInt(c) and u > c then
				push("ach:" .. def.id)
			end
		end
	end

	local early, limit = earlyWindow(state, defs, now)
	out.early = early
	out.limit = limit
	for i, key in order do
		if early and i > limit then
			out.held[key] = true
		else
			table.insert(out.offered, key)
		end
	end
	return out
end

local function activateLines(state: State, defs: any, q: any)
	for _, line: QuestLine in defs.list do
		if q.lines[line.id] == nil and #line.quests > 0 and Requirements.met(state, line.requirement) then
			q.lines[line.id] = { idx = 1, base = baseFor(state, line.quests[1].objective), done = false }
			if type(q.started) == "table" then
				q.started[line.id] = true
			end
		end
	end
end

local function evaluate(state: State, ctx: Ctx, defs: any, q: any)
	for _, line: QuestLine in defs.list do
		local prog = q.lines[line.id]
		if prog ~= nil and not prog.done then
			local quest = line.quests[prog.idx]
			if quest ~= nil and objectiveValue(state, quest.objective, prog.base) >= quest.objective.target then
				prog.done = true
				ctx.emit("Quests.Completed", { questId = quest.id })
			end
		end
	end
	if q.daily.day == today(ctx.now) and gateOpen(state, defs, ctx.now) then
		for i = 1, slotCount(defs) do
			local key = SLOT_KEYS[i]
			local slot = q.daily.slots[key]
			if slot ~= nil and not slot.done and not slot.claimed then
				local def: DailyQuestDef? = defs.daily.byId[slot.id]
				if def ~= nil and statSum(state, def.stats, true) - slot.base >= slot.target then
					slot.done = true
					ctx.emit("Quests.Completed", { questId = "daily." .. key })
				end
			end
		end
	end
end

---------------------------------------------------------------------------------------------- slice repair

-- Claim ledgers FAIL CLOSED (RT4): a record that cannot be read on a ranch with quest history is repaired to
-- "already claimed" (never reopened), because every quest objective that is met would otherwise pay again.
local function lifeStat(state: State, key: string): number
	local v = Stats.get(state, key)
	return if isFinite(v) and v > 0 then v else 0
end

-- First quest of `line` whose objective is NOT met right now ("gain" objectives counted from zero). Used to
-- rebuild a lost side-line record: quests already satisfied are skipped without paying.
local function repairedIdx(state: State, line: QuestLine): number
	local idx = 1
	while idx <= #line.quests do
		local obj = line.quests[idx].objective
		if objectiveValue(state, obj, 0) < obj.target then
			break
		end
		idx += 1
	end
	return idx
end

local function newProgress(state: State, line: QuestLine, idx: number): LineProgress
	local quest = line.quests[idx]
	return { idx = idx, base = if quest then baseFor(state, quest.objective) else 0, done = false }
end

-- Maps a tutorial record written on the version-1 order (rounds A-F, no `tutorialVersion`) to the current
-- order by quest id. The current step is the old one (or the one after the claim ledger, whichever is later);
-- steps inserted before it were never shown to this player and are credited to "quests.tutorial" (the claim
-- ledger the repair floor and the Graduate achievement read) without any reward. Runs once per save.
local function migrateTutorial(state: State, defs: any, q: any, fresh: boolean)
	local version = defs.TUTORIAL_VERSION
	if not isInt(version) then
		return
	end
	if isInt(q.tutorialVersion) and q.tutorialVersion >= version then
		return
	end
	local v1 = defs.TUTORIAL_V1_ORDER
	local tutorial: QuestLine = defs.tutorial
	local prog = q.lines[tutorial.id]
	local count = math.floor(lifeStat(state, "quests.tutorial"))
	local readableIdx = type(prog) == "table" and isInt(prog.idx) and prog.idx >= 1
	if not fresh and q.tutorialVersion == nil and type(v1) == "table" and (readableIdx or count > 0) then
		local oldIdx = if readableIdx then prog.idx else 1
		local floorIdx = count + 1
		local raised = floorIdx > oldIdx
		oldIdx = math.min(math.max(oldIdx, floorIdx), #v1 + 1)
		local newIdx = #tutorial.quests + 1
		if oldIdx <= #v1 then
			local quest: QuestDef? = defs.quests[v1[oldIdx]]
			if quest ~= nil and quest.lineId == tutorial.id then
				newIdx = quest.index
			end
		end
		local onOld: { [string]: boolean } = {}
		for _, id in v1 do
			onOld[id] = true
		end
		local credit = 0
		for i = 1, math.min(newIdx - 1, #tutorial.quests) do
			if not onOld[tutorial.quests[i].id] then
				credit += 1
			end
		end
		if credit > 0 then
			Stats.inc(state, "quests.tutorial", credit)
		end
		if readableIdx then
			local quest = tutorial.quests[newIdx]
			if raised then
				prog.done = false
				prog.base = if quest then baseFor(state, quest.objective) else 0
			end
			prog.idx = newIdx
		end
	end
	q.tutorialVersion = version
end

local function ensureLines(state: State, defs: any, q: any, fresh: boolean)
	if type(q.lines) ~= "table" then
		q.lines = {}
	end
	local badKeys = {}
	for k, prog in q.lines do
		if type(k) ~= "string" or defs.byId[k] == nil then
			table.insert(badKeys, k) -- unknown line (removed content) or a non-string key left by a corrupted save
		elseif type(prog) ~= "table" then
			q.lines[k] = false -- unreadable record: repaired below
		end
	end
	for _, k in badKeys do
		q.lines[k] = nil
	end

	-- `started`: lines that were ever activated (minus run lines reset by prestige). It tells a lost record
	-- (repair, fail closed) apart from a line that simply has not unlocked yet (activate from quest 1).
	local sideHistory = lifeStat(state, "quests.side") > 0
	if type(q.started) ~= "table" then
		q.started = {}
		if not fresh or sideHistory then
			for _, line: QuestLine in defs.list do
				local known = q.lines[line.id] ~= nil
				if known or (sideHistory and line.kind ~= "tutorial" and Requirements.met(state, line.requirement)) then
					q.started[line.id] = true
				end
			end
		end
	end
	for k, v in q.started do
		if type(k) ~= "string" or defs.byId[k] == nil or v ~= true then
			q.started[k] = nil
		end
	end

	migrateTutorial(state, defs, q, fresh) -- round G: before the floor, which counts on the current order
	local tutorialFloor = lifeStat(state, "quests.tutorial") + 1 -- lifetime claim count: the tutorial's ledger
	for _, line: QuestLine in defs.list do
		local count = #line.quests
		local prog = q.lines[line.id]
		local floor = if line.kind == "tutorial" then math.min(math.floor(tutorialFloor), count + 1) else 1
		if type(prog) ~= "table" then
			if prog ~= nil or q.started[line.id] == true or floor > 1 then
				-- lost or unreadable record of a line that was running: rebuild without reopening claimed quests
				local idx = if line.kind == "tutorial" then floor else repairedIdx(state, line)
				q.lines[line.id] = newProgress(state, line, idx)
				q.started[line.id] = true
			else
				q.lines[line.id] = nil
			end
			continue
		end
		q.started[line.id] = true
		if not isInt(prog.idx) or prog.idx < 1 then
			local idx = if line.kind == "tutorial" then floor else repairedIdx(state, line)
			local repaired = newProgress(state, line, idx)
			prog.idx, prog.base, prog.done = repaired.idx, repaired.base, repaired.done
			continue
		end
		prog.idx = math.min(prog.idx, count + 1)
		if prog.idx < floor then
			local repaired = newProgress(state, line, floor)
			prog.idx, prog.base, prog.done = repaired.idx, repaired.base, repaired.done
			continue
		end
		local quest = line.quests[prog.idx]
		if not isFinite(prog.base) or prog.base < 0 then
			prog.base = if quest then baseFor(state, quest.objective) else 0 -- progress restarts, never completes
		end
		if type(prog.done) ~= "boolean" then
			prog.done = false
		end
		if quest == nil then
			prog.done = false
			prog.base = 0
		end
	end
end

local function ensureDaily(state: State, ctx: Ctx, defs: any, q: any)
	local d = today(ctx.now)
	local dailyHistory = lifeStat(state, "daily.completed") > 0 or lifeStat(state, "daily.bonus") > 0
	local maxRerolls = if isInt(defs.DAILY_REROLLS) then math.max(0, defs.DAILY_REROLLS) else 1
	if type(q.daily) ~= "table" then
		q.daily = {}
	end
	local daily = q.daily
	if not isInt(daily.day) or daily.day < -1 then
		-- unreadable draw day: a ranch that has played dailies keeps today's slots as they are (fail closed)
		daily.day = if dailyHistory then d else -1
	end
	daily.aheadDays = cleanAhead(daily.aheadDays, d)
	if daily.day > d + 1 then
		-- a clearly broken future day: bound the lock to today (slots and claims kept) and remember the future
		-- day, so returning to the fast server does not redraw a set it already paid (round F, RT2)
		if table.find(daily.aheadDays, daily.day) == nil then
			table.insert(daily.aheadDays, daily.day)
			daily.aheadDays = cleanAhead(daily.aheadDays, d)
		end
		daily.day = d
	end
	if not isInt(daily.stage) then
		daily.stage = Quests.stage(state, ctx.config)
	end
	daily.stage = math.clamp(daily.stage, 1, defs.MAX_STAGE or 9)
	if type(daily.slots) ~= "table" then
		daily.slots = {}
	end
	local allowed: { [string]: boolean } = {}
	for i = 1, slotCount(defs) do
		allowed[SLOT_KEYS[i]] = true
	end
	local dropKeys = {}
	for k, slot in daily.slots do
		local def: DailyQuestDef? = if type(slot) == "table" and type(slot.id) == "string"
			then defs.daily.byId[slot.id]
			else nil
		if type(k) == "string" and allowed[k] == true and def ~= nil then
			local minTarget = dailyTarget(def, daily.stage)
			if not isInt(slot.target) or slot.target < minTarget then
				slot.target = minTarget -- never easier than the draw made it
			end
			if not isFinite(slot.base) or slot.base < 0 then
				slot.base = statSum(state, def.stats, true) -- progress restarts, never completes
			end
			if type(slot.done) ~= "boolean" then
				slot.done = false
			end
			if type(slot.claimed) ~= "boolean" then
				slot.claimed = true -- unreadable claim flag: assume claimed
			end
		else
			table.insert(dropKeys, k)
		end
	end
	for _, k in dropKeys do
		daily.slots[k] = nil
	end
	if type(daily.bonusClaimed) ~= "boolean" or #dropKeys > 0 then
		daily.bonusClaimed = true -- unreadable (or slots lost): assume claimed; a new day's draw resets it
	end
	if not isInt(daily.rerolls) then
		daily.rerolls = maxRerolls
	end
	daily.rerolls = math.clamp(daily.rerolls, 0, maxRerolls)
end

local function ensureSlice(state: State, ctx: Ctx, defs: any): any
	local q = state.quests
	local fresh = type(q) ~= "table"
	if fresh then
		q = {}
		state.quests = q
	end
	ensureLines(state, defs, q, fresh)
	ensureDaily(state, ctx, defs, q)
	return q
end

---------------------------------------------------------------------------------------------- derived

local function lineEntry(state: State, line: QuestLine, prog: any): any?
	local quest = line.quests[prog.idx]
	if quest == nil then
		return nil
	end
	local target = quest.objective.target
	local value = objectiveValue(state, quest.objective, prog.base)
	return {
		questId = quest.id,
		lineId = line.id,
		index = prog.idx,
		count = #line.quests,
		progress = math.min(value, target),
		target = target,
		ready = prog.done or value >= target,
		ack = quest.ack == true, -- lesson step: the overlay's "Got it" claims it while current (round G)
	}
end

local function writeDerived(state: State, config: any, now: number)
	local q = state.quests
	local derived = state.derived
	if type(q) ~= "table" or type(derived) ~= "table" then
		return
	end
	local defs = config.QuestDefs
	local offers = Quests.offers(state, config, now)
	local held = offers.held
	local lines = {}
	local claimable = 0
	local tutorial: any = nil
	for _, line: QuestLine in defs.list do
		local prog = q.lines[line.id]
		if prog ~= nil then
			local entry = lineEntry(state, line, prog)
			if entry ~= nil then
				-- round G staging: a held claim is shown as not ready yet (held = true)
				entry.held = entry.ready and held["quest:" .. entry.questId] == true
				entry.ready = entry.ready and not entry.held
				lines[line.id] = entry
				if entry.ready then
					claimable += 1
				end
				if line.kind == "tutorial" then
					tutorial = entry
				end
			end
		end
	end

	local d = today(now)
	local open = gateOpen(state, defs, now)
	local slots = {}
	local allClaimed = true
	local slotTotal = 0
	if q.daily.day == d then
		for i = 1, slotCount(defs) do
			local key = SLOT_KEYS[i]
			local slot = q.daily.slots[key]
			if slot ~= nil then
				local def: DailyQuestDef? = defs.daily.byId[slot.id]
				if def ~= nil then
					slotTotal += 1
					local value = if open then math.max(0, statSum(state, def.stats, true) - slot.base) else 0
					local fact = open and (slot.done or value >= slot.target)
					local slotHeld = fact and not slot.claimed and held["daily." .. key] == true
					local ready = fact and not slotHeld
					if ready and not slot.claimed then
						claimable += 1
					end
					if not slot.claimed then
						allClaimed = false
					end
					slots[key] = {
						id = slot.id,
						questId = "daily." .. key,
						title = def.title,
						icon = def.icon,
						text = Quests.dailyText(config, slot.id, slot.target),
						progress = math.min(value, slot.target),
						target = slot.target,
						ready = ready,
						held = slotHeld,
						claimed = slot.claimed,
						reward = Quests.dailyReward(config, slot.id, q.daily.stage),
					}
				end
			end
		end
	else
		allClaimed = false
	end
	local bonusFact = open and slotTotal > 0 and allClaimed and not q.daily.bonusClaimed
	local bonusHeld = bonusFact and held["daily.bonus"] == true
	local bonusReady = bonusFact and not bonusHeld
	if bonusReady then
		claimable += 1
	end
	local maxRerolls = if isInt(defs.DAILY_REROLLS) then defs.DAILY_REROLLS else 1
	-- round G (decision E): what still keeps the daily quests closed, for the Quests screen
	local gate = defs.DAILY_GATE
	local unlock: any = nil
	if not open and type(gate) == "table" then
		unlock = {
			sold = math.floor(lifeAtLeastZero(state, "cows.sold")),
			soldNeeded = if isFinite(gate.sold) then gate.sold else 0,
			secondsLeft = math.max(0, math.ceil((if isFinite(gate.seconds) then gate.seconds else 0) - ranchAge(state, now))),
		}
	end
	local heldKeys: { string } = {}
	for key in held do
		table.insert(heldKeys, key)
	end
	table.sort(heldKeys)

	derived.quests = {
		tutorial = tutorial, -- nil once the tutorial is finished
		tutorialDone = q.lines.tutorial ~= nil and q.lines.tutorial.idx > #defs.tutorial.quests,
		lines = lines,
		claimable = claimable,
		rewardMult = rewardMultOf(state, defs),
		stage = Quests.stage(state, config),
		daily = {
			day = q.daily.day,
			stage = q.daily.stage,
			resetsAt = (d + 1) * DAY_SECONDS, -- assumes Util.dayIndex(now) = floor(now / 86400)
			slots = slots,
			bonusReady = bonusReady,
			bonusHeld = bonusHeld,
			bonusClaimed = q.daily.bonusClaimed,
			rerollsLeft = math.max(0, maxRerolls - q.daily.rerolls),
			locked = not open, -- round G: the daily quests have not opened yet
			unlock = unlock, -- { sold, soldNeeded, secondsLeft } while locked
		},
		-- round G (decision E): the first-ten-minutes claim staging; Achievements and Daily read it
		offers = {
			early = offers.early,
			limit = offers.limit,
			offered = offers.offered,
			held = heldKeys,
		},
	}
end

---------------------------------------------------------------------------------------------- exported readers

-- The quest the HUD tracker shows: the current tutorial step first; otherwise the first claimable side quest,
-- then the first claimable daily quest, then the current quest of the first active side line. nil when nothing.
function Quests.tracked(state: State, config: any): TrackedQuest?
	local q = state.quests
	if type(q) ~= "table" or type(q.lines) ~= "table" then
		return nil
	end
	local defs = config.QuestDefs
	local firstOpen: TrackedQuest? = nil
	for _, line: QuestLine in defs.list do
		local prog = q.lines[line.id]
		if prog ~= nil then
			local quest = line.quests[prog.idx]
			if quest ~= nil then
				local target = quest.objective.target
				local value = objectiveValue(state, quest.objective, prog.base)
				local entry: TrackedQuest = {
					id = quest.id,
					title = if defs.guidance and not prog.done and value < target then defs.guidance(state, quest).title else quest.title,
					progress = math.min(value, target),
					target = target,
					claimable = prog.done or value >= target,
					isTutorial = line.kind == "tutorial",
				}
				if line.kind == "tutorial" or entry.claimable then
					return entry
				end
				if firstOpen == nil then
					firstOpen = entry
				end
			end
		end
	end
	if type(q.daily) == "table" and type(q.daily.slots) == "table" then
		for i = 1, slotCount(defs) do
			local slot = q.daily.slots[SLOT_KEYS[i]]
			if slot ~= nil and not slot.claimed then
				local def: DailyQuestDef? = defs.daily.byId[slot.id]
				if def ~= nil then
					local value = math.max(0, statSum(state, def.stats, true) - slot.base)
					if slot.done or value >= slot.target then
						return {
							id = "daily." .. SLOT_KEYS[i],
							title = def.title,
							progress = slot.target,
							target = slot.target,
							claimable = true,
							isTutorial = false,
						}
					end
				end
			end
		end
	end
	return firstOpen
end

-- Current quest definition of a line (nil when the line is not active or finished).
function Quests.current(state: State, config: any, lineId: string): QuestDef?
	local q = state.quests
	if type(q) ~= "table" or type(q.lines) ~= "table" then
		return nil
	end
	local line: QuestLine? = config.QuestDefs.byId[lineId]
	local prog = q.lines[lineId]
	if line == nil or prog == nil then
		return nil
	end
	return line.quests[prog.idx]
end

-- Progress of a line quest or a daily slot id ("daily.1"): (value capped at target, target, ready).
function Quests.progress(state: State, config: any, questId: string): (number, number, boolean)
	local q = state.quests
	local defs = config.QuestDefs
	if type(q) ~= "table" then
		return 0, 1, false
	end
	local slotKey = string.match(questId, "^daily%.(%d)$")
	if slotKey ~= nil then
		local slot = q.daily.slots[slotKey]
		local def: DailyQuestDef? = if slot then defs.daily.byId[slot.id] else nil
		if slot == nil or def == nil then
			return 0, 1, false
		end
		local value = math.max(0, statSum(state, def.stats, true) - slot.base)
		return math.min(value, slot.target), slot.target, slot.done or value >= slot.target
	end
	local quest: QuestDef? = defs.quests[questId]
	if quest == nil then
		return 0, 1, false
	end
	local prog = q.lines[quest.lineId]
	local target = quest.objective.target
	if prog == nil or prog.idx < quest.index then
		return 0, target, false
	end
	if prog.idx > quest.index then
		return target, target, true
	end
	local value = objectiveValue(state, quest.objective, prog.base)
	return math.min(value, target), target, prog.done or value >= target
end

---------------------------------------------------------------------------------------------- commands

local function grantScaled(state: State, ctx: Ctx, defs: any, reward: Reward, reason: string): (Reward, number, number)
	local scaled = Quests.scaleReward(reward, rewardMultOf(state, defs), claimCapOf(defs))
	local granted = Rewards.grant(state, scaled, reason, ctx)
	local yen = if type(granted) == "table" and isFinite(granted.yen) then granted.yen else 0
	local rep = if type(granted) == "table" and isFinite(granted.rep) then granted.rep else 0
	return scaled, yen, rep
end

local function claimLine(state: State, ctx: Ctx, defs: any, q: any, quest: QuestDef): (boolean, any)
	local line: QuestLine? = defs.byId[quest.lineId]
	local prog = q.lines[quest.lineId]
	if line == nil or prog == nil then
		return false, "Locked"
	end
	if quest.index < prog.idx then
		return false, "Invalid" -- already claimed
	end
	if quest.index > prog.idx then
		return false, "Locked" -- an earlier quest of the line is still open
	end
	-- A lesson step (quest.ack, round G decision D) is acknowledged by claiming it: the overlay's "Got it" sends
	-- Quests.Claim while the step is current. Its objective is only the online fallback for clients that don't.
	local met = prog.done or quest.ack == true or objectiveValue(state, quest.objective, prog.base) >= quest.objective.target
	if not met then
		return false, "NotReady"
	end

	-- mutate
	if not prog.done then
		ctx.emit("Quests.Completed", { questId = quest.id })
	end
	local reward, yen, rep = grantScaled(state, ctx, defs, quest.reward, "quest:" .. quest.id)
	Stats.inc(state, "quests.completed", 1)
	Stats.inc(state, if line.kind == "tutorial" then "quests.tutorial" else "quests.side", 1)
	prog.idx += 1
	local nextQuest = line.quests[prog.idx]
	prog.done = false
	prog.base = if nextQuest then baseFor(state, nextQuest.objective) else 0
	local nextId = if nextQuest then nextQuest.id else nil
	ctx.emit("Quests.Claimed", {
		questId = quest.id,
		lineId = line.id,
		kind = line.kind,
		yen = yen,
		rep = rep,
		nextId = nextId,
	})
	if nextQuest and objectiveValue(state, nextQuest.objective, prog.base) >= nextQuest.objective.target then
		prog.done = true
		ctx.emit("Quests.Completed", { questId = nextQuest.id })
	end
	writeDerived(state, ctx.config, ctx.now)
	return true, { questId = quest.id, kind = line.kind, reward = reward, yen = yen, rep = rep, nextId = nextId }
end

local function claimDaily(state: State, ctx: Ctx, defs: any, q: any, key: string): (boolean, any)
	if q.daily.day ~= today(ctx.now) then
		return false, "NotFound"
	end
	local index = tonumber(key)
	if index == nil or index < 1 or index > slotCount(defs) then
		return false, "NotFound"
	end
	local slot = q.daily.slots[key]
	if slot == nil then
		return false, "NotFound"
	end
	local def: DailyQuestDef? = defs.daily.byId[slot.id]
	if def == nil then
		return false, "NotFound"
	end
	if slot.claimed then
		return false, "Invalid"
	end
	if not gateOpen(state, defs, ctx.now) then
		return false, "Locked" -- round G: daily quests have not opened yet
	end
	local met = slot.done or (statSum(state, def.stats, true) - slot.base >= slot.target)
	if not met then
		return false, "NotReady"
	end
	local base = Quests.dailyReward(ctx.config, def.id, q.daily.stage)
	if base == nil then
		return false, "NotFound"
	end

	local questId = "daily." .. key
	if not slot.done then
		ctx.emit("Quests.Completed", { questId = questId })
	end
	local reward, yen, rep = grantScaled(state, ctx, defs, base, "daily:" .. def.id)
	slot.done = true
	slot.claimed = true
	Stats.inc(state, "daily.completed", 1)
	ctx.emit("Quests.Claimed", { questId = questId, lineId = "daily", kind = "daily", dailyId = def.id, yen = yen, rep = rep })
	writeDerived(state, ctx.config, ctx.now)
	return true, { questId = questId, kind = "daily", dailyId = def.id, reward = reward, yen = yen, rep = rep }
end

local function claimBonus(state: State, ctx: Ctx, defs: any, q: any): (boolean, any)
	if q.daily.day ~= today(ctx.now) then
		return false, "NotFound"
	end
	if q.daily.bonusClaimed then
		return false, "Invalid"
	end
	if not gateOpen(state, defs, ctx.now) then
		return false, "Locked"
	end
	local total = 0
	for i = 1, slotCount(defs) do
		local slot = q.daily.slots[SLOT_KEYS[i]]
		if slot ~= nil then
			total += 1
			if not slot.claimed then
				return false, "NotReady"
			end
		end
	end
	if total == 0 then
		return false, "NotReady"
	end

	local reward, yen, rep = grantScaled(state, ctx, defs, defs.DAILY_BONUS, "daily:bonus")
	q.daily.bonusClaimed = true
	Stats.inc(state, "daily.bonus", 1)
	ctx.emit("Quests.Claimed", { questId = "daily.bonus", lineId = "daily", kind = "dailyBonus", yen = yen, rep = rep })
	writeDerived(state, ctx.config, ctx.now)
	return true, { questId = "daily.bonus", kind = "dailyBonus", reward = reward, yen = yen, rep = rep }
end

local function cmdClaim(state: State, args: any, ctx: Ctx): (boolean, any)
	if type(args) ~= "table" then
		return false, "BadArgs"
	end
	local defs = ctx.config.QuestDefs
	local questId = args.questId
	local maxLen = defs.MAX_ID_LENGTH or 64
	if type(questId) ~= "string" or #questId == 0 or #questId > maxLen then
		return false, "BadArgs"
	end
	local q = state.quests
	if type(q) ~= "table" then
		return false, "NotFound"
	end
	if questId == "daily.bonus" then
		return claimBonus(state, ctx, defs, q)
	end
	local key = string.match(questId, "^daily%.(%d)$")
	if key ~= nil then
		return claimDaily(state, ctx, defs, q, key)
	end
	local quest: QuestDef? = defs.quests[questId]
	if quest == nil then
		return false, "NotFound"
	end
	return claimLine(state, ctx, defs, q, quest)
end

local function cmdRerollDaily(state: State, args: any, ctx: Ctx): (boolean, any)
	if type(args) ~= "table" then
		return false, "BadArgs"
	end
	local defs = ctx.config.QuestDefs
	local index = args.slot
	if not isInt(index) or index < 1 or index > slotCount(defs) then
		return false, "BadArgs"
	end
	local q = state.quests
	if type(q) ~= "table" or q.daily.day ~= today(ctx.now) then
		return false, "NotFound"
	end
	local key = SLOT_KEYS[index]
	local slot = q.daily.slots[key]
	if slot == nil then
		return false, "NotFound"
	end
	if not gateOpen(state, defs, ctx.now) then
		return false, "Locked"
	end
	local slotDef: DailyQuestDef? = defs.daily.byId[slot.id]
	local finished = slot.done
		or (slotDef ~= nil and statSum(state, slotDef.stats, true) - slot.base >= slot.target)
	if slot.claimed or finished then
		return false, "Invalid"
	end
	local maxRerolls = if isInt(defs.DAILY_REROLLS) then defs.DAILY_REROLLS else 1
	if q.daily.rerolls >= maxRerolls then
		return false, "Limit"
	end
	local exclude: { [string]: boolean } = {}
	for _, other in q.daily.slots do
		exclude[other.id] = true
	end
	local pool = eligibleDailies(state, defs, exclude)
	if #pool == 0 then
		return false, "Limit"
	end

	local pick: DailyQuestDef = ctx.rng:weighted(pool, weightOf)
	local oldId = slot.id
	q.daily.slots[key] = makeSlot(state, pick, q.daily.stage)
	q.daily.rerolls += 1
	ctx.emit("Quests.DailyRerolled", { slot = index, oldId = oldId, newId = pick.id })
	writeDerived(state, ctx.config, ctx.now)
	return true, { slot = index, questId = "daily." .. key, dailyId = pick.id, target = q.daily.slots[key].target }
end

---------------------------------------------------------------------------------------------- system

function Quests.init(state: State, ctx: Ctx)
	local defs = ctx.config.QuestDefs
	local q = ensureSlice(state, ctx, defs)
	activateLines(state, defs, q)
	refreshDaily(state, ctx, defs, q, false)
	if not gateOpen(state, defs, ctx.now) then
		holdLockedDaily(state, defs, q)
	end
end

function Quests.derive(state: State, ctx: Ctx)
	writeDerived(state, ctx.config, ctx.now)
end

function Quests.step(state: State, _dt: number, ctx: Ctx)
	local q = state.quests
	if type(q) ~= "table" then
		return
	end
	local defs = ctx.config.QuestDefs
	refreshDaily(state, ctx, defs, q, true)
	if not gateOpen(state, defs, ctx.now) then
		holdLockedDaily(state, defs, q)
	end
	activateLines(state, defs, q)
	evaluate(state, ctx, defs, q)
	if not ctx.offline then
		writeDerived(state, ctx.config, ctx.now)
	end
end

-- The player's own feed choice (round F, E1): Herd.SetFeed emits "Herd.FeedChanged" { feedId, count } only on
-- success; automatic feeding never emits it. Counted once per command.
function Quests.onEvent(state: State, name: string, payload: any, _ctx: Ctx)
	if name == "Herd.FeedChanged" and type(payload) == "table" and isFinite(payload.count) and payload.count > 0 then
		Stats.inc(state, "feed.changes", 1)
	end
end

function Quests.onPrestige(state: State, ctx: Ctx)
	local q = state.quests
	if type(q) ~= "table" or type(q.lines) ~= "table" then
		return
	end
	for _, line: QuestLine in ctx.config.QuestDefs.list do
		if line.scope == "run" then
			q.lines[line.id] = nil
			if type(q.started) == "table" then
				q.started[line.id] = nil
			end
		end
	end
end

Quests.commands = {
	Claim = cmdClaim,
	RerollDaily = cmdRerollDaily,
}

return Quests
