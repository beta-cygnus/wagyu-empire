--!nonstrict
-- Idler: checks in for 2 minutes every 2 hours (offline catch-up dominates). On each visit it collects
-- rewards, sells what is finished, restocks with the best calves it can afford, re-feeds, cares once,
-- and invests with a long payback horizon, favouring automation staff and the Ranch House (offline cap).
local Bot = require("./Bot")
local Mods = require("../../../src/shared/Core/Mods")
local P_GAP = 7200

-- Yen the ranch will burn while away: feed of the current herd (x1.5 as animals grow) plus wages, over the
-- simulated offline minutes (cap x efficiency read from the replicated modifiers).
local function awayReserve(v): number
	local st = v.state
	local cap = Mods.get(st, "offline.capSeconds", 7200)
	local eff = math.clamp(Mods.get(st, "offline.efficiency", 0.5), 0, 1)
	local minutes = math.min(P_GAP, cap) * eff / 60
	local feed = v.derived.herd and v.derived.herd.feedCostPerMin or 0
	local wages = v.derived.staff and v.derived.staff.wagePerMin or 0
	return (feed * 1.5 + wages) * minutes
end

local P = {}
P.name = "idler"
P.schedule = { online = 120, offline = 7200 }
P.thinkEvery = 5

local FAC = {
	ranch_house = 0.25,
	barn = function(v, f)
		return if f.level == 0 then 0.3 else 0.05
	end,
}
local STAFF = { ranch_hand = 0.3, groomer = 0.3, sales_agent = 0.3, butcher = 0.2, delivery_driver = 0.15, vet = 0.05, ranch_manager = 0.05 }

function P.init(mem, seed)
	mem.waiting = ""
end

function P.onSession(v, mem, starting)
	mem.sessionStart = v.t
end

function P.decide(v, mem)
	-- the income EMA spikes after each sale and decays to 0 while away, so the idler judges by its own
	-- observation: organic yen earned per elapsed minute over the last ~4 hours (offline included)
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
	Bot.sell(plan, { hold = false, butchery = true, all = true })
	local away = awayReserve(v)
	Bot.buyCalves(plan, { calfMinutes = 20, mode = "best", extraReserve = away })
	if v.sessionLeft <= P.thinkEvery then
		-- leaving: park everyone on free pasture so held animals do not eat the wallet while away
		if v.state.herd and next(v.state.herd.cows) ~= nil then
			plan:add("Herd.SetFeed", { feedId = "pasture", all = true })
		end
		mem.stage = {}
	else
		Bot.feed(plan, v.t - (mem.sessionStart or 0) < 6)
	end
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
