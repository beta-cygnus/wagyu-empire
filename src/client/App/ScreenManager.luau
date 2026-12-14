--!strict
-- ScreenManager (G9b): app.Screens and the screen module contract (design/specs/G9b_App.md §6).
-- Lazy build, one main screen at a time, an overlay stack (ordinary / ceremony FIFO / pass-through), window
-- chrome, open / close animation, throttled update (<= 5/s, only for relevant slices), tick, badges (<= 2/s),
-- unlock evaluation with the HUD "NEW" pulse, back / Esc / gamepad B, L1 / R1, gamepad focus, auto-open pass.
-- Every call into a screen module is error-isolated; a callback that yields is treated as returned.

local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Core = Shared:WaitForChild("Core")
local Unlocks = require(Core:WaitForChild("Unlocks"))
local Requirements = require(Core:WaitForChild("Requirements"))

local AppLogic = require(script.Parent.AppLogic)
local HudData = require(script.Parent.HudData)
local Layers = require(script.Parent.Layers)
local SafeSignal = require(script.Parent.SafeSignal)
local ScreenDefaults = require(script.Parent.ScreenDefaults)
local UiBits = require(script.Parent.UiBits)
local Window = require(script.Parent.Window)

local ScreenManager = {}

local UPDATE_INTERVAL = 0.2
local BADGE_INTERVAL = 0.5
local CEREMONY_CAP = 8
local MAX_ERRORS = 3
local MAIN_SCRIM = 0.65 -- transparency (35 % ink)
local OVERLAY_SCRIM = 0.45 -- transparency (55 % ink)
local AUTO_OPEN_WAIT = 180

type Entry = {
	id: string,
	module: any,
	title: string,
	shortTitle: string?,
	icon: string,
	order: number,
	hasButton: boolean,
	layer: string,
	modal: boolean,
	queue: boolean,
	closable: boolean,
	chrome: boolean,
	maxSize: Vector2,
	hideHud: boolean,
	slices: { [string]: boolean }?,
	lockedText: string,
	autoOpen: any,
	controller: any?,
	window: Window.Window?,
	container: Frame?,
	scrim: TextButton?,
	open: boolean,
	errors: number,
	pending: { [string]: boolean },
	pendingAll: boolean,
	lastUpdate: number,
	unlocked: boolean,
	isNew: boolean,
	badge: (number | boolean)?,
	titleOverride: string?,
	iconOverride: string?,
}

export type Controller = {
	api: any,
	register: (module: any, scriptName: string) -> boolean,
	evaluateUnlocks: (announce: boolean) -> (),
	pushButtons: () -> (),
	initModules: () -> (),
	autoOpenPass: () -> (),
	onPrestige: () -> (),
	backFallback: () -> boolean,
	entryCount: () -> number,
}

local function unlockMet(state: any, unlock: any): boolean
	if unlock == nil then
		return true
	end
	if state == nil then
		return false
	end
	if type(unlock) == "string" then
		return Unlocks.has(state, unlock)
	end
	if type(unlock) == "table" then
		local ok, met = pcall(Requirements.met, state, unlock)
		return ok and met == true
	end
	return false
end

-- Calls fn in a fresh thread; returns ("ok" | "error" | "yielded", result).
local function safeCall(label: string, fn: (...any) -> ...any, ...: any): (string, any)
	local done = false
	local ok = false
	local result: any = nil
	task.spawn(function(...: any)
		local packed = table.pack(xpcall(fn, debug.traceback, ...))
		done = true
		ok = packed[1]
		result = packed[2]
		if not ok then
			warn(`[App] {label} failed: {tostring(result)}`)
		end
	end, ...)
	if not done then
		warn(`[App] {label} yielded; it is treated as returned (callbacks must not yield)`)
		return "yielded", nil
	end
	return if ok then "ok" else "error", result
end

