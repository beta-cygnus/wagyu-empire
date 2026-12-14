--!nonstrict
-- Instance mock: newproxy userdata, member lookup property -> child -> method -> event.
-- Permissive without a class database (any class / property, common event names, services on demand);
-- validating when the world has `classes` (M2 ClassDB).
-- Extension hooks (inherited by subclasses): registerMethods / registerGetters / registerSetters / registerInit,
-- either module-level (all worlds) or per world through Instance.lib(world).
local Signal = require("./Signal")
local DataTypes = require("./DataTypes")

local Instance = {}

local REC = {} -- proxy -> record
local NILV = {} -- sentinel: property explicitly set to nil

local GLOBAL = { methods = {}, getters = {}, setters = {}, inits = {}, events = {} }
local globalVersion = 0

local BUILTIN_SUPER = {
	Part = "FormFactorPart", FormFactorPart = "BasePart", WedgePart = "FormFactorPart", CornerWedgePart = "BasePart",
	TrussPart = "BasePart", MeshPart = "TriangleMeshPart", TriangleMeshPart = "BasePart", UnionOperation = "PartOperation",
	PartOperation = "TriangleMeshPart", SpawnLocation = "Part", Seat = "Part", VehicleSeat = "BasePart", Terrain = "BasePart",
	BasePart = "PVInstance", Model = "PVInstance", PVInstance = "Instance", Workspace = "WorldRoot", WorldRoot = "Model",
	Frame = "GuiObject", ScrollingFrame = "GuiObject", TextLabel = "GuiObject", ImageLabel = "GuiObject", TextBox = "GuiObject",
	ViewportFrame = "GuiObject", CanvasGroup = "GuiObject", VideoFrame = "GuiObject", TextButton = "GuiButton",
	ImageButton = "GuiButton", GuiButton = "GuiObject", GuiObject = "GuiBase2d", ScreenGui = "LayerCollector",
	SurfaceGui = "SurfaceGuiBase", SurfaceGuiBase = "LayerCollector", BillboardGui = "LayerCollector",
	LayerCollector = "GuiBase2d", GuiBase2d = "GuiBase", GuiBase = "Instance",
	UIListLayout = "UIGridStyleLayout", UIGridLayout = "UIGridStyleLayout", UIPageLayout = "UIGridStyleLayout",
	UITableLayout = "UIGridStyleLayout", UIGridStyleLayout = "UILayout", UILayout = "UIComponent",
	UIPadding = "UIComponent", UICorner = "UIComponent", UIStroke = "UIComponent", UIGradient = "UIComponent",
	UIScale = "UIComponent", UIFlexItem = "UIComponent", UIAspectRatioConstraint = "UIConstraint",
	UISizeConstraint = "UIConstraint", UITextSizeConstraint = "UIConstraint", UIConstraint = "UIComponent",
	UIComponent = "UIBase", UIBase = "Instance",
	Script = "BaseScript", LocalScript = "Script", BaseScript = "LuaSourceContainer", ModuleScript = "LuaSourceContainer",
	LuaSourceContainer = "Instance",
	IntValue = "ValueBase", NumberValue = "ValueBase", StringValue = "ValueBase", BoolValue = "ValueBase",
	ObjectValue = "ValueBase", Vector3Value = "ValueBase", CFrameValue = "ValueBase", Color3Value = "ValueBase",
	BrickColorValue = "ValueBase", RayValue = "ValueBase", ValueBase = "Instance",
	RemoteEvent = "BaseRemoteEvent", UnreliableRemoteEvent = "BaseRemoteEvent", BaseRemoteEvent = "Instance",
	PointLight = "Light", SpotLight = "Light", SurfaceLight = "Light", Light = "Instance",
	Decal = "FaceInstance", Texture = "Decal", FaceInstance = "Instance",
	Weld = "JointInstance", Motor6D = "Motor", Motor = "JointInstance", JointInstance = "Instance",
	BlurEffect = "PostEffect", BloomEffect = "PostEffect", ColorCorrectionEffect = "PostEffect",
	SunRaysEffect = "PostEffect", DepthOfFieldEffect = "PostEffect", PostEffect = "Instance",
	Tool = "BackpackItem", BackpackItem = "Instance", Tween = "TweenBase", TweenBase = "Instance",
	PlayerGui = "BasePlayerGui", StarterGui = "BasePlayerGui", BasePlayerGui = "Instance",
	DataModel = "ServiceProvider", ServiceProvider = "Instance", PlayerMouse = "Mouse", Mouse = "Instance",
	DataStore = "GlobalDataStore", OrderedDataStore = "GlobalDataStore", GlobalDataStore = "Instance",
	DataStorePages = "Pages", FriendPages = "Pages", StandardPages = "Pages", Pages = "Instance",
}

