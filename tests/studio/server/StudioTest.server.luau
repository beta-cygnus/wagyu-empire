--!nonstrict
-- StudioTest (SR): server side of the Studio test framework. Started by tools/studio/run.mjs through
-- StudioTestService; dispatches on GetTestArgs().suite to ModuleScripts under ./suites (server suites) and, when a
-- client suite of the same name exists under StarterPlayerScripts.StudioTest.suites, collects its result.
-- ALWAYS ends with StudioTestService:EndTest(report): also when a suite throws or exceeds its time limit.
-- In a normal play session GetTestArgs() is nil and this script returns at once (no bus, no output).
-- Suite interface: tools/studio/README.md.

local StudioTestService = game:GetService("StudioTestService")

local okArgs, testArgs = pcall(function()
	return StudioTestService:GetTestArgs()
end)
if not okArgs or type(testArgs) ~= "table" then
	return
end

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local StarterPlayer = game:GetService("StarterPlayer")

local sharedFolder = ReplicatedStorage:WaitForChild("StudioTestShared")
local Report = require(sharedFolder:WaitForChild("Report"))
local Bus = require(sharedFolder:WaitForChild("Bus"))

local t0 = os.clock()
local suiteName = tostring(testArgs.suite or "boot")
local mode = tostring(testArgs.mode or "play")
local hold = tonumber(testArgs.hold) or 20
local expectedPlayers = if mode == "run" then 0 else math.max(1, tonumber(testArgs.players) or 1)
local report = Report.new(suiteName, "server")
local finished = false

-- errors and warnings of this side since the game started (history first, then live)
local gameStartUnix = os.time() - math.floor(time()) - 2
local stopCapture = Report.captureLogs("server", gameStartUnix, function(kind, message, source)
	report:addLog(kind, message, source)
end)

local bus = Bus.server(testArgs)
print(string.format("STUDIO-TEST server suite=%s mode=%s hold=%s", suiteName, mode, tostring(hold)))

-- framework topics from clients
local clientIndex: { [Player]: number } = {}
local nextClient = 0
local function sideOf(player: Player): string
	if clientIndex[player] == nil then
		nextClient += 1
		clientIndex[player] = nextClient
	end
	return if clientIndex[player] == 1 then "client" else "client" .. clientIndex[player]
end
local readyInfo: { [Player]: any } = {}
local helloInfo: { [Player]: any } = {}
bus.on("sys.log", function(player, batch)
	if finished or type(batch) ~= "table" then
		return
	end
	local side = sideOf(player)
	for _, e in batch do
		if type(e) == "table" and type(e.m) == "string" then
			local src = if e.sc then side .. "-sc" else side
			report:addLog(if e.k == "error" then "error" else "warning", e.m, src)
		end
	end
end)
bus.on("sys.hello", function(player, info)
	sideOf(player)
	helloInfo[player] = if type(info) == "table" then info else {}
end)
bus.on("sys.ready", function(player, info)
	readyInfo[player] = if type(info) == "table" then info else { ready = false, reason = "bad payload" }
end)

-- suite modules
local serverSuites = script.Parent:FindFirstChild("suites")
local serverModule = if serverSuites then serverSuites:FindFirstChild(suiteName) else nil
if serverModule == nil and serverSuites then
	-- case-insensitive fallback (--suite unit finds the module Unit)
	for _, child in serverSuites:GetChildren() do
		if string.lower(child.Name) == string.lower(suiteName) then
			serverModule = child
			break
		end
	end
end
local sps = StarterPlayer:FindFirstChild("StarterPlayerScripts")
local clientRoot = if sps then sps:FindFirstChild("StudioTest") else nil
local clientSuites = if clientRoot then clientRoot:FindFirstChild("suites") else nil
local hasClientSuite = mode ~= "run" and clientSuites ~= nil and clientSuites:FindFirstChild(suiteName) ~= nil

local function waitFor(pred: () -> boolean, timeout: number): boolean
	local deadline = os.clock() + timeout
	while not pred() do
		if os.clock() > deadline then
			return false
		end
		task.wait(0.05)
	end
	return true
end

