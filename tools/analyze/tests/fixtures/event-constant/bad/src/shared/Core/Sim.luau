local Sim = {}
function Sim.dispatch(rt: any)
	for _, ev in rt.queue do
		rt.count = (rt.count or 0) + 1
	end
end
return Sim
