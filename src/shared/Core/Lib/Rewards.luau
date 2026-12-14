--!strict
-- Rewards (G6a, layer L2): the single reward granter every system uses (GAME_FRAME §5).
--   yen         -> Wallet.earn (rounded)
--   yenMinutes  -> minutes of Rewards.incomeRate, rounded: max(Balance.REWARD_MIN_INCOME_PER_MIN,
--                  min(Wallet.incomePerMin, slow reference)) where the slow reference is Monetization's 30-min
--                  organic income reference (round D, BH), or Wallet.incomeAvgPerMin when that is unreadable (round E, K)
--   rep         -> Reputation.add (applies "reputation.gain")
--   boost       -> Boosts.add (extends if active)
--   unlock      -> Unlocks.grant
--   legacy      -> event "Rewards.LegacyGranted" { points }   (handled by Prestige, which sits above us)
--   straw       -> event "Rewards.StrawGranted" { breedId, quality }   (handled by Breeding, G2)
-- Always emits "Rewards.Granted" { reason, yen, rep } once per grant call.
-- Round G (RT_Money, orchestrator rule): the yen of every minute-priced reward (yenMinutes here, the VIP daily
-- gift in Monetization) claimed inside G8's 30-min organic income window may not exceed the organic income
-- earned in that window. The shared field is G8's ring `state.monetization.income.paid` (parallel to
-- `income.win`, same `pos`, rotated and cleared with it): budget = sum(win) - sum(paid). A yenMinutes part pays
-- min(minutes x incomeRate, max(minutes x floor, budget)) and is then recorded in the ring through
-- `Monetization.notePaid` (G8's name; the VIP gift records itself the same way). The floor (Balance.REWARD_MIN_INCOME_PER_MIN per minute) is always paid, so a
-- new ranch with no income still gets its tutorial-sized rewards.
-- Reward tables come from trusted config, but every field is still validated; invalid parts are skipped.

local Types = require("../Types")
local Util = require("../Util")
local Wallet = require("../Wallet")
local Unlocks = require("../Unlocks")
local Format = require("./Format")
local Reputation = require("../Systems/Reputation")
local Boosts = require("../Systems/Boosts")
-- L1 (TECH_FRAME section 1): read-only helpers plus the ledger charge for the shared reward budget (round G).
local Monetization = require("../Systems/Monetization")
-- Display names only (describe() has no config argument in the GAME_FRAME signature).
local BoostDefsModule = require("../../Config/BoostDefs")

type State = Types.State
type Ctx = Types.Ctx

export type Reward = {
	yen: number?,
	yenMinutes: number?,
	rep: number?,
	boost: { id: string, seconds: number }?,
	unlock: string?,
	legacy: number?,
	straw: { breedId: string, quality: number }?,
}
export type Granted = { yen: number, rep: number }

local Rewards = {}

local DEFAULT_MIN_INCOME = 600

local function positive(x: any): number?
	if Util.isFiniteNumber(x) and x > 0 then
		return x :: number
	end
	return nil
end

local DEFAULT_WINDOW_BUCKETS = 6
local DEFAULT_BUCKET_SECONDS = 300

-- Organic yen per minute of G8's income window (state.monetization.income.win, one bucket per
-- Products.INCOME_BUCKET_SECONDS of online play) divided by the window's full length in minutes.
-- nil when the window cannot be read. Bucket count/length fall back to G8's own defaults (6 x 300 s).
local function fullWindowRate(inc: any, config: any?): number?
	local P = if config ~= nil then config.Products else nil
	local buckets = DEFAULT_WINDOW_BUCKETS
	local bucketSeconds = DEFAULT_BUCKET_SECONDS
	if type(P) == "table" then
		local n = P.INCOME_WINDOW_BUCKETS
		if Util.isFiniteNumber(n) and n == math.floor(n) and n >= 2 and n <= 60 then
			buckets = n
		end
		local sec = P.INCOME_BUCKET_SECONDS
		if Util.isFiniteNumber(sec) and sec >= 10 then
			bucketSeconds = sec
		end
	end
	local win = inc.win
	if type(win) ~= "table" or #win ~= buckets then
		return nil
	end
	local sum = 0
	for i = 1, buckets do
		local v = win[i]
		if not Util.isFiniteNumber(v) or v < 0 then
			return nil
		end
		sum += v
	end
	local rate = sum / (buckets * bucketSeconds / 60)
	if not Util.isFiniteNumber(rate) then
		return nil
	end
	return rate
