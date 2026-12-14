--!strict
-- Systems/Facilities (G5 Investment) — buildings and their levels.
-- Slice: state.facilities = { levels = { [facilityId] = level (integer 1..maxLevel; absent = 0) } }
-- Gate: sys.facilities, granted on the first sale of the run (run stat cows.sold >= 1 or a Market.CowSold event).
-- Levels contribute their cumulative modifier list and grant their unlock flags (sys.processing, ...).
-- See design/specs/G5_Investment.md.

local Types = require("../Types")
local Mods = require("../Mods")
local Unlocks = require("../Unlocks")
local Stats = require("../Stats")
local Wallet = require("../Wallet")
local Requirements = require("../Requirements")
local DefaultConfig = require("../../Config/Facilities")

type State = Types.State
type Ctx = Types.Ctx
type ModAdder = Types.ModAdder

export type FacilitiesState = { levels: { [string]: number } }

local GATE_FLAG_DEFAULT = "sys.facilities"
local GATE_STAT_DEFAULT = "cows.sold"
local MAX_ID_LEN = 64
local PERM_START_PREFIX = "perm.start." -- G6a Legacy perk flags: perm.start.<facilityId>

local Facilities = {}
Facilities.name = "Facilities"

local function resolveConfig(config: any): any
	if type(config) == "table" then
		if type(config.Facilities) == "table" then
			return config.Facilities
		end
		if type(config.byId) == "table" and type(config.list) == "table" then
			return config
		end
	end
	return DefaultConfig
end

local function cfgOf(ctx: Ctx): any
	return resolveConfig(ctx.config)
end

local function sortedKeys(dict: { [string]: any }): { string }
	local keys: { string } = {}
	for k in dict do
		if type(k) == "string" then
			table.insert(keys, k)
		end
	end
	table.sort(keys)
	return keys
end

local function describe(cfg: any, mods: { any }): { string }
	local out: { string } = {}
	local fn = cfg.describeMod
	for _, m in mods do
		if type(fn) == "function" then
			table.insert(out, fn(m))
		else
			table.insert(out, `{m.key} {m.kind} {m.value}`)
		end
	end
	return out
end

local function sliceOf(state: State): FacilitiesState
	return (state :: any).facilities :: FacilitiesState
end

--------------------------------------------------------------------------------------------------
-- Exported queries (GAME_FRAME §5 / §12)
--------------------------------------------------------------------------------------------------

-- Current level of a facility (0 = not built). Safe on any state, including before init.
function Facilities.level(state: State, facilityId: string): number
	local slice = (state :: any).facilities
	if type(slice) ~= "table" or type(slice.levels) ~= "table" then
		return 0
	end
	local v = slice.levels[facilityId]
	if type(v) == "number" and v == v then
		return math.max(0, math.floor(v))
	end
	return 0
end

-- Highest level of a facility. `config` may be the Config aggregator or the Facilities config module.
function Facilities.maxLevel(config: any, facilityId: string): number
	local cfg = resolveConfig(config)
	local f = cfg.byId[facilityId]
	if f == nil then
		return 0
	end
	return f.maxLevel or #f.levels
end

