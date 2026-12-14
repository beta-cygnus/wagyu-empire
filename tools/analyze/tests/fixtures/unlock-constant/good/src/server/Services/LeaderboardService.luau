local Products = require("../../shared/Config/Products")
local LeaderboardService = {}
function LeaderboardService.isFounder(state: any): boolean
	local unlocks = state.unlocks
	return type(unlocks) == "table" and unlocks[Products.FOUNDER_UNLOCK] == true
end
return LeaderboardService
