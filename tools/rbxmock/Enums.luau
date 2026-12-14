--!nonstrict
-- Enum data (M2): { [enumName] = { [itemName] = value } }, installed with DataTypes.setEnums.
-- Values are Roblox's real ones where known. Enums marked GUESSED below were filled sequentially from 0 in
-- Roblox's documented order (or values are otherwise uncertain); their names are still believed correct.
-- Deprecated alias items (e.g. RaycastFilterType.Blacklist) are left out on purpose: the core keys items by
-- value order, and aliases sharing a value would confuse FromValue.

local function seq(list, start)
	local t = {}
	for i, n in ipairs(list) do
		t[n] = (start or 0) + i - 1
	end
	return t
end

local Enums = {}

---------------------------------------------------------------- GUI
Enums.AutomaticSize = { None = 0, X = 1, Y = 2, XY = 3 }
Enums.ApplyStrokeMode = { Contextual = 0, Border = 1 }
Enums.LineJoinMode = { Round = 0, Bevel = 1, Miter = 2 }
Enums.BorderMode = { Outline = 0, Middle = 1, Inset = 2 }
Enums.ButtonStyle = seq({ "Custom", "RobloxButtonDefault", "RobloxButton", "RobloxRoundButton", "RobloxRoundDefaultButton", "RobloxRoundDropdownButton" })
Enums.FrameStyle = seq({ "Custom", "ChatBlue", "RobloxSquare", "RobloxRound", "ChatGreen", "ChatRed", "DropShadow" })
Enums.SizeConstraint = { RelativeXY = 0, RelativeXX = 1, RelativeYY = 2 }
Enums.GuiState = { Idle = 0, Hover = 1, Press = 2, NonInteractable = 3 }
Enums.SelectionBehavior = { Escape = 0, Stop = 1 }
Enums.ZIndexBehavior = { Global = 0, Sibling = 1 }
Enums.ScreenInsets = { None = 0, DeviceSafeInsets = 1, CoreUISafeInsets = 2, TopbarSafeInsets = 3 }
Enums.SafeAreaCompatibility = { None = 0, FullscreenExtension = 1 }
Enums.ScreenOrientation = { LandscapeLeft = 0, LandscapeRight = 1, LandscapeSensor = 2, Portrait = 3, Sensor = 4 }
Enums.FillDirection = { Horizontal = 0, Vertical = 1 }
Enums.HorizontalAlignment = { Center = 0, Left = 1, Right = 2 }
Enums.VerticalAlignment = { Center = 0, Top = 1, Bottom = 2 }
Enums.SortOrder = { Name = 0, Custom = 1, LayoutOrder = 2 }
Enums.StartCorner = { TopLeft = 0, TopRight = 1, BottomLeft = 2, BottomRight = 3 }
Enums.UIFlexAlignment = { None = 0, Fill = 1, SpaceAround = 2, SpaceBetween = 3, SpaceEvenly = 4 }
Enums.ItemLineAlignment = { Automatic = 0, Start = 1, Center = 2, End = 3, Stretch = 4 }
Enums.UIFlexMode = { None = 0, Grow = 1, Shrink = 2, Fill = 3, Custom = 4 }
Enums.TableMajorAxis = { RowMajor = 0, ColumnMajor = 1 }
Enums.AspectType = { FitWithinMaxSize = 0, ScaleWithParentSize = 1 }
Enums.DominantAxis = { Width = 0, Height = 1 }
Enums.TextXAlignment = { Left = 0, Right = 1, Center = 2 }
Enums.TextYAlignment = { Top = 0, Center = 1, Bottom = 2 }
Enums.TextTruncate = { None = 0, AtEnd = 1, SplitWord = 2 }
Enums.TextDirection = { Auto = 0, LeftToRight = 1, RightToLeft = 2 }
Enums.ScrollingDirection = { X = 1, Y = 2, XY = 4 }
Enums.ScrollBarInset = { None = 0, ScrollBar = 1, Always = 2 }
Enums.ElasticBehavior = { WhenScrollable = 0, Always = 1, Never = 2 }
Enums.VerticalScrollBarPosition = { Right = 0, Left = 1 }
Enums.ScaleType = { Stretch = 0, Slice = 1, Tile = 2, Fit = 3, Crop = 4 }
Enums.ResamplerMode = { Default = 0, Pixelated = 1 }
Enums.SurfaceGuiSizingMode = { FixedSize = 0, PixelsPerStud = 1 }
Enums.CoreGuiType = { PlayerList = 0, Health = 1, Backpack = 2, Chat = 3, All = 4, EmotesMenu = 5, SelfView = 6, Captures = 7 }
Enums.FontWeight = { Thin = 100, ExtraLight = 200, Light = 300, Regular = 400, Medium = 500, SemiBold = 600, Bold = 700, ExtraBold = 800, Heavy = 900 }
Enums.FontStyle = { Normal = 0, Italic = 1 }
Enums.Font = seq({
	"Legacy", "Arial", "ArialBold", "SourceSans", "SourceSansBold", "SourceSansLight", "SourceSansItalic", "Bodoni",
	"Garamond", "Cartoon", "Code", "Highway", "SciFi", "Arcade", "Fantasy", "Antique", "SourceSansSemibold", "Gotham",
	"GothamMedium", "GothamBold", "GothamBlack", "AmaticSC", "Bangers", "Creepster", "DenkOne", "Fondamento",
	"FredokaOne", "GrenzeGotisch", "IndieFlower", "JosefinSans", "Jura", "Kalam", "LuckiestGuy", "Merriweather",
	"Michroma", "Nunito", "Oswald", "PatrickHand", "PermanentMarker", "Roboto", "RobotoCondensed", "RobotoMono",
	"Sarpanch", "SpecialElite", "TitilliumWeb", "Ubuntu", "BuilderSans", "BuilderSansMedium", "BuilderSansBold",
	"BuilderSansExtraBold", "Arimo", "ArimoBold",
})
Enums.Font.Unknown = 100

