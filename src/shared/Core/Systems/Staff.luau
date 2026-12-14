--!strict
-- Systems/Staff (G5 Investment) — hired roles, training levels and continuous wages.
-- Slice: state.staff = {
--   roles = { [roleId] = { count: integer >= 0, level: integer 1..MAX_LEVEL } },
--   idle = boolean,      -- true when wages could not be paid: every staff modifier is switched off except the
--                        -- income automation of StaffRoles.IDLE_WORKING_KEYS (auto.sell/process/deliver), unpaid
--   owed = number,       -- fractional yen of wages accrued but not yet charged (0 <= owed < 1 normally)
--   eff = number,        -- cached Mods.get("staff.efficiency", 1), refreshed in step (avoids reading mods in contribute)
--   wagesPaid = number,  -- yen paid in wages this run (UI)
-- }
-- Gate: sys.staff (granted by the Bunkhouse). Count cap per role grows with the Bunkhouse level.
-- Staff only contribute modifiers; automation lives in the owning systems (GAME_FRAME §5).
-- See design/specs/G5_Investment.md.

local Types = require("../Types")
local Mods = require("../Mods")
local Unlocks = require("../Unlocks")
local Stats = require("../Stats")
local Wallet = require("../Wallet")
local Requirements = require("../Requirements")

type State = Types.State
type Ctx = Types.Ctx
type ModAdder = Types.ModAdder

export type RoleState = { count: number, level: number }
export type StaffState = {
	roles: { [string]: RoleState },
	idle: boolean,
	owed: number,
	eff: number,
	wagesPaid: number,
}

local GATE_FLAG = "sys.staff"
local MAX_ID_LEN = 64
local EFF_EPSILON = 1e-6

local Staff = {}
Staff.name = "Staff"

local function cfgOf(ctx: Ctx): any
	return (ctx.config :: any).StaffRoles
end

local function resolveConfig(config: any): any
	if type(config) == "table" and type(config.StaffRoles) == "table" then
		return config.StaffRoles
	end
	return config
end

local function sortedKeys(dict: { [any]: any }): { string }
	local keys: { string } = {}
	for k in dict do
		if type(k) == "string" then
			table.insert(keys, k)
		end
	end
	table.sort(keys)
	return keys
end

local function isFinite(x: any): boolean
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

-- Two significant digits (three under 1000), matching Facilities pricing.
local function nice(x: number): number
	if x < 100 then
		return math.max(1, math.round(x))
	end
	local digits = math.floor(math.log10(x)) + 1
	local keep = if x < 1000 then 3 else 2
	local mag = 10 ^ (digits - keep)
	return math.floor(x / mag + 0.5) * mag
end

local function describe(ctx: Ctx, mods: { any }): { string }
	local out: { string } = {}
	local fcfg = (ctx.config :: any).Facilities
	local fn = if type(fcfg) == "table" then fcfg.describeMod else nil
	for _, m in mods do
		if type(fn) == "function" then
			table.insert(out, fn(m))
		else
			table.insert(out, `{m.key} {m.kind} {m.value}`)
		end
	end
	return out
end

local function sliceOf(state: State): StaffState
	return (state :: any).staff :: StaffState
end

local function roleState(state: State, roleId: string): RoleState?
	local slice = (state :: any).staff
	if type(slice) ~= "table" or type(slice.roles) ~= "table" then
		return nil
	end
	local r = slice.roles[roleId]
	if type(r) ~= "table" then
		return nil
	end
	return r :: RoleState
end

local function bunkhouseLevel(state: State): number
	local f = (state :: any).facilities
	if type(f) ~= "table" or type(f.levels) ~= "table" then
		return 0
	end
	local v = f.levels.bunkhouse
	if type(v) == "number" and v == v then
		return math.max(0, math.floor(v))
	end
	return 0
end