local SERVICE_NAMES = {}
for _, n in ipairs({
	"Players", "Workspace", "RunService", "ReplicatedStorage", "ServerScriptService", "ServerStorage", "StarterGui",
	"StarterPlayer", "StarterPack", "Lighting", "ReplicatedFirst", "SoundService", "Teams", "Chat", "TestService",
	"HttpService", "DataStoreService", "MemoryStoreService", "MessagingService", "MarketplaceService",
	"PolicyService", "TextService", "BadgeService", "TeleportService", "LocalizationService", "AnalyticsService",
	"SocialService", "GroupService", "TextChatService", "TweenService", "UserInputService", "GuiService",
	"ContextActionService", "CollectionService", "Debris", "ProximityPromptService", "PhysicsService",
	"PathfindingService", "ContentProvider", "VRService", "HapticService", "StarterPlayerScripts",
	"UserService",
}) do
	SERVICE_NAMES[n] = true
end
Instance.SERVICE_NAMES = SERVICE_NAMES

local CORE_EVENTS = {
	ChildAdded = true, ChildRemoved = true, DescendantAdded = true, DescendantRemoving = true,
	AncestryChanged = true, AttributeChanged = true, Destroying = true, Changed = true,
}
local COMMON_EVENTS = {}
for _, n in ipairs({
	"Touched", "TouchEnded", "MouseButton1Click", "MouseButton1Down", "MouseButton1Up", "MouseButton2Click",
	"MouseButton2Down", "MouseButton2Up", "Activated", "MouseEnter", "MouseLeave", "MouseMoved", "MouseWheelForward",
	"MouseWheelBackward", "InputBegan", "InputChanged", "InputEnded", "FocusLost", "Focused",
	"ReturnPressedFromOnScreenKeyboard", "SelectionGained", "SelectionLost", "Triggered", "TriggerEnded",
	"PromptShown", "PromptHidden", "PromptTriggered", "PromptTriggerEnded", "PromptButtonHoldBegan",
	"PromptButtonHoldEnded", "Completed", "Played", "Paused", "Resumed", "Stopped", "Ended", "Loaded", "DidLoop",
	"Event", "OnServerEvent", "OnClientEvent", "PlayerAdded", "PlayerRemoving", "PlayerMembershipChanged",
	"CharacterAdded", "CharacterRemoving", "CharacterAppearanceLoaded", "Chatted", "Idled", "Heartbeat",
	"RenderStepped", "Stepped", "PreRender", "PreSimulation", "PostSimulation", "PreAnimation", "Died",
	"HealthChanged", "Running", "StateChanged", "MoveToFinished", "Jumping", "AnimationPlayed",
	"KeyframeReached", "MouseClick", "RightMouseClick", "MouseHoverEnter", "MouseHoverLeave", "Equipped",
	"Unequipped", "Close", "ItemChanged", "LastInputTypeChanged", "TouchTap", "TouchStarted", "TouchMoved",
	"TouchEnded", "TouchLongPress", "TouchPinch", "TouchSwipe", "WindowFocused", "WindowFocusReleased",
	"TextBoxFocused", "TextBoxFocusReleased", "MenuOpened", "MenuClosed", "PromptProductPurchaseFinished",
	"PromptGamePassPurchaseFinished", "PromptPurchaseFinished", "PromptBundlePurchaseFinished",
	"PromptPremiumPurchaseFinished", "PromptSubscriptionPurchaseFinished", "MessageReceived", "MessageOut",
	"SoundEnded", "Blocked", "PlaybackRegionsChanged",
}) do
	COMMON_EVENTS[n] = true
end

-- Defaults used only in permissive mode (no class database).
local COMMON_DEFAULTS = {
	Visible = true, Enabled = true, Transparency = 0, BackgroundTransparency = 0, TextTransparency = 0,
	ImageTransparency = 0, ZIndex = 1, LayoutOrder = 0, Text = "", Disabled = false, Anchored = false,
	CanCollide = true, Locked = false, ResetOnSpawn = true, AutoButtonColor = true, Active = false,
	TextScaled = false, TextWrapped = false, RichText = false, ClipsDescendants = false, Rotation = 0,
	MaxHealth = 100, Health = 100, WalkSpeed = 16, JumpPower = 50, Volume = 0.5, Playing = false, Looped = false,
	CharacterAutoLoads = true, MaxPlayers = 30, RespectFilteringEnabled = true,
}
local VALUE_DEFAULTS = {
	IntValue = 0, NumberValue = 0, StringValue = "", BoolValue = false,
	Vector3Value = DataTypes.Vector3.zero, CFrameValue = DataTypes.CFrame.identity, Color3Value = DataTypes.Color3.new(0, 0, 0),
}

local ATTR_TYPES = {
	boolean = true, number = true, string = true, UDim = true, UDim2 = true, BrickColor = true, Color3 = true,
	Vector2 = true, Vector3 = true, CFrame = true, NumberSequence = true, ColorSequence = true, NumberRange = true,
	Rect = true, Font = true, EnumItem = true,
}

---------------------------------------------------------------- helpers
local function isInstance(v): boolean
	return type(v) == "userdata" and REC[v] ~= nil
end
Instance.is = isInstance

function Instance.rec(v)
	return REC[v]
end

