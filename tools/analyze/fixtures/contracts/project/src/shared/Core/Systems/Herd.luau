--!strict
local Mods = require("../Mods")
local Stats = require("../Stats")
local Unlocks = require("../Unlocks")

local Herd = {}
Herd.name = "Herd"

local commands = {}
local function emit(ctx: any, name: string, payload: any)
	ctx.emit(name, payload)
end

function commands.BuyCalf(state: any, args: any, ctx: any)
	Stats.inc(state, "cows.bought", 1)
	emit(ctx, "Herd.CalfBought", {})
	return true
end

commands.Feed = function(state: any, args: any, ctx: any)
	local cap = Mods.get(state, "herd.capacity", 2)
	local g = Mods.get(state, "cattle.growthRate", 1)
	local t = Mods.get(state, "feed.costMultt", 1) -- MOD-UNCONTRIBUTED (typo)
	return true, cap + g + t
end

Herd.commands = commands
Herd.serverCommands = {
	Grant = function(state: any, args: any, ctx: any)
		return true
	end,
}

function Herd.contribute(state: any, add: any, ctx: any)
	add("herd.capacity", "flat", 2)
	add("feed.costMult", "mult", 0.9) -- MOD-UNREAD (the reader has a typo)
end

function Herd.step(state: any, dt: number, ctx: any)
	for id, cow in state.herd.cows do
		Stats.inc(state, "cows.graded." .. cow.label, 1)
		Stats.max(state, `facility.{cow.x}`, 1)
		Unlocks.grant(state, "breed." .. cow.breedId, ctx)
	end
	if Unlocks.has(state, "sys.processing") then
		return
	end
	if Unlocks.has(state, "breed.angus") then
		return
	end
	if Unlocks.has(state, "sys.unknownGate") then -- UNLOCK-UNGRANTED
		return
	end
end

function Herd.onEvent(state: any, name: string, payload: any, ctx: any)
	if name == "Market.CowSold" then
		Stats.inc(state, "cows.sold", 1)
	elseif name == "Herd.CowVanished" then -- EVENT-UNEMITTED
		return
	end
	if string.sub(name, 1, 7) == "Boosts." then -- EVENT-UNEMITTED (prefix)
		return
	end
end

return Herd
