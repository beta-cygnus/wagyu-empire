--!strict
-- The player's yen (TECH_FRAME §3.6).
-- state.wallet = { yen: number, incomeEma: number, incomePending: number, incomeAvg: number }.
-- Money is a whole number of yen at every transaction. earn/spend apply NO multipliers.
--
-- Income EMA (Wallet.incomePerMin): an exponentially decaying average of income in yen / minute with
-- half-life Balance.INCOME_EMA_HALFLIFE, fed through a spreading pool. Every earn adds its amount to
-- incomePending; on every simulated sub-step Wallet.tick moves the share 1 - 0.5^(dt / INCOME_SPREAD_HALFLIFE)
-- of the pool into the average as a rate (drained / dt * 60 yen / min) and decays the average. The kernel calls
-- it on the same clock systems integrate on (online that is ctx.now; offline and fast-forward it is simulated
-- time, which keeps a 2 h time skip from inflating it). Steady income of r yen/s converges to r * 60.
-- Why the pool (RT1): a raw per-earn impulse made one lump sale read as a third of that sale EVERY minute, so
-- "N minutes of income" rewards claimed right after a hoarded sale paid many times the sale. Through the pool a
-- lump L never lifts the rate above about 0.034 L / min (peak about 7 minutes later), and right after the sale
-- it has not moved at all. Earnings whose reason starts with
-- one of EMA_EXCLUDED_PREFIXES are excluded: purchased / gifted yen ("iap:", "gift:") and reward payouts
-- ("quest:", "daily:", "achievement:", "collection.") must not inflate "minutes of income" rewards, otherwise
-- rewards claimed back-to-back would feed each other.
--
-- Slow companion (BH, round D): wallet.incomeAvg (Wallet.incomeAvgPerMin) is fed by the same drained rate on the
-- same clock (online and offline sub-steps) but decays with half-life Balance.INCOME_AVG_HALFLIFE (1800 s), so it
-- moves over tens of minutes instead of seconds: steady income still reads exactly 60r, a lump L peaks near
-- 0.0116 L / min about 30 minutes later, and a short pause between sales barely dents it. Meant for the HUD,
-- planning and reward sizing; incomePerMin stays the fast, reactive figure.
--
-- Wallet.refund gives back yen that was spent (cancelled research, aborted orders): it is not income, so it
-- neither bumps "yen.earned" nor feeds the EMA, and it takes the amount back off "yen.spent".
local Stats = require("./Stats")
local Balance = require("../Config/Balance")

local Wallet = {}

local HUGE = math.huge
local EMA_EPSILON = 1e-3
local PENDING_EPSILON = 1e-3

Wallet.EMA_EXCLUDED_PREFIXES = { "iap:", "gift:", "quest:", "daily:", "achievement:", "collection." }
-- Lifetime / run stat bumped by Wallet.earn for every earning that feeds the income pool (any reason NOT in
-- EMA_EXCLUDED_PREFIXES): yen the player earned by playing, as opposed to purchased, gifted or reward yen (G8).
-- Saves from before round C lack it; it only counts earnings made since.
Wallet.ORGANIC_STAT = "yen.organic"

local function finite(x: any): boolean
	return type(x) == "number" and x == x and x ~= HUGE and x ~= -HUGE
end

local function num(v: any): number
	return if finite(v) then v else 0
end

local function walletOf(state: any): any
	local w = state.wallet
	if type(w) ~= "table" then
		w = { yen = 0, incomeEma = 0, incomePending = 0, incomeAvg = 0 }
		state.wallet = w
	end
	return w
end

local function balanceConst(ctx: any, key: string): number
	if type(ctx) == "table" and type(ctx.config) == "table" and type(ctx.config.Balance) == "table" then
		local v = ctx.config.Balance[key]
		if finite(v) and v > 0 then
			return v
		end
	end
	return (Balance :: any)[key]
end

