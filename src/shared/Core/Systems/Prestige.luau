--!strict
-- Prestige / "Legacy" (G6a, layer L7). Slice: state.prestige (lifetime: survives every reset).
-- * Legacy Points (LP) from this run's earnings (run stat "yen.earned") on a concave curve x "legacy.gain".
-- * Prestige.Reset emits the kernel event "Kernel.PrestigeReset"; the kernel then runs every onPrestige,
--   resets wallet / runStats / non-perm flags, re-inits and emits "Kernel.PrestigeDone".
-- * A perk tree (Config/PrestigePerks) bought with LP: permanent modifiers and perm.* flags.
-- No randomness. See design/specs/G6a_Prestige.md.

local Types = require("../Types")
local Util = require("../Util")
local Mods = require("../Mods")
local Stats = require("../Stats")
local Unlocks = require("../Unlocks")
local Requirements = require("../Requirements")
local Reputation = require("./Reputation")
local Boosts = require("./Boosts")

type State = Types.State
type Ctx = Types.Ctx

export type LegacyRun = {
	n: number,
	at: number,
	seconds: number,
	earnings: number,
	points: number,
	tier: number,
	rep: number,
}
export type PrestigeState = {
	points: number, -- unspent LP
	earned: number, -- LP ever earned
	spent: number, -- LP invested in perks (recomputed from config in init)
	count: number, -- completed resets
	perks: { [string]: number }, -- perkId -> rank (absent = 0)
	history: { LegacyRun }, -- oldest -> newest, <= HISTORY_MAX
	best: { points: number, earnings: number, seconds: number },
	runStartedAt: number,
}
export type Preview = {
	earnings: number, -- run stat yen.earned
	points: number, -- LP a reset would grant now
	gainMult: number, -- Mods "legacy.gain"
	minEarnings: number,
	nextPointAt: number, -- run earnings at which the preview reaches points + 1
	canReset: boolean,
	missing: { string }, -- why not (Requirements.missing strings + "earnings>=N" / "unlock:sys.prestige")
	keepRep: number, -- reputation points kept after the reset
	startYen: number, -- wallet after the reset (Balance.START_YEN + prestige.startYen)
	boostsLost: number, -- active boosts that will end
	runSeconds: number, -- run stat playtime
	unspent: number, -- current unspent LP
	count: number, -- completed resets so far
}

local Prestige = {}
Prestige.name = "Prestige"

local function cfgOf(config: any): any
	return config.PrestigePerks
end

local function slice(state: State): PrestigeState?
	local s = state.prestige
	if type(s) ~= "table" then
		return nil
	end
	return s :: PrestigeState
end

-- Pure accessors --------------------------------------------------------------------------------------

function Prestige.points(state: State): number
	local s = slice(state)
	return if s ~= nil then s.points else 0
end

function Prestige.count(state: State): number
	local s = slice(state)
	return if s ~= nil then s.count else 0
end

function Prestige.rank(state: State, perkId: string): number
	local s = slice(state)
	if s == nil or type(perkId) ~= "string" then
		return 0
	end
	return s.perks[perkId] or 0
end

-- Pure: LP for `earnings` at gain multiplier `gainMult`.
function Prestige.pointsFor(earnings: number, gainMult: number, config: any): number
	local c = cfgOf(config)
	if not Util.isFiniteNumber(earnings) or earnings <= 0 then
		return 0
	end
	local g = if Util.isFiniteNumber(gainMult) and gainMult > 0 then gainMult else 0
	local raw = c.LEGACY_SCALE * (earnings / c.LEGACY_REF) ^ c.LEGACY_EXP * g
	if not Util.isFiniteNumber(raw) then
		return 0
	end
	return math.clamp(math.floor(raw + 1e-9), 0, c.POINTS_CAP)
end

-- Pure: run earnings needed to reach `points` LP at `gainMult` (inverse of pointsFor).
function Prestige.earningsFor(points: number, gainMult: number, config: any): number
	local c = cfgOf(config)
	if not Util.isFiniteNumber(points) or points <= 0 or not Util.isFiniteNumber(gainMult) or gainMult <= 0 then
		return 0
	end
	local e = c.LEGACY_REF * (points / (c.LEGACY_SCALE * gainMult)) ^ (1 / c.LEGACY_EXP)
	if not Util.isFiniteNumber(e) or e > 1e18 then
		return 1e18 -- keep state.derived JSON-safe (no inf)
	end
	return math.ceil(e)
end

-- Pure: LP cost of buying rank `rank` (1-based) of a perk definition.
function Prestige.perkCost(def: any, rank: number): number
	return def.baseCost + def.costStep * (rank - 1)
