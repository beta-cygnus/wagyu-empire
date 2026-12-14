--!strict
-- Systems/Monetization (G8, layer L1). Slice: state.monetization.
-- Owned game passes, processed receipts (idempotency), product counters, the purchased time-skip
-- backlog, the organic income reference that sizes "minutes of income" packs, the VIP daily gift,
-- the store policy flag and the daily praise bookkeeping (social data lives here because the
-- Registry has no social system; only G8 writes it).
-- Pure: no Roblox API, no rng. Product effects are declarative in Config/Products.
-- Boost effects are NOT applied here (Boosts sits beside this system in the layer order); the
-- server applies them with the serverCommand Boosts.Grant right after GrantProduct succeeds.

local Types = require("../Types")
local Mods = require("../Mods")
local Wallet = require("../Wallet")
local Unlocks = require("../Unlocks")
local Stats = require("../Stats")
local ProductsDefault = require("../../Config/Products")

type State = Types.State
type Ctx = Types.Ctx
type ModAdder = Types.ModAdder

export type PassSource = "purchase" | "join" | "grant"
export type PassRecord = { at: number, src: PassSource }
export type ProductRecord = { count: number, last: number }
export type IncomeRef = { ref: number, best: number, last: number }
export type PraiseState = { day: number, given: { [string]: boolean }, givenCount: number, receivedCount: number }
export type MonetizationState = {
	passes: { [string]: PassRecord },
	receipts: { [string]: number },
	receiptSeq: number,
	products: { [string]: ProductRecord },
	yenGranted: number,
	robuxSpent: number,
	pendingSkip: number,
	skipTotal: number,
	income: IncomeRef,
	vipDay: number,
	policy: { paidRandomRestricted: boolean },
	praise: PraiseState,
}
export type DerivedMonetization = { yenPerMin: number, vipDailyReady: boolean }

local DAY = 86400
local DEFAULT_MIN_INCOME = 600
local MAX_USER_ID = 9007199254740992 -- 2^53
local MAX_SKIP_SLICE = 600
local PASS_SOURCES: { [string]: boolean } = { purchase = true, join = true, grant = true }

local Monetization = {}
Monetization.name = "Monetization"

-- ---------------------------------------------------------------- helpers

local function isFinite(x: any): boolean
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

local function isInt(x: any): boolean
	return isFinite(x) and math.floor(x) == x
end

local function nonNeg(x: any, default: number): number
	if isFinite(x) and x >= 0 then
		return x
	end
	return default
end

local function nonNegInt(x: any, default: number): number
	if isFinite(x) and x >= 0 then
		return math.floor(x)
	end
	return default
end

local function dayIndex(now: number): number
	return math.floor(now / DAY)
end

local function productsOf(config: any): any
	if type(config) == "table" and type(config.Products) == "table" then
		return config.Products
	end
	return ProductsDefault
end

local function minIncomeOf(config: any): number
	if type(config) == "table" then
		local balance = config.Balance
		if type(balance) == "table" and isFinite(balance.REWARD_MIN_INCOME_PER_MIN) then
			return balance.REWARD_MIN_INCOME_PER_MIN
		end
	end
	return DEFAULT_MIN_INCOME
end

local function sliceOf(state: State): MonetizationState?
	local m = state.monetization
	if type(m) == "table" then
		return m :: MonetizationState
	end
	return nil
end

local function userKey(userId: number): string
	return string.format("%d", userId)
end

local function emptyResult(productId: string, count: number): { [string]: any }
	return { duplicate = true, productId = productId, count = count, yen = 0, skipSeconds = 0, boosts = {} }
end

-- ---------------------------------------------------------------- exported pure helpers

function Monetization.receiptKey(purchaseId: string): string
	local key = string.gsub(purchaseId, "[^%w_%-]", function(c: string): string
		return string.format(":%02X", string.byte(c))
	end)
	return key
end

function Monetization.organicEarned(state: State): number
	local m = sliceOf(state)
	local granted = if m then nonNeg(m.yenGranted, 0) else 0
	return math.max(0, Stats.get(state, "yen.earned") - granted)
