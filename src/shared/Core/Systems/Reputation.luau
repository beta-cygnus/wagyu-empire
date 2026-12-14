--!strict
-- Reputation (G6a, layer L1): brand reputation points and the six tiers of GAME_FRAME §9.
-- Slice: state.reputation. No randomness. See design/specs/G6a_Prestige.md.
--
-- Sources of points:
--   * Reputation.add(state, amount, reason, ctx) — called by Rewards (quests, dailies, achievements),
--     Contracts (deliveries) and anyone else; applies the modifier "reputation.gain".
--   * onEvent "Market.CowSold" / "Processing.CowProcessed" — grade-based reputation (ReputationTiers.SALE_REP).
--   * Penalties: Reputation.add with a negative amount / Reputation.penalize (failed contracts, G4).
-- Tiers never drop within a run: a penalty never takes points below the current tier's threshold.
-- Prestige keeps a share (mod "prestige.keepRep").

local Types = require("../Types")
local Util = require("../Util")
local Mods = require("../Mods")
local Stats = require("../Stats")
local Unlocks = require("../Unlocks")

type State = Types.State
type Ctx = Types.Ctx

export type ReputationState = {
	points: number,
	tier: number,
	sources: { [string]: number },
}

export type Progress = {
	tier: number,
	name: string,
	icon: string,
	points: number,
	floor: number, -- threshold of the current tier
	nextAt: number?, -- threshold of the next tier (nil at Legendary)
	nextName: string?,
	frac: number, -- 0..1 progress toward the next tier (1 at Legendary)
}

local Reputation = {}
Reputation.name = "Reputation"

local function tiersOf(config: any): any
	return config.ReputationTiers
end

local function slice(state: State): ReputationState?
	local s = state.reputation
	if type(s) ~= "table" then
		return nil
	end
	return s :: ReputationState
end

