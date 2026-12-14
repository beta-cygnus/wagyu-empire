--!strict
local Mods = require("../Mods")
local Balance = require("../../Config/Balance")
local Boosts = {}
function Boosts.apply(state: any, ctx: any)
	local m = Mods.new()
	state.yen = Mods.total({ Balance.START, ctx.now })
	return m
end
return table.freeze(Boosts)
