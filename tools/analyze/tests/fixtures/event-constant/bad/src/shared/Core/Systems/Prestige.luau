local Prestige = { name = "Prestige" }
Prestige.RESET = "Kernel.PrestigeReset"
function Prestige.step(state: any, dt: number, ctx: any)
	ctx.emit(Prestige.RESET, {})
end
return Prestige
