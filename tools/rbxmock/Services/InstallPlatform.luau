--!nonstrict
-- Installs every M3a platform service module into a world, in dependency order:
--   require("./Services/InstallPlatform")(world, world.lib, world.D, world.Enum)
-- Each module guards itself through world._m3a[<name>], so calling this more than once (or Mock.new's
-- Services/ auto-loader also calling the individual modules) installs everything exactly once.
-- Returns the list of module names installed by this call.
local ORDER = {
	"HttpService", -- Json-backed; TextService / others do not depend on it but tests often do
	"TextService", -- world.text.filter is used by TextChatService
	"DataStoreService",
	"MemoryStoreService",
	"MessagingService",
	"MarketplaceService",
	"PolicyService",
	"BadgeService",
	"TeleportService",
	"LocalizationService",
	"AnalyticsService",
	"SocialService",
	"GroupService",
	"TextChatService",
	"Platform",
}

local MODULES = {
	HttpService = require("./HttpService"),
	TextService = require("./TextService"),
	DataStoreService = require("./DataStoreService"),
	MemoryStoreService = require("./MemoryStoreService"),
	MessagingService = require("./MessagingService"),
	MarketplaceService = require("./MarketplaceService"),
	PolicyService = require("./PolicyService"),
	BadgeService = require("./BadgeService"),
	TeleportService = require("./TeleportService"),
	LocalizationService = require("./LocalizationService"),
	AnalyticsService = require("./AnalyticsService"),
	SocialService = require("./SocialService"),
	GroupService = require("./GroupService"),
	TextChatService = require("./TextChatService"),
	Platform = require("./Platform"),
}

return function(world, Instance, D, Enum)
	world._m3a = world._m3a or {}
	local installed = {}
	for _, name in ipairs(ORDER) do
		if not world._m3a[name] then
			local ok, err = pcall(MODULES[name], world, Instance or world.lib, D or world.D, Enum or world.Enum)
			if ok then
				table.insert(installed, name)
			else
				world._m3a[name] = nil
				if world._error then
					world:_error("rbxmock: platform service " .. name .. " failed to install: " .. tostring(err), "", "mock")
				else
					error(err, 0)
				end
			end
		end
	end
	return installed
end
