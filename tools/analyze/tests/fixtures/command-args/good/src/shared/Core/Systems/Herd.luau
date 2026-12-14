local Herd = { name = "Herd" }
local commands = {}
function commands.BuyCalf(state: any, args: any, ctx: any): (boolean, any)
	if type(args) ~= "table" or type(args.offerId) ~= "string" then
		return false, "BadArgs"
	end
	ctx.emit("Herd.CalfBought", { cowId = args.offerId })
	return true, nil
end

local function argId(args: any, key: string): string?
	local v = args[key]
	return if type(v) == "string" then v else nil
end
function commands.Release(state: any, args: any, ctx: any): (boolean, any)
	local id = argId(args, "cowId")
	if id == nil then
		return false, "BadArgs"
	end
	return true, nil
end
Herd.commands = commands
return Herd