---------------------------------------------------------------- tweens / animation
Enums.EasingStyle = { Linear = 0, Sine = 1, Back = 2, Quad = 3, Quart = 4, Quint = 5, Bounce = 6, Elastic = 7, Exponential = 8, Circular = 9, Cubic = 10 }
Enums.EasingDirection = { In = 0, Out = 1, InOut = 2 }
Enums.PlaybackState = { Begin = 0, Delayed = 1, Playing = 2, Paused = 3, Completed = 4, Cancelled = 5 }
Enums.AnimationPriority = { Idle = 0, Movement = 1, Action = 2, Action2 = 3, Action3 = 4, Action4 = 5, Core = 1000 }

---------------------------------------------------------------- input
Enums.UserInputState = { Begin = 0, Change = 1, End = 2, Cancel = 3, None = 4 }
Enums.UserInputType = {
	MouseButton1 = 0, MouseButton2 = 1, MouseButton3 = 2, MouseWheel = 3, MouseMovement = 4, Touch = 7, Keyboard = 8,
	Focus = 9, Accelerometer = 10, Gyro = 11, Gamepad1 = 12, Gamepad2 = 13, Gamepad3 = 14, Gamepad4 = 15,
	Gamepad5 = 16, Gamepad6 = 17, Gamepad7 = 18, Gamepad8 = 19, TextInput = 20, InputMethod = 21, None = 22,
}
do
	local kc = {
		Unknown = 0, Backspace = 8, Tab = 9, Clear = 12, Return = 13, Pause = 19, Escape = 27, Space = 32,
		QuotedDouble = 34, Hash = 35, Dollar = 36, Percent = 37, Ampersand = 38, Quote = 39, LeftParenthesis = 40,
		RightParenthesis = 41, Asterisk = 42, Plus = 43, Comma = 44, Minus = 45, Period = 46, Slash = 47,
		Zero = 48, One = 49, Two = 50, Three = 51, Four = 52, Five = 53, Six = 54, Seven = 55, Eight = 56, Nine = 57,
		Colon = 58, Semicolon = 59, LessThan = 60, Equals = 61, GreaterThan = 62, Question = 63, At = 64,
		LeftBracket = 91, BackSlash = 92, RightBracket = 93, Caret = 94, Underscore = 95, Backquote = 96,
		LeftCurly = 123, Pipe = 124, RightCurly = 125, Tilde = 126, Delete = 127,
		KeypadZero = 256, KeypadOne = 257, KeypadTwo = 258, KeypadThree = 259, KeypadFour = 260, KeypadFive = 261,
		KeypadSix = 262, KeypadSeven = 263, KeypadEight = 264, KeypadNine = 265, KeypadPeriod = 266,
		KeypadDivide = 267, KeypadMultiply = 268, KeypadMinus = 269, KeypadPlus = 270, KeypadEnter = 271,
		KeypadEquals = 272, Up = 273, Down = 274, Right = 275, Left = 276, Insert = 277, Home = 278, End = 279,
		PageUp = 280, PageDown = 281, NumLock = 300, CapsLock = 301, ScrollLock = 302, RightShift = 303,
		LeftShift = 304, RightControl = 305, LeftControl = 306, RightAlt = 307, LeftAlt = 308, RightMeta = 309,
		LeftMeta = 310, LeftSuper = 311, RightSuper = 312, Mode = 313, Compose = 314, Help = 315, Print = 316,
		SysReq = 317, Break = 318, Menu = 319, Power = 320, Euro = 321, Undo = 322,
		ButtonX = 1000, ButtonY = 1001, ButtonA = 1002, ButtonB = 1003, ButtonR1 = 1004, ButtonL1 = 1005,
		ButtonR2 = 1006, ButtonL2 = 1007, ButtonR3 = 1008, ButtonL3 = 1009, ButtonStart = 1010, ButtonSelect = 1011,
		DPadLeft = 1012, DPadRight = 1013, DPadUp = 1014, DPadDown = 1015, Thumbstick1 = 1016, Thumbstick2 = 1017,
	}
	local letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
	for i = 1, 26 do
		kc[string.sub(letters, i, i)] = 96 + i
	end
	for i = 1, 15 do
		kc["F" .. i] = 281 + i
	end
	Enums.KeyCode = kc
