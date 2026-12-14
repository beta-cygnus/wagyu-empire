--!strict
local BoostDefs = {}
BoostDefs.list = {
	{ id = "growth", mods = { { key = "cattle.growthRate", kind = "pct", value = 0.5 } } },
	{ id = "ghost", mods = { { key = "cattle.ghostRate", kind = "pct", value = 1 } } }, -- MOD-UNREAD
}
return BoostDefs
