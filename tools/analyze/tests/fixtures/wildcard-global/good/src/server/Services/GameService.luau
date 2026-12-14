local GameService = {}
local globalRemote: any = nil
function GameService.broadcast(kind: string, payload: any)
	globalRemote:FireAllClients(kind, payload or {})
end
return GameService
