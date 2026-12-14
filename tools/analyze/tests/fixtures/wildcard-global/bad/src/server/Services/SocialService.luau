local GameService = require("./GameService")
local SocialService = {}
local function shout(kind: string, payload: any)
	GameService.broadcast(kind, payload)
end
function SocialService.onA5(player: any)
	shout("A5Landed", { name = player.Name })
	shout("Milestone", { name = player.Name })
end
return SocialService
