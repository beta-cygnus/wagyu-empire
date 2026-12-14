--!strict
local Stats = require("../Stats")
local Unlocks = require("../Unlocks")

local Market = { name = "Market" }
local GATE_DEFAULT = "sys.processing"

local HANDLERS = {}
HANDLERS["Herd.CalfBought"] = function() end

Market.commands = {
	SellCow = function(state: any, args: any, ctx: any) -- COMMAND-UNUSED (note)
		local cfg = ctx.config.Feeds
		Unlocks.grant(state, cfg.GATE_FLAG or GATE_DEFAULT, ctx)
		ctx.emit("Market.CowSold", { total = 1 })
		ctx.emit(`Market.{args.kind}Done`, {})
		Stats.inc(state, "cows.sold")
		local x = ctx.config.Feedz -- CONFIG-UNKNOWN
		return true, x
	end,
}

function Market.onEvent(state: any, name: string, payload: any, ctx: any)
	local h = HANDLERS[name]
	if h then
		h()
	end
end

return Market