local function levelIndex(tbl: { number }, level: number): number
	local i = math.clamp(math.floor(level), 1, #tbl)
	return tbl[i]
end

--------------------------------------------------------------------------------------------------
-- Exported queries
--------------------------------------------------------------------------------------------------

-- Hired members of a role (0 if none). GAME_FRAME §5.
function Staff.count(state: State, roleId: string): number
	local r = roleState(state, roleId)
	if r == nil or type(r.count) ~= "number" then
		return 0
	end
	return math.max(0, math.floor(r.count))
end

-- Training level of a role (1..MAX_LEVEL; 1 when never hired).
function Staff.level(state: State, roleId: string): number
	local r = roleState(state, roleId)
	if r == nil or type(r.level) ~= "number" then
		return 1
	end
	return math.max(1, math.floor(r.level))
end

-- Total hired staff across all roles.
function Staff.total(state: State): number
	local slice = (state :: any).staff
	if type(slice) ~= "table" or type(slice.roles) ~= "table" then
		return 0
	end
	local n = 0
	for _, r in slice.roles do
		if type(r) == "table" and type(r.count) == "number" and r.count > 0 then
			n += math.floor(r.count)
		end
	end
	return n
end

-- True while wages are unpaid and every staff modifier is switched off.
function Staff.isIdle(state: State): boolean
	local slice = (state :: any).staff
	return type(slice) == "table" and slice.idle == true
end

-- Count cap for a role at the current Bunkhouse level (0 while unbuilt). `config` = aggregator or StaffRoles.
function Staff.cap(state: State, roleId: string, config: any): number
	local cfg = resolveConfig(config)
	local role = cfg.byId[roleId]
	if role == nil then
		return 0
	end
	local bunk = bunkhouseLevel(state)
	if bunk <= 0 then
		return 0
	end
	local cap = role.capBase + math.floor((bunk - 1) / math.max(1, role.capEvery))
	return math.clamp(cap, 0, role.maxCount)
end

-- Price of the next hire of a role (given how many are already hired).
function Staff.hireCost(state: State, roleId: string, config: any): number?
	local cfg = resolveConfig(config)
	local role = cfg.byId[roleId]
	if role == nil then
		return nil
	end
	return nice(role.hireCost * (cfg.HIRE_GROWTH ^ Staff.count(state, roleId)))
end

-- Price to train a role from its current level to the next, nil when maxed.
function Staff.trainCost(state: State, roleId: string, config: any): number?
	local cfg = resolveConfig(config)
	local role = cfg.byId[roleId]
	if role == nil then
		return nil
	end
	local lv = Staff.level(state, roleId)
	if lv >= cfg.MAX_LEVEL then
		return nil
	end
	local mult = cfg.TRAIN_COST[lv]
	if mult == nil then
		return nil
	end
	return nice(role.hireCost * mult)
end

local function wageMult(state: State, cfg: any): number
	return math.max(cfg.MIN_WAGE_MULT or 0.25, Mods.get(state, "staff.wageMult", 1))
end

-- Raw wage per minute of a role (all its members), before staff.wageMult.
local function roleWageRaw(state: State, cfg: any, role: any): number
	local count = Staff.count(state, role.id)
	if count <= 0 then
		return 0
	end
	return role.wage * levelIndex(cfg.WAGE_BY_LEVEL, Staff.level(state, role.id)) * count
end

-- Total wage bill in yen per minute (after staff.wageMult). This is what is charged while working;
-- idle staff accrue nothing.
function Staff.wagePerMin(state: State, config: any): number
	local cfg = resolveConfig(config)
	local raw = 0
	for _, role in cfg.list do
		raw += roleWageRaw(state, cfg, role)
	end
	if raw <= 0 then
		return 0
	end
	return raw * wageMult(state, cfg)
end

--------------------------------------------------------------------------------------------------
-- System hooks
--------------------------------------------------------------------------------------------------

function Staff.init(state: State, ctx: Ctx)
	local s = state :: any
	if type(s.staff) ~= "table" then
		s.staff = {}
	end
	local slice = s.staff
	if type(slice.roles) ~= "table" then
		slice.roles = {}
	end
	local cfg = cfgOf(ctx)
	for k in slice.roles do
		if type(k) ~= "string" then
			slice.roles[k] = nil
		end
	end
	for _, id in sortedKeys(slice.roles) do
		local r = slice.roles[id]
		local role = cfg.byId[id]
		if role == nil or type(r) ~= "table" then
			slice.roles[id] = nil
		else
			-- an honest save never holds more than the Bunkhouse cap (the Bunkhouse never loses levels), so a
			-- loaded count above it is corrupt: clamp to the cap (itself <= role.maxCount).
			local count = if isFinite(r.count) then math.clamp(math.floor(r.count), 0, Staff.cap(state, id, cfg)) else 0
			local level = if isFinite(r.level) then math.clamp(math.floor(r.level), 1, cfg.MAX_LEVEL) else 1
			if count == 0 and level == 1 then
				slice.roles[id] = nil
			else
				slice.roles[id] = { count = count, level = level }
			end
		end
	end
	if type(slice.idle) ~= "boolean" then
		slice.idle = false
	end
	-- owed is always < 1 between steps; anything else is corrupt (a huge value would idle the crew on load)
	if not isFinite(slice.owed) or slice.owed < 0 or slice.owed >= 1 then
		slice.owed = 0
	end
	if not isFinite(slice.eff) then
		slice.eff = 1
	end
	slice.eff = math.clamp(slice.eff, cfg.MIN_EFFICIENCY or 0.25, cfg.MAX_EFFICIENCY or 3)
	if not isFinite(slice.wagesPaid) or slice.wagesPaid < 0 then
		slice.wagesPaid = 0
	end
end

-- Whether a staff modifier is active: everything while paid; while idle only the income-bringing
-- automation switches of cfg.IDLE_WORKING_KEYS (auto.sell / auto.process / auto.deliver), so an empty
-- wallet can refill itself and the crew resumes (no death spiral, never a negative balance).
local function keyActive(cfg: any, idle: boolean, key: string): boolean
	if not idle then
		return true
	end
	local keep = cfg.IDLE_WORKING_KEYS
	return type(keep) == "table" and keep[key] == true
end

function Staff.contribute(state: State, add: ModAdder, ctx: Ctx)
	local slice = (state :: any).staff
	if type(slice) ~= "table" then
		return
	end
	local cfg = cfgOf(ctx)
	local idle = slice.idle == true
	local eff = if isFinite(slice.eff) then slice.eff else 1
	for _, role in cfg.list do
		local count = Staff.count(state, role.id)
		if count > 0 then
			local strength = count * levelIndex(cfg.STRENGTH_BY_LEVEL, Staff.level(state, role.id))
			for _, m in role.perStaff do
				if keyActive(cfg, idle, m.key) then
					-- staff.efficiency itself is never scaled by efficiency (no feedback loop)
					local scale = if m.key == "staff.efficiency" then strength else strength * eff
					add(m.key, m.kind, m.value * scale)
				end
			end
		end
	end
end

function Staff.step(state: State, dt: number, ctx: Ctx)
	local slice = sliceOf(state)
	if slice == nil then
		return
	end
	local cfg = cfgOf(ctx)
	-- 1. refresh cached efficiency (converges after one recompute: efficiency sources never read it)
	local eff = math.clamp(Mods.get(state, "staff.efficiency", 1), cfg.MIN_EFFICIENCY or 0.25, cfg.MAX_EFFICIENCY or 3)
	if math.abs(eff - slice.eff) > EFF_EPSILON then
		slice.eff = eff
		Mods.invalidate(state)
	end
	-- 2. wages
	local perMin = Staff.wagePerMin(state, cfg)
	if perMin <= 0 then
		slice.owed = 0
		if slice.idle then
			slice.idle = false
			Mods.invalidate(state)
		end
		return
	end
	if slice.idle then
		local threshold = math.ceil(perMin * (cfg.RESUME_MINUTES or 1))
		if Wallet.balance(state) >= threshold then
			slice.idle = false
			slice.owed = 0
			Mods.invalidate(state)
			ctx.emit("Staff.Resumed", { wagePerMin = math.round(perMin) })
		end
		return
	end
	if dt <= 0 or dt ~= dt then
		return
	end
	slice.owed += perMin / 60 * dt
	if slice.owed >= 1 then
		local amount = math.floor(slice.owed)
		if Wallet.canAfford(state, amount) and Wallet.spend(state, amount, "staff.wages", ctx) then
			slice.owed -= amount
			slice.wagesPaid += amount
		else
			slice.idle = true
			slice.owed = 0
			Mods.invalidate(state)
			ctx.emit("Staff.WentIdle", {
				wagePerMin = math.round(perMin),
				resumeAt = math.ceil(perMin * (cfg.RESUME_MINUTES or 1)),
			})
		end
	end
end

function Staff.onPrestige(state: State, _ctx: Ctx)
	local s = state :: any
	s.staff = { roles = {}, idle = false, owed = 0, eff = 1, wagesPaid = 0 }
	Mods.invalidate(state)
end

-- Inputs of the shared income estimate (Config/Facilities.estimateGain).
local function econInfo(state: State, ctx: Ctx, wageBill: number): { income: number, herdCap: number, wageBill: number }
	local bal = (ctx.config :: any).Balance
	local base = if type(bal) == "table" and type(bal.BASE_PEN_CAPACITY) == "number" then bal.BASE_PEN_CAPACITY else 2
	local income = Wallet.incomePerMin(state)
	return {
		income = if isFinite(income) then math.max(0, income) else 0,
		herdCap = Mods.get(state, "herd.capacity", base),
		wageBill = wageBill,
	}
end

function Staff.derive(state: State, ctx: Ctx)
	local s = state :: any
	if type(s.derived) ~= "table" or type(s.staff) ~= "table" then
		return
	end
	local cfg = cfgOf(ctx)
	local slice = sliceOf(state)
	local unlocked = Unlocks.has(state, GATE_FLAG)
	local wm = wageMult(state, cfg)
	local order: { string } = {}
	local byId: { [string]: any } = {}
	local totals: { any } = {}
	local totalIndex: { [string]: any } = {}
	local perMinAll = Staff.wagePerMin(state, cfg)
	local econ = econInfo(state, ctx, perMinAll)
	local fcfg = (ctx.config :: any).Facilities
	local estimate = if type(fcfg) == "table" and type(fcfg.estimateGain) == "function" then fcfg.estimateGain else nil
	local payback = if type(fcfg) == "table" and type(fcfg.paybackMinutes) == "function" then fcfg.paybackMinutes else nil
	for _, role in cfg.list do
		table.insert(order, role.id)
		local count = Staff.count(state, role.id)
		local level = Staff.level(state, role.id)
		local cap = Staff.cap(state, role.id, cfg)
		local strength = levelIndex(cfg.STRENGTH_BY_LEVEL, level)
		local eachMods: { any } = {}
		for _, m in role.perStaff do
			local scale = if m.key == "staff.efficiency" then strength else strength * slice.eff
			table.insert(eachMods, { key = m.key, kind = m.kind, value = math.round(m.value * scale * 10000) / 10000 })
			if count > 0 and keyActive(cfg, slice.idle, m.key) then
				local k = m.key .. "|" .. m.kind
				local t = totalIndex[k]
				if t == nil then
					t = { key = m.key, kind = m.kind, value = 0 }
					totalIndex[k] = t
					table.insert(totals, t)
				end
				t.value += m.value * scale * count
			end
		end
		local hireCost = Staff.hireCost(state, role.id, cfg) :: number
		local reqMet = Requirements.met(state, role.requirement)
		local trainCost = if count > 0 then Staff.trainCost(state, role.id, cfg) else nil
		local wageEach = role.wage * levelIndex(cfg.WAGE_BY_LEVEL, level) * wm
		local entry: { [string]: any } = {
			id = role.id,
			name = role.name,
			icon = role.icon,
			desc = role.desc,
			count = count,
			cap = cap,
			maxCount = role.maxCount,
			level = level,
			maxLevel = cfg.MAX_LEVEL,
			full = count >= cap,
			wageEach = math.round(wageEach),
			wagePerMin = math.round(wageEach * count),
			perStaffEffects = describe(ctx, eachMods),
			requirementsMet = reqMet,
			missing = if reqMet then {} else Requirements.missing(state, role.requirement),
		}
		-- Estimated yen/min one more hire adds (BH round C). Automation switches are not counted: their value
		-- is the player's time. hireNetPerMin subtracts the new member's wage; payback uses the net.
		local automates = false
		for _, m in role.perStaff do
			if string.sub(m.key, 1, 5) == "auto." then
				automates = true
			end
		end
		entry.automates = automates
		local gain = if estimate then estimate(eachMods, econ) else 0
		entry.hireGainPerMin = gain
		entry.hireNetPerMin = math.round(gain - wageEach)
		if count < cap then
			entry.hireCost = hireCost
			entry.canAffordHire = Wallet.canAfford(state, hireCost)
			entry.canHire = unlocked and reqMet and entry.canAffordHire
			entry.hirePaybackMin = if payback then payback(hireCost, entry.hireNetPerMin) else nil
		else
			entry.canAffordHire = false
			entry.canHire = false
		end
		if trainCost then
			entry.trainCost = trainCost
			entry.canTrain = unlocked and Wallet.canAfford(state, trainCost)
		else
			entry.canTrain = false
		end
		byId[role.id] = entry
	end
	for _, t in totals do
		t.value = math.round(t.value * 10000) / 10000
	end
	local perMin = perMinAll
	-- while idle: readable list of the automation that keeps running unpaid (UI: "still working: ...")
	local idleWorking: { any } = {}
	if slice.idle then
		for _, t in totals do
			if t.value ~= 0 then
				table.insert(idleWorking, t)
			end
		end
	end
	s.derived.staff = {
		unlocked = unlocked,
		idle = slice.idle,
		idleWorking = describe(ctx, idleWorking),
		incomePerMin = math.round(econ.income),
		wagePerMin = math.round(perMin),
		wageMult = math.round(wm * 1000) / 1000,
		efficiency = math.round(slice.eff * 1000) / 1000,
		resumeAt = if slice.idle then math.ceil(perMin * (cfg.RESUME_MINUTES or 1)) else 0,
		total = Staff.total(state),
		bunkhouseLevel = bunkhouseLevel(state),
		wagesPaid = slice.wagesPaid,
		order = order,
		byId = byId,
		effects = describe(ctx, totals),
	}
end

--------------------------------------------------------------------------------------------------
-- Commands
--------------------------------------------------------------------------------------------------

local function readRole(args: any, ctx: Ctx): (any, string?)
	if type(args) ~= "table" then
		return nil, "BadArgs"
	end
	local id = args.roleId
	if type(id) ~= "string" or #id == 0 or #id > MAX_ID_LEN then
		return nil, "BadArgs"
	end
	local role = cfgOf(ctx).byId[id]
	if role == nil then
		return nil, "NotFound"
	end
	return role, nil
end

local function hire(state: State, args: any, ctx: Ctx): (boolean, any, any)
	local role, err = readRole(args, ctx)
	if err then
		return false, err
	end
	local cfg = cfgOf(ctx)
	if not Unlocks.has(state, GATE_FLAG) then
		return false, "Locked", { "unlock:" .. GATE_FLAG }
	end
	if not Requirements.met(state, role.requirement) then
		return false, "Requirements", Requirements.missing(state, role.requirement)
	end
	local count = Staff.count(state, role.id)
	local cap = Staff.cap(state, role.id, cfg)
	if count >= cap then
		return false, "Full", cap
	end
	local cost = Staff.hireCost(state, role.id, cfg) :: number
	if not Wallet.canAfford(state, cost) then
		return false, "InsufficientFunds", cost
	end
	if not Wallet.spend(state, cost, "staff.hire", ctx) then
		return false, "InsufficientFunds", cost
	end
	local slice = sliceOf(state)
	local r = slice.roles[role.id]
	if r == nil then
		r = { count = 0, level = 1 }
		slice.roles[role.id] = r
	end
	r.count = count + 1
	Stats.inc(state, "staff.hired", 1)
	Mods.invalidate(state)
	ctx.emit("Staff.Hired", { roleId = role.id, name = role.name, count = r.count, cost = cost })
	return true, { roleId = role.id, count = r.count, cost = cost }
end

local function train(state: State, args: any, ctx: Ctx): (boolean, any, any)
	local role, err = readRole(args, ctx)
	if err then
		return false, err
	end
	local cfg = cfgOf(ctx)
	if not Unlocks.has(state, GATE_FLAG) then
		return false, "Locked", { "unlock:" .. GATE_FLAG }
	end
	if Staff.count(state, role.id) < 1 then
		return false, "Invalid", "noStaff"
	end
	local level = Staff.level(state, role.id)
	if level >= cfg.MAX_LEVEL then
		return false, "Limit"
	end
	local cost = Staff.trainCost(state, role.id, cfg)
	if cost == nil then
		return false, "Limit"
	end
	if not Wallet.canAfford(state, cost) then
		return false, "InsufficientFunds", cost
	end
	if not Wallet.spend(state, cost, "staff.train", ctx) then
		return false, "InsufficientFunds", cost
	end
	local r = sliceOf(state).roles[role.id]
	r.level = level + 1
	Stats.inc(state, "staff.trained", 1)
	Mods.invalidate(state)
	ctx.emit("Staff.Trained", { roleId = role.id, name = role.name, level = r.level, cost = cost })
	return true, { roleId = role.id, level = r.level, cost = cost }
end

local function dismiss(state: State, args: any, ctx: Ctx): (boolean, any, any)
	local role, err = readRole(args, ctx)
	if err then
		return false, err
	end
	local count = Staff.count(state, role.id)
	if count < 1 then
		return false, "Invalid", "noStaff"
	end
	local r = sliceOf(state).roles[role.id]
	r.count = count - 1
	Mods.invalidate(state)
	ctx.emit("Staff.Dismissed", { roleId = role.id, name = role.name, count = r.count })
	return true, { roleId = role.id, count = r.count }
end

Staff.commands = {
	Hire = hire,
	Train = train,
	Dismiss = dismiss,
}

return Staff
