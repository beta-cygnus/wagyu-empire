--!nonstrict
-- M3 copy of design/balance/scripts/ba_idler.luau (the corrected idler: 2 min online every 2 h).
-- Changes (and only these): require paths for this folder, and BotX.ackLessons after claimRewards so the
-- round G lesson steps are acknowledged like a player tapping "Got it". Everything else is identical,
-- including butchery = true without the auction comparison (the first analyst's choice).
-- Offline policies stay at the defaults (offlineSell = true, offlineRestock = true).
local Bot = require("../../../../tools/balance/policies/Bot")
local Mods = require("../../../../src/shared/Core/Mods")
local X = require("./BotX")

local P = {}
P.name = "m3_idler"
P.schedule = { online = 120, offline = 7200 }
P.thinkEvery = 5

local FAC = {
	ranch_house = 0.25,
	barn = function(v, f)
		return if f.level == 0 then 0.3 else 0.05
	end,
}
local STAFF = { ranch_hand = 0.3, groomer = 0.3, sales_agent = 0.3, butcher = 0.2, delivery_driver = 0.15, vet = 0.05, ranch_manager = 0.05 }

local function awayReserve(v): number
	local st = v.state
	local cap = Mods.get(st, "offline.capSeconds", 7200)
	local minutes = math.min(7200, cap) / 60
	local feed = v.derived.herd and v.derived.herd.feedCostPerMin or 0
	local wages = v.derived.staff and v.derived.staff.wagePerMin or 0
	return feed * 10 + wages * minutes
end

function P.init(mem, seed)
	mem.waiting = ""
end

function P.onSession(v, mem, starting)
	mem.sessionStart = v.t
end

function P.decide(v, mem)
	mem.obs = mem.obs or {}
	local org = Bot.organic(v.state)
	table.insert(mem.obs, { t = v.t, org = org })
	while #mem.obs > 2 and v.t - mem.obs[2].t > 14400 do
		table.remove(mem.obs, 1)
	end
	local o1 = mem.obs[1]
	if o1 and v.t - o1.t >= 600 and org >= o1.org then
		v.incomeOverride = (org - o1.org) / ((v.t - o1.t) / 60)
	else
		v.incomeOverride = 100
	end
	local plan = Bot.plan(v, mem, 12)
	mem.waiting = ""
	Bot.learn(v, mem)
	Bot.claimRewards(plan)
	X.ackLessons(plan)
	Bot.sell(plan, { hold = false, butchery = true, all = true })
	local away = awayReserve(v)
	Bot.buyCalves(plan, { calfMinutes = 20, mode = "best", extraReserve = away })
	Bot.feed(plan, v.t - (mem.sessionStart or 0) < 6)
	Bot.care(plan, 1)
	Bot.contracts(plan)
	Bot.retail(plan)
	Bot.cuts(plan)
	Bot.breeding(plan, { dams = 1, strawShare = 0.1, lots = 1 })
	Bot.invest(plan, { maxPayback = 120, facilityGain = FAC, staffGain = STAFF, idleMult = 3, extraReserve = away })
	Bot.prestige(plan, { minPoints = 10 })
	return plan.cmds
end

return P
