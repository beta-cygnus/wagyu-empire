--!strict
-- App (G9b, private): builds the `app` context of TECH_FRAME §6.3 / design/specs/G9b_App.md §4 and wires the
-- shell's own event reactions. Only Main.client.luau requires this module.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"):WaitForChild("Config"))

local ClientState = require(script.Parent.ClientState)
local Device = require(script.Parent.Device)
local Format = require(script.Parent.Format)
local Fx = require(script.Parent.Fx)
local Hints = require(script.Parent.Hints)
local Hud = require(script.Parent.Hud)
local Input = require(script.Parent.Input)
local Layers = require(script.Parent.Layers)
local Net = require(script.Parent.Net)
local ScreenManager = require(script.Parent.ScreenManager)
local Settings = require(script.Parent.Settings)
local Sound = require(script.Parent.Sound)
local Toasts = require(script.Parent.Toasts)
local Types = require(script.Parent.Types)

local App = {}

export type Internals = {
	layers: Layers.LayerSet,
	state: ClientState.Controller,
	settings: Settings.Controller,
	device: Device.Controller,
	input: Input.Controller,
	net: Net.Controller,
	hud: Hud.Controller,
	toasts: Toasts.Controller,
	hints: Hints.Controller,
	screens: ScreenManager.Controller,
}

-- UI/Theme and UI/Kit/Kit (G9a). A failure leaves app.Theme / app.Kit as empty tables: the shell then draws
-- with the GAME_FRAME §11 palette fallbacks (UiBits) and screens report their own errors.
local function loadUi(): (any, any)
	local ui = script.Parent.Parent:FindFirstChild("UI")
	local theme: any = {}
	local kit: any = {}
	if ui then
		local themeModule = ui:FindFirstChild("Theme")
		if themeModule and themeModule:IsA("ModuleScript") then
			local ok, result = pcall(require, themeModule)
			if ok and type(result) == "table" then
				theme = result
			else
				warn("[App] UI/Theme failed to load: " .. tostring(result))
			end
		end
		local kitFolder = ui:FindFirstChild("Kit")
		local kitModule = kitFolder and kitFolder:FindFirstChild("Kit")
		if kitModule and kitModule:IsA("ModuleScript") then
			local ok, result = pcall(require, kitModule)
			if ok and type(result) == "table" then
				kit = result
			else
				warn("[App] UI/Kit/Kit failed to load: " .. tostring(result))
			end
		end
	end
	return theme, kit
end

function App.build(layers: Layers.LayerSet): (Types.App, Internals)
	local theme, kit = loadUi()
	local app: any = {
		Config = Config,
		player = Players.LocalPlayer,
		Theme = theme,
		Kit = kit,
	}

	local state = ClientState.new(Config)
	app.State = state.api

	local settings = Settings.new(app)
	app.Settings = settings.api

	app.Format = Format.new(function(): boolean
		return app.Settings.get("numberFormat") == "full"
	end)

	local device = Device.new(app, layers)
	app.Device = device.api
	app.Layers = { world = layers.world, popups = layers.popups, fx = layers.fx }

	local input = Input.new(app)
	app.Input = input.api

	app.Sound = Sound.new(app)
	app.Fx = Fx.new(app, layers)

	local net = Net.new(app)
	app.Net = net.api

	local hud = Hud.new(app, layers)
	app.Hud = hud.api

	local toasts = Toasts.new(app, layers.toasts, function(): number
		return hud.topBarHeight()
	end)
	app.Toasts = toasts.api

	local hints = Hints.new(app, layers)
	hints.setHudResolver(hud.resolveHint)
	app.Hints = hints.api

	local screens = ScreenManager.new(app, layers, hud, input, settings)
	app.Screens = screens.api

	if type(kit.init) == "function" then
		local ok, err = pcall(kit.init, app)
		if not ok then
			warn("[App] Kit.init failed: " .. tostring(err))
		end
	end

	------------------------------------------------------------------------------------------ shell reactions
	app.Net.onEvent("Offline.Summary", function(payload: any)
		if type(payload) ~= "table" then
			return
		end
		-- Nothing to report (no yen, no counted event): no ceremony and no toast for an idle or empty ranch.
		local nothing = (type(payload.yenEarned) ~= "number" or payload.yenEarned == 0)
		if nothing and type(payload.stats) == "table" then
			for _, v in payload.stats do
				if type(v) == "number" and v ~= 0 then
					nothing = false
					break
				end
			end
		end
		if nothing then
			return
		end
		if app.Screens.has("OfflineSummary") then
			app.Screens.enqueue("OfflineSummary", payload)
			return
		end
		local earned = if type(payload.yenEarned) == "number" then payload.yenEarned else 0
		local away = if type(payload.awaySeconds) == "number" then payload.awaySeconds else 0
		app.Toasts.show(
			string.format("Welcome back! Your ranch earned %s while you were away (%s).", app.Format.yen(earned), app.Format.duration(away)),
			"reward",
			6
		)
	end)

	app.Net.onEvent("Kernel.PrestigeDone", function()
		hud.snap()
		screens.onPrestige()
	end)

	app.Net.onEvent("Server.SaveStatus", function(payload: any)
		if type(payload) == "table" and payload.ok == false then
			toasts.setPersistent("save", "Trouble saving — we keep trying.", "warn")
		else
			toasts.setPersistent("save", nil)
		end
	end)

	app.Net.onEvent("Global.Shutdown", function()
		toasts.setPersistent("shutdown", "Server restarting — your ranch is saved.", "warn")
	end)

	-- settings follow the replica; the HUD follows every change
	app.State.changed:connect(function(slices: { [string]: boolean }, full: boolean)
		if full or slices.settings then
			settings.refresh()
		end
	end)

	return app :: Types.App,
		{
			layers = layers,
			state = state,
			settings = settings,
			device = device,
			input = input,
			net = net,
			hud = hud,
			toasts = toasts,
			hints = hints,
			screens = screens,
		}
end

return App
