local Herd = { name = "Herd" }
local commands = {}
function commands.BuyCalf(state: any, args: any, ctx: any): (boolean, any)
	if type(args) ~= "table" or type(args.offerId) ~= "string" then
		return false, "BadArgs"
	end
	ctx.emit("Herd.CalfBought", { cowId = args.offerId, name = "Bess" })
	return true, nil
end

Herd.commands = commands
return Herd
