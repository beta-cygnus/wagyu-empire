--!strict
local GameService = {}
local handlers = {}

function GameService.registerCommand(name: string, handler: any)
	handlers[name] = handler
end
function GameService.onEvent(handler: any) end
function GameService.notify(player: any, name: string, payload: any) end

function GameService.start()
	GameService.registerCommand("Server.Ping", function()
		return true
	end)
	GameService.onEvent(function(player: any, name: string, payload: any, state: any)
		if name == "Unlocks.Granted" then
			return
		elseif name == "Kernel.PrestigeDone" then -- EVENT-UNEMITTED (no kernel Sim in the fixture)
			return
		end
	end)
	GameService.notify(nil, "Server.SaveStatus", {})
end

-- a kernel-style local emit whose event name is its third parameter
local function emit(self: any, rt: any, name: string, payload: any) end
emit(GameService, {}, "Server.Pushed", {})

return GameService