local function fullName(rec): string
	local parts = { rec.name }
	local p = rec.parent
	while p do
		local pr = REC[p]
		if pr.class == "DataModel" then
			break
		end
		table.insert(parts, 1, pr.name)
		p = pr.parent
	end
	return table.concat(parts, ".")
end

local function descendants(rec, out)
	out = out or {}
	for _, c in ipairs(rec.children) do
		table.insert(out, c)
		descendants(REC[c], out)
	end
	return out
end

-- Client-local instances (E4): an instance created (Instance.new / Clone) by a thread of a client realm
-- records rec.localRealm. As in Roblox, where nothing a client creates replicates, it is visible only to
-- that realm: lookups made from another realm's thread (server or another client) skip it and its subtree.
-- Code outside any realm (the test thread) still sees everything.
local function viewerOf(rec)
	local lib = rec.lib
	local w = lib and lib.world
	local s = w and w.scheduler
	if s == nil or not s:isManaged() then
		return nil
	end
	return s:currentRealm()
end
Instance.viewerOf = viewerOf

local function hiddenFrom(crec, viewer)
	local lr = crec.localRealm
	return viewer ~= nil and lr ~= nil and lr ~= viewer
end
Instance.hiddenFrom = hiddenFrom

local function visibleDescendants(rec, out, viewer)
	if out == nil then
		out = {}
		viewer = viewerOf(rec)
		if viewer == nil then
			return descendants(rec, out)
		end
	end
	for _, c in ipairs(rec.children) do
		local cr = REC[c]
		if not hiddenFrom(cr, viewer) then
			table.insert(out, c)
			visibleDescendants(cr, out, viewer)
		end
	end
	return out
end

local function visibleChildren(rec)
	local viewer = viewerOf(rec)
	if viewer == nil then
		return rec.children
	end
	local out = {}
	for _, c in ipairs(rec.children) do
		if not hiddenFrom(REC[c], viewer) then
			table.insert(out, c)
		end
	end
	return out
end

local function findChild(rec, name)
	local viewer = viewerOf(rec)
	for _, c in ipairs(rec.children) do
		local cr = REC[c]
		if cr.name == name and not hiddenFrom(cr, viewer) then
			return c
		end
	end
	return nil
end

local function getSignal(rec, name)
	local sigs = rec.signals
	if sigs == nil then
		sigs = {}
		rec.signals = sigs
	end
	local s = sigs[name]
	if s == nil then
		s = Signal.new(rec.lib.world.scheduler, name)
		sigs[name] = s
	end
	return s
end

local function fire(rec, name, ...)
	local sigs = rec.signals
	if sigs then
		local s = sigs[name]
		if s then
			Signal.fire(s, ...)
		end
	end
end

local function keyedSignal(rec, field, key)
	local t = rec[field]
	if t == nil then
		t = {}
		rec[field] = t
	end
	local s = t[key]
	if s == nil then
		s = Signal.new(rec.lib.world.scheduler, field .. ":" .. tostring(key))
		t[key] = s
	end
	return s
end

local function fireKeyed(rec, field, key, ...)
	local t = rec[field]
	if t and t[key] then
		Signal.fire(t[key], ...)
	end
end

local function callerWhere(): string
	for level = 4, 7 do
		local ok, src, line = pcall(debug.info, level, "sl")
		if ok and type(src) == "string" and not string.find(src, "rbxmock", 1, true) and src ~= "[C]" then
			return src .. ":" .. tostring(line)
		end
	end
	return "?"
end

---------------------------------------------------------------- global hook registration
local function register(kind, className, tbl)
	local bucket = GLOBAL[kind]
	bucket[className] = bucket[className] or {}
	for k, v in pairs(tbl) do
		bucket[className][k] = v
	end
	globalVersion = globalVersion + 1
end
function Instance.registerMethods(className: string, methods)
	register("methods", className, methods)
end
function Instance.registerGetters(className: string, getters)
	register("getters", className, getters)
end
function Instance.registerSetters(className: string, setters)
	register("setters", className, setters)
end
function Instance.registerEvents(className: string, names)
	local t = {}
	for _, n in ipairs(names) do
		t[n] = true
	end
	register("events", className, t)
end
function Instance.registerInit(className: string, fn)
	GLOBAL.inits[className] = GLOBAL.inits[className] or {}
	table.insert(GLOBAL.inits[className], fn)
	globalVersion = globalVersion + 1
end