end
Enums.ContextActionResult = { Sink = 0, Pass = 1 }
Enums.ContextActionPriority = { Low = 1000, Medium = 2000, High = 3000 }
Enums.RenderPriority = { First = 0, Input = 100, Camera = 200, Character = 300, Last = 2000 }
Enums.MouseBehavior = { Default = 0, LockCenter = 1, LockCurrentPosition = 2 }
Enums.ProximityPromptStyle = { Default = 0, Custom = 1 }
Enums.ProximityPromptExclusivity = { OnePerButton = 0, OneGlobally = 1, AlwaysShow = 2 }
Enums.ProximityPromptInputType = { Keyboard = 0, Gamepad = 1, Touch = 2 }

---------------------------------------------------------------- world / parts
Enums.NormalId = { Right = 0, Top = 1, Back = 2, Left = 3, Bottom = 4, Front = 5 }
Enums.Axis = { X = 0, Y = 1, Z = 2 }
Enums.PartType = { Ball = 0, Block = 1, Cylinder = 2, Wedge = 3, CornerWedge = 4 }
Enums.SurfaceType = { Smooth = 0, Glue = 1, Weld = 2, Studs = 3, Inlet = 4, Universal = 5, Hinge = 6, Motor = 7, SteppingMotor = 8, SmoothNoOutlines = 10 }
Enums.Material = {
	Plastic = 256, SmoothPlastic = 272, Neon = 288, Wood = 512, WoodPlanks = 528, Marble = 784, Basalt = 788,
	Slate = 800, CrackedLava = 804, Concrete = 816, Limestone = 820, Granite = 832, Pavement = 836, Brick = 848,
	Pebble = 864, Cobblestone = 880, Rock = 896, Sandstone = 912, CorrodedMetal = 1040, DiamondPlate = 1056,
	Foil = 1072, Metal = 1088, Grass = 1280, LeafyGrass = 1284, Sand = 1296, Fabric = 1312, Snow = 1328,
	Mud = 1344, Ground = 1360, Asphalt = 1376, Salt = 1392, Ice = 1536, Glacier = 1552, Glass = 1568,
	ForceField = 1584, Air = 1792, Water = 2048,
	-- GUESSED values: 2024 material additions (names real, numeric values not known here)
	Cardboard = 1400, Carpet = 1401, CeramicTiles = 1402, ClayRoofTiles = 1403, RoofShingles = 1404,
	Leather = 1405, Plaster = 1406, Rubber = 1407,
}
Enums.ModelStreamingMode = { Default = 0, Atomic = 1, Persistent = 2, PersistentPerPlayer = 3, Nonatomic = 4 }
Enums.ModelLevelOfDetail = { Automatic = 0, StreamingMesh = 1, Disabled = 2 }
Enums.RenderFidelity = { Automatic = 0, Precise = 1, Performance = 2 }
Enums.CollisionFidelity = { Default = 0, Hull = 1, Box = 2, PreciseConvexDecomposition = 3 }
Enums.MeshType = seq({ "Head", "Torso", "Wedge", "Sphere", "Cylinder", "FileMesh", "Brick", "Prism", "Pyramid", "ParallelRamp", "RightAngleRamp", "CornerWedge" })
Enums.Style = { AlternatingSupports = 0, BridgeStyleSupports = 1, NoSupports = 2 }
Enums.RaycastFilterType = { Exclude = 0, Include = 1 }
Enums.CameraType = { Fixed = 0, Attach = 1, Watch = 2, Track = 3, Follow = 4, Custom = 5, Scriptable = 6, Orbital = 7 }
Enums.CameraMode = { Classic = 0, LockFirstPerson = 1 }
Enums.FieldOfViewMode = { Vertical = 0, Diagonal = 1, MaxAxis = 2 }
Enums.HighlightDepthMode = { AlwaysOnTop = 0, Occluded = 1 }
Enums.ParticleEmitterShape = { Box = 0, Sphere = 1, Cylinder = 2, Disc = 3 }
Enums.ParticleOrientation = { FacingCamera = 0, FacingCameraWorldUp = 1, VelocityParallel = 2, VelocityPerpendicular = 3 }
Enums.TextureMode = { Stretch = 0, Wrap = 1, Static = 2 }
Enums.ExplosionType = { NoCraters = 0, Craters = 1 }
Enums.RollOffMode = { Inverse = 0, Linear = 1, LinearSquare = 2, InverseTapered = 3 }
-- GUESSED values (documented order): Lighting.Technology
Enums.Technology = seq({ "Legacy", "Voxel", "Compatibility", "ShadowMap", "Future" })

