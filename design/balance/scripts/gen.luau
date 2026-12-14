--!nonstrict
-- BA override generator.
-- node tools/luau-node/run.mjs --co design/balance/scripts/gen.luau <out.json> <lineScale> <dailyScale> <achievementScale> <collectionScale> [extra.json ...]
-- Scales every quest (tutorial + side lines), daily-quest, daily-bonus and achievement yenMinutes by questScale,
-- every collection milestone yenMinutes by collectionScale (rounded to 0.5 min, min 0.5), then merges extra override files.
local process = require("@lune/process")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local QuestDefs = require("../../../src/shared/Config/QuestDefs")
local BreedingTuning = require("../../../src/shared/Config/BreedingTuning")
local AchievementDefs = require("../../../src/shared/Config/AchievementDefs")

local out = process.args[1]
local qs = tonumber(process.args[2] or "1") or 1
local ds = tonumber(process.args[3] or "1") or 1
local as = tonumber(process.args[4] or "1") or 1
local cs = tonumber(process.args[5] or "1") or 1
local o = {}
local function sc(v, s)
	if s == 1 then return v end
	return math.max(0.01, math.floor(v * s * 100 + 0.5) / 100)
end
local total0, total1 = 0, 0
if qs ~= 1 then
	for i, l in QuestDefs.list do
		for j, q in l.quests do
			local m = q.reward.yenMinutes
			if m then
				o[string.format("QuestDefs.list.%d.quests.%d.reward.yenMinutes", i, j)] = sc(m, qs)
				total0 += m
				total1 += sc(m, qs)
			end
		end
	end
end
if ds ~= 1 then
	for i, d in QuestDefs.daily.list do
		o[string.format("QuestDefs.daily.list.%d.minutes", i)] = sc(d.minutes, ds)
	end
	o["QuestDefs.DAILY_BONUS.yenMinutes"] = sc(QuestDefs.DAILY_BONUS.yenMinutes, ds)
end
if as ~= 1 then
	for i, a in AchievementDefs.list do
		for j, t in a.tiers do
			if t.reward and t.reward.yenMinutes then
				o[string.format("AchievementDefs.list.%d.tiers.%d.reward.yenMinutes", i, j)] = sc(t.reward.yenMinutes, as)
			end
		end
	end
end
if cs ~= 1 then
	for i, m in BreedingTuning.list do
		if m.reward and m.reward.yenMinutes then
			o[string.format("BreedingTuning.list.%d.reward.yenMinutes", i)] = sc(m.reward.yenMinutes, cs)
		end
	end
end
for k = 6, #process.args do
	local extra = serde.decode("json", fs.readFile(process.args[k]))
	for key, v in extra do
		o[key] = v
	end
end
fs.writeFile(out, serde.encode("json", o, true))
local n = 0
for _ in o do n += 1 end
print(string.format("wrote %s: %d overrides; quest yenMinutes total %g -> %g", out, n, total0, total1))