end

function Monetization.hasPass(state: State, passId: string): boolean
	local m = sliceOf(state)
	return m ~= nil and type(m.passes) == "table" and m.passes[passId] ~= nil
end

function Monetization.productCount(state: State, productId: string): number
	local m = sliceOf(state)
	if not m or type(m.products) ~= "table" then
		return 0
	end
	local rec = m.products[productId]
	return if rec then rec.count else 0
end

function Monetization.isSoldOut(state: State, productId: string, config: any): boolean
	local def = productsOf(config).byId[productId]
	if not def or def.limit == nil then
		return false
	end
	return Monetization.productCount(state, productId) >= def.limit
end

function Monetization.isHidden(state: State, productId: string, config: any): boolean
	local def = productsOf(config).byId[productId]
	if not def or not def.hideWhenRestricted then
		return false
	end
	local m = sliceOf(state)
	if not m or type(m.policy) ~= "table" then
		return true
	end
	return m.policy.paidRandomRestricted ~= false
end

function Monetization.yenPerMin(state: State, config: any): number
	local P = productsOf(config)
	local floor = minIncomeOf(config)
	local m = sliceOf(state)
	if not m or type(m.income) ~= "table" then
		return math.round(floor)
	end
	local ref = nonNeg(m.income.ref, 0)
	local best = nonNeg(m.income.best, 0)
	return math.round(math.max(floor, ref, P.INCOME_BEST_SHARE * best))
end

function Monetization.quoteYen(state: State, productId: string, config: any): number
	local P = productsOf(config)
	local def = P.byId[productId]
	if not def or def.effects.yenMinutes == nil then
		return 0
	end
	return math.min(P.MAX_YEN_PER_GRANT, math.round(def.effects.yenMinutes * Monetization.yenPerMin(state, config)))
end

function Monetization.canClaimVipDaily(state: State, now: number): boolean
	local m = sliceOf(state)
	if not m or type(m.passes) ~= "table" or m.passes[ProductsDefault.VIP_PASS] == nil then
		return false
	end
	return dayIndex(now) > nonNeg(m.vipDay, 0)
end

function Monetization.pendingSkip(state: State): number
	local m = sliceOf(state)
	return if m then nonNeg(m.pendingSkip, 0) else 0
end

function Monetization.hasReceipt(state: State, purchaseId: string): boolean
	local m = sliceOf(state)
	if not m or type(m.receipts) ~= "table" then
		return false
	end
	return m.receipts[Monetization.receiptKey(purchaseId)] ~= nil
end

function Monetization.praisesGivenToday(state: State, now: number): number
	local m = sliceOf(state)
	if not m or type(m.praise) ~= "table" or m.praise.day ~= dayIndex(now) then
		return 0
	end
	return m.praise.givenCount
end

function Monetization.canPraise(state: State, userId: number, now: number, config: any): boolean
	local social = productsOf(config).SOCIAL
	local m = sliceOf(state)
	if not m or type(m.praise) ~= "table" then
		return false
	end
	if m.praise.day ~= dayIndex(now) then
		return true
	end
	if m.praise.given[userKey(userId)] then
		return false
	end
	return m.praise.givenCount < social.maxPraisesGivenPerDay
end

-- ---------------------------------------------------------------- internal mutation helpers

local function rollPraiseDay(m: MonetizationState, now: number)
	local today = dayIndex(now)
	if m.praise.day ~= today then
		m.praise.day = today
		m.praise.given = {}
		m.praise.givenCount = 0
		m.praise.receivedCount = 0
	end
end

local function trimReceipts(m: MonetizationState, cap: number)
	local count = 0
	for _ in m.receipts do
		count += 1
	end
	if count <= cap then
		return
	end
	local entries: { { key: string, seq: number } } = {}
	for key, seq in m.receipts do
		table.insert(entries, { key = key, seq = seq })
	end
	table.sort(entries, function(a, b)
		if a.seq == b.seq then
			return a.key < b.key
		end
		return a.seq < b.seq
	end)
	for i = 1, count - cap do
		m.receipts[entries[i].key] = nil
	end
