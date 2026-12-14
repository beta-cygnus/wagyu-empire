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
	if q.daily.day == today(ctx.now) then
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
	}
end

local function writeDerived(state: State, config: any, now: number)
	local q = state.quests
	local derived = state.derived
	if type(q) ~= "table" or type(derived) ~= "table" then
		return
	end
	local defs = config.QuestDefs
	local lines = {}
	local claimable = 0
	local tutorial: any = nil
	for _, line: QuestLine in defs.list do
		local prog = q.lines[line.id]
		if prog ~= nil then
			local entry = lineEntry(state, line, prog)
			if entry ~= nil then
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
					local value = math.max(0, statSum(state, def.stats, true) - slot.base)
					local ready = slot.done or value >= slot.target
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
						claimed = slot.claimed,
						reward = Quests.dailyReward(config, slot.id, q.daily.stage),
					}
				end
			end
		end
	else
		allClaimed = false
	end
	local bonusReady = slotTotal > 0 and allClaimed and not q.daily.bonusClaimed
	if bonusReady then
		claimable += 1
	end
	local maxRerolls = if isInt(defs.DAILY_REROLLS) then defs.DAILY_REROLLS else 1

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
			bonusClaimed = q.daily.bonusClaimed,
			rerollsLeft = math.max(0, maxRerolls - q.daily.rerolls),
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
					title = quest.title,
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
	local met = prog.done or objectiveValue(state, quest.objective, prog.base) >= quest.objective.target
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