local function excluded(reason: any): boolean
	if type(reason) ~= "string" then
		return false
	end
	for _, prefix in Wallet.EMA_EXCLUDED_PREFIXES do
		if string.sub(reason, 1, #prefix) == prefix then
			return true
		end
	end
	return false
end

function Wallet.balance(state: any): number
	local w = state.wallet
	if type(w) ~= "table" then
		return 0
	end
	return num(w.yen)
end

-- True when amount is a finite, non-negative number and the (rounded) amount is covered.
function Wallet.canAfford(state: any, amount: number): boolean
	if not finite(amount) or amount < 0 then
		return false
	end
	return Wallet.balance(state) >= math.round(amount)
end

-- Remove round(amount) yen. False and no change when invalid or insufficient. Bumps stat "yen.spent".
function Wallet.spend(state: any, amount: number, reason: string, ctx: any): boolean
	if not finite(amount) or amount < 0 then
		return false
	end
	local a = math.round(amount)
	local w = walletOf(state)
	local yen = num(w.yen)
	if a > yen then
		return false
	end
	if a == 0 then
		return true
	end
	w.yen = yen - a
	Stats.inc(state, "yen.spent", a)
	return true
end

-- Add round(amount) yen (capped at Balance.YEN_MAX). Bumps "yen.earned", feeds the income pool and bumps
-- "yen.organic" (unless the reason starts with one of EMA_EXCLUDED_PREFIXES). Returns the yen actually added (0 for invalid / non-positive amounts).
function Wallet.earn(state: any, amount: number, reason: string, ctx: any): number
	if not finite(amount) or amount <= 0 then
		return 0
	end
	local w = walletOf(state)
	local yen = num(w.yen)
	local a = math.round(amount)
	local cap = balanceConst(ctx, "YEN_MAX")
	if yen + a > cap then
		a = math.max(0, math.floor(cap - yen))
	end
	if a <= 0 then
		return 0
	end
	w.yen = yen + a
	Stats.inc(state, "yen.earned", a)
	if not excluded(reason) then
		w.incomePending = num(w.incomePending) + a
		Stats.inc(state, Wallet.ORGANIC_STAT, a)
	end
	return a
end

-- Give back round(amount) yen that was spent earlier (capped at Balance.YEN_MAX). Not income: no "yen.earned",
-- no income EMA. Lowers the lifetime and run "yen.spent" counters by the refunded amount (never below 0).
-- Returns the yen actually credited (0 for invalid / non-positive amounts). `reason` is for analytics only.
function Wallet.refund(state: any, amount: number, reason: string, ctx: any): number
	if not finite(amount) or amount <= 0 then
		return 0
	end
	local w = walletOf(state)
	local yen = num(w.yen)
	local a = math.round(amount)
	local cap = balanceConst(ctx, "YEN_MAX")
	if yen + a > cap then
		a = math.max(0, math.floor(cap - yen))
	end
	if a <= 0 then
		return 0
	end
	w.yen = yen + a
	for _, key in { "stats", "runStats" } do
		local t = state[key]
		if type(t) == "table" then
			local spent = num(t["yen.spent"])
			if spent > 0 then
				t["yen.spent"] = spent - math.min(a, spent)
			end
		end
	end
	return a
end

-- Smoothed recent income in yen per minute (>= 0).
function Wallet.incomePerMin(state: any): number
	local w = state.wallet
	if type(w) ~= "table" then
		return 0
	end
	local v = num(w.incomeEma)
	return if v > 0 then v else 0
end

-- Slow companion of incomePerMin in yen per minute (>= 0): same input, half-life INCOME_AVG_HALFLIFE (1800 s).
function Wallet.incomeAvgPerMin(state: any): number
	local w = state.wallet
	if type(w) ~= "table" then
		return 0
	end
	local v = num(w.incomeAvg)
	return if v > 0 then v else 0
end

-- Kernel: advance both income averages by dt simulated seconds (drain part of the pool into them, then decay).
function Wallet.tick(state: any, dt: number, ctx: any?)
	if not finite(dt) or dt <= 0 then
		return
	end
	local w = walletOf(state)
	local pending = num(w.incomePending)
	if pending < 0 then
		pending = 0
	end
	local ema = num(w.incomeEma)
	if ema < 0 then
		ema = 0
	end
	local avg = num(w.incomeAvg)
	if avg < 0 then
		avg = 0
	end
	if ema == 0 and pending == 0 and avg == 0 then
		if w.incomeEma ~= 0 then
			w.incomeEma = 0
		end
		if w.incomePending ~= nil and w.incomePending ~= 0 then
			w.incomePending = 0
		end
		if w.incomeAvg ~= nil and w.incomeAvg ~= 0 then
			w.incomeAvg = 0
		end
		return
	end
	local drained = 0
	if pending > 0 then
		drained = pending * (1 - 0.5 ^ (dt / balanceConst(ctx, "INCOME_SPREAD_HALFLIFE")))
		pending -= drained
		if pending < PENDING_EPSILON then
			drained += pending
			pending = 0
		end
	end
	-- exact discrete EMA of the drained rate: a constant rate of r yen/s settles at exactly r * 60
	local rate = (drained / dt) * 60
	local keep = 0.5 ^ (dt / balanceConst(ctx, "INCOME_EMA_HALFLIFE"))
	ema = ema * keep + rate * (1 - keep)
	if ema < EMA_EPSILON then
		ema = 0
	end
	local keepAvg = 0.5 ^ (dt / balanceConst(ctx, "INCOME_AVG_HALFLIFE"))
	avg = avg * keepAvg + rate * (1 - keepAvg)
	if avg < EMA_EPSILON then
		avg = 0
	end
	w.incomeEma = ema
	w.incomePending = pending
	w.incomeAvg = avg
end

-- Kernel (Legacy reset): set the balance to round(yen) and clear both income averages and the pool. No stats.
function Wallet.reset(state: any, yen: number)
	local w = walletOf(state)
	w.yen = if finite(yen) and yen > 0 then math.round(yen) else 0
	w.incomeEma = 0
	w.incomePending = 0
	w.incomeAvg = 0
end

return Wallet
