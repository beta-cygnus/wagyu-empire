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
-- Income reference v2 (round B, RT1): a windowed average of ORGANIC income (sales stats only) over the
-- last 30 minutes of online play. win = 6 buckets of 300 s (ring, pos = current bucket, fill = seconds
-- into it), tracked = online seconds seen (<= 1800). ref = window sum / max(20, covered minutes);
-- best = highest ref of this run (display only, never sizes anything). v = 2 marks the v2 layout.
-- Round G (RT_Money, reward budget): paid = yen of minute-priced rewards (Rewards yenMinutes and the VIP
-- gift) paid in each bucket of the same ring. The rewards claimed in the window may never total more than
-- the organic income earned in it: budget = max(0, sum(win) - sum(paid)) (Monetization.rewardBudget).
export type IncomeRef = {
	ref: number,
	best: number,
	last: number,
	win: { number },
	paid: { number },
	pos: number,
	fill: number,
	tracked: number,
	v: number,
}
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
	skipDay: number, -- server day index of skipToday
	skipToday: number, -- skip seconds bought on skipDay (Products.SKIP_DAILY_CAP)
	income: IncomeRef,
	vipDay: number,
	-- Round F (RTM server hopping): earlier VIP claim days (server day indices), ascending, at most
	-- VIP_DAY_LEDGER of the largest. vipDay is the latest claim; a day in here locks the gift like vipDay does.
	vipDays: { number },
	vipBase: number, -- organic lifetime earnings at the last VIP gift claim (caps the next gift)
	policy: { paidRandomRestricted: boolean },
	praise: PraiseState,
}
-- vipGiftYen = exactly what ClaimVipDaily would pay now (0 while not claimable).
-- skipLeftToday = time-skip seconds still purchasable today (Products.SKIP_DAILY_CAP).
export type DerivedMonetization = { yenPerMin: number, vipDailyReady: boolean, vipGiftYen: number, skipLeftToday: number }

local DAY = 86400
local DEFAULT_MIN_INCOME = 600
local MAX_USER_ID = 9007199254740992 -- 2^53
local MAX_SKIP_SLICE = 600
local PASS_SOURCES: { [string]: boolean } = { purchase = true, join = true, grant = true }
local INCOME_VERSION = 2
-- Organic income = yen paid for things the player produced (GAME_FRAME §8 sales stats). Reward payouts,
-- gifts, purchases and refunds never bump these, so they can never size a pack or the VIP gift.
local ORGANIC_STATS = { "sales.auction.yen", "sales.cuts.yen", "sales.retail.yen", "sales.contracts.yen" }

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

-- The VIP gift is open on a later day than the last claim. A claim day more than one day in the future
-- can only come from a server whose clock ran fast; it must not lock the gift for days (RT2).
local function vipDayOpen(vipDay: number, today: number): boolean
	return today > vipDay or vipDay > today + 1
end

-- Round F (RTM, hopping between a fast and a correct clock): a far-future claim day must not lock the
-- correct server, but the correct server's claim must not erase it either, or the fast server pays again
-- on the next hop. Every earlier claim day therefore stays in m.vipDays and locks its own day (and the day
-- before it, the midnight-hop tolerance) exactly as vipDay does: at most one gift per server clock per day.
local VIP_DAY_LEDGER = 8

local function vipOpen(vipDay: number, days: any, today: number): boolean
	if not vipDayOpen(vipDay, today) then
		return false
	end
	if type(days) == "table" then
		for _, d in days do
			if type(d) == "number" and not vipDayOpen(d, today) then
				return false
			end
		end
	end
	return true
end

