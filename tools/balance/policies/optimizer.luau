--!nonstrict
-- Optimizer: plays continuously, invests by shortest (estimated) payback, re-feeds every stage change,
-- performs every care action the moment it is ready, holds finished animals for an imminent auction
-- festival, uses the butchery / contracts / retail as soon as they open, resets for Legacy at >= 10 LP.
local Bot = require("./Bot")

local P = {}
P.name = "optimizer"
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
	mem.careAllEvery = 10 -- Care All every 10 s: cooldowns are 20-120 s, so this is ~ideal care
end

function P.decide(v, mem)
	local s = P.settings
	local plan = Bot.plan(v, mem, 12)
	mem.waiting = ""
	Bot.learn(v, mem)
	Bot.claimRewards(plan)
	Bot.sell(plan, { hold = true, butchery = true, compare = true })
	Bot.buyCalves(plan, { calfMinutes = s.calfMinutes, mode = "best" })
	Bot.feed(plan)
	Bot.care(plan, 1)
	Bot.contracts(plan)
	Bot.retail(plan)
	Bot.cuts(plan)
	Bot.breeding(plan, { dams = s.dams, strawShare = 0.1, lots = 1 })
	Bot.invest(plan, { maxPayback = s.maxPayback })
	Bot.prestige(plan, { minPoints = s.minPoints })
	return plan.cmds
end

return P