-- Pure: tier index (1..#list) for a point total.
function Reputation.tierFor(points: number, config: any): number
	local list = tiersOf(config).list
	local tier = 1
	if not Util.isFiniteNumber(points) then
		return 1
	end
	for i, def in list do
		if points >= def.points then
			tier = i
		end
	end
	return tier
end

-- Pure accessors (GAME_FRAME §5).
function Reputation.points(state: State): number
	local s = slice(state)
	if s == nil then
		return 0
	end
	return s.points
end

function Reputation.tier(state: State): number
	local s = slice(state)
	if s == nil then
		return 1
	end
	return s.tier
end

-- Pure: display progress toward the next tier.
function Reputation.progress(state: State, config: any): Progress
	local list = tiersOf(config).list
	local points = Reputation.points(state)
	local tier = Util.clamp(Reputation.tier(state), 1, #list)
	local def = list[tier]
	local nextDef = list[tier + 1]
	local frac = 1
	local nextAt: number? = nil
	local nextName: string? = nil
	if nextDef ~= nil then
		nextAt = nextDef.points
		nextName = nextDef.name
		local span = nextDef.points - def.points
		frac = if span > 0 then Util.clamp((points - def.points) / span, 0, 1) else 1
	end
	return {
		tier = tier,
		name = def.name,
		icon = def.icon,
		points = points,
		floor = def.points,
		nextAt = nextAt,
		nextName = nextName,
		frac = frac,
	}
end

-- Pure: points that survive a Legacy reset (share from mod "prestige.keepRep", clamped to KEEP_SHARE_MAX).
function Reputation.keptOnReset(state: State, config: any?): number
	local maxShare = 0.5
	if config ~= nil and config.ReputationTiers ~= nil and Util.isFiniteNumber(config.ReputationTiers.KEEP_SHARE_MAX) then
		maxShare = config.ReputationTiers.KEEP_SHARE_MAX
	end
	local share = Mods.get(state, "prestige.keepRep", 0)
	if not Util.isFiniteNumber(share) then
		share = 0
	end
	share = Util.clamp(share, 0, maxShare)
	return math.floor(Reputation.points(state) * share)
end

local function sourceKey(reason: string, s: ReputationState, maxKeys: number): string
	local key = reason
	local cut = string.find(key, "[:%.]")
	if cut ~= nil then
		key = string.sub(key, 1, cut - 1)
	end
	key = string.gsub(key, "[^%w_%-]", "")
	if #key == 0 then
		key = "other"
	end
	if #key > 24 then
		key = string.sub(key, 1, 24)
	end
	-- keep room for the "other" bucket so the total never exceeds maxKeys
	if s.sources[key] == nil and key ~= "other" and Util.count(s.sources) >= maxKeys - 1 then
		key = "other"
	end
	return key
end

-- Applies tier change side effects (flags, stats, events, mods). `announce` = emit TierUp events.
local function syncTier(state: State, s: ReputationState, ctx: Ctx, announce: boolean)
	local cfg = tiersOf(ctx.config)
	-- Invariant: tier == tierFor(points). Points never decrease during a run, so tiers are never lost.
	local newTier = Reputation.tierFor(s.points, ctx.config)
	local oldTier = s.tier
	if newTier ~= oldTier then
		s.tier = newTier
		Mods.invalidate(state)
	end
	for i = 1, newTier do
		local def = cfg.list[i]
		for _, flag in def.unlocks do
			Unlocks.grant(state, flag, ctx)
		end
	end
	Stats.max(state, "rep.tier", newTier)
	Stats.max(state, "rep.points", math.floor(s.points))
	if announce and newTier > oldTier then
		for i = oldTier + 1, newTier do
			ctx.emit("Reputation.TierUp", { tier = i, name = cfg.list[i].name })
		end
	end
end

-- Removes up to `amount` (> 0) points, never below the current tier's threshold (tiers are never lost
-- within a run). No "reputation.gain". Returns points removed (>= 0). Emits "Reputation.Lost".
local function remove(s: ReputationState, amount: number, reason: string, ctx: Ctx): number
	local cfg = tiersOf(ctx.config)
	local def = cfg.list[s.tier]
	local floor = if def ~= nil then def.points else 0
	local removed = Util.round(math.min(amount, cfg.MAX_ADD, math.max(s.points - floor, 0)), 2)
	if removed <= 0 then
		return 0
	end
	s.points = math.max(Util.round(s.points - removed, 2), floor)
	local key = sourceKey(if type(reason) == "string" then reason else "other", s, cfg.SOURCE_KEYS_MAX)
	ctx.emit("Reputation.Lost", { amount = removed, reason = key, points = s.points })
	return removed
end

-- GAME_FRAME §5. Adds `amount * reputation.gain` points (rounded to 2 decimals). Returns points added.
-- A negative amount is a penalty (G4 failed contracts): see Reputation.penalize; returns the negative delta.
-- Stats "rep.points" (lifetime counter) and "sources" only ever grow.
function Reputation.add(state: State, amount: number, reason: string, ctx: Ctx): number
	local s = slice(state)
	if s == nil then
		return 0
	end
	if not Util.isFiniteNumber(amount) or amount == 0 then
		return 0
	end
	if amount < 0 then
		return -remove(s, -amount, reason, ctx)
	end
	local cfg = tiersOf(ctx.config)
	local gain = Mods.get(state, "reputation.gain", 1)
	if not Util.isFiniteNumber(gain) or gain < 0 then
		gain = 0
	end
	local added = Util.round(math.min(amount * gain, cfg.MAX_ADD), 2)
	local room = cfg.POINTS_CAP - s.points
	if added > room then
		added = Util.round(math.max(room, 0), 2)
	end
	if added <= 0 then
		return 0
	end
	s.points = Util.round(s.points + added, 2)
	local key = sourceKey(if type(reason) == "string" then reason else "other", s, cfg.SOURCE_KEYS_MAX)
	s.sources[key] = Util.round((s.sources[key] or 0) + added, 2)
	Stats.inc(state, "rep.points", added)
	ctx.emit("Reputation.Gained", { amount = added, reason = key, points = s.points })
	syncTier(state, s, ctx, true)
	return added
end

-- Penalty (e.g. a failed contract): removes up to `amount` (> 0) points without "reputation.gain",
-- never below the current tier's threshold. Returns points removed (>= 0; 0 for bad amounts).
function Reputation.penalize(state: State, amount: number, reason: string, ctx: Ctx): number
	local s = slice(state)
	if s == nil or not Util.isFiniteNumber(amount) or amount <= 0 then
		return 0
	end
	return remove(s, amount, reason, ctx)
end

-- Pure: reputation a grading event is worth before "reputation.gain". channel = "auction" | "butchery".
function Reputation.saleValue(grade: any, total: number, channel: string, config: any): number
	if type(grade) ~= "table" then
		return 0
	end
	local rep = tiersOf(config).SALE_REP
	local q = grade.quality
	if not Util.isFiniteNumber(q) then
		return 0
	end
	q = Util.clamp(math.floor(q), 1, #rep.QUALITY_BASE)
	local base = rep.QUALITY_BASE[q]
	local value: number
	if channel == "butchery" then
		local bms = if Util.isFiniteNumber(grade.bms) then Util.clamp(grade.bms, 0, 12) else 0
		value = base * rep.BUTCHERY_MULT + rep.BMS_COEF * bms
	else
		local t = if Util.isFiniteNumber(total) and total > 0 then total else 0
		value = base + rep.VALUE_COEF * math.sqrt(t)
	end
	if grade.label == "A5" then
		value += rep.A5_BONUS
	end
	return Util.clamp(value, 0, rep.MAX_PER_SALE)
end

local function defaultSlice(): ReputationState
	return { points = 0, tier = 1, sources = {} }
end

function Reputation.init(state: State, ctx: Ctx)
	if type(state.reputation) ~= "table" then
		state.reputation = defaultSlice()
	end
	local s = state.reputation :: ReputationState
	local cfg = tiersOf(ctx.config)
	if type(s.sources) ~= "table" then
		s.sources = {}
	end
	-- sanitize sources: finite positive numbers with valid keys, capped count (sorted for determinism).
	-- A loaded save is untrusted (verifier round C). Round F: a source above POINTS_CAP is impossible (no
	-- bucket can outgrow the total) and is dropped, not clamped to the cap.
	local clean: { [string]: number } = {}
	local n = 0
	local sourceSum = 0
	for _, k in Util.sortedKeys(s.sources) do
		local v = s.sources[k]
		if
			type(k) == "string"
			and #k > 0
			and #k <= 24
			and Util.isFiniteNumber(v)
			and v > 0
			and v <= cfg.POINTS_CAP
			and string.find(k, "[^%w_%-]") == nil
		then
			if n < cfg.SOURCE_KEYS_MAX then
				clean[k] = Util.round(v, 2)
				sourceSum += clean[k]
				n += 1
			end
		end
	end
	s.sources = clean
	-- Points (round F, RT_Saves "corrupted reputation (1e300) ... do not become the top tier"): a negative or
	-- non-finite total is a fresh ranch (0). A total above POINTS_CAP cannot be explained by play, so it is
	-- NOT clamped to the cap (that laundered garbage into Legendary): it is rebuilt from what the save can
	-- vouch for, i.e. the lower of the summed sources (gains per reason; penalties are not subtracted, so this
	-- never undercounts an honest total) and the lifetime stat "rep.points" (every point ever gained), and it
	-- never lands above the tier the save itself recorded. Either witness unreadable -> 0 (starting value).
	-- In-range totals are legal values and load unchanged (the owner's schema-1 save is untouched).
	local savedTier = s.tier
	if not Util.isFiniteNumber(s.points) or s.points < 0 then
		s.points = 0
	elseif s.points > cfg.POINTS_CAP then
		local lifetime = Stats.get(state, "rep.points")
		local rebuilt = if Util.isFiniteNumber(lifetime) and lifetime > 0 then math.min(sourceSum, lifetime) else 0
		if
			Util.isFiniteNumber(savedTier)
			and savedTier == math.floor(savedTier)
			and savedTier >= 1
			and savedTier < #cfg.list
		then
			-- stay below the next tier's threshold: the rebuild may never promote the ranch
			rebuilt = math.min(rebuilt, cfg.list[savedTier + 1].points - 0.01)
		end
		s.points = math.max(rebuilt, 0)
	end
	s.points = Util.round(math.min(s.points, cfg.POINTS_CAP), 2)
	if not Util.isFiniteNumber(s.tier) then
		s.tier = 1
	end
	s.tier = Reputation.tierFor(s.points, ctx.config)
	syncTier(state, s, ctx, false)
end

function Reputation.contribute(state: State, add: Types.ModAdder, ctx: Ctx)
	local s = slice(state)
	if s == nil then
		return
	end
	local def = tiersOf(ctx.config).list[s.tier]
	if def == nil then
		return
	end
	for _, m in def.mods do
		add(m.key, m.kind, m.value)
	end
end

function Reputation.derive(state: State, ctx: Ctx)
	if type(state.derived) ~= "table" then
		return
	end
	state.derived.reputation = Reputation.progress(state, ctx.config)
end

function Reputation.onEvent(state: State, name: string, payload: any, ctx: Ctx)
	if name ~= "Market.CowSold" and name ~= "Processing.CowProcessed" then
		return
	end
	if type(payload) ~= "table" then
		return
	end
	-- Seam with G3/G4 (agreed with G3, design/requests/G3.md): a payload carrying a numeric `rep` was already
	-- credited by its emitter. Market credits Reputation.saleValue x market-event rep mult itself ("sale") and
	-- reports it as payload.rep, so it is skipped here. Processing.CowProcessed carries no `rep`: credited here.
	if type(payload.rep) == "number" then
		return
	end
	local channel = if name == "Processing.CowProcessed" then "butchery" else "auction"
	local total = if Util.isFiniteNumber(payload.total) then payload.total else 0
	local value = Reputation.saleValue(payload.grade, total, channel, ctx.config)
	if value > 0 then
		Reputation.add(state, value, if channel == "butchery" then "butchery" else "sale", ctx)
	end
end

function Reputation.onPrestige(state: State, ctx: Ctx)
	local s = slice(state)
	if s == nil then
		state.reputation = defaultSlice()
		return
	end
	local kept = Reputation.keptOnReset(state, ctx.config)
	s.points = kept
	s.sources = {}
	if kept > 0 then
		s.sources.legacy = kept
	end
	s.tier = Reputation.tierFor(kept, ctx.config)
	Mods.invalidate(state)
end

return Reputation