end

-- Pure: total LP invested in `rank` ranks of a perk.
function Prestige.perkTotalCost(def: any, rank: number): number
	local total = 0
	for r = 1, rank do
		total += Prestige.perkCost(def, r)
	end
	return total
end

-- Pure: value of one perk mod at a rank (0 at rank 0).
function Prestige.perkModValue(mod: any, rank: number): number
	if rank <= 0 then
		return 0
	end
	if type(mod.byRank) == "table" then
		local n = #mod.byRank
		if n == 0 then
			return 0
		end
		return mod.byRank[math.min(rank, n)]
	end
	return (mod.perRank or 0) * rank
end

-- Pure: can `perkId` be bought (next rank)? Returns (ok, errCode?, detail?).
function Prestige.canBuy(state: State, perkId: string, config: any): (boolean, string?, any)
	local s = slice(state)
	if s == nil then
		return false, "NotReady", nil
	end
	local def = cfgOf(config).byId[perkId]
	if def == nil then
		return false, "NotFound", perkId
	end
	local rank = s.perks[perkId] or 0
	if rank >= def.maxRank then
		return false, "Limit", def.maxRank
	end
	local missing: { string } = {}
	for _, req in def.requires do
		if (s.perks[req.id] or 0) < req.rank then
			table.insert(missing, `perk:{req.id}>={req.rank}`)
		end
	end
	if #missing > 0 then
		return false, "Requirements", missing
	end
	local cost = Prestige.perkCost(def, rank + 1)
	if s.points < cost then
		return false, "InsufficientFunds", cost
	end
	return true, nil, cost
end

-- Pure: what a reset would do right now.
function Prestige.preview(state: State, config: any): Preview
	local c = cfgOf(config)
	local s = slice(state)
	local earnings = Stats.getRun(state, "yen.earned")
	local gain = Mods.get(state, "legacy.gain", 1)
	if not Util.isFiniteNumber(gain) or gain < 0 then
		gain = 0
	end
	local points = Prestige.pointsFor(earnings, gain, config)
	local missing: { string } = {}
	if not Unlocks.has(state, "sys.prestige") then
		table.insert(missing, "unlock:sys.prestige")
	end
	for _, m in Requirements.missing(state, c.RESET_REQUIREMENT) do
		if table.find(missing, m) == nil then
			table.insert(missing, m)
		end
	end
	if earnings < c.MIN_EARNINGS then
		table.insert(missing, `run:yen.earned>={string.format("%d", c.MIN_EARNINGS)}`)
	elseif points < 1 then
		table.insert(missing, "legacy>=1")
	end
	local startBase = 3000
	if config.Balance ~= nil and Util.isFiniteNumber(config.Balance.START_YEN) then
		startBase = config.Balance.START_YEN
	end
	local boostsLost = #Boosts.list(state, config)
	return {
		earnings = earnings,
		points = points,
		gainMult = gain,
		minEarnings = c.MIN_EARNINGS,
		nextPointAt = math.max(Prestige.earningsFor(points + 1, gain, config), c.MIN_EARNINGS),
		canReset = #missing == 0,
		missing = missing,
		keepRep = Reputation.keptOnReset(state, config),
		startYen = math.floor(startBase + Mods.get(state, "prestige.startYen", 0)),
		boostsLost = boostsLost,
		runSeconds = Stats.getRun(state, "playtime"),
		unspent = if s ~= nil then s.points else 0,
		count = if s ~= nil then s.count else 0,
	}
end

-- Internal -----------------------------------------------------------------------------------------------

local function grantPerkFlags(state: State, s: PrestigeState, ctx: Ctx)
	local byId = cfgOf(ctx.config).byId
	for _, id in Util.sortedKeys(s.perks) do
		local def = byId[id]
		if def ~= nil and (s.perks[id] or 0) >= 1 then
			for _, flag in def.flags do
				Unlocks.grant(state, flag, ctx)
			end
		end
	end
end

local function grantLegacyFlags(state: State, s: PrestigeState, ctx: Ctx)
	local c = cfgOf(ctx.config)
	if s.earned > 0 or s.count > 0 then
		Unlocks.grant(state, c.LEGACY_FLAG, ctx)
	end
	if Unlocks.has(state, c.LEGACY_FLAG) then
		-- After the first Legacy the perk tree stays reachable from minute one of every run.
		Unlocks.grant(state, "sys.prestige", ctx)
	end
end