function ScreenManager.new(app: any, layers: Layers.LayerSet, hud: any, input: any, settingsCtl: any): Controller
	local theme = app.Theme
	local entries: { [string]: Entry } = {}
	local mainId: string? = nil
	local overlayStack: { string } = {} -- modal overlays (ordinary + ceremony), newest last
	local passThrough: { string } = {}
	local ceremonyQueue: { { id: string, params: any } } = {}
	local ceremonyCurrent: string? = nil
	local ceremoniesHeld = true -- released by the boot auto-open pass
	local depth = 0
	local deferred: { () -> () } = {}
	local zCounter = 10
	local badgeDirty = true
	local unlockDirty = true
	local booted = false
	local changed = SafeSignal.new("Screens.changed")
	local lastFocusedButton: string? = nil

	------------------------------------------------------------------------------------------ helpers
	local function call(label: string, fn: any, ...: any): (string, any)
		depth += 1
		local status, result = safeCall(label, fn, ...)
		depth -= 1
		if depth == 0 and #deferred > 0 then
			local queue = deferred
			deferred = {}
			for _, op in queue do
				op()
			end
		end
		return status, result
	end

	local function guard(op: () -> ()): boolean
		if depth > 0 then
			table.insert(deferred, op)
			return true
		end
		return false
	end

	local mainScrim = UiBits.new("TextButton", {
		Name = "MainScrim",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = UiBits.color(theme, "ink"),
		BackgroundTransparency = MAIN_SCRIM,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		Active = true, -- sinks world taps behind a main screen (G13b)
		Selectable = false,
		Parent = layers.scrim,
	}) :: TextButton

	local function sortedEntries(): { Entry }
		local list = {}
		for _, e in entries do
			table.insert(list, e)
		end
		table.sort(list, AppLogic.screenLess)
		return list
	end

	local function infoOf(e: Entry): any
		return {
			id = e.id,
			title = e.title,
			icon = e.icon,
			order = e.order,
			layer = e.layer,
			hasButton = e.hasButton,
			unlocked = e.unlocked,
			open = e.open,
			isNew = e.isNew,
		}
	end

	local open: (id: string, params: any?) -> ()
	local close: (id: string?) -> ()
	local enqueue: (id: string, params: any?) -> ()

	local function pushButtons()
		local list = {}
		for _, e in entries do
			if e.hasButton and e.unlocked then
				local id = e.id
				table.insert(list, {
					id = id,
					icon = e.icon,
					title = e.title,
					shortTitle = e.shortTitle,
					order = e.order,
					badge = e.badge,
					isNew = e.isNew,
					onActivated = function()
						app.Screens.toggle(id)
					end,
				})
			end
		end
		hud.setScreenButtons(list)
	end

	------------------------------------------------------------------------------------------ geometry
	local function layoutEntry(e: Entry)
		local w = e.window
		if w == nil then
			return
		end
		local compact = app.Device.isCompact()
		local vp = app.Device.viewport()
		local pos: Vector2
		local size: Vector2
		if e.layer == "main" then
			local margin = if compact then 4 else 8
			local top = hud.topBarHeight() + margin
			local left = 8 + hud.railWidth() + margin
			local slotPos = Vector2.new(left, top)
			local slotSize = Vector2.new(math.max(120, vp.X - left - margin), math.max(120, vp.Y - top - margin))
			if e.chrome then
				size = Vector2.new(math.min(slotSize.X, e.maxSize.X), math.min(slotSize.Y, e.maxSize.Y))
				pos = slotPos + (slotSize - size) / 2
			else
				size = slotSize
				pos = slotPos
			end
		elseif e.chrome then
			local margin = if compact then 8 else 16
			local slotSize = Vector2.new(math.max(120, vp.X - margin * 2), math.max(120, vp.Y - margin * 2))
			size = Vector2.new(math.min(slotSize.X, e.maxSize.X), math.min(slotSize.Y, e.maxSize.Y))
			pos = Vector2.new(margin, margin) + (slotSize - size) / 2
			-- never under Roblox's own top-bar buttons (STUDIO round C)
			local band = if type(hud.topBand) == "function" then hud.topBand() else nil
			local r = AppLogic.avoidBand(pos.X, pos.Y, size.X, size.Y, vp.Y, band, margin)
			pos = Vector2.new(r.x, r.y)
			size = Vector2.new(r.w, r.h)
		else
			size = vp
			pos = Vector2.zero
		end
		w.layout(pos, size, compact)
	end

	local function relayoutAll()
		for _, e in entries do
			if e.window then
				layoutEntry(e)
			end
		end
	end

	------------------------------------------------------------------------------------------ discard
	local function discard(e: Entry)
		local ctl = e.controller
		e.controller = nil
		e.errors = 0
		if ctl and type(ctl.destroy) == "function" then
			call("destroy " .. e.id, ctl.destroy)
		end
		if e.window then
			e.window.destroy()
			e.window = nil
		end
		if e.container then
			e.container:Destroy()
			e.container = nil
			e.scrim = nil
		end
	end

	local function recordError(e: Entry, status: string)
		if status == "error" then
			e.errors += 1
			if e.errors >= MAX_ERRORS then
				warn(`[App] screen {e.id} failed {MAX_ERRORS} times in a row; it is rebuilt on its next open`)
				local id = e.id
				task.defer(function()
					local entry = entries[id]
					if entry then
						if entry.open then
							close(id)
						end
						discard(entry)
					end
				end)
			end
		elseif status == "ok" then
			e.errors = 0
		end
	end

	local function runUpdate(e: Entry, changedSlices: { [string]: boolean }?)
		local ctl = e.controller
		local state = app.State.get()
		if ctl == nil or state == nil then
			return
		end
		e.pending = {}
		e.pendingAll = false
		e.lastUpdate = os.clock()
		local status = call("update " .. e.id, ctl.update, state, changedSlices)
		recordError(e, status)
	end

	------------------------------------------------------------------------------------------ chrome / state of the stack
	local function isBlocking(): boolean
		return mainId ~= nil or #overlayStack > 0
	end

	local function applyStack()
		mainScrim.Visible = mainId ~= nil
		hud.setMainOpen(mainId ~= nil)
		hud.setOpenId(mainId)
		local hideHud = false
		for _, e in entries do
			if e.open and e.hideHud then
				hideHud = true
			end
		end
		app.Hud.setVisible("screens.hideHud", not hideHud)
		pcall(function()
			GuiService.TouchControlsEnabled = not isBlocking()
		end)
	end

	local function ensureHost(e: Entry): boolean
		if e.window then
			return true
		end
		local id = e.id
		local w = Window.new(app, id, e.chrome, function()
			close(id)
		end)
		w.setTitle(e.titleOverride or e.title, e.iconOverride or e.icon)
		w.setClosable(e.closable)
		if e.layer == "main" then
			w.frame.Parent = layers.screens
		else
			local container = UiBits.new("Frame", {
				Name = "Overlay_" .. id,
				BackgroundTransparency = 1,
				Size = UDim2.fromScale(1, 1),
				Visible = false,
				Active = false,
				Parent = layers.overlay,
			}) :: Frame
			if e.modal then
				local scrim = UiBits.new("TextButton", {
					Name = "Scrim",
					Text = "",
					AutoButtonColor = false,
					BackgroundColor3 = UiBits.color(theme, "ink"),
					BackgroundTransparency = OVERLAY_SCRIM,
					Position = UDim2.fromOffset(-600, -600),
					Size = UDim2.new(1, 1200, 1, 1200),
					Active = true, -- sinks world taps behind a modal overlay (G13b)
					Selectable = false,
					Parent = container,
				}) :: TextButton
				scrim.Activated:Connect(function()
					local entry = entries[id]
					if entry and entry.open and entry.closable and not entry.queue then
						close(id)
					end
				end)
				e.scrim = scrim
			end
			w.frame.Parent = container
			e.container = container
		end
		e.window = w
		layoutEntry(e)
		return true
	end

	local function mount(e: Entry): boolean
		local ctl = e.controller
		if ctl == nil then
			return false
		end
		ensureHost(e)
		local w = e.window :: Window.Window
		local root = ctl.root :: GuiObject
		root.AnchorPoint = Vector2.zero
		root.Position = UDim2.new()
		root.Size = UDim2.fromScale(1, 1)
		root:SetAttribute("ScreenId", e.id)
		if root.Parent ~= w.body then
			root.Parent = w.body
		end
		return true
	end

	local function focusOnOpen(e: Entry)
		if app.Input.mode() ~= "gamepad" then
			return
		end
		local ctl = e.controller
		local target: GuiObject? = nil
		if ctl and type(ctl.defaultFocus) == "function" then
			local status, result = call("defaultFocus " .. e.id, ctl.defaultFocus)
			if status == "ok" and typeof(result) == "Instance" and result:IsA("GuiObject") then
				target = result
			end
		end
		if target == nil and ctl then
			for _, d in (ctl.root :: Instance):GetDescendants() do
				if d:IsA("GuiObject") and d.Selectable and d.Visible then
					target = d
					break
				end
			end
		end
		if target then
			app.Input.focus(target)
		end
	end

	------------------------------------------------------------------------------------------ close
	local function closeEntry(e: Entry, animated: boolean)
		if not e.open then
			return
		end
		e.open = false
		if mainId == e.id then
			mainId = nil
		end
		local i = table.find(overlayStack, e.id)
		if i then
			table.remove(overlayStack, i)
		end
		local j = table.find(passThrough, e.id)
		if j then
			table.remove(passThrough, j)
		end
		local ctl = e.controller
		if ctl and type(ctl.onClose) == "function" then
			local status = call("onClose " .. e.id, ctl.onClose)
			recordError(e, status)
		end
		local reduced = app.Fx.reducedMotion()
		if e.window then
			e.window.hide(animated and not reduced)
		end
		if e.container then
			local container = e.container
			if animated and not reduced then
				task.delay(0.1, function()
					if not e.open and e.container == container then
						container.Visible = false
					end
				end)
			else
				container.Visible = false
			end
		end
		e.titleOverride = nil
		e.iconOverride = nil
		if e.window then
			e.window.setTitle(e.title, e.icon)
		end
		app.Sound.play("ui.close")
		settingsCtl.flush()
		applyStack()
		changed:fire("closed", e.id)
		if app.Input.mode() == "gamepad" then
			local button = hud.resolveHint(lastFocusedButton or e.id)
			app.Input.focus(button)
		end
		if ceremonyCurrent == e.id then
			ceremonyCurrent = nil
			if not ceremoniesHeld and #ceremonyQueue > 0 then
				local nextItem = table.remove(ceremonyQueue, 1) :: { id: string, params: any }
				task.defer(enqueue, nextItem.id, nextItem.params)
			end
		end
	end

	------------------------------------------------------------------------------------------ open
	local function openNow(e: Entry, params: any)
		if e.open then
			-- retarget: onOpen(params) + update(state, nil), no animation
			local ctl = e.controller
			if ctl and type(ctl.onOpen) == "function" then
				local status = call("onOpen " .. e.id, ctl.onOpen, params)
				recordError(e, status)
			end
			runUpdate(e, nil)
			return
		end
		if e.controller == nil then
			local status, ctl = call("build " .. e.id, e.module.build, app)
			local valid = status == "ok"
				and type(ctl) == "table"
				and typeof(ctl.root) == "Instance"
				and (ctl.root :: Instance):IsA("GuiObject")
				and type(ctl.update) == "function"
				and type(ctl.destroy) == "function"
			if not valid then
				if status == "ok" then
					warn(`[App] screen {e.id}: build must return a table with root (GuiObject), update and destroy`)
				end
				app.Toasts.show("That screen is unavailable right now.", "error")
				app.Sound.play("ui.error")
				return
			end
			e.controller = ctl
			e.errors = 0
		end
		if e.layer == "main" then
			if mainId ~= nil and mainId ~= e.id then
				local current = entries[mainId]
				if current then
					closeEntry(current, false)
				end
			end
			for _, oid in table.clone(overlayStack) do
				local o = entries[oid]
				if o and not o.queue then
					closeEntry(o, false)
				end
			end
			mainId = e.id
		elseif e.modal then
			table.insert(overlayStack, e.id)
		else
			table.insert(passThrough, e.id)
		end
		if not mount(e) then
			return
		end
		e.open = true
		if e.isNew then
			e.isNew = false
			pushButtons()
		end
		if e.container then
			zCounter += 1
			e.container.ZIndex = if e.modal then zCounter else 100000
			e.container.Visible = true
		end
		local ctl = e.controller
		if ctl and type(ctl.onOpen) == "function" then
			local status = call("onOpen " .. e.id, ctl.onOpen, params)
			recordError(e, status)
		end
		if e.open then
			runUpdate(e, nil)
		end
		if not e.open then
			return -- closed from inside its own callbacks
		end
		local w = e.window
		if w then
			w.show(not app.Fx.reducedMotion())
		end
		app.Sound.play("ui.open")
		applyStack()
		focusOnOpen(e)
		changed:fire("opened", e.id)
	end

	enqueue = function(id: string, params: any?)
		if guard(function()
			enqueue(id, params)
		end) then
			return
		end
		local e = entries[id]
		if e == nil then
			warn(`[App] Screens.enqueue: unknown screen "{tostring(id)}"`)
			return
		end
		if e.layer ~= "overlay" or not e.queue then
			open(id, params)
			return
		end
		if not e.unlocked then
			app.Toasts.show(e.lockedText, "warn")
			app.Sound.play("ui.error")
			return
		end
		-- one ceremony at a time, FIFO; a second entry for the open ceremony waits too, so every dequeued entry
		-- gets its own onOpen (GradeReveal: one controller, many reveals). Exact duplicates are queued once.
		if AppLogic.ceremonyMustWait(ceremoniesHeld, ceremonyCurrent) then
			AppLogic.ceremonyPush(ceremonyQueue, id, params, CEREMONY_CAP)
			return
		end
		ceremonyCurrent = id
		openNow(e, params)
		if not e.open and ceremonyCurrent == id then
			ceremonyCurrent = nil
		end
	end

	open = function(id: string, params: any?)
		if guard(function()
			open(id, params)
		end) then
			return
		end
		local e = entries[id]
		if e == nil then
			warn(`[App] Screens.open: unknown screen "{tostring(id)}"`)
			return
		end
		if not e.unlocked then
			app.Toasts.show(e.lockedText, "warn")
			app.Sound.play("ui.error")
			return
		end
		if e.layer == "overlay" and e.queue then
			enqueue(id, params) -- also while it is open: the new entry waits for the current one to close
			return
		end
		if e.hasButton then
			lastFocusedButton = id
		end
		openNow(e, params)
	end

	close = function(id: string?)
		if guard(function()
			close(id)
		end) then
			return
		end
		if id ~= nil then
			local e = entries[id]
			if e == nil then
				return
			end
			if e.open then
				-- closes the shown entry only; the next queued ceremony (same id included) starts after it
				closeEntry(e, true)
			else
				-- not shown: cancels its waiting entries
				AppLogic.ceremonyDrop(ceremonyQueue, id)
			end
			return
		end
		local topId = overlayStack[#overlayStack]
		if topId then
			local e = entries[topId]
			if e and e.closable then
				closeEntry(e, true)
			end
			return
		end
		if hud.drawerOpen() then
			hud.closeDrawer()
			return
		end
		if mainId then
			local e = entries[mainId]
			if e and e.closable then
				closeEntry(e, true)
			end
		end
	end

	------------------------------------------------------------------------------------------ api
	local api = {}
	api.changed = changed
	api.open = open
	api.close = close
	api.enqueue = enqueue

	function api.toggle(id: string, params: any?)
		if guard(function()
			api.toggle(id, params)
		end) then
			return
		end
		local e = entries[id]
		if e and e.open then
			close(id)
		else
			open(id, params)
		end
	end

	function api.isOpen(id: string): boolean
		local e = entries[id]
		return e ~= nil and e.open
	end

	function api.closeAll()
		if guard(api.closeAll) then
			return
		end
		table.clear(ceremonyQueue)
		for i = #overlayStack, 1, -1 do
			local e = entries[overlayStack[i]]
			if e then
				closeEntry(e, false)
			end
		end
		if mainId then
			local e = entries[mainId]
			if e then
				closeEntry(e, false)
			end
		end
		hud.closeDrawer()
	end

	function api.current(): string?
		return mainId
	end

	function api.top(): string?
		return overlayStack[#overlayStack] or mainId
	end

	api.isBlocking = isBlocking

	function api.has(id: string): boolean
		return entries[id] ~= nil
	end

	function api.isUnlocked(id: string): boolean
		local e = entries[id]
		return e ~= nil and e.unlocked
	end

	function api.info(id: string): any
		local e = entries[id]
		return if e then infoOf(e) else nil
	end

	function api.list(): { any }
		local out = {}
		for _, e in sortedEntries() do
			table.insert(out, infoOf(e))
		end
		return out
	end

	function api.setTitle(id: string, title: string?, icon: string?)
		local e = entries[id]
		if e == nil then
			return
		end
		e.titleOverride = title
		e.iconOverride = icon
		if e.window then
			e.window.setTitle(title or e.title, icon or e.icon)
		end
	end

	------------------------------------------------------------------------------------------ registration
	local function register(module: any, scriptName: string): boolean
		if type(module) ~= "table" then
			warn(`[App] screen module {scriptName} did not return a table; skipped`)
			return false
		end
		local id = if type(module.id) == "string" and module.id ~= "" then module.id else scriptName
		if type(module.build) ~= "function" then
			warn(`[App] screen module {scriptName} has no build function; skipped`)
			return false
		end
		if entries[id] then
			warn(`[App] duplicate screen id "{id}" ({scriptName}); skipped`)
			return false
		end
		local defaults = ScreenDefaults.byId[id]
		local function pick(field: string, fallback: any): any
			local v = module[field]
			if v ~= nil then
				return v
			end
			if defaults and (defaults :: any)[field] ~= nil then
				return (defaults :: any)[field]
			end
			return fallback
		end
		local ownOrder = if type(module.order) == "number" then module.order else 0
		local layer = pick("layer", "main")
		if layer ~= "main" and layer ~= "overlay" then
			layer = "main"
		end
		local maxSize = pick("maxSize", ScreenDefaults.DEFAULT_MAX_SIZE)
		if typeof(maxSize) ~= "Vector2" then
			maxSize = ScreenDefaults.DEFAULT_MAX_SIZE
		end
		local title = if type(module.title) == "string" then module.title else id
		local icon = if type(module.icon) == "string" then module.icon else "📋"
		local e: Entry = {
			id = id,
			module = module,
			title = title,
			shortTitle = if type(module.shortTitle) == "string" then module.shortTitle else nil,
			icon = icon,
			order = if defaults then defaults.order else ownOrder,
			hasButton = ownOrder > 0,
			layer = layer,
			modal = if layer == "overlay" then pick("modal", true) ~= false else true,
			queue = layer == "overlay" and pick("queue", false) == true,
			closable = pick("closable", true) ~= false,
			chrome = pick("chrome", layer == "main") == true,
			maxSize = maxSize,
			hideHud = module.hideHud == true,
			slices = if type(module.slices) == "table" then AppLogic.sliceSet(module.slices) else nil,
			lockedText = if type(module.lockedText) == "string" then module.lockedText else `🔒 {title} is not unlocked yet.`,
			autoOpen = pick("autoOpen", false),
			controller = nil,
			window = nil,
			container = nil,
			scrim = nil,
			open = false,
			errors = 0,
			pending = {},
			pendingAll = false,
			lastUpdate = 0,
			unlocked = unlockMet(app.State.get(), module.unlock),
			isNew = false,
			badge = nil,
			titleOverride = nil,
			iconOverride = nil,
		}
		if e.order <= 0 and e.hasButton then
			e.order = ownOrder
		end
		entries[id] = e
		return true
	end

	------------------------------------------------------------------------------------------ unlocks / badges
	local function evaluateUnlocks(announce: boolean)
		local state = app.State.get()
		if state == nil then
			return
		end
		local buttonsChanged = false
		local toPop: { string } = {}
		for _, e in sortedEntries() do
			local unlocked = unlockMet(state, e.module.unlock)
			if unlocked ~= e.unlocked then
				e.unlocked = unlocked
				if e.hasButton then
					buttonsChanged = true
				end
				if unlocked then
					if announce and e.hasButton then
						e.isNew = true
						table.insert(toPop, e.id)
						app.Toasts.show(string.format("%s %s unlocked!", e.icon, e.title), "reward")
					end
				else
					e.isNew = false
					if e.open then
						closeEntry(e, false)
					end
					for i = #ceremonyQueue, 1, -1 do
						if ceremonyQueue[i].id == e.id then
							table.remove(ceremonyQueue, i)
						end
					end
				end
			end
		end
		if buttonsChanged then
			pushButtons()
		end
		if #toPop > 0 then
			app.Sound.play("unlock.new")
			for _, id in toPop do
				task.defer(hud.popIn, id)
			end
		end
	end

	local function evaluateBadges()
		local state = app.State.get()
		if state == nil then
			return
		end
		local any = false
		for _, e in entries do
			if type(e.module.badge) == "function" then
				local status, value = call("badge " .. e.id, e.module.badge, state, app)
				local v = if status == "ok" then value else nil
				if type(v) ~= "number" and type(v) ~= "boolean" then
					v = nil
				end
				if v ~= e.badge then
					e.badge = v
					if e.hasButton then
						any = true
					end
				end
			end
		end
		if any then
			pushButtons()
		end
	end

	------------------------------------------------------------------------------------------ state + frame loop
	app.State.changed:connect(function(slices: { [string]: boolean }, full: boolean)
		badgeDirty = true
		if full or slices.unlocks or slices.stats or slices.runStats then
			unlockDirty = true
		end
		for _, e in entries do
			if e.open then
				if full then
					e.pendingAll = true
				elseif AppLogic.touches(e.slices, slices) then
					AppLogic.mergeSlices(e.pending, slices)
				end
			end
		end
		if unlockDirty and booted then
			unlockDirty = false
			evaluateUnlocks(true)
		end
	end)

	local lastBadge = 0
	RunService.Heartbeat:Connect(function(dt: number)
		local now = os.clock()
		for _, e in entries do
			if e.open and e.controller then
				if (e.pendingAll or next(e.pending) ~= nil) and now - e.lastUpdate >= UPDATE_INTERVAL then
					runUpdate(e, if e.pendingAll then nil else e.pending)
				end
				local ctl = e.controller
				if e.open and ctl and type(ctl.tick) == "function" then
					local status = call("tick " .. e.id, ctl.tick, dt)
					recordError(e, status)
				end
			end
		end
		if booted and badgeDirty and now - lastBadge >= BADGE_INTERVAL then
			badgeDirty = false
			lastBadge = now
			evaluateBadges()
		end
	end)

	app.Device.changed:connect(relayoutAll)
	hud.layoutChanged:connect(relayoutAll)
	app.Input.modeChanged:connect(function()
		for _, e in entries do
			if e.window then
				e.window.refreshHint()
			end
		end
	end)

	------------------------------------------------------------------------------------------ navigation
	local function backFallback(): boolean
		local topId = overlayStack[#overlayStack]
		if topId then
			local e = entries[topId]
			if e and e.closable then
				app.Sound.play("ui.back")
				closeEntry(e, true)
			end
			return true
		end
		if hud.drawerOpen() then
			hud.closeDrawer()
			return true
		end
		if mainId then
			local e = entries[mainId]
			if e and e.closable then
				app.Sound.play("ui.back")
				closeEntry(e, true)
			end
			return true
		end
		return false
	end
	input.setBackFallback(backFallback)

	local function mainIds(): { string }
		local ids = {}
		for _, e in sortedEntries() do
			if e.layer == "main" and e.hasButton and e.unlocked then
				table.insert(ids, e.id)
			end
		end
		return ids
	end

	app.Input.bind("App.CycleNext", { Enum.KeyCode.ButtonR1 }, function()
		if mainId and #overlayStack == 0 then
			local nextId = AppLogic.cycle(mainIds(), mainId, 1)
			if nextId and nextId ~= mainId then
				open(nextId)
			end
		end
	end, { whileBlocked = true })
	app.Input.bind("App.CyclePrev", { Enum.KeyCode.ButtonL1 }, function()
		if mainId and #overlayStack == 0 then
			local prevId = AppLogic.cycle(mainIds(), mainId, -1)
			if prevId and prevId ~= mainId then
				open(prevId)
			end
		end
	end, { whileBlocked = true })
	app.Input.bind("App.Rail", { Enum.KeyCode.ButtonY }, function()
		if #overlayStack == 0 then
			hud.focusRail()
		end
	end, { whileBlocked = true })
	app.Input.bind("App.MoreDrawer", { Enum.KeyCode.Tab }, function()
		if #overlayStack == 0 then
			hud.toggleDrawer()
		end
	end, { whileBlocked = true })

	mainScrim.Activated:Connect(function()
		if mainId then
			local e = entries[mainId]
			if e and e.closable then
				close(mainId)
			end
		end
	end)

	------------------------------------------------------------------------------------------ boot
	local function initModules()
		for _, e in sortedEntries() do
			if type(e.module.init) == "function" then
				call("init " .. e.id, e.module.init, app)
			end
		end
	end

	local function wantsAutoOpen(e: Entry, state: any): boolean
		local a = e.autoOpen
		if a == true then
			return true
		end
		if type(a) == "function" then
			local status, result = call("autoOpen " .. e.id, a, state, app)
			return status == "ok" and result == true
		end
		if e.id == "Daily" and e.module.autoOpen == nil then
			return HudData.dailyClaimable(state, app.State.serverNow()) and HudData.logins(state) > 1
		end
		return false
	end

	local function autoOpenPass()
		booted = true
		evaluateUnlocks(false)
		pushButtons()
		-- 1. ceremonies queued so far start
		ceremoniesHeld = false
		if ceremonyCurrent == nil and #ceremonyQueue > 0 then
			local first = table.remove(ceremonyQueue, 1) :: { id: string, params: any }
			enqueue(first.id, first.params)
		end
		-- 2. overlay modules with autoOpen
		local state = app.State.get()
		for _, e in sortedEntries() do
			if e.layer == "overlay" and not e.queue and e.unlocked and not e.open and wantsAutoOpen(e, state) then
				open(e.id)
			end
		end
		-- 3. first main module in HUD order with autoOpen, once nothing ceremonial or main is open
		task.spawn(function()
			local started = os.clock()
			while os.clock() - started < AUTO_OPEN_WAIT do
				if ceremonyCurrent == nil and #ceremonyQueue == 0 and mainId == nil and #overlayStack == 0 then
					local s = app.State.get()
					for _, e in sortedEntries() do
						if e.layer == "main" and e.unlocked and wantsAutoOpen(e, s) then
							open(e.id)
							break
						end
					end
					return
				end
				task.wait(0.5)
			end
		end)
	end

	local function onPrestige()
		for _, e in entries do
			e.isNew = false
		end
		for i = #overlayStack, 1, -1 do
			local e = entries[overlayStack[i]]
			if e and not e.queue then
				closeEntry(e, false)
			end
		end
		evaluateUnlocks(false)
		pushButtons()
	end

	return {
		api = api,
		register = register,
		evaluateUnlocks = evaluateUnlocks,
		pushButtons = pushButtons,
		initModules = initModules,
		autoOpenPass = autoOpenPass,
		onPrestige = onPrestige,
		backFallback = backFallback,
		entryCount = function(): number
			local n = 0
			for _ in entries do
				n += 1
			end
			return n
		end,
	}
end

return ScreenManager