-- Sorted, de-duplicated, the VIP_DAY_LEDGER largest days (past days matter least: only a slower clock
-- could still reach them).
local function normalizeVipDays(days: { number }): { number }
	table.sort(days)
	local out: { number } = {}
	for _, d in days do
		if out[#out] ~= d then
			table.insert(out, d)
		end
	end
	while #out > VIP_DAY_LEDGER do
		table.remove(out, 1)
	end
	return out
end

-- The praise ledger day is the same day as `today` (round C, clock robustness): a day one ahead can only
-- come from a server whose clock ran up to a day fast, and a hop back to a slower clock must not reopen the
-- praises already given; further ahead it is a skew and the ledger rolls over (never locks for days).
local function praiseSameDay(day: number, today: number): boolean
	return day == today or day == today + 1
end

local function nowDay(ctx: Ctx): number
	return if isFinite(ctx.now) and ctx.now >= 0 then dayIndex(ctx.now) else 0
end

local function incomeBuckets(P: any): number
	local n = P.INCOME_WINDOW_BUCKETS
	return if isInt(n) and n >= 2 and n <= 60 then n else 6
end

local function incomeBucketSeconds(P: any): number
	local s = P.INCOME_BUCKET_SECONDS
	return if isFinite(s) and s >= 10 then s else 300
end

-- ref = window sum / max(INCOME_MIN_MINUTES, covered minutes). Shared by step and init so a loaded
-- reference is always the one its window implies (never a stored number).
local function windowRef(inc: any, P: any): number
	local buckets = incomeBuckets(P)
	local bucketSeconds = incomeBucketSeconds(P)
	local sum = 0
	for i = 1, buckets do
		sum += inc.win[i]
	end
	local covered = math.min(inc.tracked, (buckets - 1) * bucketSeconds + inc.fill)
	local minutes = math.max(nonNeg(P.INCOME_MIN_MINUTES, 20), covered / 60)
	local ref = sum / minutes
	if not isFinite(ref) or ref < 0 then
		return 0
	end
	return ref
end

local function arraySum(arr: { number }, n: number): number
	local sum = 0
	for i = 1, n do
		sum += arr[i]
	end
	return sum
end

-- A readable ring of `buckets` finite, non-negative numbers.
local function ringOk(arr: any, buckets: number): boolean
	if type(arr) ~= "table" or #arr ~= buckets then
		return false
	end
	for i = 1, buckets do
		local v = arr[i]
		if not isFinite(v) or v < 0 then
			return false
		end
	end
	return true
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

-- Lifetime organic earnings: the sum of the sales stats (auction, cuts, retail, contracts). Quest / daily /
-- achievement / collection rewards, VIP gifts, yen packs and refunds are not in it.
function Monetization.organicEarned(state: State): number
	local total = 0
	for _, key in ORGANIC_STATS do
		local v = Stats.get(state, key)
		if isFinite(v) and v > 0 then
			total += v
		end
	end
	return total
end

-- Organic yen per minute over the FULL income window: sum(win) / (INCOME_WINDOW_BUCKETS x
-- INCOME_BUCKET_SECONDS / 60) = 30 min. A lump sale sizes at most 1/30 of itself per minute; steady income r
-- reads r once the window is full. Exactly the slow reference Rewards.incomeRate (G6a) prices rewards off.
-- nil when the slice or the window cannot be read.
function Monetization.windowRate(state: State, config: any): number?
	local m = sliceOf(state)
	if not m or type(m.income) ~= "table" then
		return nil
	end
	local P = productsOf(config)
	local buckets = incomeBuckets(P)
	if not ringOk(m.income.win, buckets) then
		return nil
	end
	local rate = arraySum(m.income.win, buckets) / (buckets * incomeBucketSeconds(P) / 60)
	return if isFinite(rate) and rate >= 0 then rate else nil
end

-- Round G: the rate every minute-priced REWARD is paid at (the VIP gift here, yenMinutes rewards in
-- Rewards.incomeRate): max(REWARD_MIN_INCOME_PER_MIN, min(Wallet.incomePerMin, windowRate)). Yen packs are
-- bought, not rewards, and keep Monetization.yenPerMin.
function Monetization.rewardRate(state: State, config: any): number
	local floor = minIncomeOf(config)
	local fast = Wallet.incomePerMin(state)
	if not isFinite(fast) or fast < 0 then
		fast = 0
	end
	local slow = Monetization.windowRate(state, config)
	if slow == nil then
		local m = sliceOf(state)
		slow = if m and type(m.income) == "table" then nonNeg(m.income.ref, 0) else 0
	end
	return math.max(floor, math.min(fast, slow :: number))
end

-- Round G (RT_Money, the reward budget): yen of minute-priced rewards that may still be paid in the current
-- income window = max(0, organic income in the window - minute-priced rewards already paid in it).
-- nil when the slice or its window cannot be read (then nothing caps, e.g. a bare state without the system).
function Monetization.rewardBudget(state: State, config: any): number?
	local m = sliceOf(state)
	if not m or type(m.income) ~= "table" then
		return nil
	end
	local buckets = incomeBuckets(productsOf(config))
	local inc = m.income
	if not ringOk(inc.win, buckets) then
		return nil
	end
	local paid = if ringOk(inc.paid, buckets) then arraySum(inc.paid, buckets) else 0
	return math.max(0, arraySum(inc.win, buckets) - paid)
end

-- Pure: what a minute-priced reward worth `yen` (for `minutes` reward-minutes) may pay right now:
-- min(yen, max(minutes x REWARD_MIN_INCOME_PER_MIN, rewardBudget)), whole yen. The floor part is always
-- payable (GAME_FRAME section 5: yenMinutes are floored at a config minimum), everything above it only while
-- the window's organic income covers it. Callers then record what they paid with Monetization.notePaid.
function Monetization.rewardCap(state: State, yen: number, minutes: number, config: any): number
	if not isFinite(yen) or yen <= 0 then
		return 0
	end
	local budget = Monetization.rewardBudget(state, config)
	if budget == nil then
		return math.round(yen)
	end
	local floorYen = if isFinite(minutes) and minutes > 0 then minutes * minIncomeOf(config) else 0
	return math.round(math.min(yen, math.max(floorYen, budget)))
end

-- Records `yen` of minute-priced reward paid now in the current bucket of the window (only Monetization
-- writes its slice; Rewards.grant calls this for the yenMinutes part it paid, ClaimVipDaily for the gift).
-- Ignores anything that is not a finite positive amount or a state without the slice. Returns yen recorded.
function Monetization.notePaid(state: State, yen: number, config: any): number
	local m = sliceOf(state)
	if not m or type(m.income) ~= "table" or not isFinite(yen) or yen <= 0 then
		return 0
	end
	local P = productsOf(config)
	local buckets = incomeBuckets(P)
	local inc = m.income
	if not ringOk(inc.paid, buckets) then
		inc.paid = table.create(buckets, 0)
	end
	local pos = if isInt(inc.pos) and inc.pos >= 1 and inc.pos <= buckets then inc.pos else 1
	local amount = math.min(yen, P.MAX_YEN_PER_GRANT)
	inc.paid[pos] = math.min(P.MAX_YEN_PER_GRANT, inc.paid[pos] + amount)
	return amount
end

-- The VIP gift: 15 reward-minutes at Monetization.rewardRate (the bounded rate of every reward), never more
-- than the organic income earned since the previous claim nor than the window's reward budget (always at
-- least 15 minutes of the reward floor). Pure; `ClaimVipDaily` pays exactly this.
function Monetization.vipGiftYen(state: State, config: any): number
	local P = productsOf(config)
	local minutes = P.VIP_DAILY_YEN_MINUTES
	local full = minutes * Monetization.rewardRate(state, config)
	local m = sliceOf(state)
	local since = Monetization.organicEarned(state) - (if m then nonNeg(m.vipBase, 0) else 0)
	local budget = Monetization.rewardBudget(state, config)
	local bounded = if budget == nil then since else math.min(since, budget)
	local cap = math.max(minutes * minIncomeOf(config), bounded)
	return math.min(P.MAX_YEN_PER_GRANT, math.round(math.min(full, cap)))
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
	-- INCOME_BEST_SHARE is 0 since round B (a latched best let one lump sale size packs for a whole run).
	return math.min(P.MAX_YEN_PER_GRANT, math.round(math.max(floor, ref, P.INCOME_BEST_SHARE * best)))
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
	return vipOpen(nonNeg(m.vipDay, 0), m.vipDays, dayIndex(now))