end

local function refreshDerived(state: State, now: number, config: any)
	local derived = state.derived
	if type(derived) ~= "table" then
		return
	end
	local y = Monetization.yenPerMin(state, config)
	local v = Monetization.canClaimVipDaily(state, now)
	local d = derived.monetization
	if type(d) ~= "table" then
		derived.monetization = { yenPerMin = y, vipDailyReady = v }
		return
	end
	if d.yenPerMin ~= y then
		d.yenPerMin = y
	end
	if d.vipDailyReady ~= v then
		d.vipDailyReady = v
	end
end

-- ---------------------------------------------------------------- lifecycle

function Monetization.init(state: State, ctx: Ctx)
	local P = productsOf(ctx.config)
	local raw = state.monetization
	if type(raw) ~= "table" then
		raw = {}
		state.monetization = raw
	end
	local m = raw :: any

	if type(m.passes) ~= "table" then
		m.passes = {}
	end
	for id, rec in m.passes do
		if type(id) ~= "string" then
			m.passes[id] = nil
		elseif type(rec) ~= "table" then
			m.passes[id] = { at = 0, src = "grant" }
		else
			rec.at = nonNegInt(rec.at, 0)
			if type(rec.src) ~= "string" or not PASS_SOURCES[rec.src] then
				rec.src = "grant"
			end
		end
	end

	if type(m.receipts) ~= "table" then
		m.receipts = {}
	end
	local maxSeq = 0
	for key, seq in m.receipts do
		if type(key) ~= "string" or not isFinite(seq) or seq < 0 then
			m.receipts[key] = nil
		else
			maxSeq = math.max(maxSeq, seq)
		end
	end
	m.receiptSeq = math.max(nonNegInt(m.receiptSeq, 0), math.floor(maxSeq))
	trimReceipts(m, P.RECEIPT_CAP)

	if type(m.products) ~= "table" then
		m.products = {}
	end
	for id, rec in m.products do
		if type(id) ~= "string" or type(rec) ~= "table" then
			m.products[id] = nil
		else
			rec.count = nonNegInt(rec.count, 0)
			rec.last = nonNegInt(rec.last, 0)
		end
	end

	m.yenGranted = nonNeg(m.yenGranted, 0)
	m.robuxSpent = nonNegInt(m.robuxSpent, 0)
	m.pendingSkip = math.min(P.PENDING_SKIP_CAP, nonNeg(m.pendingSkip, 0))
	if m.pendingSkip <= 0 then
		m.pendingSkip = 0
		m.skipTotal = 0
	else
		m.skipTotal = math.min(P.PENDING_SKIP_CAP, math.max(nonNeg(m.skipTotal, 0), m.pendingSkip))
	end

	if type(m.income) ~= "table" then
		m.income = {}
	end
	m.income.ref = nonNeg(m.income.ref, 0)
	m.income.best = math.max(nonNeg(m.income.best, 0), m.income.ref)
	m.income.last = nonNeg(m.income.last, Monetization.organicEarned(state))

	m.vipDay = nonNegInt(m.vipDay, 0)

	if type(m.policy) ~= "table" then
		m.policy = {}
	end
	if type(m.policy.paidRandomRestricted) ~= "boolean" then
		m.policy.paidRandomRestricted = true
	end

	if type(m.praise) ~= "table" then
		m.praise = {}
	end
	m.praise.day = nonNegInt(m.praise.day, 0)
	if type(m.praise.given) ~= "table" then
		m.praise.given = {}
	end
	for k, v in m.praise.given do
		if type(k) ~= "string" or v ~= true then
			m.praise.given[k] = nil
		end
	end
	m.praise.givenCount = math.clamp(nonNegInt(m.praise.givenCount, 0), 0, P.SOCIAL.maxPraisesGivenPerDay)
	m.praise.receivedCount = math.clamp(nonNegInt(m.praise.receivedCount, 0), 0, P.SOCIAL.maxPraisesBoostedPerDay)

	if Stats.get(state, "cows.sold") >= 1 and not Unlocks.has(state, P.STORE_UNLOCK) then
		Unlocks.grant(state, P.STORE_UNLOCK, ctx)
	end