local function addPoints(state: State, s: PrestigeState, points: number, ctx: Ctx): number
	local c = cfgOf(ctx.config)
	local room = c.POINTS_CAP - s.earned
	local add = math.clamp(math.floor(points), 0, math.max(room, 0))
	if add <= 0 then
		return 0
	end
	s.earned += add
	s.points = math.min(s.points + add, c.POINTS_CAP)
	Stats.inc(state, "legacy.earned", add)
	return add
end

-- Commands ---------------------------------------------------------------------------------------------

local function previewCommand(state: State, _args: any, ctx: Ctx): (boolean, ...any)
	if slice(state) == nil then
		return false, "NotReady"
	end
	return true, Prestige.preview(state, ctx.config)
end

local function resetCommand(state: State, args: any, ctx: Ctx): (boolean, ...any)
	if type(args) ~= "table" or args.confirm ~= true then
		return false, "BadArgs", "confirm"
	end
	local s = slice(state)
	if s == nil then
		return false, "NotReady"
	end
	if not Unlocks.has(state, "sys.prestige") then
		return false, "Locked", "sys.prestige"
	end
	local pv = Prestige.preview(state, ctx.config)
	if not pv.canReset then
		return false, "Requirements", pv.missing
	end
	local c = cfgOf(ctx.config)
	-- mutate
	local added = addPoints(state, s, pv.points, ctx)
	s.count += 1
	local run: LegacyRun = {
		n = s.count,
		at = if Util.isFiniteNumber(ctx.now) then ctx.now else 0,
		seconds = math.floor(pv.runSeconds),
		earnings = math.floor(pv.earnings),
		points = added,
		tier = Reputation.tier(state),
		rep = math.floor(Reputation.points(state)),
	}
	table.insert(s.history, run)
	while #s.history > c.HISTORY_MAX do
		table.remove(s.history, 1)
	end
	s.best.points = math.max(s.best.points, added)
	s.best.earnings = math.max(s.best.earnings, run.earnings)
	if run.seconds > 0 and (s.best.seconds <= 0 or run.seconds < s.best.seconds) then
		s.best.seconds = run.seconds
	end
	Stats.inc(state, "prestige.count", 1)
	Unlocks.grant(state, c.LEGACY_FLAG, ctx)
	ctx.emit("Prestige.Completed", {
		n = s.count,
		points = added,
		earnings = run.earnings,
		seconds = run.seconds,
		total = s.points,
	})
	ctx.emit("Kernel.PrestigeReset", { n = s.count })
	return true, { points = added, unspent = s.points, count = s.count }
end

local function buyPerkCommand(state: State, args: any, ctx: Ctx): (boolean, ...any)
	if type(args) ~= "table" or not Util.isString(args.perkId) then
		return false, "BadArgs", "perkId"
	end
	local perkId = args.perkId :: string
	local ok, code, detail = Prestige.canBuy(state, perkId, ctx.config)
	if not ok then
		return false, code, detail
	end
	local s = slice(state) :: PrestigeState
	local def = cfgOf(ctx.config).byId[perkId]
	local rank = (s.perks[perkId] or 0) + 1
	local cost = Prestige.perkCost(def, rank)
	s.perks[perkId] = rank
	s.points -= cost
	s.spent += cost
	for _, flag in def.flags do
		Unlocks.grant(state, flag, ctx)
	end
	Stats.inc(state, "prestige.perks", 1)
	Mods.invalidate(state)
	ctx.emit("Prestige.PerkBought", { perkId = perkId, rank = rank, cost = cost })
	return true, { perkId = perkId, rank = rank, cost = cost, unspent = s.points }
end

Prestige.commands = {
	Preview = previewCommand,
	Reset = resetCommand,
	BuyPerk = buyPerkCommand,
}

-- System hooks -----------------------------------------------------------------------------------------

local COUNT_MAX = 1e6 -- completed resets ceiling for a loaded save (one reset per minute for years)
local NUM_MAX = 1e18 -- display-only lifetime numbers (history, best) stay JSON-safe

local function num(x: any, default: number): number
	if Util.isFiniteNumber(x) then
		return x
	end
	return default
end

