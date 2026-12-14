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
-- Reward tables come from trusted config, but every field is still validated; invalid parts are skipped.

local Types = require("../Types")
local Util = require("../Util")
local Wallet = require("../Wallet")
local Unlocks = require("../Unlocks")
local Format = require("./Format")
local Reputation = require("../Systems/Reputation")
local Boosts = require("../Systems/Boosts")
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

-- The slow income reference G8's Monetization keeps in state.monetization.income.ref: organic sales averaged
-- over the last 30 minutes of online play (any system may read any slice, TECH_FRAME section 2). nil when the
-- slice is absent or unreadable (a bare state), so Wallet.incomeAvgPerMin then stands in for it (round E).
local function slowIncomeRef(state: State): number?
	local m = (state :: any).monetization
	if type(m) ~= "table" or type(m.income) ~= "table" then
		return nil
	end
	local ref = m.income.ref
	if not Util.isFiniteNumber(ref) or ref < 0 then
		return nil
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
	local slow = slowIncomeRef(state)
	if slow == nil then
		local avg = Wallet.incomeAvgPerMin(state)
		slow = if Util.isFiniteNumber(avg) and avg >= 0 then avg else 0
	end
	if slow ~= nil and slow < rate then
		rate = slow
	end
	return math.max(rate, floor)
end

-- Pure: total yen this reward would pay right now (yen + yenMinutes), for previews.
function Rewards.yenValue(state: State, reward: Reward, config: any?): number
	if type(reward) ~= "table" then
		return 0
	end
	local total = 0
	local yen = positive(reward.yen)
	if yen ~= nil then
		total += math.floor(yen + 0.5)
	end
	local minutes = positive(reward.yenMinutes)
	if minutes ~= nil then
		total += math.floor(minutes * Rewards.incomeRate(state, config) + 0.5)
	end
	return total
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

	local yenTotal = Rewards.yenValue(state, reward, ctx.config)
	if yenTotal > 0 then
		result.yen = Wallet.earn(state, yenTotal, why, ctx)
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