end

function Monetization.contribute(state: State, add: ModAdder, ctx: Ctx)
	local m = sliceOf(state)
	if not m or type(m.passes) ~= "table" then
		return
	end
	for _, pass in productsOf(ctx.config).passes do
		if m.passes[pass.id] ~= nil then
			for _, mod in pass.mods do
				add(mod.key, mod.kind, mod.value)
			end
		end
	end
end

function Monetization.derive(state: State, ctx: Ctx)
	refreshDerived(state, ctx.now, ctx.config)
end

function Monetization.step(state: State, dt: number, ctx: Ctx)
	local m = sliceOf(state)
	if not m then
		return
	end
	local P = productsOf(ctx.config)
	if not Unlocks.has(state, P.STORE_UNLOCK) and Stats.get(state, "cows.sold") >= 1 then
		Unlocks.grant(state, P.STORE_UNLOCK, ctx)
	end

	local organic = Monetization.organicEarned(state)
	local delta = math.max(0, organic - m.income.last)
	m.income.last = organic
	-- Offline catch-up and purchased time skips never move the reference (they are not "your income").
	if not ctx.offline and dt > 0 then
		local k = 0.5 ^ (dt / P.INCOME_HALFLIFE)
		local ref = m.income.ref * k + (delta / dt * 60) * (1 - k)
		if not isFinite(ref) or ref < 0 then
			ref = 0
		end
		m.income.ref = ref
		if ref > m.income.best then
			m.income.best = ref
		end
	end

	refreshDerived(state, ctx.now, ctx.config)
end

function Monetization.onPrestige(state: State, _ctx: Ctx)
	local m = sliceOf(state)
	if not m or type(m.income) ~= "table" then
		return
	end
	-- Packs are sized for the new run; everything purchased stays.
	m.income.ref = 0
	m.income.best = 0
end

-- ---------------------------------------------------------------- commands

local function claimVipDaily(state: State, _args: any, ctx: Ctx): (boolean, any)
	local P = productsOf(ctx.config)
	local m = sliceOf(state)
	if not m then
		return false, "NotReady"
	end
	if m.passes[P.VIP_PASS] == nil then
		return false, "Locked"
	end
	local today = dayIndex(ctx.now)
	if today <= m.vipDay then
		return false, "Cooldown"
	end
	local yen = math.min(P.MAX_YEN_PER_GRANT, P.VIP_DAILY_YEN_MINUTES * Monetization.yenPerMin(state, ctx.config))
	local added = Wallet.earn(state, yen, "gift:vip_daily", ctx)
	m.yenGranted += added
	m.vipDay = today
	Stats.inc(state, "vip.dailyClaims", 1)
	ctx.emit("Monetization.VipDailyClaimed", { yen = added })
	refreshDerived(state, ctx.now, ctx.config)
	return true, { yen = added }
end

local function grantPass(state: State, args: any, ctx: Ctx): (boolean, any)
	local P = productsOf(ctx.config)
	local m = sliceOf(state)
	if not m then
		return false, "NotReady"
	end
	if type(args) ~= "table" or type(args.passId) ~= "string" then
		return false, "BadArgs"
	end
	local passId: string = args.passId
	if P.passById[passId] == nil then
		return false, "NotFound"
	end
	local source = args.source
	if source == nil then
		source = "grant"
	elseif type(source) ~= "string" or not PASS_SOURCES[source] then
		return false, "BadArgs"
	end
	if m.passes[passId] ~= nil then
		return true, { duplicate = true, passId = passId }
	end
	m.passes[passId] = { at = math.floor(ctx.now), src = source }
	Stats.inc(state, "passes.owned", 1)
	Mods.invalidate(state)
	ctx.emit("Monetization.PassGranted", { passId = passId, source = source })
	refreshDerived(state, ctx.now, ctx.config)
	return true, { duplicate = false, passId = passId }