---------------------------------------------------------------- per-world library
function Instance.lib(world)
	local lib = {
		world = world,
		methods = {},
		getters = {},
		setters = {},
		events = {},
		inits = {},
		cache = {},
		version = 0,
		seenVersion = -1,
		parentHooks = {},
		propHooks = {}, -- fn(inst, key, old, new) after every property write that changed a value (Name included)
		destroyHooks = {},
		cloneHooks = {},
		TagAdded = Signal.new(world.scheduler, "TagAdded"),
		TagRemoved = Signal.new(world.scheduler, "TagRemoved"),
		warnedOnce = {},
		unknownSeen = {},
		stubs = {},
		NIL = NILV,
	}

	local function db()
		return world.classes
	end

	function lib.classDef(className)
		local d = db()
		if d then
			return d.get(className)
		end
		return nil
	end

	function lib.superOf(className)
		if className == "Instance" then
			return nil
		end
		local def = lib.classDef(className)
		if def then
			return def.super or "Instance"
		end
		return BUILTIN_SUPER[className] or "Instance"
	end

	function lib.isA(className, ancestor): boolean
		if ancestor == "Instance" then
			return true
		end
		local d = db()
		if d and d.get(className) then
			return d.isA(className, ancestor)
		end
		local c = className
		local guard = 0
		while c and guard < 64 do
			if c == ancestor then
				return true
			end
			c = lib.superOf(c)
			guard = guard + 1
		end
		return false
	end

	local function regLocal(kind, className, tbl)
		lib[kind][className] = lib[kind][className] or {}
		for k, v in pairs(tbl) do
			lib[kind][className][k] = v
		end
		lib.version = lib.version + 1
	end
	function lib.registerMethods(className, t)
		regLocal("methods", className, t)
	end
	function lib.registerGetters(className, t)
		regLocal("getters", className, t)
	end
	function lib.registerSetters(className, t)
		regLocal("setters", className, t)
	end
	function lib.registerEvents(className, names)
		local t = {}
		for _, n in ipairs(names) do
			t[n] = true
		end
		regLocal("events", className, t)
	end
	function lib.registerInit(className, fn)
		lib.inits[className] = lib.inits[className] or {}
		table.insert(lib.inits[className], fn)
		lib.version = lib.version + 1
	end

	-- resolve(kind, className, key) -> value | nil, walking the inheritance chain; per-world beats global.
	function lib.resolve(kind, className, key)
		local v = lib.version * 100000 + globalVersion
		if v ~= lib.seenVersion then
			lib.cache = {}
			lib.seenVersion = v
		end
		local ck = lib.cache[kind]
		if ck == nil then
			ck = {}
			lib.cache[kind] = ck
		end
		local cc = ck[className]
		if cc == nil then
			cc = {}
			ck[className] = cc
		end
		local hit = cc[key]
		if hit ~= nil then
			return hit or nil
		end
		local found = false
		local c = className
		while c do
			local t = lib[kind][c]
			if t and t[key] ~= nil then
				found = t[key]
				break
			end
			t = GLOBAL[kind][c]
			if t and t[key] ~= nil then
				found = t[key]
				break
			end
			c = lib.superOf(c)
		end
		cc[key] = found
		return found or nil
	end

	function lib.isEvent(className, key): boolean
		if CORE_EVENTS[key] then
			return true
		end
		if lib.resolve("events", className, key) then
			return true
		end
		local def = lib.classDef(className)
		if def then
			return def.events[key] == true
		end
		return COMMON_EVENTS[key] == true
	end

	function lib.unknown(kind, className, member)
		local strict = world.strict or "warn"
		if strict == "off" then
			return
		end
		local key = kind .. "|" .. tostring(className) .. "|" .. tostring(member)
		if strict == "error" then
			if kind == "class" then
				error("Unable to create an Instance of type \"" .. tostring(className) .. "\"", 4)
			end
			error(tostring(member) .. " is not a valid member of " .. tostring(className), 4)
		end
		if lib.unknownSeen[key] then
			return
		end
		lib.unknownSeen[key] = true
		table.insert(world.report.unknown, { kind = kind, class = className, member = member, where = callerWhere() })
	end

	function lib.warnOnce(key, msg)
		if lib.warnedOnce[key] then
			return
		end
		lib.warnedOnce[key] = true
		world:_warn(msg)
	end

	function lib.defaultFor(rec, key)
		local def = lib.classDef(rec.class)
		if def then
			local p = def.props[key]
			if p then
				return p.default
			end
			return nil
		end
		if key == "Value" then
			return VALUE_DEFAULTS[rec.class]
		end
		return COMMON_DEFAULTS[key]
	end

	function lib.create(className: string)
		local p = newproxy(true)
		local mt = getmetatable(p)
		mt.__index = Instance._index
		mt.__newindex = Instance._newindex
		mt.__tostring = Instance._tostring
		mt.__type = "Instance"
		local rec = {
			proxy = p, class = className, name = className, parent = nil, children = {}, props = {}, attrs = {},
			tags = {}, signals = nil, destroyed = false, locked = false, archivable = true, lib = lib, internal = {},
		}
		REC[p] = rec
		do -- client-local instance (see viewerOf)
			local s = world and world.scheduler
			if s and s:isManaged() then
				local realm = s:currentRealm()
				if type(realm) == "string" and string.sub(realm, 1, 7) == "client:" then
					rec.localRealm = realm
				end
			end
		end
		-- init hooks, root class first
		local chain = {}
		local c = className
		while c do
			table.insert(chain, 1, c)
			c = lib.superOf(c)
		end
		for _, cls in ipairs(chain) do
			local g = GLOBAL.inits[cls]
			if g then
				for _, fn in ipairs(g) do
					fn(p, world)
				end
			end
			local l = lib.inits[cls]
			if l then
				for _, fn in ipairs(l) do
					fn(p, world)
				end
			end
		end
		return p
	end

	-- Game-facing Instance.new.
	function lib.new(className, parent)
		if type(className) ~= "string" then
			error("invalid argument #1 to 'new' (string expected, got " .. typeof(className) .. ")", 2)
		end
		local d = db()
		if d then
			local def = d.get(className)
			if def == nil then
				lib.unknown("class", className, nil)
			elseif def.service or def.creatable == false then
				error("Unable to create an Instance of type \"" .. className .. "\"", 2)
			end
		elseif SERVICE_NAMES[className] or className == "DataModel" then
			error("Unable to create an Instance of type \"" .. className .. "\"", 2)
		end
		local inst = lib.create(className)
		if parent ~= nil then
			lib.warnOnce("Instance.new parent", "Instance.new(className, parent) is deprecated: set Parent last (" .. callerWhere() .. ")")
			Instance._newindex(inst, "Parent", parent)
		end
		return inst
	end

	lib.is = isInstance
	lib.rec = function(v)
		return REC[v]
	end
	lib.fullName = function(inst)
		return fullName(REC[inst])
	end
	lib.descendants = function(inst)
		return visibleDescendants(REC[inst])
	end
	lib.findChild = function(inst, name)
		return findChild(REC[inst], name)
	end
	lib.signal = function(inst, name)
		return getSignal(REC[inst], name)
	end
	lib.fire = function(inst, name, ...)
		fire(REC[inst], name, ...)
	end
	lib.rawSet = function(inst, key, value)
		Instance.rawSet(inst, key, value)
	end
	lib.rawGet = function(inst, key)
		local v = REC[inst].props[key]
		if v == NILV then
			return nil
		end
		return v
	end
	lib.propertySignal = function(inst, key)
		return keyedSignal(REC[inst], "propSignals", key)
	end
	return lib
