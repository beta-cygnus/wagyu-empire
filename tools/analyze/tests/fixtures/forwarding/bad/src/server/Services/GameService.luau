local GameService = {}
local sim: any = nil
local function remember(s: any, name: string, payload: any)
	table.insert(s.log, { n = name, p = payload })
end
function GameService.drain(s: any)
	local ok, events = pcall(sim.drainEvents, sim, s.state)
	if not ok then
		return
	end
	for _, e in events do
		remember(s, e.name, e.payload)
	end
end
return GameService
