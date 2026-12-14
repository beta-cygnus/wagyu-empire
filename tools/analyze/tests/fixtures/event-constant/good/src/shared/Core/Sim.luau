local Prestige = require("./Systems/Prestige")
local RESET = Prestige.RESET
local Sim = {}
function Sim.dispatch(rt: any)
	for _, ev in rt.queue do
		if ev.name == RESET then
			rt.prestigePending = true
		end
	end
end
return Sim
