local GameService = {}
local eventsRemote: any = nil
local sim: any = nil
local function enqueue(s: any, name: string, payload: any)
	table.insert(s.queue, { n = name, p = payload })
end
local function sendEvents(s: any)
	local batch = s.queue
	s.queue = {}
	pcall(function()
		eventsRemote:FireClient(s.player, batch)
	end)
end
function GameService.drain(s: any)
	local ok, events = pcall(sim.drainEvents, sim, s.state)
	if not ok then
		return
	end
	for _, e in events do
		enqueue(s, e.name, e.payload)
	end
	sendEvents(s)
end
return GameService