local ctx = {
	suite = suiteName,
	mode = mode,
	args = testArgs,
	hold = hold,
	side = "server",
	report = report,
	bus = bus,
	repo = ServerStorage:FindFirstChild("Repo"),
	hasClientSuite = hasClientSuite,
	expectedPlayers = expectedPlayers,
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
function ctx.errorCount(): number
	return report:errorCount()
end
function ctx.warningCount(): number
	return report:warningCount()
end
function ctx.errorSummary(max: number?): string
	return report:errorSummary(max)
end
function ctx.players(): { Player }
	return Players:GetPlayers()
end
function ctx.waitForPlayers(n: number?, timeout: number?): { Player }
	local want = n or math.max(1, expectedPlayers)
	waitFor(function()
		return #Players:GetPlayers() >= want
	end, timeout or 60)
	return Players:GetPlayers()
end
-- Waits until n clients (default: the expected number) reported the game client ready (loading screen gone,
-- HUD present). Returns (allReady: boolean, infos: {info}) where info = { ready, seconds, reason?, ... }.
function ctx.waitClientReady(timeout: number?, n: number?): (boolean, { any })
	local want = n or math.max(1, expectedPlayers)
	waitFor(function()
		local c = 0
		for _ in readyInfo do
			c += 1
		end
		return c >= want
	end, timeout or 90)
	local infos = {}
	local all = true
	for _, info in readyInfo do
		table.insert(infos, info)
		if not info.ready then
			all = false
		end
	end
	return all and #infos >= want, infos
end
function ctx.clientReady(player: Player): any?
	return readyInfo[player]
end
function ctx.sendClient(player: Player?, topic: string, payload: any)
	if player then
		bus.send(player, topic, payload)
	else
		bus.broadcast(topic, payload)
	end
end
function ctx.waitClient(topic: string, timeout: number?, player: Player?)
	return bus.wait(topic, timeout, player)
end
function ctx.onClient(topic: string, fn)
	return bus.on(topic, fn)
end

-- time limit: the suite's own, capped so the report still reaches the runner before its timeout
local suite = nil
local suiteTimeout = tonumber(testArgs.suiteTimeout) or 240
if serverModule then
	local okReq, mod = pcall(require, serverModule)
	if okReq and type(mod) == "table" then
		suite = mod
		suiteTimeout = tonumber(testArgs.suiteTimeout) or tonumber(mod.timeout) or suiteTimeout
	else
		report:fail("load server suite " .. suiteName, if okReq then "module did not return a table" else mod)
	end
end
local runnerTimeout = tonumber(testArgs.runnerTimeout)
if runnerTimeout then
	suiteTimeout = math.min(suiteTimeout, math.max(5, runnerTimeout - 45))
end
if testArgs.selfCheckHang then
	-- runner self-test: a suite that never ends, so only the runner's own timeout can stop Studio
	suiteTimeout = math.huge
end

local function collectClientResults(deadline: number)
	local want = math.max(1, expectedPlayers)
	local got = 0
	while got < want do
		local remaining = deadline - os.clock()
		if remaining <= 0 then
			break
		end
		local player, result = bus.wait("sys.result", remaining)
		if player == nil then
			break
		end
		got += 1
		local prefix = if want > 1 then "client " .. tostring(clientIndex[player] or got) .. ": " else "client: "
		report:merge(result, prefix)
	end
	if got < want then
		report:fail("client suite " .. suiteName, string.format("%d of %d client results arrived", got, want))
	end
end

local function runAll(deadline: number)
	if serverModule == nil and not hasClientSuite then
		report:fail("suite " .. suiteName, "no server or client suite module named " .. suiteName)
		return
	end
	if suite then
		if type(suite.run) ~= "function" then
			report:fail("server suite " .. suiteName, "module has no run(ctx) function")
		else
			suite.run(ctx)
		end
	end
	if hasClientSuite then
		collectClientResults(deadline)
	end
end

local deadline = os.clock() + suiteTimeout
local done = false
local runner = task.spawn(function()
	local ok, err = xpcall(runAll, debug.traceback, deadline)
	if not ok then
		report:fail("suite " .. suiteName .. " threw", err)
	end
	done = true
end)
while not done and os.clock() < deadline do
	task.wait(0.1)
end
local timedOut = not done
if timedOut then
	pcall(task.cancel, runner)
	report:fail("suite " .. suiteName .. " time limit", string.format("did not finish within %d s", suiteTimeout))
end

-- the suite's finish hook (after client results), then a last log flush from every client
if suite and type(suite.finish) == "function" then
	local okF, errF = xpcall(suite.finish, debug.traceback, ctx)
	if not okF then
		report:fail("suite " .. suiteName .. " finish threw", errF)
	end
end
if expectedPlayers > 0 and #Players:GetPlayers() > 0 then
	bus.broadcast("sys.flush", {})
	local want = #Players:GetPlayers()
	local got = 0
	local flushDeadline = os.clock() + 2
	while got < want and os.clock() < flushDeadline do
		local p = bus.wait("sys.flushed", flushDeadline - os.clock())
		if p == nil then
			break
		end
		got += 1
	end
end
task.wait(0.3)
finished = true
stopCapture()

local result = report:toTable(os.clock() - t0)
result.mode = mode
result.timedOut = timedOut
local hellos = {}
for player, info in helloInfo do
	info.side = sideOf(player)
	table.insert(hellos, info)
end
result.clients = hellos
local json = Report.encode(result)
Report.printChunked("STUDIO-REPORT", json)
local okEnd, errEnd = pcall(function()
	StudioTestService:EndTest(result)
end)
if not okEnd then
	print("STUDIO-TEST EndTest(table) failed, sending JSON text: " .. Report.cap(errEnd, 200))
	StudioTestService:EndTest(json)
end