end

function Monetization.pendingSkip(state: State): number
	local m = sliceOf(state)
	return if m then nonNeg(m.pendingSkip, 0) else 0
end

-- Skip seconds that may still be bought today (Products.SKIP_DAILY_CAP per server day, BH round D: skips
-- are a convenience, never a grind; the cap keeps the store from selling a day's worth of leaps at once).
function Monetization.skipLeftToday(state: State, config: any, now: number): number
	local cap = nonNeg(productsOf(config).SKIP_DAILY_CAP, math.huge)
	if cap == math.huge then
		return math.huge
	end
	local m = sliceOf(state)
	if not m then
		return 0
	end
	local used = if nonNegInt(m.skipDay, -1) == dayIndex(now) then nonNeg(m.skipToday, cap) else 0
	return math.max(0, cap - used)
end

-- True when buying this time-skip product now would exceed today's skip allowance (prompt refused).
function Monetization.isSkipCapped(state: State, productId: string, config: any, now: number): boolean
	local def = productsOf(config).byId[productId]
	if not def or type(def.effects) ~= "table" or not isFinite(def.effects.timeSkip) or def.effects.timeSkip <= 0 then
		return false
	end
	return def.effects.timeSkip > Monetization.skipLeftToday(state, config, now)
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
	if not m or type(m.praise) ~= "table" or not praiseSameDay(m.praise.day, dayIndex(now)) then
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
	if not praiseSameDay(m.praise.day, dayIndex(now)) then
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
	if not praiseSameDay(m.praise.day, today) then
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
	local g = if v then Monetization.vipGiftYen(state, config) else 0
	local k = Monetization.skipLeftToday(state, config, now)
	local d = derived.monetization
	if type(d) ~= "table" then
		derived.monetization = { yenPerMin = y, vipDailyReady = v, vipGiftYen = g, skipLeftToday = k }
		return
	end
	if d.skipLeftToday ~= k then
		d.skipLeftToday = k
	end
	if d.yenPerMin ~= y then
		d.yenPerMin = y
	end
	if d.vipDailyReady ~= v then
		d.vipDailyReady = v
	end
	if d.vipGiftYen ~= g then
		d.vipGiftYen = g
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
	local old = if type(m.ranch) == "table" then m.ranch else {}
	local r: any = { owned = {}, enabled = {}, breeds = {}, reserve = nonNegInt(old.reserve, 2000),
		limit = nonNegInt(old.limit, 5000), remaining = nonNegInt(old.remaining, 0) }
	for _, def in productsOf(ctx.config).gear or {} do
		if type(old.owned) == "table" and old.owned[def.id] == true then
			r.owned[def.id] = true
			if old.equipped == def.id then r.equipped = def.id end
		end
	end
	for id in productsOf(ctx.config).automation or {} do
		r.enabled[id] = type(old.enabled) == "table" and old.enabled[id] == true
	end
	if type(old.breed) == "string" and ctx.config and ctx.config.Breeds and ctx.config.Breeds.byId[old.breed] then
		r.breeds[old.breed] = true
	end
	if type(old.breeds) == "table" and ctx.config and ctx.config.Breeds then
		for id, selected in old.breeds do
			if selected == true and ctx.config.Breeds.byId[id] then r.breeds[id] = true end
		end
	end
	r.remaining = math.min(r.remaining, r.limit)
	m.ranch = r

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
			-- An unreadable counter of a limited product fails closed (sold out), never re-opens the offer.
			local def = P.byId[id]
			local limit = if def and isInt(def.limit) then def.limit else nil
			if not isFinite(rec.count) or rec.count < 0 then
				rec.count = if limit then limit else 0
			else
				rec.count = math.floor(rec.count)
			end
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
	-- Daily skip ledger: an unreadable counter fails closed (today's allowance used up), never re-opens it.
	local skipCap = nonNeg(P.SKIP_DAILY_CAP, 0)
	if m.skipDay == nil and m.skipToday == nil then
		m.skipDay = 0
		m.skipToday = 0
	else
		local day = nonNegInt(m.skipDay, -1)
		local used = nonNeg(m.skipToday, -1)
		if day < 0 or used < 0 then
			m.skipDay = dayIndex(ctx.now)
			m.skipToday = skipCap
		else
			m.skipDay = day
			m.skipToday = used
		end
	end

	local organic = Monetization.organicEarned(state)
	if type(m.income) ~= "table" then
		m.income = {}
	end
	local inc = m.income
	local buckets = incomeBuckets(P)
	local winOk = inc.v == INCOME_VERSION and type(inc.win) == "table" and #inc.win == buckets
	if winOk then
		for i = 1, buckets do
			if not isFinite(inc.win[i]) or inc.win[i] < 0 then
				winOk = false
				break
			end
		end
	end
	if winOk then
		-- The window only ever holds organic earnings, so it can never exceed the lifetime organic total;
		-- a window that does is corrupt (verifier round C: loads must not trust out-of-range values).
		local sum = 0
		for i = 1, buckets do
			sum += inc.win[i]
		end
		if sum > organic then
			winOk = false
		end
	end
	if not winOk then
		-- v1 saves (reference fed by yen.earned) and corrupt windows restart from an empty window.
		inc.win = table.create(buckets, 0)
		inc.paid = table.create(buckets, 0)
		inc.pos = 1
		inc.fill = 0
		inc.tracked = 0
		inc.ref = 0
		inc.best = 0
		inc.last = organic
		inc.v = INCOME_VERSION
	end
	-- Reward ledger (round G). Missing (every save written before round G) = nothing paid yet in the window.
	-- Present but unreadable = fails closed: the whole window counts as already paid out (budget 0), so a
	-- corrupted save never re-opens rewards; the budget comes back as the window rolls on.
	if inc.paid == nil then
		inc.paid = table.create(buckets, 0)
	elseif not ringOk(inc.paid, buckets) then
		inc.paid = table.clone(inc.win)
	end
	for i = 1, buckets do
		inc.paid[i] = math.min(inc.paid[i], P.MAX_YEN_PER_GRANT)
	end
	inc.pos = if isInt(inc.pos) and inc.pos >= 1 and inc.pos <= buckets then inc.pos else 1
	inc.fill = math.min(nonNeg(inc.fill, 0), incomeBucketSeconds(P))
	inc.tracked = math.min(nonNeg(inc.tracked, 0), buckets * incomeBucketSeconds(P))
	inc.ref = windowRef(inc, P)
	-- best is display only; it can never exceed everything ever earned organically.
	inc.best = math.min(math.max(nonNeg(inc.best, 0), inc.ref), organic)
	inc.last = math.min(nonNeg(inc.last, organic), organic)

	-- Claim ledgers fail closed (verifier round C): a missing vipDay is a player who never claimed, but a
	-- present and unreadable one counts as claimed today. A far-future day stays (vipDayOpen treats it
	-- as a skew and lets the gift be claimed).
	local today = nowDay(ctx)
	if m.vipDay == nil then
		m.vipDay = 0
	elseif isFinite(m.vipDay) and m.vipDay >= 0 then
		m.vipDay = math.floor(m.vipDay)
	else
		m.vipDay = today
	end
	-- vipDays (round F): missing (every save written before round F) = no earlier claims; present but not a
	-- list = claimed today (fails closed); an unreadable entry = today. Never a reason to open the gift.
	local days: { number } = {}
	local rawDays = m.vipDays
	if rawDays ~= nil then
		if type(rawDays) ~= "table" then
			table.insert(days, today)
		else
			for _, d in rawDays do
				table.insert(days, if isFinite(d) and d >= 0 then math.floor(d) else today)
			end
		end
	end
	m.vipDays = normalizeVipDays(days)
	-- The gift is capped by organic sales since vipBase: unreadable -> now (fail closed), above the
	-- lifetime total -> the lifetime total.
	m.vipBase = math.min(nonNeg(m.vipBase, organic), organic)

	if type(m.policy) ~= "table" then
		m.policy = {}
	end
	if type(m.policy.paidRandomRestricted) ~= "boolean" then
		m.policy.paidRandomRestricted = true
	end

	if type(m.praise) ~= "table" then
		m.praise = {}
	end
	local pr = m.praise
	local maxGiven = P.SOCIAL.maxPraisesGivenPerDay
	local maxBoosted = P.SOCIAL.maxPraisesBoostedPerDay
	-- Fail closed: an unreadable ledger (day, given list or counters) is a full day already used up, so
	-- a corrupted save never re-opens praises (and their boosts) given today. It rolls over tomorrow.
	local corrupt = false
	if pr.day == nil then
		pr.day = 0
	elseif isFinite(pr.day) and pr.day >= 0 then
		pr.day = math.floor(pr.day)
	else
		corrupt = true
	end
	if type(pr.given) ~= "table" then
		corrupt = corrupt or pr.given ~= nil
		pr.given = {}
	end
	local listed = 0
	for k, v in pr.given do
		if type(k) ~= "string" or v ~= true then
			pr.given[k] = nil
		else
			listed += 1
		end
	end
	if pr.givenCount ~= nil and not (isFinite(pr.givenCount) and pr.givenCount >= 0) then
		corrupt = true
	end
	if pr.receivedCount ~= nil and not (isFinite(pr.receivedCount) and pr.receivedCount >= 0) then
		corrupt = true
	end
	if corrupt then
		pr.day = today
		pr.givenCount = maxGiven
		pr.receivedCount = maxBoosted
	else
		pr.givenCount = math.clamp(math.max(nonNegInt(pr.givenCount, 0), listed), 0, maxGiven)
		pr.receivedCount = math.clamp(nonNegInt(pr.receivedCount, 0), 0, maxBoosted)
	end

	if Stats.get(state, "cows.sold") >= 1 and not Unlocks.has(state, P.STORE_UNLOCK) then
		Unlocks.grant(state, P.STORE_UNLOCK, ctx)
	end
end

function Monetization.contribute(state: State, add: ModAdder, ctx: Ctx)
	local m = sliceOf(state)
	if not m or type(m.passes) ~= "table" then
		return
	end
	local P = productsOf(ctx.config)
	for _, pass in P.passes do
		local r = (m :: any).ranch
		local gated = P.automation and P.automation[pass.id]
		if m.passes[pass.id] ~= nil and (not gated or (r and r.enabled[pass.id])) then
			for _, mod in pass.mods do
				add(mod.key, mod.kind, mod.value)
			end
		end
	end
	-- No skip modifier: finished animals are auctioned during a time skip by Market itself (ctx.offline
	-- selling under the player's policy.offlineSell, G3 round D), so the player's opt-out is respected.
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

	local inc = m.income
	local organic = Monetization.organicEarned(state)
	local delta = math.max(0, organic - inc.last)
	inc.last = organic
	-- Offline catch-up and purchased time skips never move the window (they are not "your income");
	-- their earnings are consumed above so they are never counted later either.
	if not ctx.offline and isFinite(dt) and dt > 0 then
		local buckets = incomeBuckets(P)
		local bucketSeconds = incomeBucketSeconds(P)
		local win = inc.win
		if type(inc.paid) ~= "table" or #inc.paid ~= buckets then
			inc.paid = table.create(buckets, 0)
		end
		local paid = inc.paid
		win[inc.pos] += delta
		inc.fill += dt
		inc.tracked = math.min(buckets * bucketSeconds, inc.tracked + dt)
		while inc.fill >= bucketSeconds do
			inc.fill -= bucketSeconds
			inc.pos = inc.pos % buckets + 1
			win[inc.pos] = 0
			paid[inc.pos] = 0 -- rewards paid in a bucket leave the budget together with its income
		end
		local ref = windowRef(inc, P)
		inc.ref = ref
		if ref > inc.best then
			inc.best = ref
		end
	end

	refreshDerived(state, ctx.now, ctx.config)
end

function Monetization.onPrestige(state: State, ctx: Ctx)
	local m = sliceOf(state)
	if not m or type(m.income) ~= "table" then
		return
	end
	-- Packs are sized for the new run; everything purchased stays.
	local inc = m.income
	inc.ref = 0
	inc.best = 0
	inc.win = table.create(incomeBuckets(productsOf(ctx.config)), 0)
	inc.paid = table.create(incomeBuckets(productsOf(ctx.config)), 0)
	inc.pos = 1
	inc.fill = 0
	inc.tracked = 0
	inc.v = INCOME_VERSION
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
	if not vipOpen(m.vipDay, m.vipDays, today) then
		return false, "Cooldown"
	end
	local yen = Monetization.vipGiftYen(state, ctx.config)
	local added = Wallet.earn(state, yen, "gift:vip_daily", ctx)
	m.yenGranted += added
	Monetization.notePaid(state, added, ctx.config)
	-- The previous claim day moves into the ledger (it may belong to another server's clock).
	if m.vipDay > 0 then
		local days: { number } = { m.vipDay }
		if type(m.vipDays) == "table" then
			for _, d in m.vipDays do
				table.insert(days, d)
			end
		end
		m.vipDays = normalizeVipDays(days)
	end
	m.vipDay = today
	m.vipBase = Monetization.organicEarned(state)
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
		local today = dayIndex(ctx.now)
		if m.skipDay ~= today then
			m.skipDay = today
			m.skipToday = 0
		end
		m.skipToday += effects.timeSkip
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
	local fresh = not praiseSameDay(m.praise.day, today)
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

local function ranchCommand(state: State, args: any, ctx: Ctx): (boolean, any)
	local m: any = state.monetization
	if not m or not m.ranch or type(args) ~= "table" or type(args.id) ~= "string" then return false, "BadArgs" end
	if not Unlocks.has(state, "perm.store") then return false, "Locked" end
	local r, id, catalog = m.ranch, args.id, productsOf(ctx.config)
	for _, item in catalog.gear do
		if item.id ~= id then continue end
		if args.action == "buy" then
			if r.owned[id] then return false, "Limit" end
			if not Wallet.spend(state, item.cost, "equipment", ctx) then return false, "InsufficientFunds" end
			r.owned[id] = true
			r.equipped = id
		elseif args.action == "equip" and r.owned[id] and type(args.on) == "boolean" then
			r.equipped = if args.on then id else nil
		else
			return false, "BadArgs"
		end
		return true, { id = id }
	end
	if not catalog.automation[id] or not Monetization.hasPass(state, id) then return false, "Locked" end
	if args.action == "toggle" and type(args.on) == "boolean" then
		if id == "auto_buy" and args.on and not r.enabled[id] then
			if next(r.breeds) == nil or r.limit <= 0 then return false, "BadArgs" end
			r.remaining = r.limit
		end
		r.enabled[id] = args.on
		Mods.invalidate(state)
	elseif id == "auto_buy" and not r.enabled[id] then
		if args.action == "breed" and type(args.value) == "string" and ctx.config.Breeds.byId[args.value] then
			r.breeds[args.value] = if args.on == false then nil else true
		elseif (args.action == "reserve" or args.action == "limit") and isInt(args.value) and args.value >= 0 and args.value <= 100000000 then
			r[args.action] = args.value
		else
			return false, "BadArgs"
		end
	else
		return false, "BadArgs"
	end
	return true, { id = id }
end

Monetization.commands = {
	Ranch = ranchCommand,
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