end

-- The slow income reference G8's Monetization keeps in state.monetization.income.ref: organic sales averaged
-- over the last 30 minutes of online play (any system may read any slice, TECH_FRAME section 2). nil when the
-- slice is absent or unreadable (a bare state), so Wallet.incomeAvgPerMin then stands in for it (round E).
local function slowIncomeRef(state: State, config: any?): number?
	local m = (state :: any).monetization
	if type(m) ~= "table" or type(m.income) ~= "table" then
		return nil
	end
	local ref = m.income.ref
	if not Util.isFiniteNumber(ref) or ref < 0 then
		return nil
	end
	-- Round F (RT_Money "reward minutes claimed a few minutes after one lump sale never pay more than that
	-- sale"): G8's ref divides the window sum by max(Products.INCOME_MIN_MINUTES = 20, covered minutes), so a
	-- lump sale prices every reward-minute at 1/20 of itself and ~20 reward-minutes claimed a few minutes later
	-- (login + achievements + VIP gift) paid the whole sale back again. Rewards divides the same window by its
	-- FULL length instead (INCOME_WINDOW_BUCKETS x INCOME_BUCKET_SECONDS = 30 min): a lump sizes at most 1/30
	-- of itself per reward-minute, while steady income r still reads r once the window is full. Only ever
	-- lowers the rate; an unreadable window (absent, wrong length, non-finite or negative bucket) leaves ref.
	local full = fullWindowRate(m.income, config)
	if full ~= nil and full < ref then
		return full
	end
	return ref
end

-- Pure: the income rate (yen per minute) a yenMinutes reward is paid at.
-- Round D (BH): Wallet.incomePerMin is a fast average (2-min half-life) that a big sale lifts for a while, so
-- rewards claimed right after one paid several times the steady income. The rate is therefore the LOWER of the
-- fast average and a slow reference, floored at Balance.REWARD_MIN_INCOME_PER_MIN.
-- Round E (K): the slow reference is G8's 30-min organic window when it is readable (it excludes offline
-- catch-up and time skips, so it is the stricter one), otherwise Wallet.incomeAvgPerMin (the kernel's 30-min
-- half-life companion, never spikes on a lump). A rate is therefore never priced off the fast average alone.
-- The kernel average is not ALSO min-ed in when the window is readable: it lags a growing ranch far more than a
-- window does and restarts from 0 on saves older than round D, which would underpay honest players while the
-- window already closes the lump-sale exploit.
function Rewards.incomeRate(state: State, config: any?): number
	local floor = DEFAULT_MIN_INCOME
	if config ~= nil and config.Balance ~= nil and Util.isFiniteNumber(config.Balance.REWARD_MIN_INCOME_PER_MIN) then
		floor = config.Balance.REWARD_MIN_INCOME_PER_MIN
	end
	local rate = Wallet.incomePerMin(state)
	if not Util.isFiniteNumber(rate) or rate < 0 then
		rate = 0
	end
	local slow = slowIncomeRef(state, config)
	if slow == nil then
		local avg = Wallet.incomeAvgPerMin(state)
		slow = if Util.isFiniteNumber(avg) and avg >= 0 then avg else 0
	end
	if slow ~= nil and slow < rate then
		rate = slow
	end
	return math.max(rate, floor)
end

local function minIncome(config: any?): number
	if config ~= nil and config.Balance ~= nil and Util.isFiniteNumber(config.Balance.REWARD_MIN_INCOME_PER_MIN) then
		return math.max(0, config.Balance.REWARD_MIN_INCOME_PER_MIN)
	end
	return DEFAULT_MIN_INCOME
end

