--!nonstrict
-- Newcomer: 20-minute sessions separated by 8-hour gaps. Follows the tutorial hint (the tracked quest's
-- hint target), claims whatever shows a badge, makes average choices: a random affordable calf, about half
-- of the care actions that are ready (brush / massage / music only until Care All exists), sells as soon as
-- an animal is finished (always at auction until the tutorial points at the butchery), re-feeds only when
-- the session starts, and buys the upgrade the tutorial points at, else the cheapest one once it has twice
-- its price.
local Bot = require("./Bot")
local Rng = require("../../../src/shared/Core/Rng")

local P = {}
P.name = "newcomer"
P.schedule = { online = 1200, offline = 28800 }
P.thinkEvery = 3

local CARE = { brush = true, massage = true, music = true }

function P.init(mem, seed)
	mem.waiting = ""
	mem.rng = Rng.new(seed * 7919 + 17)
end

function P.onSession(v, mem, starting)
	mem.sessionStart = v.t
end

-- What the tutorial / tracked quest is pointing at: "Facilities.butchery", "Staff.Hire", ...
local function hint(v): (string?, string?)
	local q = v.derived.quests
	local tut = q and q.tutorial
	if tut == nil then
		return nil, nil
	end
	local function find(line)
		for _, def in line.quests or {} do
			if def.id == tut.questId then
				return def
			end
		end
		return nil
	end
	local defs = v.config.QuestDefs
	local def = defs.tutorial and find(defs.tutorial)
	if def and def.hint then
		return def.hint.hintId, tut.questId
	end
	return nil, tut.questId
end

function P.decide(v, mem)
	local plan = Bot.plan(v, mem, 8)
	mem.waiting = ""
	Bot.learn(v, mem)
	Bot.claimRewards(plan)
	local hintId = hint(v)
	local useButchery = hintId ~= nil and (string.find(hintId, "Processing", 1, true) ~= nil)
		or (v.derived.processing and v.derived.processing.unlocked and (v.state.runStats["cows.processed"] or 0) > 0)
	Bot.sell(plan, { hold = false, butchery = useButchery })
	Bot.buyCalves(plan, { calfMinutes = 4, mode = "random", rng = mem.rng })
	Bot.feed(plan, v.t - (mem.sessionStart or 0) < 4 or (hintId == "CowDetail.Feed"))
	Bot.care(plan, 0.5, mem.rng, CARE)
	Bot.contracts(plan)
	Bot.retail(plan)
	Bot.cuts(plan)
	-- follow the hint first
	local d = v.derived
	if hintId then
		local screen, element = string.match(hintId, "^([^%.]+)%.(.+)$")
		if screen == "Facilities" and d.facilities and d.facilities.byId and d.facilities.byId[element] then
			local f = d.facilities.byId[element]
			if f.canUpgrade and plan.budget - Bot.reserve(v) >= (f.nextCost or math.huge) then
				plan.budget -= f.nextCost
				plan:add("Facilities.Upgrade", { facilityId = element })
			else
				mem.waiting = "tutorial: saving for " .. element
			end
		elseif screen == "Staff" and d.staff and d.staff.byId then
			local best = nil
			for _, id in Bot.sortedKeys(d.staff.byId) do
				local s = d.staff.byId[id]
				if s.canHire and (best == nil or s.hireCost < best.hireCost) then
					best = s
				end
			end
			if best and plan.budget - Bot.reserve(v) >= best.hireCost then
				plan.budget -= best.hireCost
				plan:add("Staff.Hire", { roleId = best.id })
			end
		elseif screen == "Research" and d.research and d.research.techs then
			local best, bestId = nil, nil
			for _, id in Bot.sortedKeys(d.research.techs) do
				local t = d.research.techs[id]
				if t.status == "available" and (best == nil or t.cost < best.cost) then
					best, bestId = t, id
				end
			end
			if best and plan.budget - Bot.reserve(v) >= best.cost and #(d.research.queue or {}) == 0 then
				plan.budget -= best.cost
				plan:add("Research.Start", { techId = bestId })
			end
		elseif screen == "Breeding" then
			Bot.breeding(plan, { dams = 1, strawShare = 0.3, lots = 1 })
		end
	end
	if d.breeding and d.breeding.unlocked and (v.state.runStats["breeding.started"] or 0) > 0 then
		Bot.breeding(plan, { dams = 1, strawShare = 0.15, lots = 1 })
	end
	-- otherwise: the cheapest upgrade on offer once it can pay twice its price
	if #plan.cmds < plan.max then
		Bot.invest(plan, { maxPayback = 0, idleMult = 2 })
	end
	Bot.prestige(plan, { minPoints = 10 })
	return plan.cmds
end

return P
