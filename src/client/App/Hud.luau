--!strict
-- Hud (G9b): app.Hud (design/specs/G9b_App.md §7.1). Composes the top bar, side rail + More drawer, market
-- ticker and quest tracker; owns HUD visibility (reference-counted reasons), custom rail buttons
-- (Hud.addButton) and the HUD geometry the ScreenManager lays windows out against.

local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Core = Shared:WaitForChild("Core")
local Unlocks = require(Core:WaitForChild("Unlocks"))
local Requirements = require(Core:WaitForChild("Requirements"))

local AppLogic = require(script.Parent.AppLogic)
local HudData = require(script.Parent.HudData)
local HudQuestTracker = require(script.Parent.HudQuestTracker)
local HudRail = require(script.Parent.HudRail)
local HudTicker = require(script.Parent.HudTicker)
local HudTopBar = require(script.Parent.HudTopBar)
local Layers = require(script.Parent.Layers)
local SafeSignal = require(script.Parent.SafeSignal)
local ScreenDefaults = require(script.Parent.ScreenDefaults)
local UiBits = require(script.Parent.UiBits)

local Hud = {}

local MARGIN = 8
local BADGE_INTERVAL = 0.5

type Custom = {
	spec: any,
	visible: boolean,
	unlocked: boolean,
	badgeOverride: (number | boolean)?,
	hasOverride: boolean,
	badge: (number | boolean)?,
	isNew: boolean,
	seen: boolean,
}