-- Pure (round G): yen that minute-priced rewards may still pay in the current income window = organic yen in
-- G8's window minus the minute-priced reward yen already charged to it, never below 0. Uses G8's own
-- `Monetization.rewardBudget` when it exists (one definition for the VIP gift and every other reward);
-- otherwise reads the same two rings directly. nil when the window is absent or unreadable (bare states,
-- corrupt slices that Monetization.init has not repaired yet): no budget applies then, the rate alone bounds.
function Rewards.windowBudget(state: State, config: any?): number?
	local fn = (Monetization :: any).rewardBudget
	if type(fn) == "function" then
		local b = fn(state, config)
		if Util.isFiniteNumber(b) then
			return math.max(0, b :: number)
		end
		return nil
	end
	local m = (state :: any).monetization
	if type(m) ~= "table" or type(m.income) ~= "table" then
		return nil
	end
	local win = m.income.win
	if type(win) ~= "table" or #win == 0 then
		return nil
	end
	local earned = 0
	for i = 1, #win do
		local v = win[i]
		if not Util.isFiniteNumber(v) or v < 0 then
			return nil
		end
		earned += v
	end
	local paid = 0
	local ledger = m.income.paid
	if type(ledger) == "table" then
		for i = 1, #ledger do
			local v = ledger[i]
			if Util.isFiniteNumber(v) and v > 0 then
				paid += v
			end
		end
	end
	return math.max(0, earned - paid)
end

-- Pure (round G): yen `minutes` of reward income pay right now: minutes x incomeRate, bounded by the window
-- budget but never below minutes x the reward floor. Rounded once.
function Rewards.minutesYen(state: State, minutes: number, config: any?): number
	if not Util.isFiniteNumber(minutes) or minutes <= 0 then
		return 0
	end
	local pay = minutes * Rewards.incomeRate(state, config)
	local budget = Rewards.windowBudget(state, config)
	if budget ~= nil then
		pay = math.min(pay, math.max(minutes * minIncome(config), budget))
	end
	if not Util.isFiniteNumber(pay) or pay <= 0 then
		return 0
	end
	return math.floor(pay + 0.5)
end

-- (flat yen part, minute-priced yen part) of a reward, both rounded.
local function yenParts(state: State, reward: Reward, config: any?): (number, number)
	local flat = 0
	local yen = positive(reward.yen)
	if yen ~= nil then
		flat = math.floor(yen + 0.5)
	end
	local timed = 0
	local minutes = positive(reward.yenMinutes)
	if minutes ~= nil then
		timed = Rewards.minutesYen(state, minutes, config)
	end
	return flat, timed
end

-- Pure: total yen this reward would pay right now (yen + yenMinutes), for previews.
function Rewards.yenValue(state: State, reward: Reward, config: any?): number
	if type(reward) ~= "table" then
		return 0
	end
	local flat, timed = yenParts(state, reward, config)
	return flat + timed
end

-- Pure: copy of a reward with yen, yenMinutes and rep multiplied by `mult` (e.g. quests.rewardMult).
-- boost / unlock / legacy / straw are not scaled.
function Rewards.scaled(reward: Reward, mult: number): Reward
	local m = if Util.isFiniteNumber(mult) and mult > 0 then mult else 1
	local out: Reward = {}
	if positive(reward.yen) then
		out.yen = math.floor((reward.yen :: number) * m + 0.5)
	end
	if positive(reward.yenMinutes) then
		out.yenMinutes = Util.round((reward.yenMinutes :: number) * m, 2)
	end
	if positive(reward.rep) then
		out.rep = Util.round((reward.rep :: number) * m, 2)
	end
	if reward.boost ~= nil then
		out.boost = { id = reward.boost.id, seconds = reward.boost.seconds }
	end
	out.unlock = reward.unlock
	out.legacy = reward.legacy
	if reward.straw ~= nil then
		out.straw = { breedId = reward.straw.breedId, quality = reward.straw.quality }
	end
	return out
end