end

---------------------------------------------------------------- property storage + change signals
local function propChanged(rec, key, value, old)
	local hooks = rec.lib.propHooks
	if hooks and #hooks > 0 then
		for _, hook in ipairs(hooks) do
			hook(rec.proxy, key, old, value)
		end
	end
	if rec.lib.isA(rec.class, "ValueBase") then
		if key == "Value" then
			fire(rec, "Changed", value)
		end
	else
		fire(rec, "Changed", key)
	end
	fireKeyed(rec, "propSignals", key)
end

function Instance.rawSet(inst, key, value)
	local rec = REC[inst]
	local raw = rec.props[key]
	local old
	if raw == nil then
		old = rec.lib.defaultFor(rec, key)
	elseif raw ~= NILV then
		old = raw
	end
	if value == nil then
		rec.props[key] = NILV
	else
		rec.props[key] = value
	end
	if old ~= value or raw == nil and value ~= old then
		propChanged(rec, key, value, old)
	end
end

---------------------------------------------------------------- parenting
local function isDescendantOf(p, ancestor)
	local r = REC[p]
	local a = r and r.parent
	while a do
		if a == ancestor then
			return true
		end
		a = REC[a].parent
	end
	return false
end

local function setParent(rec, newParent, level)
	level = level or 3
	if newParent ~= nil and not isInstance(newParent) then
		error("Unable to assign property Parent. Object expected, got " .. DataTypes.typeof(newParent), level)
	end
	if rec.locked then
		local cur = rec.parent and REC[rec.parent].name or "NULL"
		local nxt = newParent and REC[newParent].name or "NULL"
		error("The Parent property of " .. rec.name .. " is locked, current parent: " .. cur .. ", new parent " .. nxt, level)
	end
	if newParent == rec.parent then
		return
	end
	local p = rec.proxy
	if newParent == p then
		error("Attempt to set " .. fullName(rec) .. " as its own parent", level)
	end
	if newParent and isDescendantOf(newParent, p) then
		error("Attempt to set parent of " .. fullName(rec) .. " to " .. fullName(REC[newParent]) .. " would result in circular reference", level)
	end
	local old = rec.parent
	local descs = nil
	local function getDescs()
		if descs == nil then
			descs = descendants(rec)
		end
		return descs
	end
	if old then
		local a = old
		while a do
			local arec = REC[a]
			if arec.signals and arec.signals.DescendantRemoving then
				fire(arec, "DescendantRemoving", p)
				for _, d in ipairs(getDescs()) do
					fire(arec, "DescendantRemoving", d)
				end
			end
			a = arec.parent
		end
		local orec = REC[old]
		for i, c in ipairs(orec.children) do
			if c == p then
				table.remove(orec.children, i)
				break
			end
		end
	end
	rec.parent = newParent
	if newParent then
		table.insert(REC[newParent].children, p)
	end
	propChanged(rec, "Parent", newParent, old)
	fire(rec, "AncestryChanged", p, newParent)
	for _, d in ipairs(getDescs()) do
		fire(REC[d], "AncestryChanged", p, newParent)
	end
	if old then
		fire(REC[old], "ChildRemoved", p)
	end
	if newParent then
		fire(REC[newParent], "ChildAdded", p)
		local a = newParent
		while a do
			local arec = REC[a]
			if arec.signals and arec.signals.DescendantAdded then
				fire(arec, "DescendantAdded", p)
				for _, d in ipairs(getDescs()) do
					fire(arec, "DescendantAdded", d)
				end
			end
			a = arec.parent
		end
	end
	for _, hook in ipairs(rec.lib.parentHooks) do
		hook(p, old, newParent)
	end
