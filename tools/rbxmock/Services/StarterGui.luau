--!nonstrict
-- M3b StarterGui: SetCore / GetCore / SetCoreGuiEnabled / GetCoreGuiEnabled, client-only like Roblox,
-- per realm, every call recorded in world.coreGui.calls = { { method, name, value, realm, at } }.
-- Unknown SetCore / GetCore names error like Roblox ("... has not been registered by the CoreScripts").
return function(world, Instance, D, Enum)
	local m3b = world.m3b or {}
	world.m3b = m3b
	if m3b.StarterGui then
		return m3b.StarterGui
	end
	local Parts = require("./Parts")(world, Instance, D, Enum)
	local U = Parts.util
	local lib = Instance
	local M = { calls = {}, values = {}, enabled = {} }
	m3b.StarterGui = M
	local sched = world.scheduler

	local SETTABLE = {}
	for _, n in ipairs({
		"SendNotification", "ChatMakeSystemMessage", "ResetButtonCallback", "TopbarEnabled", "PointsNotificationsActive",
		"BadgesNotificationsActive", "ChatActive", "ChatWindowPosition", "ChatWindowSize", "ChatBarDisabled",
		"AvatarContextMenuEnabled", "AvatarContextMenuTarget", "AddAvatarContextMenuOption", "RemoveAvatarContextMenuOption",
		"SetAvatarContextMenuTheme", "CoreGuiChatConnections", "DevConsoleVisible", "PromptSendFriendRequest",
		"PromptUnfriend", "PromptBlockPlayer", "PromptUnblockPlayer", "VRRotationIntensity", "VREnableControllerModels",
		"VRLaserPointerMode", "EmotesMenuOpen", "HeadsetDisconnectedDialogEnabled", "PlayerListEnabled",
	}) do
		SETTABLE[n] = true
	end
	local GET_DEFAULTS = {
		PointsNotificationsActive = true, BadgesNotificationsActive = true, ChatActive = true, ChatBarDisabled = false,
		DevConsoleVisible = false, AvatarContextMenuEnabled = false, TopbarEnabled = true, EmotesMenuOpen = false,
		VRRotationIntensity = "Smooth", HeadsetDisconnectedDialogEnabled = true,
	}
	local EVENTS = {
		PlayerBlockedEvent = true, PlayerUnblockedEvent = true, PlayerMutedEvent = true, PlayerUnmutedEvent = true,
		PlayerFriendedEvent = true, PlayerUnfriendedEvent = true,
	}

	local function isClient(realm)
		return type(realm) == "string" and string.sub(realm, 1, 7) == "client:"
	end
	local function record(method, name, value, realm)
		table.insert(M.calls, { method = method, name = name, value = value, realm = realm, at = sched:elapsed() })
	end
	local function valuesFor(realm)
		local v = M.values[realm]
		if v == nil then
			v = {}
			M.values[realm] = v
		end
		return v
	end

	-- Calls of one SetCore name (default "SendNotification") made in `realm` (optional).
	function M.calledWith(name, realm)
		local out = {}
		for _, c in ipairs(M.calls) do
			if c.method == "SetCore" and c.name == (name or "SendNotification") and (realm == nil or c.realm == realm) then
				table.insert(out, c.value)
			end
		end
		return out
	end

	function M.isCoreGuiEnabled(realm, typeName)
		local e = M.enabled[realm]
		if e == nil then
			return true
		end
		local v = e[typeName]
		if v == nil then
			v = e.All
		end
		return v ~= false
	end

	lib.registerMethods("StarterGui", {
		SetCore = function(_self, name, value)
			local realm = sched:currentRealm()
			if type(name) ~= "string" then
				error("invalid argument #1 to 'SetCore' (string expected)", 2)
			end
			if not isClient(realm) then
				error("SetCore can only be called from the client", 2)
			end
			record("SetCore", name, value, realm)
			if not SETTABLE[name] then
				error("SetCore: " .. name .. " has not been registered by the CoreScripts", 2)
			end
			if name == "SendNotification" or name == "ChatMakeSystemMessage" then
				if type(value) ~= "table" then
					error("SetCore: " .. name .. " expects a table", 2)
				end
				if name == "SendNotification" and (value.Title == nil or value.Text == nil) then
					error("SetCore: SendNotification requires Title and Text", 2)
				end
			end
			valuesFor(realm)[name] = value
		end,
		GetCore = function(_self, name)
			local realm = sched:currentRealm()
			if type(name) ~= "string" then
				error("invalid argument #1 to 'GetCore' (string expected)", 2)
			end
			if not isClient(realm) then
				error("GetCore can only be called from the client", 2)
			end
			record("GetCore", name, nil, realm)
			local vals = valuesFor(realm)
			if EVENTS[name] then
				if vals[name] == nil then
					vals[name] = lib.create("BindableEvent")
				end
				return vals[name]
			end
			if name == "GetBlockedUserIds" then
				return {}
			end
			if vals[name] ~= nil then
				return vals[name]
			end
			if GET_DEFAULTS[name] ~= nil then
				return GET_DEFAULTS[name]
			end
			if SETTABLE[name] then
				return nil
			end
			error("GetCore: " .. name .. " has not been registered by the CoreScripts", 2)
		end,
		SetCoreGuiEnabled = function(_self, coreGuiType, enabled)
			local realm = sched:currentRealm()
			if D.typeof(coreGuiType) ~= "EnumItem" then
				if type(coreGuiType) == "string" then
					coreGuiType = Enum.CoreGuiType[coreGuiType]
				else
					error("invalid argument #1 to 'SetCoreGuiEnabled' (EnumItem expected)", 2)
				end
			end
			record("SetCoreGuiEnabled", coreGuiType.Name, enabled == true, realm)
			local e = M.enabled[realm]
			if e == nil then
				e = {}
				M.enabled[realm] = e
			end
			if coreGuiType.Name == "All" then
				for k in pairs(e) do
					e[k] = nil
				end
			end
			e[coreGuiType.Name] = enabled == true
		end,
		GetCoreGuiEnabled = function(_self, coreGuiType)
			local realm = sched:currentRealm()
			local n = D.typeof(coreGuiType) == "EnumItem" and coreGuiType.Name or tostring(coreGuiType)
			return M.isCoreGuiEnabled(realm, n)
		end,
		RegisterSetCore = function()
			error("The current identity cannot RegisterSetCore (lacking permission)", 2)
		end,
		RegisterGetCore = function()
			error("The current identity cannot RegisterGetCore (lacking permission)", 2)
		end,
	})
	U.defineProps("StarterGui", {
		ShowDevelopmentGui = { "boolean", true },
		ResetPlayerGuiOnSpawn = { "boolean", true },
		ScreenOrientation = { "Enum.ScreenOrientation", Enum.ScreenOrientation.LandscapeSensor },
		RtlTextSupport = { "Enum.RtlTextSupport" }, -- no default: enum absent from the class database
	})

	world.coreGui = M
	U.retrofit()
	return M
end
