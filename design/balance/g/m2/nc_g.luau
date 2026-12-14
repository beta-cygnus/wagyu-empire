--!nonstrict
-- M2 (balance round after tuning G): copy of tools/balance/policies/newcomer.luau, changed so the bot can
-- follow the round-G tutorial. Changes against the original (everything else is identical):
--   1. Lesson steps (QuestDefs tutorial entries with ack = true: tut.inspect_calf, tut.market_prices,
--      tut.grade_check) are acknowledged with Quests.Claim after P.ACK_DELAY seconds of the step being
--      current (a player reading the overlay, then tapping "Got it"). P.ACK_DELAY < 0 = never acknowledge
--      (the step then completes by its 20 s online fallback and is claimed when it shows ready).
--   2. While the tutorial hint is a care step (CowDetail.Care: tut.first_care, tut.care_effect) the bot
--      performs every ready care action (attentiveness 1.0 instead of 0.5): it does what the step asks.
--   4. Achievements shown ready are claimed (the shared Bot.claimRewards never claims them: see below).
--   3. Require paths point back to tools/balance/policies/Bot and src/shared/Core/Rng.
-- Unchanged on purpose: it buys Pens through the hint / Bot.invest only when derived canUpgrade /
-- requirementsMet allow it (the new "cows.finished" gates are respected by the game, not the bot); offline
-- policies are left at the game defaults (offlineSell = true, offlineRestock = true), as a newcomer would.
local Bot = require("../../../../tools/balance/policies/Bot")
local Rng = require("../../../../src/shared/Core/Rng")

local P = {}
P.name = "newcomer_g"
P.schedule = { online = 1200, offline = 28800 }
P.thinkEvery = 3
P.ACK_DELAY = 5

local CARE = { brush = true, massage = true, music = true }

function P.init(mem, seed)
	mem.waiting = ""
	mem.rng = Rng.new(seed * 7919 + 17)
	mem.ackSince = {}
end

function P.onSession(v, mem, starting)
	mem.sessionStart = v.t
end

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
	-- (4) achievements: Bot.claimRewards tests `not e.claimed`, but derived achievements carry claimed as a
	-- NUMBER (tiers claimed; 0 is truthy in Luau), so the shared skill never claims an achievement. A player
	-- taps the ready badge: claim every achievement derived shows as ready (held ones are not ready).
	local ach = v.derived.achievements
	if ach and ach.list then
		for _, id in Bot.sortedKeys(ach.list) do
			if ach.list[id].ready and not plan:full() then
				plan:add("Achievements.Claim", { id = id })
			end
		end
	end
	-- (1) acknowledge a lesson step after reading it
	local q = v.derived.quests
	local tut = q and q.tutorial
	if tut and tut.ack and not tut.ready and (P.ACK_DELAY or 0) >= 0 then
		mem.ackSince = mem.ackSince or {}
		local since = mem.ackSince[tut.questId]
		if since == nil then
			mem.ackSince[tut.questId] = v.t
			since = v.t
		end
		if v.t - since >= P.ACK_DELAY then
			plan:add("Quests.Claim", { questId = tut.questId })
		end
	end
	local hintId = hint(v)
	local useButchery = hintId ~= nil and (string.find(hintId, "Processing", 1, true) ~= nil)
		or (v.derived.processing and v.derived.processing.unlocked and (v.state.runStats["cows.processed"] or 0) > 0)
	Bot.sell(plan, { hold = false, butchery = useButchery })
	Bot.buyCalves(plan, { calfMinutes = 4, mode = "random", rng = mem.rng })
	Bot.feed(plan, v.t - (mem.sessionStart or 0) < 4 or (hintId == "CowDetail.Feed"))
	-- (2) a care step asks for care: do every ready action
	Bot.care(plan, if hintId == "CowDetail.Care" then 1.0 else 0.5, mem.rng, CARE)
	Bot.contracts(plan)
	Bot.retail(plan)
	Bot.cuts(plan)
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
	if #plan.cmds < plan.max then
		Bot.invest(plan, { maxPayback = 0, idleMult = 2 })
	end
	Bot.prestige(plan, { minPoints = 10 })
	return plan.cmds
end

return P