-- Visual tier 0..4 of the facility's current level for the world renderer; 0 when not built as well
-- (use Facilities.level(state, id) > 0 to tell an empty lot from a level-1 building).
-- Uses the shipped default config (no ctx available here).
function Facilities.visualTier(state: State, facilityId: string): number
	local lv = Facilities.level(state, facilityId)
	if lv <= 0 then
		return 0
	end
	local f = DefaultConfig.byId[facilityId]
	if f == nil then
		return 0
	end
	local entry = f.levels[math.min(lv, #f.levels)]
	return if entry then entry.visualTier else 0
end

-- Price of the next level, or nil when maxed / unknown.
function Facilities.nextCost(state: State, facilityId: string, config: any): number?
	local cfg = resolveConfig(config)
	local f = cfg.byId[facilityId]
	if f == nil then
		return nil
	end
	local nextLv = f.levels[Facilities.level(state, facilityId) + 1]
	return if nextLv then nextLv.cost else nil
end

-- Sum of all built levels (a quick "ranch size" number for UI / summaries).
function Facilities.totalLevels(state: State): number
	local slice = (state :: any).facilities
	if type(slice) ~= "table" or type(slice.levels) ~= "table" then
		return 0
	end
	local n = 0
	for _, v in slice.levels do
		if type(v) == "number" and v > 0 then
			n += math.floor(v)
		end
	end
	return n
end

--------------------------------------------------------------------------------------------------
-- Gate and flag maintenance
--------------------------------------------------------------------------------------------------

local function anyBuilt(state: State): boolean
	local slice = (state :: any).facilities
	if type(slice) ~= "table" or type(slice.levels) ~= "table" then
		return false
	end
	for _, v in slice.levels do
		if type(v) == "number" and v >= 1 then
			return true
		end
	end
	return false
end

local function checkGate(state: State, ctx: Ctx)
	local cfg = cfgOf(ctx)
	local flag = cfg.GATE_FLAG or GATE_FLAG_DEFAULT
	if Unlocks.has(state, flag) then
		return
	end
	if Stats.getRun(state, cfg.GATE_STAT or GATE_STAT_DEFAULT) >= 1 or anyBuilt(state) then
		Unlocks.grant(state, flag, ctx)
	end
end

-- Re-grant every level's unlock flags and the facility.<id> max-stat (old saves, after load).
-- Round F: the flag "facility.<id>" is no longer granted. Nothing ever checked it (every gate, quest and
-- achievement reads the facility.<id> STAT), and perm-start buildings never had it. Flags already in saves
-- are left untouched (harmless, run-scoped: cleared by the next Legacy reset).
local function grantReached(state: State, ctx: Ctx)
	local cfg = cfgOf(ctx)
	for _, f in cfg.list do
		local lv = Facilities.level(state, f.id)
		if lv >= 1 then
			Stats.max(state, "facility." .. f.id, lv)
			for i = 1, math.min(lv, #f.levels) do
				for _, flag in f.levels[i].unlocks do
					if not Unlocks.has(state, flag) then
						Unlocks.grant(state, flag, ctx)
					end
				end
			end
		end
	end
end

-- Legacy perks (G6a): flag "perm.start.<facilityId>" means the facility starts every run at level 1 for free.
-- Raises an unbuilt facility to level 1, records the facility.<id> max-stat and grants its flags (via
-- grantReached). facilities.built / facilities.levels are NOT bumped: they count purchases.
-- Runs in init (after prestige / load) and in step (a perk bought mid-run applies at once; then it emits
-- Facilities.Upgraded with cost 0 so the world renderer and toasts react). Returns true when anything changed.
local function applyPermStarts(state: State, ctx: Ctx, announce: boolean): boolean
	local cfg = cfgOf(ctx)
	local slice = sliceOf(state)
	local changed = false
	for _, f in cfg.list do
		if Facilities.level(state, f.id) < 1 and Unlocks.has(state, PERM_START_PREFIX .. f.id) then
			local first = f.levels[1]
			if first then
				slice.levels[f.id] = 1
				Stats.max(state, "facility." .. f.id, 1)
				changed = true
				if announce then
					ctx.emit("Facilities.Upgraded", {
						facilityId = f.id,
						level = 1,
						name = first.name,
						cost = 0,
						built = true,
						visualTier = first.visualTier,
						unlocks = table.clone(first.unlocks),
					})
				end
			end
		end
	end
	return changed
end

--------------------------------------------------------------------------------------------------
-- System hooks
--------------------------------------------------------------------------------------------------

function Facilities.init(state: State, ctx: Ctx)
	local s = state :: any
	if type(s.facilities) ~= "table" then
		s.facilities = {}
	end
	local slice = s.facilities
	if type(slice.levels) ~= "table" then
		slice.levels = {}
	end
	local cfg = cfgOf(ctx)
	for _, id in sortedKeys(slice.levels) do
		local v = slice.levels[id]
		local f = cfg.byId[id]
		if f == nil then
			slice.levels[id] = nil
		else
			local lv = 0
			if type(v) == "number" and v >= 0 and v <= f.maxLevel then
				lv = math.floor(v) -- a plain (or fractional, floored) level the building can have
			elseif type(v) == "number" and v > f.maxLevel then
				-- Impossible level (above the top level, inf, 1e308): never the top level for free (MAINT RTM D,
				-- RT_Saves). Fall back to the level this run is known to have reached (the facility.<id> run
				-- max-stat, bumped on every upgrade) when that is itself a possible level, else to unbuilt.
				local reached = Stats.getRun(state, "facility." .. id)
				lv = if reached >= 1 and reached <= f.maxLevel then math.floor(reached) else 0
			end
			-- NaN, negative, non-number: unbuilt (lv stays 0)
			slice.levels[id] = if lv >= 1 then lv else nil
		end
	end
	-- drop any stray non-string keys
	for k in slice.levels do
		if type(k) ~= "string" then
			slice.levels[k] = nil
		end
	end
	if applyPermStarts(state, ctx, false) then
		Mods.invalidate(state)
	end
	checkGate(state, ctx)
	grantReached(state, ctx)
end

function Facilities.contribute(state: State, add: ModAdder, ctx: Ctx)
	local cfg = cfgOf(ctx)
	for _, f in cfg.list do
		local lv = Facilities.level(state, f.id)
		if lv >= 1 then
			local entry = f.levels[math.min(lv, #f.levels)]
			if entry then
				for _, m in entry.mods do
					add(m.key, m.kind, m.value)
				end
			end
		end
	end
end

function Facilities.step(state: State, _dt: number, ctx: Ctx)
	-- No timers here: nothing in Facilities depends on ctx.now, so time skips need no special handling.
	if applyPermStarts(state, ctx, true) then
		grantReached(state, ctx)
		Mods.invalidate(state)
	end
	checkGate(state, ctx)
end

function Facilities.onEvent(state: State, name: string, _payload: any, ctx: Ctx)
	if name == "Market.CowSold" then
		local cfg = cfgOf(ctx)
		local flag = cfg.GATE_FLAG or GATE_FLAG_DEFAULT
		if not Unlocks.has(state, flag) then
			Unlocks.grant(state, flag, ctx)
		end
	end
end

function Facilities.onPrestige(state: State, _ctx: Ctx)
	local s = state :: any
	s.facilities = { levels = {} }
	Mods.invalidate(state)
end

-- What a level adds over the previous one: `after` minus `before`, by key + kind (zero entries dropped).
local function modsDelta(before: { any }, after: { any }): { any }
	local out: { any } = {}
	for _, m in after do
		local prev = 0
		for _, p in before do
			if p.key == m.key and p.kind == m.kind then
				prev = p.value
			end
		end
		local d = m.value - prev
		if d ~= 0 then
			table.insert(out, { key = m.key, kind = m.kind, value = d })
		end
	end
	return out
end

-- Inputs of the shared income estimate (Config/Facilities.estimateGain). The wage bill is read from the
-- Staff display slice (same layer: no require); it only weighs staff.efficiency contributions.
local function econInfo(state: State, ctx: Ctx): { income: number, herdCap: number, wageBill: number }
	local bal = (ctx.config :: any).Balance
	local base = if type(bal) == "table" and type(bal.BASE_PEN_CAPACITY) == "number" then bal.BASE_PEN_CAPACITY else 2
	local income = Wallet.incomePerMin(state)
	local d = (state :: any).derived
	local staffD = if type(d) == "table" then d.staff else nil
	local wages = if type(staffD) == "table" and type(staffD.wagePerMin) == "number" then staffD.wagePerMin else 0
	return {
		income = if type(income) == "number" and income == income and income < math.huge then math.max(0, income) else 0,
		herdCap = Mods.get(state, "herd.capacity", base),
		wageBill = wages,
	}
end

function Facilities.derive(state: State, ctx: Ctx)
	local cfg = cfgOf(ctx)
	local s = state :: any
	if type(s.derived) ~= "table" then
		return
	end
	local unlocked = Unlocks.has(state, cfg.GATE_FLAG or GATE_FLAG_DEFAULT)
	local econ = econInfo(state, ctx)
	local estimate = if type(cfg.estimateGain) == "function" then cfg.estimateGain else nil
	local payback = if type(cfg.paybackMinutes) == "function" then cfg.paybackMinutes else nil
	local byId: { [string]: any } = {}
	local order: { string } = {}
	local built = 0
	local totalLevels = 0
	local upgradable = 0
	for _, f in cfg.list do
		table.insert(order, f.id)
		local lv = Facilities.level(state, f.id)
		local cur = if lv >= 1 then f.levels[math.min(lv, #f.levels)] else nil
		local entry: { [string]: any } = {
			id = f.id,
			icon = f.icon,
			desc = f.desc,
			level = lv,
			maxLevel = f.maxLevel,
			maxed = lv >= f.maxLevel,
			name = if cur then cur.name else f.name,
			baseName = f.name,
			visualTier = if cur then cur.visualTier else 0,
			built = lv >= 1,
			effects = if cur then describe(cfg, cur.mods) else {},
		}
		if lv >= 1 then
			built += 1
			totalLevels += lv
		end
		local nextLv = f.levels[lv + 1]
		if nextLv then
			local met = Requirements.met(state, nextLv.requirement)
			local afford = Wallet.canAfford(state, nextLv.cost)
			entry.nextLevel = lv + 1
			entry.nextCost = nextLv.cost
			entry.nextName = nextLv.name
			entry.nextDesc = nextLv.desc
			entry.nextEffects = describe(cfg, nextLv.mods)
			entry.canAfford = afford
			entry.requirementsMet = met
			entry.missing = if met then {} else Requirements.missing(state, nextLv.requirement)
			entry.canUpgrade = unlocked and met and afford
			-- estimated yen/min the next level adds at the current income, and its payback (BH round C)
			local gain = if estimate then estimate(modsDelta(if cur then cur.mods else {}, nextLv.mods), econ) else 0
			entry.nextGainPerMin = gain
			entry.nextPaybackMin = if payback then payback(nextLv.cost, gain) else nil
			if entry.canUpgrade then
				upgradable += 1
			end
		else
			entry.canAfford = false
			entry.requirementsMet = true
			entry.missing = {}
			entry.canUpgrade = false
		end
		byId[f.id] = entry
	end
	s.derived.facilities = {
		unlocked = unlocked,
		order = order,
		byId = byId,
		built = built,
		totalLevels = totalLevels,
		upgradable = upgradable,
		incomePerMin = math.round(econ.income),
	}
end

--------------------------------------------------------------------------------------------------
-- Commands
--------------------------------------------------------------------------------------------------

local function upgrade(state: State, args: any, ctx: Ctx): (boolean, any, any)
	if type(args) ~= "table" then
		return false, "BadArgs"
	end
	local id = args.facilityId
	if type(id) ~= "string" or #id == 0 or #id > MAX_ID_LEN then
		return false, "BadArgs"
	end
	local cfg = cfgOf(ctx)
	local f = cfg.byId[id]
	if f == nil then
		return false, "NotFound"
	end
	local gate = cfg.GATE_FLAG or GATE_FLAG_DEFAULT
	if not Unlocks.has(state, gate) then
		return false, "Locked", { "unlock:" .. gate }
	end
	local cur = Facilities.level(state, id)
	if cur >= f.maxLevel then
		return false, "Limit"
	end
	local nextLv = f.levels[cur + 1]
	if nextLv == nil then
		return false, "Limit"
	end
	if not Requirements.met(state, nextLv.requirement) then
		return false, "Requirements", Requirements.missing(state, nextLv.requirement)
	end
	local cost = nextLv.cost
	if not Wallet.canAfford(state, cost) then
		return false, "InsufficientFunds", cost
	end
	if not Wallet.spend(state, cost, "facility." .. id, ctx) then
		return false, "InsufficientFunds", cost
	end
	-- validated and paid: mutate
	local newLevel = cur + 1
	sliceOf(state).levels[id] = newLevel
	if cur == 0 then
		Stats.inc(state, "facilities.built", 1)
	end
	Stats.inc(state, "facilities.levels", 1)
	Stats.max(state, "facility." .. id, newLevel)
	for _, flag in nextLv.unlocks do
		if not Unlocks.has(state, flag) then
			Unlocks.grant(state, flag, ctx)
		end
	end
	Mods.invalidate(state)
	ctx.emit("Facilities.Upgraded", {
		facilityId = id,
		level = newLevel,
		name = nextLv.name,
		cost = cost,
		built = cur == 0,
		visualTier = nextLv.visualTier,
		unlocks = table.clone(nextLv.unlocks),
	})
	return true, { facilityId = id, level = newLevel, cost = cost }
end

Facilities.commands = {
	Upgrade = upgrade,
}

return Facilities