end
Instance.setParent = function(inst, parent)
	setParent(REC[inst], parent, 3)
end

---------------------------------------------------------------- built-in methods (class "Instance")
local M = {}

local function destroy(p)
	local rec = REC[p]
	if rec.destroyed then
		return
	end
	rec.destroyed = true
	fire(rec, "Destroying")
	if rec.parent ~= nil then
		rec.locked = false
		setParent(rec, nil, 4)
	end
	rec.locked = true
	local kids = table.clone(rec.children)
	for _, c in ipairs(kids) do
		destroy(c)
	end
	for _, hook in ipairs(rec.lib.destroyHooks) do
		hook(p)
	end
	if rec.signals then
		for _, s in pairs(rec.signals) do
			Signal.disconnectAll(s)
		end
	end
	for _, field in ipairs({ "propSignals", "attrSignals" }) do
		if rec[field] then
			for _, s in pairs(rec[field]) do
				Signal.disconnectAll(s)
			end
		end
	end
end

function M.Destroy(self)
	destroy(self)
end

function M.Remove(self)
	self.Parent = nil
end

function M.ClearAllChildren(self)
	for _, c in ipairs(table.clone(REC[self].children)) do
		destroy(c)
	end
end

function M.Clone(self)
	local rec = REC[self]
	if not rec.archivable then
		return nil
	end
	local lib = rec.lib
	local map = {}
	local made = {}
	local function cloneRec(src)
		local c = lib.create(src.class)
		local crec = REC[c]
		map[src.proxy] = c
		table.insert(made, crec)
		crec.name = src.name
		for k, v in pairs(src.props) do
			crec.props[k] = v
		end
		for k, v in pairs(src.attrs) do
			crec.attrs[k] = v
		end
		crec.tags = table.clone(src.tags)
		crec.file = src.file
		for _, hook in ipairs(lib.cloneHooks) do
			hook(src.proxy, c)
		end
		for _, child in ipairs(src.children) do
			local chrec = REC[child]
			if chrec.archivable then
				local cc = cloneRec(chrec)
				REC[cc].parent = c
				table.insert(crec.children, cc)
			end
		end
		return c
	end
	local root = cloneRec(rec)
	for _, crec in ipairs(made) do
		for k, v in pairs(crec.props) do
			if map[v] then
				crec.props[k] = map[v]
			end
		end
	end
	for _, crec in ipairs(made) do
		for _, tag in ipairs(crec.tags) do
			Signal.fire(lib.TagAdded, crec.proxy, tag)
		end
	end
	return root
end

function M.FindFirstChild(self, name, recursive)
	local rec = REC[self]
	local c = findChild(rec, name)
	if c or not recursive then
		return c
	end
	for _, d in ipairs(visibleDescendants(rec)) do
		if REC[d].name == name then
			return d
		end
	end
	return nil
end

function M.FindFirstChildOfClass(self, className)
	for _, c in ipairs(visibleChildren(REC[self])) do
		if REC[c].class == className then
			return c
		end
	end
	return nil
end

function M.FindFirstChildWhichIsA(self, className, recursive)
	local rec = REC[self]
	local list = recursive and visibleDescendants(rec) or visibleChildren(rec)
	for _, c in ipairs(list) do
		local cr = REC[c]
		if rec.lib.isA(cr.class, className) then
			return c
		end
	end
	return nil
end

function M.FindFirstDescendant(self, name)
	for _, d in ipairs(visibleDescendants(REC[self])) do
		if REC[d].name == name then
			return d
		end
	end
	return nil
end

function M.FindFirstAncestor(self, name)
	local a = REC[self].parent
	while a do
		if REC[a].name == name then
			return a
		end
		a = REC[a].parent
	end
	return nil
end

function M.FindFirstAncestorOfClass(self, className)
	local a = REC[self].parent
	while a do
		if REC[a].class == className then
			return a
		end
		a = REC[a].parent
	end
	return nil
end

function M.FindFirstAncestorWhichIsA(self, className)
	local rec = REC[self]
	local a = rec.parent
	while a do
		if rec.lib.isA(REC[a].class, className) then
			return a
		end
		a = REC[a].parent
	end
	return nil
end

function M.GetChildren(self)
	return table.clone(visibleChildren(REC[self]))
end

function M.GetDescendants(self)
	return visibleDescendants(REC[self])
end

function M.GetFullName(self)
	return fullName(REC[self])
end

function M.IsA(self, className)
	local rec = REC[self]
	return rec.lib.isA(rec.class, className)
end

function M.IsAncestorOf(self, other)
	return isInstance(other) and isDescendantOf(other, self)
end

