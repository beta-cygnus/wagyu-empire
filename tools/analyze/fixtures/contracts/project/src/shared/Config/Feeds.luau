--!strict
local Feeds = {}
Feeds.list = {
	{ id = "pasture", unlock = nil },
	{ id = "grain", unlock = { run = { ["cows.sold"] = 2 } } },
	{ id = "premium", unlock = { run = { ["cows.graded.A5"] = 1 }, unlocks = { "sys.processing" } } },
	{ id = "secret", unlock = { life = { ["cows.teleported"] = 1 } } }, -- STAT-UNBUMPED
}
Feeds.GATE_FLAG = nil
return Feeds
