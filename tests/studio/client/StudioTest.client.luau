--!nonstrict
-- StudioTest (SR): client side of the Studio test framework.
-- Runs only when the server StudioTest script created the bus (it does so only when GetTestArgs() returned a
-- table); in a normal play session there is no bus and this script returns without doing anything.
-- During a test it: forwards this client's errors and warnings to the server (sys.log), reports the game client
-- ready (sys.ready), runs the client suite named like the server suite from ./suites and sends its result
-- (sys.result). Suite interface: tools/studio/README.md.

local RunService = game:GetService("RunService")
if not RunService:IsStudio() then
	return
end
if not game:IsLoaded() then
	game.Loaded:Wait()
end

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local sharedFolder = ReplicatedStorage:FindFirstChild("StudioTestShared")
if sharedFolder == nil then
	return
end
-- the server creates the bus before any player joins, so it is replicated by now when a test is running
local busRemote = sharedFolder:FindFirstChild("StudioTestBus") or sharedFolder:WaitForChild("StudioTestBus", 3)
if busRemote == nil then
	return
end

local Players = game:GetService("Players")
local StudioTestService = game:GetService("StudioTestService")
local Report = require(sharedFolder:WaitForChild("Report"))
local Bus = require(sharedFolder:WaitForChild("Bus"))

local t0 = os.clock()
local bus = Bus.client(busRemote)
local testArgs = bus.args()
local suiteName = tostring(testArgs.suite or "boot")
local mode = tostring(testArgs.mode or "play")
local hold = tonumber(testArgs.hold) or 20
local player = Players.LocalPlayer

-- 1. forward errors and warnings (batched)
local queue = {}
local gameStartUnix = os.time() - math.floor(time()) - 2
Report.captureLogs("client", gameStartUnix, function(kind, message, source)
	table.insert(queue, { k = kind, m = Report.cap(message), sc = string.sub(source, -3) == "-sc" or nil })
end)
local function flush()
	if #queue > 0 then
		local batch = queue
		queue = {}
		bus.send("sys.log", batch)
	end
end
task.spawn(function()
	while true do
		task.wait(0.25)
		flush()
	end
end)
bus.on("sys.flush", function()
	flush()
	bus.send("sys.flushed", {})
end)

-- 2. hello (what this side can see)
local okArgs, clientArgs = pcall(function()
	return StudioTestService:GetTestArgs()
end)
bus.send("sys.hello", {
	getTestArgsOnClient = if okArgs then (if clientArgs == nil then "nil" else typeof(clientArgs)) else "error",
	suite = suiteName,
})

-- 3. game client ready: the loading screen of src/client/Main.client.luau step 11 is gone (WE_Loading disabled
-- after its fade) and the HUD layer exists. Also counts State messages ("full"/"patch") seen by this script.
local stateCounts = { full = 0, patch = 0 }
task.spawn(function()
	local remotes = ReplicatedStorage:WaitForChild("Remotes", 60)
	local state = remotes and remotes:WaitForChild("State", 30)
	if state then
		state.OnClientEvent:Connect(function(kind)
			if kind == "full" or kind == "patch" then
				stateCounts[kind] += 1
			end
		end)
	end
end)

local readyResult = nil
local READY_TIMEOUT = tonumber(testArgs.readyTimeout) or 90
task.spawn(function()
	local info = { ready = false }
	local playerGui = player:WaitForChild("PlayerGui", READY_TIMEOUT)
	local deadline = t0 + READY_TIMEOUT
	while playerGui and os.clock() < deadline do
		local loading = playerGui:FindFirstChild("WE_Loading")
		local hud = playerGui:FindFirstChild("WE_Hud")
		if loading and hud and loading:IsA("ScreenGui") and loading.Enabled == false then
			info.ready = true
			break
		end
		task.wait(0.1)
	end
	info.seconds = math.floor((os.clock() - t0) * 10 + 0.5) / 10
	info.sinceJoin = math.floor(time() * 10 + 0.5) / 10
	info.stateFull = stateCounts.full
	info.statePatch = stateCounts.patch
	if not info.ready then
		local status = nil
		pcall(function()
			status = playerGui.WE_Loading.Root.Loading.Status.Text
		end)
		info.reason = string.format(
			"not ready after %d s (WE_Loading=%s, WE_Hud=%s, loading status=%q)",
			READY_TIMEOUT,
			tostring(playerGui and playerGui:FindFirstChild("WE_Loading") ~= nil),
			tostring(playerGui and playerGui:FindFirstChild("WE_Hud") ~= nil),
			tostring(status)
		)
	end
	readyResult = info
	bus.send("sys.ready", info)
end)

-- 4. the client suite
local suites = script.Parent:FindFirstChild("suites")
local module = if suites then suites:FindFirstChild(suiteName) else nil
if module == nil or mode == "run" then
	return
end

local report = Report.new(suiteName, "client")
local ctx = {
	suite = suiteName,
	mode = mode,
	args = testArgs,
	hold = hold,
	side = "client",
	player = player,
	playerGui = player:WaitForChild("PlayerGui"),
	bus = bus,
	report = report,
}
function ctx.check(name: string, cond: any, message: any?): boolean
	return report:check(name, cond, message)
end
function ctx.pass(name: string)
	report:pass(name)
end
function ctx.fail(name: string, message: any?)
	report:fail(name, message)
end
function ctx.note(text: any)
	report:note(text)
end
function ctx.metric(name: string, value: any)
	report:metric(name, value)
end
function ctx.elapsed(): number
	return os.clock() - t0
end
-- Waits for the game client ready signal; returns the info table ({ ready, seconds, reason?, ... }).
function ctx.waitReady(timeout: number?): any
	local deadline = os.clock() + (timeout or READY_TIMEOUT + 5)
	while readyResult == nil and os.clock() < deadline do
		task.wait(0.05)
	end
	return readyResult or { ready = false, reason = "ready detection did not finish" }
end
function ctx.send(topic: string, payload: any)
	bus.send(topic, payload)
end
function ctx.wait(topic: string, timeout: number?): any
	return bus.wait(topic, timeout)
end
function ctx.on(topic: string, fn)
	return bus.on(topic, fn)
end

local okReq, suite = pcall(require, module)
local timeout = tonumber(testArgs.suiteTimeout) or (if okReq and type(suite) == "table" then tonumber(suite.timeout) else nil) or 240
local done = false
local runner = task.spawn(function()
	if not okReq or type(suite) ~= "table" or type(suite.run) ~= "function" then
		report:fail("load client suite " .. suiteName, if okReq then "module has no run(ctx) function" else suite)
	else
		local ok, err = xpcall(suite.run, debug.traceback, ctx)
		if not ok then
			report:fail("client suite " .. suiteName .. " threw", err)
		end
	end
	done = true
end)
local deadline = os.clock() + timeout
while not done and os.clock() < deadline do
	task.wait(0.1)
end
if not done then
	pcall(task.cancel, runner)
	report:fail("client suite " .. suiteName .. " time limit", string.format("did not finish within %d s", timeout))
end
flush()
bus.send("sys.result", report:toTable(os.clock() - t0))
