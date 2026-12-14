--!nonstrict
-- Breeder: plays continuously like the optimizer but prioritises genetics and the collection: rushes the
-- Genetics Lab, prefers calves of breeds it does not own yet (females first), keeps its best females as
-- dams, keeps every breeding slot busy with the best straw it can buy, registers outstanding bulls as
-- sires, and claims collection milestones.
local Bot = require("./Bot")

local P = {}
P.name = "breeder"
P.schedule = nil
P.thinkEvery = 1

local GAIN = {
	genetics_lab = function(v, f)
		return if f.level == 0 then 0.8 else 0.08
	end,
	bunkhouse = function(v, f)
		return if f.level == 0 then 0.5 else 0.02
	end,
}

function P.init(mem, seed)
	mem.waiting = ""
	mem.careAllEvery = 10
end

function P.decide(v, mem)
	local plan = Bot.plan(v, mem, 12)
	mem.waiting = ""
	Bot.learn(v, mem)
	Bot.claimRewards(plan)
	local b = v.derived.breeding
	local slots = if b and b.unlocked then b.slots or 1 else 1
	Bot.breeding(plan, { dams = slots + 1, strawShare = 0.35, lots = slots + 1, registerSires = true, collection = true })
	Bot.sell(plan, { hold = false, butchery = true, compare = true })
	Bot.buyCalves(plan, { calfMinutes = 8, mode = "collection", femaleFirst = true })
	Bot.feed(plan)
	Bot.care(plan, 1)
	Bot.contracts(plan)
	Bot.retail(plan)
	Bot.cuts(plan)
	Bot.invest(plan, { maxPayback = 20, facilityGain = GAIN })
	Bot.prestige(plan, { minPoints = 10 })
	return plan.cmds
end

return P
