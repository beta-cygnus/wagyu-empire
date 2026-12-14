local Feeds = require("../../../shared/Config/Feeds")
local Screen = { id = "Feed", order = 1 }
function Screen.init(app: any)
	app.Toasts.show(Feeds.byId.premum.icon .. " " .. Feeds.TEXT["oats"], "info")
end
return Screen
