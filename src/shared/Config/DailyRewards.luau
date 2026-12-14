--!strict
-- DailyRewards (G6b): the 7-day login calendar and the session playtime gifts.
--
-- Login streak: one claim per UTC day (Util.dayIndex). Claiming continues the streak when the previous claim
-- was at most 1 + GRACE_DAYS days ago (so one missed day never breaks it); otherwise the streak restarts at 1.
-- Calendar day = ((streak - 1) % 7) + 1. Completed weeks raise every yen part by WEEK_BONUS per week
-- (capped at WEEK_BONUS_MAX_WEEKS weeks), on top of "quests.rewardMult".
-- Playtime gifts: online seconds of the current session (a gap of SESSION_GAP_SECONDS without online steps
-- starts a new session); each gift is claimable once per session.

local QuestDefs = require("./QuestDefs")

export type Reward = QuestDefs.Reward
export type LoginDay = { id: string, day: number, name: string, icon: string, reward: Reward }
export type PlaytimeGift = { id: string, seconds: number, name: string, icon: string, reward: Reward }

local DailyRewards = {}

DailyRewards.GRACE_DAYS = 1
DailyRewards.WEEK_BONUS = 0.25
DailyRewards.WEEK_BONUS_MAX_WEEKS = 4
DailyRewards.STREAK_CAP = 9999
DailyRewards.SESSION_GAP_SECONDS = 1800
DailyRewards.PLAYTIME_CAP_SECONDS = 86400
-- Per-claim yenMinutes cap after the week bonus and quests.rewardMult (round D, BH: rewards are a top-up).
DailyRewards.MAX_CLAIM_YEN_MINUTES = QuestDefs.MAX_CLAIM_YEN_MINUTES

DailyRewards.list = {
	{ id = "day1", day = 1, name = "Day 1", icon = "🍙", reward = { yenMinutes = 3, rep = 5 } },
	{ id = "day2", day = 2, name = "Day 2", icon = "🍵", reward = { yenMinutes = 5, rep = 5 } },
	{ id = "day3", day = 3, name = "Day 3", icon = "🌱", reward = { yenMinutes = 6, rep = 8, boost = { id = "growth", seconds = 600 } } },
	{ id = "day4", day = 4, name = "Day 4", icon = "🎐", reward = { yenMinutes = 8, rep = 15 } },
	{ id = "day5", day = 5, name = "Day 5", icon = "⛄", reward = { yenMinutes = 10, rep = 15, boost = { id = "marbling", seconds = 900 } } },
	{ id = "day6", day = 6, name = "Day 6", icon = "🏮", reward = { yenMinutes = 12, rep = 30 } },
	{ id = "day7", day = 7, name = "Day 7", icon = "🎁", reward = { yenMinutes = 14, rep = 60, boost = { id = "sell", seconds = 1800 } } },
} :: { LoginDay }

DailyRewards.byId = {} :: { [string]: LoginDay }
for _, d in DailyRewards.list do
	DailyRewards.byId[d.id] = d
end

local playtimeList: { PlaytimeGift } = {
	{ id = "play5", seconds = 300, name = "5 minutes", icon = "☕", reward = { yenMinutes = 2 } },
	{ id = "play15", seconds = 900, name = "15 minutes", icon = "🍡", reward = { yenMinutes = 3, rep = 5 } },
	{ id = "play30", seconds = 1800, name = "30 minutes", icon = "🍱", reward = { yenMinutes = 5, boost = { id = "growth", seconds = 600 } } },
	{ id = "play60", seconds = 3600, name = "60 minutes", icon = "🎋", reward = { yenMinutes = 8, rep = 20 } },
}

DailyRewards.playtime = {
	list = playtimeList,
	byId = {} :: { [string]: PlaytimeGift },
}
for _, g in playtimeList do
	DailyRewards.playtime.byId[g.id] = g
end

return DailyRewards
