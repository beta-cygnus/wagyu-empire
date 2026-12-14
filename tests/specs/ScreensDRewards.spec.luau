--!strict
-- ScreensDRewards (G12b, round E): reward previews must show what the claim pays.
--   G6b (round D) caps every quest / achievement / daily claim at MAX_CLAIM_YEN_MINUTES yenMinutes AFTER
--   quests.rewardMult (and the login week bonus). The Quests, Daily and Achievements screens priced their
--   "about ¥X now" previews with the uncapped Rewards.scaled (Achievements did not apply the multiplier at all),
--   so a boosted player saw more than the claim paid. Each screen now carries the pure block `RewardPreview`
--   (cut out of the source and compiled on its own, as in ScreensDSeams) that must match the server's
--   Quests.scaleReward for every reward in the configs, every multiplier and every cap.

local TestKit = require("../TestKit")
local Quests = require("../../src/shared/Core/Systems/Quests")
local QuestDefs = require("../../src/shared/Config/QuestDefs") :: any
local AchievementDefs = require("../../src/shared/Config/AchievementDefs") :: any
local DailyRewards = require("../../src/shared/Config/DailyRewards") :: any

local okFs, fs = pcall(function(): any
	return (require :: any)("@lune/fs")
end)
local okLuau, luau = pcall(function(): any
	return (require :: any)("@lune/luau")
end)

local DIR = "src/client/UI/Screens/"
local FILES = { "Quests", "Daily", "Achievements" }

local function source(name: string): string
	return fs.readFile(DIR .. name .. ".luau")
end

local function has(text: string, needle: string): boolean
	return string.find(text, needle, 1, true) ~= nil
end

local function pureBlock(file: string, name: string): any
	local text = source(file)
	local startMarker = "-- BEGIN PURE " .. name
	local endMarker = "-- END PURE " .. name
	local s = string.find(text, startMarker, 1, true)
	local e = string.find(text, endMarker, 1, true)
	assert(s and e and e > s, `pure block {name} not found in {file}.luau`)
	local chunk = string.sub(text, s :: number, (e :: number) - 1) .. "\nreturn " .. name .. "\n"
	local fn = luau.load(chunk, { debugName = file .. "." .. name })
	return fn()
end

-- Every table stored under a `reward` key anywhere in a config (byId maps repeat entries: visited set).
local function collectRewards(root: any, out: { any }, seen: { [any]: boolean })
	if type(root) ~= "table" or seen[root] then
		return
	end
	seen[root] = true
	for k, v in root do
		if k == "reward" and type(v) == "table" then
			if not seen[v] then
				table.insert(out, v)
			end
		end
		collectRewards(v, out, seen)
	end
end

local function allRewards(): { any }
	local out: { any } = {}
	local seen: { [any]: boolean } = {}
	collectRewards(QuestDefs, out, seen)
	collectRewards(AchievementDefs, out, seen)
	collectRewards(DailyRewards, out, seen)
	table.insert(out, QuestDefs.DAILY_BONUS)
	-- edge cases: large raw amounts that the cap must clip, plain yen, an empty reward
	table.insert(out, { yenMinutes = 240, rep = 10 })
	table.insert(out, { yen = 1234, yenMinutes = 3.333 })
	table.insert(out, { rep = 5 })
	return out
end

local MULTS = { 1, 1.04, 1.25, 1.5, 2, 3.75, 10 }

return function(T: TestKit.T)
	if not okFs or type(fs) ~= "table" or type(fs.readFile) ~= "function" or not okLuau or type(luau) ~= "table" then
		T.describe("Screens D reward previews (round E)", function()
			T.it("is skipped where no file system or Luau loader is available", function()
				T.expect(true).toBe(true)
			end)
		end)
		return
	end

	local rewards = allRewards()
	local cap = QuestDefs.MAX_CLAIM_YEN_MINUTES

	T.describe("Reward previews match what a claim pays (G6b round D cap)", function()
		T.it("finds rewards in the configs and a finite per-claim cap", function()
			T.expect(#rewards > 10).toBe(true)
			T.expect(type(cap)).toBe("number")
			T.expect(AchievementDefs.MAX_CLAIM_YEN_MINUTES).toBe(cap)
			T.expect(DailyRewards.MAX_CLAIM_YEN_MINUTES).toBe(cap)
		end)

		for _, file in FILES do
			T.it(`{file}: RewardPreview.scale equals Quests.scaleReward for every reward and multiplier`, function()
				local P = pureBlock(file, "RewardPreview")
				T.expect(P.cap(QuestDefs)).toBe(cap)
				T.expect(P.cap({})).toBeNil()
				T.expect(P.cap({ MAX_CLAIM_YEN_MINUTES = 0 / 0 })).toBeNil()
				for _, reward in rewards do
					for _, m in MULTS do
						local mine = P.scale(reward, m, cap)
						local server = Quests.scaleReward(reward, m, cap)
						T.expect(mine).toEqual(server)
						if mine.yenMinutes ~= nil then
							T.expect(mine.yenMinutes <= cap).toBe(true)
						end
					end
					-- uncapped config: no clamp
					T.expect(P.scale(reward, 2, nil)).toEqual(Quests.scaleReward(reward, 2, nil))
				end
			end)

			T.it(`{file}: RewardPreview.scale never mutates the config reward`, function()
				local P = pureBlock(file, "RewardPreview")
				local reward = { yenMinutes = 100, yen = 50, rep = 3 }
				local out = P.scale(reward, 2, cap)
				T.expect(reward.yenMinutes).toBe(100)
				T.expect(reward.yen).toBe(50)
				T.expect(out.yenMinutes).toBe(cap)
				T.expect(out.yen).toBe(100)
				T.expect(out.rep).toBe(3)
			end)
		end

		T.it("the login calendar applies the cap after the week bonus and again after rewardMult", function()
			local P = pureBlock("Daily", "RewardPreview")
			local day7 = DailyRewards.list[#DailyRewards.list].reward
			local weekMult = 1 + DailyRewards.WEEK_BONUS_MAX_WEEKS * DailyRewards.WEEK_BONUS
			local preview = Quests.scaleReward(day7, weekMult, cap) -- Daily.preview
			local paid = Quests.scaleReward(preview, 1.3, cap) -- Daily.claim
			T.expect(P.scale(P.scale(day7, weekMult, cap), 1.3, cap)).toEqual(paid)
		end)

		T.it("each screen prices its previews through RewardPreview with its own config's cap", function()
			local q = source("Quests")
			T.expect(has(q, "RewardPreview.scale(reward, mult, RewardPreview.cap(config.QuestDefs))")).toBe(true)
			T.expect(has(q, "pcall(Rewards.scaled")).toBe(false)
			local d = source("Daily")
			T.expect(has(d, "local claimCap = RewardPreview.cap(defs)")).toBe(true)
			T.expect(has(d, "return RewardPreview.scale(reward, mult, claimCap)")).toBe(true)
			T.expect(has(d, "scaled(scaled(day.reward, weekMult), mult)")).toBe(true)
			T.expect(has(d, "pcall(Rewards.scaled")).toBe(false)
			local a = source("Achievements")
			T.expect(has(a, "local claimCap = RewardPreview.cap(defs)")).toBe(true)
			T.expect(has(a, "RewardPreview.scale(reward, mult, claimCap)")).toBe(true)
			T.expect(has(a, "rewardText(state, rewardDef.reward)")).toBe(true)
		end)
	end)
end