function M.IsDescendantOf(self, other)
	return isInstance(other) and isDescendantOf(self, other)
end

function M.GetDebugId(self)
	return "RBX" .. tostring(self)
end

function M.GetActor()
	return nil
end

function M.WaitForChild(self, name, timeout)
	local rec = REC[self]
	local found = findChild(rec, name)
	if found then
		return found
	end
	local world = rec.lib.world
	local sched = world.scheduler
	local co = sched:yieldable("WaitForChild")
	local done = false
	local conn, timer, warnTimer
	local function finish(v)
		if done then
			return
		end
		done = true
		conn:Disconnect()
		if timer then
			sched:cancel(timer)
		end
		if warnTimer then
			sched:cancel(warnTimer)
		end
		sched:resume(co, v)
	end
	conn = getSignal(rec, "ChildAdded"):Connect(function(child)
		if REC[child].name == name and not hiddenFrom(REC[child], viewerOf(rec)) then
			finish(child)
		end
	end)
	if timeout ~= nil then
		timer = sched:delay(tonumber(timeout) or 0, function()
			finish(nil)
		end)
	else
		warnTimer = sched:delay(5, function()
			if not done then
				world:_warn("Infinite yield possible on '" .. fullName(rec) .. ":WaitForChild(\"" .. tostring(name) .. "\")'")
			end
		end)
	end
	return coroutine.yield()
end

function M.GetAttribute(self, name)
	return REC[self].attrs[name]
end

function M.GetAttributes(self)
	return table.clone(REC[self].attrs)
end

function M.SetAttribute(self, name, value)
	if type(name) ~= "string" then
		error("invalid argument #1 to 'SetAttribute' (string expected, got " .. typeof(name) .. ")", 2)
	end
	if #name == 0 or #name > 100 or not string.match(name, "^[%w_]+$") or string.sub(name, 1, 3) == "RBX" then
		error("Attribute name '" .. name .. "' is invalid", 2)
	end
	if value ~= nil then
		local t = DataTypes.typeof(value)
		if not ATTR_TYPES[t] then
			error("Unable to set attribute '" .. name .. "': " .. t .. " is not a supported attribute type", 2)
		end
	end
	local rec = REC[self]
	if rec.attrs[name] == value then
		return
	end
	rec.attrs[name] = value
	fire(rec, "AttributeChanged", name)
	fireKeyed(rec, "attrSignals", name)
end

function M.GetAttributeChangedSignal(self, name)
	return keyedSignal(REC[self], "attrSignals", name)
end

function M.GetPropertyChangedSignal(self, prop)
	local rec = REC[self]
	local def = rec.lib.classDef(rec.class)
	if def and not def.props[prop] and prop ~= "Name" and prop ~= "Parent" and prop ~= "Archivable" then
		rec.lib.unknown("prop", rec.class, prop)
	end
	return keyedSignal(rec, "propSignals", prop)
end

function M.AddTag(self, tag)
	local rec = REC[self]
	if table.find(rec.tags, tag) then
		return
	end
	table.insert(rec.tags, tag)
	Signal.fire(rec.lib.TagAdded, self, tag)
end

function M.RemoveTag(self, tag)
	local rec = REC[self]
	local i = table.find(rec.tags, tag)
	if i then
		table.remove(rec.tags, i)
		Signal.fire(rec.lib.TagRemoved, self, tag)
	end
end

function M.HasTag(self, tag)
	return table.find(REC[self].tags, tag) ~= nil
end

function M.GetTags(self)
	return table.clone(REC[self].tags)
end

GLOBAL.methods.Instance = M

---------------------------------------------------------------- DataModel / ServiceProvider
local SP = {}
function SP.GetService(self, name)
	local rec = REC[self]
	local world = rec.lib.world
	if type(name) ~= "string" then
		error("invalid argument #1 to 'GetService' (string expected)", 2)
	end
	local s = world.services[name]
	if s then
		return s
	end
	local d = world.classes
	if d then
		if not (d.services and d.services[name]) then
			local def = d.get(name)
			if not (def and def.service) then
				error("'" .. name .. "' is not a valid Service name", 2)
			end
		end
	end
	return world:_createService(name)
end
function SP.FindService(self, name)
	return REC[self].lib.world.services[name]
end
GLOBAL.methods.ServiceProvider = SP

local DM = {}
function DM.BindToClose(self, fn)
	if type(fn) ~= "function" then
		error("invalid argument #1 to 'BindToClose' (function expected)", 2)
	end
	table.insert(REC[self].lib.world.closeCallbacks, fn)
end
function DM.IsLoaded()
	return true
end
function DM.GetJobsInfo()
	return {}
end
GLOBAL.methods.DataModel = DM