end

local function grantProduct(state: State, args: any, ctx: Ctx): (boolean, any)
	local P = productsOf(ctx.config)
	local m = sliceOf(state)
	if not m then
		return false, "NotReady"
	end
	if type(args) ~= "table" or type(args.productId) ~= "string" then
		return false, "BadArgs"
	end
	local productId: string = args.productId
	local def = P.byId[productId]
	if def == nil then
		return false, "NotFound"
	end
	local purchaseId = args.purchaseId
	if type(purchaseId) ~= "string" or #purchaseId < 1 or #purchaseId > 100 then
		return false, "BadArgs"
	end
	local robux = args.robux
	if robux ~= nil and (not isInt(robux) or robux < 0 or robux > 10000000) then
		return false, "BadArgs"
	end
	local minYen = args.minYen
	if minYen ~= nil and (not isFinite(minYen) or minYen < 0 or minYen > P.MAX_YEN_PER_GRANT) then
		return false, "BadArgs"
	end

	local key = Monetization.receiptKey(purchaseId)
	if m.receipts[key] ~= nil then
		return true, emptyResult(productId, Monetization.productCount(state, productId))
	end

	local effects = def.effects
	local boostDefs = if type(ctx.config) == "table" then ctx.config.BoostDefs else nil
	if effects.boosts and type(boostDefs) == "table" and type(boostDefs.byId) == "table" then
		for _, boost in effects.boosts do
			if boostDefs.byId[boost.id] == nil then
				return false, "Invalid"
			end
		end
	end

	-- validated: mutate
	m.receiptSeq += 1
	m.receipts[key] = m.receiptSeq
	trimReceipts(m, P.RECEIPT_CAP)

	local rec = m.products[productId]
	if rec == nil then
		rec = { count = 0, last = 0 }
		m.products[productId] = rec
	end
	local record = rec :: ProductRecord
	record.count += 1
	record.last = math.floor(ctx.now)

	local spent = if robux then robux else 0
	m.robuxSpent += spent

	local yenAdded = 0
	if effects.yenMinutes ~= nil then
		local base = effects.yenMinutes * Monetization.yenPerMin(state, ctx.config)
		local quoted = math.min(if minYen then minYen else 0, P.QUOTE_MAX_FACTOR * base)
		local yen = math.min(P.MAX_YEN_PER_GRANT, math.max(base, quoted))
		yenAdded = Wallet.earn(state, yen, "iap:" .. productId, ctx)
		m.yenGranted += yenAdded
	end

	local skipAdded = 0
	if effects.timeSkip ~= nil and effects.timeSkip > 0 then
		local before = m.pendingSkip
		m.pendingSkip = math.min(P.PENDING_SKIP_CAP, before + effects.timeSkip)
		skipAdded = m.pendingSkip - before
		if before <= 0 then
			m.skipTotal = m.pendingSkip
		else
			m.skipTotal = math.min(P.PENDING_SKIP_CAP, m.skipTotal + skipAdded)
		end
	end

	if effects.unlock ~= nil then
		Unlocks.grant(state, effects.unlock, ctx)
	end

	local boosts: { { id: string, seconds: number } } = {}
	if effects.boosts then
		for _, boost in effects.boosts do
			table.insert(boosts, { id = boost.id, seconds = boost.seconds })
		end
	end

	Stats.inc(state, "products.purchased", 1)
	if spent > 0 then
		Stats.inc(state, "robux.spent", spent)
	end

	local result = {
		duplicate = false,
		productId = productId,
		count = record.count,
		yen = yenAdded,
		skipSeconds = skipAdded,
		boosts = boosts,
		unlock = effects.unlock,
	}
	ctx.emit("Monetization.ProductGranted", {
		productId = productId,
		count = record.count,
		yen = yenAdded,
		skipSeconds = skipAdded,
		boosts = boosts,
		unlock = effects.unlock,
	})
	refreshDerived(state, ctx.now, ctx.config)
	return true, result