---------------------------------------------------------------- characters / players
Enums.HumanoidStateType = {
	FallingDown = 0, Ragdoll = 1, GettingUp = 2, Jumping = 3, Swimming = 4, Freefall = 5, Flying = 6, Landed = 7,
	Running = 8, RunningNoPhysics = 10, StrafingNoPhysics = 11, Climbing = 12, Seated = 13, PlatformStanding = 14,
	Dead = 15, Physics = 16, None = 18,
}
Enums.HumanoidRigType = { R6 = 0, R15 = 1 }
Enums.HumanoidDisplayDistanceType = { Viewer = 0, Subject = 1, None = 2 }
Enums.HumanoidHealthDisplayType = { DisplayWhenDamaged = 0, AlwaysOn = 1, AlwaysOff = 2 }
Enums.NameOcclusion = { NoOcclusion = 0, EnemyOcclusion = 1, OccludeAll = 2 }
Enums.MembershipType = { None = 0, BuildersClub = 1, TurboBuildersClub = 2, OutrageousBuildersClub = 3, Premium = 4 }
Enums.ThumbnailType = { HeadShot = 0, AvatarBust = 1, AvatarThumbnail = 2 }
Enums.ThumbnailSize = { Size48x48 = 0, Size180x180 = 1, Size420x420 = 2, Size60x60 = 3, Size100x100 = 4, Size150x150 = 5, Size352x352 = 6 }
Enums.CreatorType = { User = 0, Group = 1 }
Enums.RunContext = { Legacy = 0, Server = 1, Client = 2, Plugin = 3 }
Enums.ChatVersion = { LegacyChatService = 0, TextChatService = 1 }

