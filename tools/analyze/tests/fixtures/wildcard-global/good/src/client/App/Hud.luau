local HudData = require("./HudData")
local Hud = {}
function Hud.init(app: any)
	app.Net.onEvent("*", function(payload: any, name: string)
		if string.sub(name, 1, 7) ~= "Global." then
			return
		end
		local line = HudData.globalLine(string.sub(name, 8), payload)
		if line then
			app.Toasts.show(line, "info")
		end
	end)
end
return Hud
