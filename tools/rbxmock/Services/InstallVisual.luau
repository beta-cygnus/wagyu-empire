--!nonstrict
-- M3b installer: installs every interaction / visual service module in dependency order. Idempotent per
-- world (each module guards itself through world.m3b), so it is safe next to Mock.new's automatic
-- Services/ directory loading. Returns world.m3b (module tables by name).
local ORDER = {
	"Parts", "Workspace", "GuiService", "UserInputService", "ContextActionService", "Gui", "TweenService",
	"StarterGui", "CollectionService", "Debris", "SoundService", "ProximityPromptService", "Lighting", "Humanoid",
}

local modules = {
	Parts = require("./Parts"),
	Workspace = require("./Workspace"),
	GuiService = require("./GuiService"),
	UserInputService = require("./UserInputService"),
	ContextActionService = require("./ContextActionService"),
	Gui = require("./Gui"),
	TweenService = require("./TweenService"),
	StarterGui = require("./StarterGui"),
	CollectionService = require("./CollectionService"),
	Debris = require("./Debris"),
	SoundService = require("./SoundService"),
	ProximityPromptService = require("./ProximityPromptService"),
	Lighting = require("./Lighting"),
	Humanoid = require("./Humanoid"),
}

return function(world, Instance, D, Enum)
	for _, name in ipairs(ORDER) do
		modules[name](world, Instance, D, Enum)
	end
	return world.m3b
end