end

local function consumeSkip(state: State, args: any, ctx: Ctx): (boolean, any)
	local m = sliceOf(state)
	if not m then
		return false, "NotReady"
	end
	if type(args) ~= "table" then
		return false, "BadArgs"
	end
	local seconds = args.seconds
	if not isFinite(seconds) or seconds <= 0 or seconds > MAX_SKIP_SLICE then
		return false, "BadArgs"
	end
	if m.pendingSkip <= 0 then
		return false, "Invalid"
	end
	local consumed = math.min(seconds, m.pendingSkip)
	local remaining = m.pendingSkip - consumed
	if remaining < 0.001 then
		remaining = 0
	end
	m.pendingSkip = remaining
	Stats.inc(state, "skip.seconds", consumed)
	if remaining == 0 then
		local total = m.skipTotal
		m.skipTotal = 0
		ctx.emit("Monetization.SkipFinished", { seconds = total })
	end
	return true, { consumed = consumed, remaining = remaining }
end

local function setPolicy(state: State, args: any, _ctx: Ctx): (boolean, any)
	local m = sliceOf(state)
	if not m then
		return false, "NotReady"
	end
	if type(args) ~= "table" or type(args.paidRandomRestricted) ~= "boolean" then
		return false, "BadArgs"
	end
	local changed = m.policy.paidRandomRestricted ~= args.paidRandomRestricted
	m.policy.paidRandomRestricted = args.paidRandomRestricted
	return true, { changed = changed }
end

local function validUserId(x: any): boolean
	return isInt(x) and x >= 1 and x <= MAX_USER_ID
end

local function praiseGiven(state: State, args: any, ctx: Ctx): (boolean, any)
	local P = productsOf(ctx.config)
	local m = sliceOf(state)
	if not m then
		return false, "NotReady"
	end
	if type(args) ~= "table" or not validUserId(args.userId) then
		return false, "BadArgs"
	end
	local key = userKey(args.userId)
	local today = dayIndex(ctx.now)
	local fresh = m.praise.day ~= today
	if not fresh and m.praise.given[key] then
		return false, "Cooldown"
	end
	if not fresh and m.praise.givenCount >= P.SOCIAL.maxPraisesGivenPerDay then
		return false, "Limit"
	end
	rollPraiseDay(m, ctx.now)
	m.praise.given[key] = true
	m.praise.givenCount += 1
	Stats.inc(state, "praise.given", 1)
	return true, { givenToday = m.praise.givenCount }
end

local function praiseReceived(state: State, args: any, ctx: Ctx): (boolean, any)
	local P = productsOf(ctx.config)
	local m = sliceOf(state)
	if not m then
		return false, "NotReady"
	end
	if type(args) ~= "table" or not validUserId(args.fromUserId) then
		return false, "BadArgs"
	end
	local fromName = args.fromName
	if type(fromName) ~= "string" or #fromName < 1 or #fromName > 40 then
		return false, "BadArgs"
	end
	rollPraiseDay(m, ctx.now)
	local boosted = m.praise.receivedCount < P.SOCIAL.maxPraisesBoostedPerDay
	if boosted then
		m.praise.receivedCount += 1
	end
	Stats.inc(state, "praise.received", 1)
	ctx.emit("Monetization.PraiseReceived", { fromUserId = args.fromUserId, fromName = fromName, boosted = boosted })
	return true, { boosted = boosted, receivedToday = m.praise.receivedCount }
end

Monetization.commands = {
	ClaimVipDaily = claimVipDaily,
}

Monetization.serverCommands = {
	GrantPass = grantPass,
	GrantProduct = grantProduct,
	ConsumeSkip = consumeSkip,
	SetPolicy = setPolicy,
	PraiseGiven = praiseGiven,
	PraiseReceived = praiseReceived,
}

return Monetization
