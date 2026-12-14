--!strict
-- Main.client (G9b): the only LocalScript. Boot sequence of design/specs/G9b_App.md §2.2:
--  1 wait for the game · 2 layers + loading screen + core GUI policy · 3 build the app · 4 connect remotes, fire
--  Ready (retried) · 5 require screen and world modules · 6 first full · 7 HUD + unlocks + buttons ·
--  8 screen init · 9 world init · 10 release buffered events · 11 fade loading, show HUD, music ·
--  12 auto-open pass (offline summary / tutorial / daily).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")

local App = script.Parent:WaitForChild("App")
local Layers = require(App:WaitForChild("Layers"))
local Loading = require(App:WaitForChild("Loading"))

local READY_RETRY = 5
local READY_MAX = 12
local RESYNC_GAP = 5
local WORLD_INIT_WAIT = 5

-- 1. wait for the game
if not game:IsLoaded() then
	game.Loaded:Wait()
end

-- 2. layers, loading screen, core GUI policy
local layers = Layers.create()
local loading = Loading.new(layers.loading)

local function setCore(kind: Enum.CoreGuiType, enabled: boolean)
	for _ = 1, 10 do
		local ok = pcall(function()
			StarterGui:SetCoreGuiEnabled(kind, enabled)
		end)
		if ok then
			return
		end
		task.wait(0.5)
	end
end
task.spawn(setCore, Enum.CoreGuiType.Backpack, false)
task.spawn(setCore, Enum.CoreGuiType.Health, false)
task.spawn(setCore, Enum.CoreGuiType.PlayerList, false)

-- 3. build the app
local AppModule = require(App:WaitForChild("App"))
local built: boolean, app: any, internals: any = pcall(AppModule.build, layers)
if not built then
	loading.setStatus("Something went wrong while opening the ranch. Please rejoin.")
	error("[App] boot failed: " .. tostring(app))
end

-- 4. remotes: listeners first, then Ready (retried until the first full)
local Remotes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Net"):WaitForChild("Remotes"))
loading.setStatus("Connecting to the ranch office…")

local lastReady = -math.huge
local function fireReady(force: boolean)
	local now = os.clock()
	if not force and now - lastReady < RESYNC_GAP then
		return
	end
	lastReady = now
	local ok, err = pcall(function()
		Remotes.ready():FireServer()
	end)
	if not ok then
		warn("[App] could not fire Ready: " .. tostring(err))
	end
end

Remotes.state().OnClientEvent:Connect(function(kind: any, data: any, serverNow: any)
	if kind == "full" then
		internals.state.applyFull(data, serverNow)
	elseif kind == "patch" then
		if not internals.state.applyPatch(data, serverNow) then
			task.defer(fireReady, false) -- ask for a fresh full
		end
	end
end)
Remotes.events().OnClientEvent:Connect(function(batch: any)
	internals.net.receiveBatch(batch)
end)
Remotes.global().OnClientEvent:Connect(function(kind: any, payload: any)
	internals.net.receiveGlobal(kind, payload)
end)

fireReady(true)
task.spawn(function()
	for _ = 1, READY_MAX do
		task.wait(READY_RETRY)
		if app.State.isReady() then
			return
		end
		fireReady(true)
	end
	if not app.State.isReady() then
		loading.setStatus("The ranch office is not answering. Please check your connection or rejoin.")
	end
end)

-- 5. require screen and world modules (require only; nothing is built or initialised yet)
local function moduleScripts(folder: Instance?): { ModuleScript }
	local out: { ModuleScript } = {}
	if folder == nil then
		return out
	end
	for _, child in folder:GetChildren() do
		if child:IsA("ModuleScript") then
			table.insert(out, child)
		end
	end
	table.sort(out, function(a, b)
		return a.Name < b.Name
	end)
	return out
end

local clientRoot = script.Parent
local uiFolder = clientRoot:FindFirstChild("UI")
local screensFolder = if uiFolder then uiFolder:FindFirstChild("Screens") else nil
for _, ms in moduleScripts(screensFolder) do
	local ok, result = pcall(require, ms)
	if ok then
		internals.screens.register(result, ms.Name)
	else
		warn(`[App] screen module {ms.Name} failed to load: {tostring(result)}`)
	end
end

type WorldEntry = { name: string, module: any, order: number }
local worldModules: { WorldEntry } = {}
for _, ms in moduleScripts(clientRoot:FindFirstChild("World")) do
	local ok, result = pcall(require, ms)
	if not ok then
		warn(`[App] world module {ms.Name} failed to load: {tostring(result)}`)
	elseif type(result) ~= "table" or type(result.init) ~= "function" then
		warn(`[App] world module {ms.Name} has no init(app); skipped`)
	else
		table.insert(worldModules, {
			name = ms.Name,
			module = result,
			order = if type(result.order) == "number" then result.order else 100,
		})
	end
end
table.sort(worldModules, function(a, b)
	if a.order ~= b.order then
		return a.order < b.order
	end
	return a.name < b.name
end)

-- 6. first full
if not app.State.isReady() then
	loading.setStatus("Counting the cattle…")
	local readyThread = coroutine.running()
	local waiting = true
	app.State.onReady(function()
		if waiting then
			waiting = false
			task.spawn(readyThread)
		end
	end)
	if waiting then
		coroutine.yield()
	end
end
loading.setStatus("Raising the noren curtains…")
internals.settings.refresh()
internals.device.relayout()

-- 7. HUD (still hidden), unlocks, HUD buttons
local state = app.State.get()
internals.hud.update(state, nil)
internals.screens.evaluateUnlocks(false)
internals.screens.pushButtons()
app.State.changed:connect(function(slices: { [string]: boolean }, full: boolean)
	internals.hud.update(app.State.get(), if full then nil else slices)
end)

-- 8. screen init (HUD order, then id)
internals.screens.initModules()

-- 9. world init (order, then name), each in its own thread
local pendingWorld = #worldModules
for _, w in worldModules do
	task.spawn(function()
		local ok, err = xpcall(w.module.init, debug.traceback, app)
		if not ok then
			warn(`[App] world module {w.name} init failed: {tostring(err)}`)
		end
		pendingWorld -= 1
	end)
end

-- 10. deliver buffered server events in arrival order
internals.net.release()

-- 11. fade the loading screen once every world init returned (or after WORLD_INIT_WAIT seconds)
local started = os.clock()
while pendingWorld > 0 and os.clock() - started < WORLD_INIT_WAIT do
	task.wait(0.1)
end
if pendingWorld > 0 then
	warn(`[App] {pendingWorld} world module(s) still initialising after {WORLD_INIT_WAIT}s; showing the ranch anyway`)
end
loading.finish()
app.Hud.setVisible("loading", true)
app.Sound.setMusic("music.ranch")

-- 12. auto-open pass: ceremonies (offline summary), Tutorial, then Daily / autoOpen main screens
internals.screens.autoOpenPass()