---------------------------------------------------------------- metamethods
local function typeMatches(ptype, value)
	if ptype == nil or ptype == "any" or ptype == "Variant" then
		return true, value
	end
	if string.sub(ptype, 1, 9) == "EnumItem:" then
		ptype = "Enum." .. string.sub(ptype, 10) -- both spellings name an enum-typed property
	end
	local tv = DataTypes.typeof(value)
	if ptype == "number" or ptype == "int" or ptype == "int64" or ptype == "float" or ptype == "double" then
		if tv == "number" then
			return true, value
		end
		if tv == "string" and tonumber(value) then
			return true, tonumber(value)
		end
		return false
	elseif ptype == "string" or ptype == "Content" or ptype == "ContentId" then
		if tv == "string" then
			return true, value
		end
		if tv == "number" then
			return true, tostring(value)
		end
		return false
	elseif ptype == "boolean" or ptype == "bool" then
		return tv == "boolean", value
	elseif ptype == "Instance" or ptype == "Object" or string.sub(ptype, 1, 9) == "Instance:" then
		return value == nil or tv == "Instance", value
	elseif ptype == "EnumItem" or string.sub(ptype, 1, 5) == "Enum." then
		if tv == "EnumItem" then
			if string.sub(ptype, 1, 5) == "Enum." then
				return value.EnumType == DataTypes.Enum[string.sub(ptype, 6)], value
			end
			return true, value
		end
		if (tv == "string" or tv == "number") and string.sub(ptype, 1, 5) == "Enum." then
			local e = DataTypes.Enum[string.sub(ptype, 6)]
			local item = tv == "string" and e:FromName(value) or e:FromValue(value)
			return item ~= nil, item
		end
		return false
	elseif ptype == "function" then
		return value == nil or tv == "function", value
	end
	if value == nil then
		return true, value
	end
	return tv == ptype, value
end

function Instance._index(p, key)
	local rec = REC[p]
	if key == "Name" then
		return rec.name
	elseif key == "Parent" then
		return rec.parent
	elseif key == "ClassName" then
		return rec.class
	elseif key == "Archivable" then
		return rec.archivable
	end
	local lib = rec.lib
	local g = lib.resolve("getters", rec.class, key)
	if g then
		return g(p)
	end
	local pv = rec.props[key]
	if pv ~= nil then
		if pv == NILV then
			return nil
		end
		return pv
	end
	local def = lib.classDef(rec.class)
	if def and def.props[key] then
		return def.props[key].default
	end
	if type(key) == "string" then
		local c = findChild(rec, key)
		if c then
			return c
		end
	end
	local m = lib.resolve("methods", rec.class, key)
	if m then
		return m
	end
	if lib.isEvent(rec.class, key) then
		return getSignal(rec, key)
	end
	if def == nil then
		return lib.defaultFor(rec, key)
	end
	if def.methods[key] then
		local sk = rec.class .. "." .. tostring(key)
		local stub = lib.stubs[sk]
		if stub == nil then
			stub = function()
				local u = lib.world.report.unimplemented
				u[sk] = (u[sk] or 0) + 1
				return nil
			end
			lib.stubs[sk] = stub
		end
		return stub
	end
	if lib.world.strict == "error" then
		error(tostring(key) .. " is not a valid member of " .. rec.class .. " \"" .. fullName(rec) .. "\"", 2)
	end
	lib.unknown("member", rec.class, key)
	return nil
end

function Instance._newindex(p, key, value)
	local rec = REC[p]
	if key == "Parent" then
		setParent(rec, value, 3)
		return
	elseif key == "Name" then
		if type(value) == "number" then
			value = tostring(value)
		end
		if type(value) ~= "string" then
			error("Unable to assign property Name. string expected, got " .. DataTypes.typeof(value), 2)
		end
		if rec.name ~= value then
			local oldName = rec.name
			rec.name = value
			propChanged(rec, "Name", value, oldName)
		end
		return
	elseif key == "ClassName" then
		error("Unable to assign property ClassName. Property is read only", 2)
	elseif key == "Archivable" then
		local v = value and true or false
		if rec.archivable ~= v then
			rec.archivable = v
			propChanged(rec, "Archivable", v, not v)
		end
		return
	end
	local lib = rec.lib
	local s = lib.resolve("setters", rec.class, key)
	if s then
		s(p, value)
		return
	end
	local def = lib.classDef(rec.class)
	if def then
		local pdef = def.props[key]
		if pdef == nil then
			if lib.world.strict == "error" then
				error(tostring(key) .. " is not a valid member of " .. rec.class .. " \"" .. fullName(rec) .. "\"", 2)
			end
			lib.unknown("prop", rec.class, key)
		elseif pdef.readonly then
			error("Unable to assign property " .. tostring(key) .. ". Property is read only", 2)
		else
			local ok, coerced = typeMatches(pdef.type, value)
			if not ok then
				error("Unable to assign property " .. tostring(key) .. ". " .. tostring(pdef.type) .. " expected, got " .. DataTypes.typeof(value), 2)
			end
			value = coerced
		end
	elseif type(key) == "string" and (lib.resolve("methods", rec.class, key) or lib.isEvent(rec.class, key)) then
		error("Unable to assign property " .. key .. ". Property is read only", 2)
	end
	Instance.rawSet(p, key, value)
end

function Instance._tostring(p)
	return REC[p].name
end

Instance.fullName = function(inst)
	return fullName(REC[inst])
end
Instance.NIL = NILV

return Instance