function Prestige.init(state: State, ctx: Ctx)
	local c = cfgOf(ctx.config)
	if type(state.prestige) ~= "table" then
		state.prestige = {}
	end
	local s = state.prestige
	s.earned = math.clamp(math.floor(num(s.earned, 0)), 0, c.POINTS_CAP)
	-- A loaded save is untrusted (verifier round C): every lifetime number is clamped to a sane range.
	s.count = math.clamp(math.floor(num(s.count, 0)), 0, COUNT_MAX)
	s.runStartedAt = math.max(num(s.runStartedAt, 0), 0)
	if s.runStartedAt <= 0 and Util.isFiniteNumber(ctx.now) then
		s.runStartedAt = ctx.now
	end
	if type(s.perks) ~= "table" then
		s.perks = {}
	end
	-- drop unknown perks, clamp ranks, recompute spent from the current config
	local perks: { [string]: number } = {}
	local spent = 0
	for _, id in Util.sortedKeys(s.perks) do
		local def = c.byId[id]
		local rank = s.perks[id]
		if def ~= nil and Util.isFiniteNumber(rank) then
			local r = math.clamp(math.floor(rank), 0, def.maxRank)
			if r >= 1 then
				perks[id] = r
				spent += Prestige.perkTotalCost(def, r)
			end
		end
	end
	-- Repair the tree order: a perk whose prerequisites are not held (corrupted save) is dropped and its
	-- LP refunded through the recomputed `spent`. Repeat until stable (drops can cascade down a branch).
	local changed = true
	while changed do
		changed = false
		for _, id in Util.sortedKeys(perks) do
			for _, req in c.byId[id].requires do
				if (perks[req.id] or 0) < req.rank then
					spent -= Prestige.perkTotalCost(c.byId[id], perks[id])
					perks[id] = nil
					changed = true
					break
				end
			end
		end
	end
	s.perks = perks
	if spent > s.earned then
		-- A save that spent more than it earned (config change / corruption): refund by clearing the tree.
		s.perks = {}
		spent = 0
	end
	s.spent = spent
	s.points = math.min(s.earned - spent, c.POINTS_CAP)
	-- history: dense array of well-formed runs, capped
	local history: { LegacyRun } = {}
	if type(s.history) == "table" then
		for _, h in ipairs(s.history) do
			if type(h) == "table" then
				table.insert(history, {
					n = math.clamp(math.floor(num(h.n, #history + 1)), 0, COUNT_MAX),
					at = math.max(num(h.at, 0), 0),
					seconds = math.clamp(num(h.seconds, 0), 0, NUM_MAX),
					earnings = math.clamp(num(h.earnings, 0), 0, NUM_MAX),
					points = math.clamp(math.floor(num(h.points, 0)), 0, c.POINTS_CAP),
					tier = math.clamp(math.floor(num(h.tier, 1)), 1, 6),
					rep = math.clamp(num(h.rep, 0), 0, NUM_MAX),
				})
			end
		end
	end
	while #history > c.HISTORY_MAX do
		table.remove(history, 1)
	end
	s.history = history
	local best = if type(s.best) == "table" then s.best else {}
	s.best = {
		points = math.clamp(math.floor(num(best.points, 0)), 0, c.POINTS_CAP),
		earnings = math.clamp(num(best.earnings, 0), 0, NUM_MAX),
		seconds = math.clamp(num(best.seconds, 0), 0, NUM_MAX),
	}
	grantPerkFlags(state, s :: PrestigeState, ctx)
	grantLegacyFlags(state, s :: PrestigeState, ctx)
end

function Prestige.contribute(state: State, add: Types.ModAdder, ctx: Ctx)
	local s = slice(state)
	if s == nil then
		return
	end
	local byId = cfgOf(ctx.config).byId
	for _, id in Util.sortedKeys(s.perks) do
		local def = byId[id]
		local rank = s.perks[id] or 0
		if def ~= nil and rank >= 1 then
			for _, m in def.mods do
				local v = Prestige.perkModValue(m, rank)
				if v ~= 0 then
					add(m.key, m.kind, v)
				end
			end
		end
	end
end

function Prestige.derive(state: State, ctx: Ctx)
	if type(state.derived) ~= "table" then
		return
	end
	state.derived.prestige = Prestige.preview(state, ctx.config)
end

function Prestige.onEvent(state: State, name: string, payload: any, ctx: Ctx)
	if name ~= "Rewards.LegacyGranted" then
		return
	end
	local s = slice(state)
	if s == nil or type(payload) ~= "table" or not Util.isFiniteNumber(payload.points) then
		return
	end
	local added = addPoints(state, s, payload.points, ctx)
	if added > 0 then
		grantLegacyFlags(state, s, ctx)
		ctx.emit("Prestige.PointsGained", { points = added, total = s.points })
	end
end

function Prestige.onPrestige(state: State, ctx: Ctx)
	local s = slice(state)
	if s == nil then
		return
	end
	-- Lifetime slice: only the run clock restarts.
	s.runStartedAt = if Util.isFiniteNumber(ctx.now) then ctx.now else s.runStartedAt
end


return Prestige
