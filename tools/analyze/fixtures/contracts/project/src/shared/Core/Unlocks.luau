--!strict
local Unlocks = {}
function Unlocks.has(state: any, flag: string): boolean
	return state.unlocks[flag] == true
end
function Unlocks.grant(state: any, flag: string, ctx: any): boolean
	if Unlocks.has(state, flag) then
		return false
	end
	state.unlocks[flag] = true
	ctx.emit("Unlocks.Granted", { flag = flag })
	return true
end
return Unlocks