-- GAME_FRAME §5. Grants every valid part of `reward`. Returns yen actually added and reputation actually added.
function Rewards.grant(state: State, reward: Reward, reason: string, ctx: Ctx): Granted
	local result: Granted = { yen = 0, rep = 0 }
	local why = if type(reason) == "string" and #reason > 0 then reason else "reward"
	if type(reward) ~= "table" then
		return result
	end

	local flat, timed = yenParts(state, reward, ctx.config)
	local yenTotal = flat + timed
	if yenTotal > 0 then
		result.yen = Wallet.earn(state, yenTotal, why, ctx)
		-- Round G: the minute-priced part is recorded in the shared window ledger (G8 owns the ring and its
		-- rotation; Monetization.notePaid writes its own slice). Wallet.earn may add less than asked only
		-- at the wallet cap, so the record is the share of what was actually added.
		local charge = (Monetization :: any).notePaid
		if timed > 0 and result.yen > 0 and type(charge) == "function" then
			charge(state, math.min(timed, result.yen), ctx.config)
		end
	end

	local rep = positive(reward.rep)
	if rep ~= nil then
		result.rep = Reputation.add(state, rep, why, ctx)
	end

	local boost = reward.boost
	if type(boost) == "table" and Util.isString(boost.id) and positive(boost.seconds) then
		Boosts.add(state, boost.id, boost.seconds, ctx)
	end

	local unlock = reward.unlock
	if Util.isString(unlock) and #(unlock :: string) > 0 then
		Unlocks.grant(state, unlock :: string, ctx)
	end

	local legacy = positive(reward.legacy)
	if legacy ~= nil then
		local points = math.floor(legacy)
		if points >= 1 then
			ctx.emit("Rewards.LegacyGranted", { points = points, reason = why })
		end
	end

	local straw = reward.straw
	if type(straw) == "table" and Util.isString(straw.breedId) and Util.isFiniteNumber(straw.quality) then
		ctx.emit("Rewards.StrawGranted", {
			breedId = straw.breedId,
			quality = Util.clamp(straw.quality, 0, 1),
		})
	end

	ctx.emit("Rewards.Granted", { reason = why, yen = result.yen, rep = result.rep })
	return result
end

local function boostName(id: string, config: any?): string
	local defs = if config ~= nil and config.BoostDefs ~= nil then config.BoostDefs else BoostDefsModule
	local def = defs.byId[id]
	if def ~= nil then
		return `{def.icon} {def.name}`
	end
	return id
end

-- GAME_FRAME §5. Human-readable one-line description, parts joined by " · ".
-- Optional `config` (the Config aggregator) gives breed names for straws; without it a generic label is used.
function Rewards.describe(reward: Reward, config: any?): string
	if type(reward) ~= "table" then
		return ""
	end
	local parts: { string } = {}
	local yen = positive(reward.yen)
	if yen ~= nil then
		table.insert(parts, Format.yen(math.floor(yen + 0.5)))
	end
	local minutes = positive(reward.yenMinutes)
	if minutes ~= nil then
		local m = Util.round(minutes, 1)
		table.insert(parts, `{Format.number(m)} min of income`)
	end
	local rep = positive(reward.rep)
	if rep ~= nil then
		table.insert(parts, `+{Format.number(Util.round(rep, 1))} reputation`)
	end
	local boost = reward.boost
	if type(boost) == "table" and Util.isString(boost.id) and positive(boost.seconds) then
		table.insert(parts, `{boostName(boost.id, config)} ({Format.duration(boost.seconds)})`)
	end
	local legacy = positive(reward.legacy)
	if legacy ~= nil and math.floor(legacy) >= 1 then
		table.insert(parts, `+{math.floor(legacy)} Legacy`)
	end
	local straw = reward.straw
	if type(straw) == "table" and Util.isString(straw.breedId) then
		local label = "Sire straw"
		if config ~= nil and config.Breeds ~= nil and config.Breeds.byId ~= nil then
			local breed = config.Breeds.byId[straw.breedId]
			if breed ~= nil and Util.isString(breed.name) then
				label = `{breed.name} sire straw`
			end
		end
		table.insert(parts, label)
	end
	if Util.isString(reward.unlock) then
		table.insert(parts, "New unlock")
	end
	return table.concat(parts, " · ")
end

return Rewards