---------------------------------------------------------------- platform services
Enums.ProductPurchaseDecision = { NotProcessedYet = 0, PurchaseGranted = 1 }
Enums.InfoType = { Asset = 0, Product = 1, GamePass = 2, Subscription = 3, Bundle = 4 }
Enums.DataStoreRequestType = {
	GetAsync = 0, SetIncrementAsync = 1, UpdateAsync = 2, GetSortedAsync = 3, SetIncrementSortedAsync = 4,
	OnUpdate = 5, ListAsync = 6, GetVersionAsync = 7, RemoveVersionAsync = 8,
}
Enums.SortDirection = { Ascending = 0, Descending = 1 }
Enums.AnalyticsEconomyFlowType = { Sink = 0, Source = 1 }
-- GUESSED values (documented order)
Enums.AnalyticsEconomyTransactionType = seq({ "IAP", "TimedReward", "Onboarding", "Gameplay", "ContextualPurchase", "Shop" })
Enums.AnalyticsCustomFieldKeys = { CustomField01 = 0, CustomField02 = 1, CustomField03 = 2 }
-- GUESSED values (documented order)
Enums.AnalyticsProgressionType = seq({ "Custom", "Start", "Fail", "Complete" })
Enums.HttpContentType = { ApplicationJson = 0, ApplicationXml = 1, ApplicationUrlEncoded = 2, TextPlain = 3, TextXml = 4 }
Enums.HttpCompression = { None = 0, Gzip = 1 }
Enums.TextFilterContext = { PublicChat = 1, PrivateChat = 2 }
Enums.MessageType = { MessageOutput = 0, MessageInfo = 1, MessageWarning = 2, MessageError = 3 }
Enums.TriStateBoolean = { Unknown = 0, True = 1, False = 2 }
Enums.CurrencyType = { Default = 0, Robux = 1, Tix = 2 }
-- GUESSED values (documented order)
Enums.TextChatMessageStatus = seq({
	"Unknown", "Success", "Sending", "TextFilterFailed", "Floodchecked", "InvalidPrivacySettings",
	"InvalidTextChannelPermissions", "MessageTooLong",
}, 1)
Enums.TeleportResult = seq({ "Success", "Failure", "GameNotFound", "GameEnded", "GameFull", "Unauthorized", "Flooded", "IsTeleporting" })
Enums.GroupMembershipStatus = { None = 0, Joined = 1, JoinRequestPending = 2, AlreadyMember = 3 }

---------------------------------------------------------------- integration additions (MI)
Enums.LightingStyle = { Realistic = 0, Soft = 1 }
Enums.RtlTextSupport = { Default = 0, Disabled = 1, Enabled = 2 }
Enums.ReverbType = seq({
	"NoReverb", "GenericReverb", "PaddedCell", "Room", "Bathroom", "LivingRoom", "StoneRoom", "Auditorium",
	"ConcertHall", "Cave", "Arena", "Hangar", "CarpettedHallway", "Hallway", "StoneCorridor", "Alley", "Forest",
	"City", "Mountains", "Quarry", "Plain", "ParkingLot", "SewerPipe", "UnderWater",
})
Enums.BulkMoveMode = { FireAllEvents = 0, FireCFrameChanged = 1 }

return Enums
