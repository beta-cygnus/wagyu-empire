--!nonstrict
-- Class database part (M2): Instance root, DataModel, containers, scripts, value objects, remotes and
-- bindables, tweens, players and input, and the non-visual services. Called by Classes.build.
return function(C, D, Enum)
	local class, En, V2, V3, CF = C.class, C.En, C.V2, C.V3, C.CF
	local ABSTRACT = { abstract = true }
	local SERVICE = { service = true }
	local NOTCREATABLE = { notCreatable = true }

	---------------------------------------------------------------- root
	class("Instance", nil, ABSTRACT, {
		Archivable = { "boolean", true },
		ClassName = { "string", nil, true },
		Name = { "string" },
		Parent = { "Instance" },
	}, {
		"AddTag", "ClearAllChildren", "Clone", "Destroy", "FindFirstAncestor", "FindFirstAncestorOfClass",
		"FindFirstAncestorWhichIsA", "FindFirstChild", "FindFirstChildOfClass", "FindFirstChildWhichIsA",
		"FindFirstDescendant", "GetActor", "GetAttribute", "GetAttributeChangedSignal", "GetAttributes",
		"GetChildren", "GetDebugId", "GetDescendants", "GetFullName", "GetPropertyChangedSignal", "GetTags",
		"HasTag", "IsA", "IsAncestorOf", "IsDescendantOf", "IsPropertyModified", "RemoveTag",
		"ResetPropertyToDefault", "SetAttribute", "WaitForChild",
	}, {
		"AncestryChanged", "AttributeChanged", "Changed", "ChildAdded", "ChildRemoved", "DescendantAdded",
		"DescendantRemoving", "Destroying",
	})

	class("ServiceProvider", "Instance", ABSTRACT, {}, { "FindService", "GetService" }, { "ServiceAdded", "ServiceRemoving" })
	class("DataModel", "ServiceProvider", NOTCREATABLE, {
		CreatorId = { "number", nil, true },
		CreatorType = En("CreatorType", nil, true),
		GameId = { "number", nil, true },
		JobId = { "string", nil, true },
		PlaceId = { "number", nil, true },
		PlaceVersion = { "number", nil, true },
		PrivateServerId = { "string", nil, true },
		PrivateServerOwnerId = { "number", nil, true },
		Workspace = { "Instance:Workspace", nil, true },
	}, { "BindToClose", "GetJobsInfo", "GetObjects", "IsLoaded" }, { "Close", "Loaded" })

	---------------------------------------------------------------- containers
	class("Folder", "Instance", nil, {}, {}, {})
	class("Configuration", "Instance", nil, {}, {}, {})

	---------------------------------------------------------------- scripts
	class("LuaSourceContainer", "Instance", ABSTRACT, {}, {}, {})
	class("BaseScript", "LuaSourceContainer", ABSTRACT, {
		Disabled = { "boolean", false },
		Enabled = { "boolean", true },
		RunContext = En("RunContext", "Legacy"),
	}, {}, {})
	class("Script", "BaseScript", nil, { Source = { "string", "" } }, {}, {})
	class("LocalScript", "Script", nil, {}, {}, {})
	class("ModuleScript", "LuaSourceContainer", nil, { Source = { "string", "" } }, {}, {})

	---------------------------------------------------------------- value objects
	class("ValueBase", "Instance", ABSTRACT, {}, {}, {})
	class("IntValue", "ValueBase", nil, { Value = { "number", 0 } }, {}, {})
	class("NumberValue", "ValueBase", nil, { Value = { "number", 0 } }, {}, {})
	class("StringValue", "ValueBase", nil, { Value = { "string", "" } }, {}, {})
	class("BoolValue", "ValueBase", nil, { Value = { "boolean", false } }, {}, {})
	class("ObjectValue", "ValueBase", nil, { Value = { "Instance" } }, {}, {})
	class("Vector3Value", "ValueBase", nil, { Value = { "Vector3", V3(0, 0, 0) } }, {}, {})
	class("CFrameValue", "ValueBase", nil, { Value = { "CFrame", CF() } }, {}, {})
	class("Color3Value", "ValueBase", nil, { Value = { "Color3", D.Color3.new(0, 0, 0) } }, {}, {})
	class("BrickColorValue", "ValueBase", nil, { Value = { "BrickColor" } }, {}, {})
	class("RayValue", "ValueBase", nil, { Value = { "Ray" } }, {}, {})

	---------------------------------------------------------------- remotes / bindables
	class("BaseRemoteEvent", "Instance", ABSTRACT, {}, { "FireAllClients", "FireClient", "FireServer" }, { "OnClientEvent", "OnServerEvent" })
	class("RemoteEvent", "BaseRemoteEvent", nil, {}, {}, {})
	class("UnreliableRemoteEvent", "BaseRemoteEvent", nil, {}, {}, {})
	class("RemoteFunction", "Instance", nil, {
		OnClientInvoke = { "function" },
		OnServerInvoke = { "function" },
	}, { "InvokeClient", "InvokeServer" }, {})
	class("BindableEvent", "Instance", nil, {}, { "Fire" }, { "Event" })
	class("BindableFunction", "Instance", nil, { OnInvoke = { "function" } }, { "Invoke" }, {})

	---------------------------------------------------------------- tweens
	class("TweenBase", "Instance", ABSTRACT, {
		PlaybackState = En("PlaybackState", nil, true),
	}, { "Cancel", "Pause", "Play" }, { "Completed" })
	class("Tween", "TweenBase", NOTCREATABLE, {
		Instance = { "Instance", nil, true },
		TweenInfo = { "TweenInfo", nil, true },
	}, {}, {})
	class("TweenService", "Instance", SERVICE, {}, { "Create", "GetValue", "SmoothDamp" }, {})

	---------------------------------------------------------------- players
	class("Players", "Instance", SERVICE, {
		BubbleChat = { "boolean", nil, true },
		CharacterAutoLoads = { "boolean", true },
		ClassicChat = { "boolean", nil, true },
		LocalPlayer = { "Instance:Player", nil, true },
		MaxPlayers = { "number", nil, true },
		PreferredPlayers = { "number", nil, true },
		RespawnTime = { "number", 5 },
	}, {
		"BanAsync", "CreateHumanoidModelFromDescription", "CreateHumanoidModelFromUserId", "GetBanHistoryAsync",
		"GetCharacterAppearanceInfoAsync", "GetFriendsAsync", "GetHumanoidDescriptionFromOutfitId",
		"GetHumanoidDescriptionFromUserId", "GetNameFromUserIdAsync", "GetPlayerByUserId",
		"GetPlayerFromCharacter", "GetPlayers", "GetUserIdFromNameAsync", "GetUserThumbnailAsync", "UnbanAsync",
	}, { "PlayerAdded", "PlayerMembershipChanged", "PlayerRemoving", "UserSubscriptionStatusChanged" })

	class("Player", "Instance", NOTCREATABLE, {
		AccountAge = { "number", nil, true },
		AutoJumpEnabled = { "boolean", true },
		CameraMaxZoomDistance = { "number", 400 },
		CameraMinZoomDistance = { "number", 0.5 },
		CameraMode = En("CameraMode", "Classic"),
		CanLoadCharacterAppearance = { "boolean", true },
		Character = { "Instance:Model" },
		CharacterAppearanceId = { "number", 0 },
		DisplayName = { "string" },
		FollowUserId = { "number", 0, true },
		GameplayPaused = { "boolean", false },
		HasVerifiedBadge = { "boolean", false, true },
		HealthDisplayDistance = { "number", 100 },
		LocaleId = { "string", nil, true },
		MembershipType = En("MembershipType", nil, true),
		NameDisplayDistance = { "number", 100 },
		Neutral = { "boolean", true },
		ReplicationFocus = { "Instance" },
		RespawnLocation = { "Instance:SpawnLocation" },
		Team = { "Instance:Team" },
		TeamColor = { "BrickColor" },
		UserId = { "number", nil, true },
	}, {
		"ClearCharacterAppearance", "DistanceFromCharacter", "GetFriendsOnline", "GetJoinData", "GetMouse",
		"GetNetworkPing", "GetRankInGroup", "GetRoleInGroup", "IsFriendsWith", "IsInGroup", "IsVerified", "Kick",
		"LoadCharacter", "LoadCharacterWithHumanoidDescription", "Move", "RequestStreamAroundAsync",
	}, { "CharacterAdded", "CharacterAppearanceLoaded", "CharacterRemoving", "Chatted", "Idled", "OnTeleport" })

	class("PlayerScripts", "Instance", NOTCREATABLE, {}, {}, {})
	class("Backpack", "Instance", nil, {}, {}, {})
	class("StarterPack", "Instance", SERVICE, {}, {}, {})
	class("StarterPlayer", "Instance", SERVICE, {
		AutoJumpEnabled = { "boolean", true },
		CameraMaxZoomDistance = { "number", 128 },
		CameraMinZoomDistance = { "number", 0.5 },
		CameraMode = En("CameraMode", "Classic"),
		CharacterJumpHeight = { "number", 7.2 },
		CharacterJumpPower = { "number", 50 },
		CharacterMaxSlopeAngle = { "number", 89 },
		CharacterUseJumpPower = { "boolean" },
		CharacterWalkSpeed = { "number", 16 },
		EnableMouseLockOption = { "boolean", true },
		HealthDisplayDistance = { "number", 100 },
		LoadCharacterAppearance = { "boolean", true },
		NameDisplayDistance = { "number", 100 },
		UserEmotesEnabled = { "boolean", true },
	}, {}, {})
	class("StarterPlayerScripts", "Instance", NOTCREATABLE, {}, {}, {})
	class("StarterCharacterScripts", "StarterPlayerScripts", NOTCREATABLE, {}, {}, {})

	class("Teams", "Instance", SERVICE, {}, { "GetTeams" }, {})
	class("Team", "Instance", nil, {
		AutoAssignable = { "boolean", true },
		TeamColor = { "BrickColor" },
	}, { "GetPlayers" }, { "PlayerAdded", "PlayerRemoved" })

	---------------------------------------------------------------- input
	class("InputObject", "Instance", NOTCREATABLE, {
		Delta = { "Vector3", V3(0, 0, 0) },
		KeyCode = En("KeyCode", "Unknown"),
		Position = { "Vector3", V3(0, 0, 0) },
		UserInputState = En("UserInputState"),
		UserInputType = En("UserInputType"),
	}, { "IsModifierKeyDown" }, {})

	class("Mouse", "Instance", NOTCREATABLE, {
		Hit = { "CFrame", nil, true },
		Icon = { "string", "" },
		Origin = { "CFrame", nil, true },
		Target = { "Instance", nil, true },
		TargetFilter = { "Instance" },
		TargetSurface = En("NormalId", nil, true),
		UnitRay = { "Ray", nil, true },
		ViewSizeX = { "number", nil, true },
		ViewSizeY = { "number", nil, true },
		X = { "number", nil, true },
		Y = { "number", nil, true },
	}, {}, { "Button1Down", "Button1Up", "Button2Down", "Button2Up", "Idle", "Move", "WheelBackward", "WheelForward" })
	class("PlayerMouse", "Mouse", NOTCREATABLE, {}, {}, {})

	class("UserInputService", "Instance", SERVICE, {
		AccelerometerEnabled = { "boolean", false, true },
		GamepadEnabled = { "boolean", false, true },
		GyroscopeEnabled = { "boolean", false, true },
		KeyboardEnabled = { "boolean", nil, true },
		ModalEnabled = { "boolean", false },
		MouseBehavior = En("MouseBehavior", "Default"),
		MouseDeltaSensitivity = { "number", 1 },
		MouseEnabled = { "boolean", nil, true },
		MouseIcon = { "string", "" },
		MouseIconEnabled = { "boolean", true },
		OnScreenKeyboardPosition = { "Vector2", nil, true },
		OnScreenKeyboardSize = { "Vector2", nil, true },
		OnScreenKeyboardVisible = { "boolean", false, true },
		TouchEnabled = { "boolean", nil, true },
		VREnabled = { "boolean", false, true },
	}, {
		"GetConnectedGamepads", "GetDeviceAcceleration", "GetDeviceGravity", "GetDeviceRotation",
		"GetFocusedTextBox", "GetGamepadConnected", "GetGamepadState", "GetImageForKeyCode", "GetKeysPressed",
		"GetLastInputType", "GetMouseButtonsPressed", "GetMouseDelta", "GetMouseLocation", "GetNavigationGamepads",
		"GetStringForKeyCode", "GetSupportedGamepadKeyCodes", "GetUserCFrame", "IsGamepadButtonDown", "IsKeyDown",
		"IsMouseButtonPressed", "IsNavigationGamepad", "RecenterUserHeadCFrame", "SetNavigationGamepad",
	}, {
		"DeviceAccelerationChanged", "DeviceGravityChanged", "DeviceRotationChanged", "GamepadConnected",
		"GamepadDisconnected", "InputBegan", "InputChanged", "InputEnded", "JumpRequest", "LastInputTypeChanged",
		"PointerAction", "TextBoxFocusReleased", "TextBoxFocused", "TouchDrag", "TouchEnded", "TouchLongPress",
		"TouchMoved", "TouchPan", "TouchPinch", "TouchRotate", "TouchStarted", "TouchSwipe", "TouchTap",
		"TouchTapInWorld", "WindowFocusReleased", "WindowFocused",
	})

	class("ContextActionService", "Instance", SERVICE, {}, {
		"BindAction", "BindActionAtPriority", "BindActivate", "GetAllBoundActionInfo", "GetBoundActionInfo",
		"GetButton", "GetCurrentLocalToolIcon", "SetDescription", "SetImage", "SetPosition", "SetTitle",
		"UnbindAction", "UnbindActivate", "UnbindAllActions",
	}, { "LocalToolEquipped", "LocalToolUnequipped" })

	class("HapticService", "Instance", SERVICE, {}, { "GetMotor", "IsMotorSupported", "IsVibrationSupported", "SetMotor" }, {})
	class("VRService", "Instance", SERVICE, { VREnabled = { "boolean", false, true } }, { "GetUserCFrame", "GetUserCFrameEnabled", "RecenterUserHeadCFrame" }, {})

	---------------------------------------------------------------- runtime services
	class("RunService", "Instance", SERVICE, {}, {
		"BindToRenderStep", "IsClient", "IsEdit", "IsRunMode", "IsRunning", "IsServer", "IsStudio",
		"UnbindFromRenderStep",
	}, { "Heartbeat", "PostSimulation", "PreAnimation", "PreRender", "PreSimulation", "RenderStepped", "Stepped" })

	class("ReplicatedStorage", "Instance", SERVICE, {}, {}, {})
	class("ReplicatedFirst", "Instance", SERVICE, {}, { "IsFinishedReplicating", "RemoveDefaultLoadingScreen" }, { "FinishedReplicating" })
	class("ServerScriptService", "Instance", SERVICE, {}, {}, {})
	class("ServerStorage", "Instance", SERVICE, {}, {}, {})
	class("TestService", "Instance", SERVICE, {}, { "Check", "Checkpoint", "Done", "Error", "Fail", "Message", "Require", "Warn" }, {})
	class("Chat", "Instance", SERVICE, {
		BubbleChatEnabled = { "boolean" },
		LoadDefaultChat = { "boolean", true },
	}, { "Chat", "FilterStringAsync", "FilterStringForBroadcast" }, {})

	class("CollectionService", "Instance", SERVICE, {}, {
		"AddTag", "GetAllTags", "GetInstanceAddedSignal", "GetInstanceRemovedSignal", "GetTagged", "GetTags",
		"HasTag", "RemoveTag",
	}, { "TagAdded", "TagRemoved" })
	class("Debris", "Instance", SERVICE, { MaxItems = { "number", 1000 } }, { "AddItem" }, {})
	class("PhysicsService", "Instance", SERVICE, {}, {
		"CollisionGroupSetCollidable", "CollisionGroupsAreCollidable", "GetMaxCollisionGroups",
		"GetRegisteredCollisionGroups", "IsCollisionGroupRegistered", "RegisterCollisionGroup",
		"RenameCollisionGroup", "UnregisterCollisionGroup",
	}, {})
	class("PathfindingService", "Instance", SERVICE, {}, { "CreatePath", "FindPathAsync" }, {})
	class("Path", "Instance", NOTCREATABLE, { Status = { "any", nil, true } }, { "CheckOcclusionAsync", "ComputeAsync", "GetWaypoints" }, { "Blocked", "Unblocked" })
	class("ContentProvider", "Instance", SERVICE, {
		BaseUrl = { "string", nil, true },
		RequestQueueSize = { "number", 0, true },
	}, { "GetAssetFetchStatus", "PreloadAsync" }, {})

	---------------------------------------------------------------- platform services (behaviour: M3a)
	class("HttpService", "Instance", SERVICE, { HttpEnabled = { "boolean", false } }, {
		"GenerateGUID", "GetAsync", "GetSecret", "JSONDecode", "JSONEncode", "PostAsync", "RequestAsync", "UrlEncode",
	}, {})

	class("DataStoreService", "Instance", SERVICE, {}, {
		"GetDataStore", "GetGlobalDataStore", "GetOrderedDataStore", "GetRequestBudgetForRequestType",
		"ListDataStoresAsync",
	}, {})
	class("GlobalDataStore", "Instance", NOTCREATABLE, {}, { "GetAsync", "IncrementAsync", "OnUpdate", "RemoveAsync", "SetAsync", "UpdateAsync" }, {})
	class("DataStore", "GlobalDataStore", NOTCREATABLE, {}, { "GetVersionAsync", "GetVersionAtTimeAsync", "ListKeysAsync", "ListVersionsAsync", "RemoveVersionAsync" }, {})
	class("OrderedDataStore", "GlobalDataStore", NOTCREATABLE, {}, { "GetSortedAsync" }, {})
	class("Pages", "Instance", ABSTRACT, { IsFinished = { "boolean", nil, true } }, { "AdvanceToNextPageAsync", "GetCurrentPage" }, {})
	class("DataStorePages", "Pages", NOTCREATABLE, {}, {}, {})
	class("FriendPages", "Pages", NOTCREATABLE, {}, {}, {})
	class("StandardPages", "Pages", NOTCREATABLE, {}, {}, {})

	class("MemoryStoreService", "Instance", SERVICE, {}, { "GetHashMap", "GetQueue", "GetSortedMap" }, {})
	class("MemoryStoreSortedMap", "Instance", NOTCREATABLE, {}, { "GetAsync", "GetRangeAsync", "RemoveAsync", "SetAsync", "UpdateAsync" }, {})
	class("MemoryStoreQueue", "Instance", NOTCREATABLE, {}, { "AddAsync", "GetSizeAsync", "ReadAsync", "RemoveAsync" }, {})
	class("MemoryStoreHashMap", "Instance", NOTCREATABLE, {}, { "GetAsync", "ListItemsAsync", "RemoveAsync", "SetAsync", "UpdateAsync" }, {})
	class("MessagingService", "Instance", SERVICE, {}, { "PublishAsync", "SubscribeAsync" }, {})

	class("MarketplaceService", "Instance", SERVICE, { ProcessReceipt = { "function" } }, {
		"GetDeveloperProductsAsync", "GetProductInfo", "GetProductInfoAsync", "GetSubscriptionProductInfoAsync",
		"GetUserSubscriptionStatusAsync", "PlayerOwnsAsset", "PlayerOwnsBundle", "PromptBundlePurchase",
		"PromptGamePassPurchase", "PromptPremiumPurchase", "PromptProductPurchase", "PromptPurchase",
		"PromptSubscriptionPurchase", "UserOwnsGamePassAsync",
	}, {
		"PromptBundlePurchaseFinished", "PromptGamePassPurchaseFinished", "PromptPremiumPurchaseFinished",
		"PromptProductPurchaseFinished", "PromptPurchaseFinished", "PromptSubscriptionPurchaseFinished",
	})
	class("PolicyService", "Instance", SERVICE, {}, { "GetPolicyInfoForPlayerAsync" }, {})
	class("TextService", "Instance", SERVICE, {}, {
		"FilterAndTranslateStringAsync", "FilterStringAsync", "GetFamilyInfoAsync", "GetTextBoundsAsync", "GetTextSize",
	}, {})
	class("TextFilterResult", "Instance", NOTCREATABLE, {}, {
		"GetChatForUserAsync", "GetNonChatStringForBroadcastAsync", "GetNonChatStringForUserAsync",
	}, {})
	class("BadgeService", "Instance", SERVICE, {}, { "AwardBadge", "CheckUserBadgesAsync", "GetBadgeInfoAsync", "UserHasBadgeAsync" }, {})
	class("TeleportService", "Instance", SERVICE, {}, {
		"GetArrivingTeleportGui", "GetLocalPlayerTeleportData", "GetTeleportSetting", "ReserveServer",
		"SetTeleportGui", "SetTeleportSetting", "Teleport", "TeleportAsync", "TeleportPartyAsync",
		"TeleportToPlaceInstance", "TeleportToPrivateServer", "TeleportToSpawnByName",
	}, { "LocalPlayerArrivedFromTeleport", "TeleportInitFailed" })
	class("TeleportOptions", "Instance", nil, {
		ReservedServerAccessCode = { "string", "" },
		ServerInstanceId = { "string", "" },
		ShouldReserveServer = { "boolean", false },
	}, { "GetTeleportData", "SetTeleportData" }, {})
	class("LocalizationService", "Instance", SERVICE, {
		RobloxLocaleId = { "string", nil, true },
		SystemLocaleId = { "string", nil, true },
	}, { "GetCountryRegionForPlayerAsync", "GetTranslatorForLocaleAsync", "GetTranslatorForPlayer", "GetTranslatorForPlayerAsync" }, {})
	class("LocalizationTable", "Instance", nil, { SourceLocaleId = { "string" } }, { "GetEntries", "GetTranslator", "SetEntries" }, {})
	class("AnalyticsService", "Instance", SERVICE, {}, {
		"LogCustomEvent", "LogEconomyEvent", "LogFunnelStepEvent", "LogOnboardingFunnelStepEvent",
		"LogProgressionCompleteEvent", "LogProgressionEvent", "LogProgressionFailEvent", "LogProgressionStartEvent",
	}, {})
	class("SocialService", "Instance", SERVICE, {}, {
		"CanSendCallInviteAsync", "CanSendGameInviteAsync", "HideSelfView", "PromptGameInvite", "PromptPhoneBook",
		"ShowSelfView",
	}, { "CallInviteStateChanged", "GameInvitePromptClosed", "PhoneBookPromptClosed" })
	class("GroupService", "Instance", SERVICE, {}, { "GetAlliesAsync", "GetEnemiesAsync", "GetGroupInfoAsync", "GetGroupsAsync", "PromptJoinAsync" }, {})
	class("UserService", "Instance", SERVICE, {}, { "GetUserInfosByUserIdsAsync" }, {})
	class("TextChatService", "Instance", SERVICE, {
		ChatVersion = En("ChatVersion"),
		CreateDefaultCommands = { "boolean", true },
		CreateDefaultTextChannels = { "boolean", true },
		OnBubbleAdded = { "function" },
		OnChatWindowAdded = { "function" },
		OnIncomingMessage = { "function" },
	}, { "CanUserChatAsync", "CanUsersChatAsync", "CanUsersDirectChatAsync", "DisplayBubble" }, { "MessageReceived", "SendingMessage" })
	class("TextChannel", "Instance", nil, { OnIncomingMessage = { "function" } }, { "AddUserAsync", "DisplaySystemMessage", "SendAsync" }, { "MessageReceived" })
end
