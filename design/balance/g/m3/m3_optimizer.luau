--!nonstrict
-- M3 copy of tools/balance/policies/optimizer.luau. Changes (and only these):
--   1. acknowledges round G lesson steps (BotX.ackLessons) the way a player taps "Got it";
--   2. mem.noPrestige = true skips the Legacy reset (Part B holds one ranch fixed across its branches).
-- Pens level 2+ "cattle finished this run" needs no change: Bot.invest only buys entries with requirementsMet.
-- Offline policies are left at the defaults (offlineSell = true, offlineRestock = true).
local Bot = require("../../../../tools/balance/policies/Bot")
local X = require("./BotX")

local P = {}
P.name = "m3_optimizer"
P.schedule = nil
P.thinkEvery = 1

P.settings = {
	calfMinutes = 8,
	maxPayback = 20,
	minPoints = 10,
	dams = 1,
}

function P.init(mem, seed)
	mem.waiting = ""
	mem.careAllEvery = 10
end

function P.decide(v, mem)
	local s = P.settings
	local plan = Bot.plan(v, mem, 12)
	mem.waiting = ""
	Bot.learn(v, mem)
	Bot.claimRewards(plan)
	X.ackLessons(plan)
	Bot.sell(plan, { hold = true, butchery = true, compare = true })
	Bot.buyCalves(plan, { calfMinutes = s.calfMinutes, mode = "best" })
	Bot.feed(plan)
	Bot.care(plan, 1)
	Bot.contracts(plan)
	Bot.retail(plan)
	Bot.cuts(plan)
	Bot.breeding(plan, { dams = s.dams, strawShare = 0.1, lots = 1 })
	Bot.invest(plan, { maxPayback = s.maxPayback })
	if not mem.noPrestige then
		Bot.prestige(plan, { minPoints = s.minPoints })
	end
	return plan.cmds
end

return P
