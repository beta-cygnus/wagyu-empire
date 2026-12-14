--!strict
-- The player's yen (TECH_FRAME §3.6). state.wallet = { yen: number, incomeEma: number }.
-- Money is a whole number of yen at every transaction. earn/spend apply NO multipliers.
--
-- Income EMA (Wallet.incomePerMin): an exponentially decaying average of income in yen / minute with
-- half-life Balance.INCOME_EMA_HALFLIFE. Every earn adds an impulse of amount * ln2 / halfLife * 60; the kernel
-- decays it with Wallet.tick(state, dt) on every simulated sub-step, so it follows the same clock systems
-- integrate on (online that is ctx.now; offline and fast-forward it is simulated time, which keeps a 2 h time
-- skip from inflating it). Steady income of r yen/s converges to r * 60. Earnings whose reason starts with
-- one of EMA_EXCLUDED_PREFIXES are excluded: purchased / gifted yen ("iap:", "gift:") and reward payouts
-- ("quest:", "daily:", "achievement:", "collection.") must not inflate "minutes of income" rewards, otherwise
-- rewards claimed back-to-back would feed each other.
--
-- Wallet.refund gives back yen that was spent (cancelled research, aborted orders): it is not income, so it
-- neither bumps "yen.earned" nor feeds the EMA, and it takes the amount back off "yen.spent".
local Stats = require("./Stats")
local Balance = require("../Config/Balance")

local Wallet = {}

local HUGE = math.huge
local LN2 = math.log(2)
local EMA_EPSILON = 1e-3

Wallet.EMA_EXCLUDED_PREFIXES = { "iap:", "gift:", "quest:", "daily:", "achievement:", "collection." }

local function finite(x: any): boolean
	return type(x) == "number" and x == x and x ~= HUGE and x ~= -HUGE
end

local function num(v: any): number
	return if finite(v) then v else 0
end

local function walletOf(state: any): any
	local w = state.wallet
	if type(w) ~= "table" then
		w = { yen = 0, incomeEma = 0 }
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

-- Add round(amount) yen (capped at Balance.YEN_MAX). Bumps "yen.earned", feeds the income EMA (unless the
-- reason starts "iap:" / "gift:"). Returns the yen actually added (0 for invalid / non-positive amounts).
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
		local h = balanceConst(ctx, "INCOME_EMA_HALFLIFE")
		w.incomeEma = num(w.incomeEma) + a * (LN2 / h) * 60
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

-- Kernel: decay the income EMA by dt simulated seconds.
function Wallet.tick(state: any, dt: number, ctx: any?)
	if not finite(dt) or dt <= 0 then
		return
	end
	local w = walletOf(state)
	local ema = num(w.incomeEma)
	if ema <= 0 then
		if w.incomeEma ~= 0 then
			w.incomeEma = 0
		end
		return
	end
	ema *= 0.5 ^ (dt / balanceConst(ctx, "INCOME_EMA_HALFLIFE"))
	if ema < EMA_EPSILON then
		ema = 0
	end
	w.incomeEma = ema
end

-- Kernel (Legacy reset): set the balance to round(yen) and clear the income average. No stats.
function Wallet.reset(state: any, yen: number)
	local w = walletOf(state)
	w.yen = if finite(yen) and yen > 0 then math.round(yen) else 0
	w.incomeEma = 0
end

return Wallet