export type Controller = {
	api: any,
	setScreenButtons: (list: { HudRail.ButtonData }) -> (),
	setOpenId: (id: string?) -> (),
	setMainOpen: (open: boolean) -> (),
	topBarHeight: () -> number,
	topBand: () -> AppLogic.Band?,
	railWidth: () -> number,
	layoutChanged: any, -- SafeSignal ()
	resolveHint: (id: string) -> GuiObject?,
	drawerOpen: () -> boolean,
	closeDrawer: () -> (),
	toggleDrawer: () -> (),
	focusRail: () -> (),
	update: (state: any, changed: { [string]: boolean }?) -> (),
	snap: () -> (),
	popIn: (id: string) -> (),
	relayout: () -> (),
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
	local ok, met = pcall(Requirements.met, state, unlock)
	return ok and met == true
end

function Hud.new(app: any, layers: Layers.LayerSet): Controller
	local hideReasons: { [string]: boolean } = { loading = true }
	local mainOpen = false
	local screenButtons: { HudRail.ButtonData } = {}
	local customs: { [string]: Custom } = {}
	local layoutChanged = SafeSignal.new("Hud.layoutChanged")
	local hudBottom = 50
	local currentBand: AppLogic.Band? = nil
	local booted = false

	local root = UiBits.new("Frame", {
		Name = "Hud",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		Parent = layers.hud,
	}) :: Frame

	local topBar = HudTopBar.new(app, root)
	local rail = HudRail.new(app, root, layers.popups)
	local ticker = HudTicker.new(app, root)
	local tracker = HudQuestTracker.new(app, root)

	local function isVisible(): boolean
		return next(hideReasons) == nil
	end

	local function applyVisibility()
		local visible = isVisible()
		root.Visible = visible
		ticker.frame.Visible = not mainOpen
		tracker.frame.Visible = (not mainOpen) and tracker.hasContent()
		if not visible then
			rail.closeDrawer()
		end
	end

	-- The free part of Roblox's own top bar in HUD dp (GuiService.TopbarInset is in screen pixels; the full-bleed
	-- scrim layer's origin is the screen's top-left). nil when the engine reports no band.
	local function measureBand(): AppLogic.Band?
		local ok, band = pcall(function()
			local inset = GuiService.TopbarInset
			local origin = layers.guis.hud.AbsolutePosition - layers.guis.scrim.AbsolutePosition
			return AppLogic.topbarBand(inset.Min.X, inset.Min.Y, inset.Max.X, inset.Max.Y, origin.X, origin.Y, app.Device.scale())
		end)
		return if ok then band else nil
	end

	local function relayout()
		local compact = app.Device.isCompact()
		local vp = app.Device.viewport()
		local trackerWidth = if compact then 210 else 230
		currentBand = measureBand()
		local g = AppLogic.hudTop({
			vpX = vp.X,
			compact = compact,
			rowH = topBar.height(),
			trackerW = trackerWidth,
			margin = MARGIN,
			band = currentBand,
		})
		topBar.layout(compact, g.rowLeft, g.rowRight, g.rowTop)
		tracker.layout(compact, g.trackerInRow, g.trackerTop, g.trackerRight)
		hudBottom = g.bottom
		local railTop = g.bottom + MARGIN
		rail.layout(compact, railTop, vp.Y - railTop - MARGIN, MARGIN)
		ticker.layout(compact, MARGIN)
		layoutChanged:fire()
	end

	rail.onLayoutChanged(function()
		layoutChanged:fire()
	end)

	------------------------------------------------------------------------------------------ buttons
	local function rebuildRail()
		local list: { HudRail.ButtonData } = table.clone(screenButtons)
		for id, c in customs do
			if c.visible and c.unlocked then
				local spec = c.spec
				table.insert(list, {
					id = id,
					icon = spec.icon,
					title = spec.title,
					shortTitle = spec.shortTitle,
					order = spec.order,
					badge = if c.hasOverride then c.badgeOverride else c.badge,
					isNew = c.isNew,
					onActivated = function()
						c.isNew = false
						spec.onActivated()
						rebuildRail()
					end,
				})
			end
		end
		rail.setButtons(list)
	end

	local function evaluateCustoms(state: any, announce: boolean)
		local dirty = false
		for id, c in customs do
			local unlocked = unlockMet(state, c.spec.unlock)
			if unlocked ~= c.unlocked then
				dirty = true
				if unlocked and announce and c.seen then
					c.isNew = true
					app.Sound.play("unlock.new")
					app.Toasts.show(string.format("%s %s unlocked!", c.spec.icon, c.spec.title), "reward")
					task.defer(rail.popIn, id)
				end
				c.unlocked = unlocked
			end
			c.seen = true
			if type(c.spec.badge) == "function" and state ~= nil then
				local ok, value = pcall(c.spec.badge, state, app)
				local v = if ok then value else nil
				if v ~= c.badge then
					c.badge = v
					dirty = true
				end
			end
		end
		if dirty then
			rebuildRail()
		end
	end

	------------------------------------------------------------------------------------------ api
	local api = {}

	function api.addButton(spec: any): any
		assert(type(spec) == "table", "Hud.addButton expects a spec table")
		assert(type(spec.id) == "string" and spec.id ~= "", "Hud.addButton: spec.id must be a string")
		assert(type(spec.onActivated) == "function", "Hud.addButton: spec.onActivated must be a function")
		if ScreenDefaults.RESERVED_BUTTON_IDS[spec.id] or (app.Screens and app.Screens.has(spec.id)) then
			error(`Hud.addButton: id "{spec.id}" is reserved or used by a screen`, 2)
		end
		local c: Custom = {
			spec = {
				id = spec.id,
				icon = if type(spec.icon) == "string" then spec.icon else "•",
				title = if type(spec.title) == "string" then spec.title else spec.id,
				shortTitle = if type(spec.shortTitle) == "string" then spec.shortTitle else nil,
				order = if type(spec.order) == "number" then spec.order else 1000,
				onActivated = spec.onActivated,
				unlock = spec.unlock,
				badge = spec.badge,
			},
			visible = true,
			unlocked = unlockMet(app.State.get(), spec.unlock),
			badgeOverride = nil,
			hasOverride = false,
			badge = nil,
			isNew = false,
			seen = false,
		}
		customs[spec.id] = c
		rebuildRail()
		local id = spec.id
		return {
			setVisible = function(visible: boolean)
				if customs[id] == c then
					c.visible = visible == true
					rebuildRail()
				end
			end,
			setBadge = function(value: (number | boolean)?)
				if customs[id] == c then
					c.badgeOverride = value
					c.hasOverride = value ~= nil
					rebuildRail()
				end
			end,
			destroy = function()
				if customs[id] == c then
					customs[id] = nil
					rebuildRail()
				end
			end,
		}
	end

	function api.setVisible(reason: string, visible: boolean)
		if type(reason) ~= "string" then
			return
		end
		if visible then
			hideReasons[reason] = nil
		else
			hideReasons[reason] = true
		end
		applyVisibility()
	end

	function api.isVisible(): boolean
		return isVisible()
	end

	function api.reveal(buttonId: string): boolean
		if not isVisible() then
			return false
		end
		return rail.reveal(buttonId)
	end

	function api.anchor(name: string): GuiObject?
		if not isVisible() then
			return nil
		end
		if name == "yen" or name == "reputation" or name == "legacy" or name == "boosts" then
			return topBar.anchor(name)
		elseif name == "ticker" then
			return if ticker.frame.Visible then ticker.frame else nil
		elseif name == "quest" then
			return if tracker.frame.Visible then tracker.frame else nil
		elseif name == "rail" then
			return rail.frame
		elseif name == "more" then
			return rail.resolve("More")
		end
		return nil
	end

	function api.pushTicker(text: string, opts: { icon: string?, seconds: number? }?)
		local o = opts or {}
		ticker.push(text, o.icon, o.seconds)
	end

	------------------------------------------------------------------------------------------ wiring
	app.Net.onEvent("*", function(payload: any, name: string)
		if (name == "Herd.CalfBorn" or name == "Herd.CalfBought") and type(payload) == "table" then
			local breed = app.Config.Breeds.byId[payload.breedId]
			local stars = tonumber(payload.stars) or 0
			if stars >= 4 or (breed and breed.tier >= 4) then
				local text = "Rare arrival  ·  " .. (if breed then breed.name else "Calf") .. "  ·  " .. tostring(stars) .. "★"
				app.Toasts.show(text, "reward")
				ticker.push(text, nil, 5)
				if not app.Fx.reducedMotion() then app.Fx.confetti({gold = true, count = 14, seconds = 1.15}) end
			end
			return
		end
		if string.sub(name, 1, 7) ~= "Global." then
			return
		end
		local line, icon = HudData.globalLine(string.sub(name, 8), payload)
		if line then
			ticker.push(line, icon, nil)
		end
	end)

	app.Device.changed:connect(relayout)
	pcall(function()
		GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(relayout)
	end)
	pcall(function()
		layers.guis.hud:GetPropertyChangedSignal("AbsolutePosition"):Connect(relayout)
	end)

	local stateDirty = true
	local lastCustomEval = 0
	local function update(state: any, changed: { [string]: boolean }?)
		if state == nil then
			return
		end
		topBar.update(state, changed)
		tracker.update(state)
		applyVisibility()
		stateDirty = true
		local now = os.clock()
		if now - lastCustomEval >= BADGE_INTERVAL then
			lastCustomEval = now
			stateDirty = false
			evaluateCustoms(state, booted)
		end
	end

	-- trailing evaluation so the last change inside a throttle window is never lost
	task.spawn(function()
		while true do
			task.wait(BADGE_INTERVAL)
			if stateDirty and app.State.isReady() then
				stateDirty = false
				lastCustomEval = os.clock()
				evaluateCustoms(app.State.get(), booted)
			end
		end
	end)

	relayout()

	local function resolveHint(id: string): GuiObject?
		if not isVisible() then
			return nil
		end
		if id == "More" then
			return rail.resolve("More")
		end
		return rail.resolve(id)
	end

	return {
		api = api,
		setScreenButtons = function(list: { HudRail.ButtonData })
			screenButtons = list
			rebuildRail()
		end,
		setOpenId = function(id: string?)
			rail.setOpen(id)
		end,
		setMainOpen = function(open: boolean)
			mainOpen = open
			applyVisibility()
		end,
		topBarHeight = function(): number
			return hudBottom
		end,
		topBand = function(): AppLogic.Band?
			return currentBand
		end,
		railWidth = function(): number
			return rail.width()
		end,
		layoutChanged = layoutChanged,
		resolveHint = resolveHint,
		drawerOpen = rail.drawerOpen,
		closeDrawer = rail.closeDrawer,
		toggleDrawer = function()
			if isVisible() then
				rail.toggleDrawer()
			end
		end,
		focusRail = function()
			local first = rail.firstButton()
			if first then
				app.Input.focus(first)
			end
		end,
		update = function(state: any, changed: { [string]: boolean }?)
			update(state, changed)
			booted = true
		end,
		snap = function()
			topBar.snap()
			for _, c in customs do
				c.isNew = false
			end
			rebuildRail()
		end,
		popIn = rail.popIn,
		relayout = relayout,
	}
end

return Hud
