--!strict
-- GameService (G8): the session orchestrator.
--   * one session per Player: load (session-locked by DataService) -> create / prepare -> join hooks
--     -> catchUp -> plot -> loaded -> Ready handshake -> full state -> ready
--   * Command remote: rate limit -> name / args shape -> ready check -> Server.* handlers or sim:command
--   * 1 Hz sim:step per session under a per-frame CPU budget, StateDiff patches against the last-sent
--     copy (<= 4 per second per player), event forwarding after the patch
--   * staggered autosave every 90 s, saveNow for purchases, clean release on leave and BindToClose
-- Never yields while a state is half-applied: every mutation (step, command, fastForward) runs to
-- completion inside one resumption; yields happen only around DataService calls and waits.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared: any = ReplicatedStorage:WaitForChild("Shared")
local Services: any = script.Parent

local Sim = require(Shared.Core.Sim)
local StateDiff = require(Shared.Core.StateDiff)
local Remotes = require(Shared.Net.Remotes)
local RateLimiter = require(Services.RateLimiter)
local DataService = require(Services.DataService)
local PlotService = require(Services.PlotService)

export type ServerCommandHandler = (player: Player, args: { [string]: any }, state: any) -> (boolean, any, any?)
type WireEvent = { n: string, p: any? }
type SessionStatus = "loading" | "preparing" | "loaded" | "ready" | "closing"
type Session = {
	player: Player,
	userId: number,
	status: SessionStatus,
	cancelled: boolean,
	catchingUp: boolean, -- true while a yielding sim:catchUp is suspended (state is half-simulated)
	state: any?,
	lastSent: any?,
	lastStepAt: number, -- server clock (sim time) the state has been stepped to
	nextStepAt: number, -- os.clock() when the next step is due
	lastPatchAt: number, -- os.clock() of the last State/Events flush
	dirty: boolean,
	queue: { WireEvent },
	pendingOffline: WireEvent?,
	offlineSummary: any?,
	loadedAt: number,
	nextSaveAt: number,
	saving: boolean,
	saveFailures: number,
	lastReadyAt: number,
	wantsReady: boolean,
	plot: number?,
	floodCount: number,
	floodWindowStart: number,
	publishDirty: boolean,
	lastPublishAt: number,
	publishing: boolean,
	simErrWindowStart: number,
	simErrLogged: number,
	simErrSuppressed: number,
}
type CommandEntry = { handler: ServerCommandHandler, cost: number }

local STEP_INTERVAL = 1
local MAX_STEP_DT = 10
local FRAME_BUDGET = 0.004
local PATCH_INTERVAL = 0.25
local FULL_THRESHOLD = 2000
local EVENT_QUEUE_CAP = 100
local AUTOSAVE_INTERVAL = 90
local AUTOSAVE_STAGGER = 20
local SAVE_GLOBAL_GAP = 2
local SAVE_RETRY = 30
local SAVE_WARN_AFTER = 2
local RELEASE_WAIT = 30
local SAVE_WAIT = 30
local READY_RESYNC = 5
local FLOOD_LIMIT = 300
local FLOOD_WINDOW = 10
local SHUTDOWN_WAIT = 25
local PUBLISH_INTERVAL = 1
local JOIN_HOOK_TIMEOUT = 3
local MAX_CLOSE_STEPS = 60
local RATE_CAPACITY = 30
local RATE_REFILL = 12
local SIM_ERR_WINDOW = 10 -- isolated sim errors: at most SIM_ERR_LOG_MAX log lines per window per session
local SIM_ERR_LOG_MAX = 5
local SHUTDOWN_RELEASE_ALL_WAIT = 3

-- Kick texts for DataService.load error codes (G7). Anything not listed gets the generic text.
-- Error text sim:prepare throws for a save written by a newer build (K, round C).
local SCHEMA_TOO_NEW: string = if type((Sim :: any).ERR_SCHEMA_TOO_NEW) == "string" then (Sim :: any).ERR_SCHEMA_TOO_NEW else "SchemaTooNew"

local LOAD_MESSAGES: { [string]: string } = {
	SessionLocked = "Your ranch is still open on another server. Please wait about a minute, then rejoin.",
	StoreUnavailable = "Roblox saving is having trouble right now, so we can't open your ranch safely. Your progress is safe - please try again a little later.",
	Corrupt = "We couldn't read your ranch save. Nothing was overwritten - please contact support so we can help.",
	SchemaTooNew = "Your ranch was saved by a newer version of the game. Nothing was overwritten - please rejoin in a moment, or contact support if this keeps happening.",
}
local LOCK_LOST_MESSAGE = "Your ranch was opened on another server. Please rejoin."

local GameService = {}

local sim: any = nil
local started = false
local shuttingDown = false
local sessions: { [Player]: Session } = {}
local releasing: { [number]: boolean } = {}
local serverCommands: { [string]: CommandEntry } = {}
local limiter = RateLimiter.new(RATE_CAPACITY, RATE_REFILL)
local lastNow = 0
local lastGlobalSaveStart = -math.huge

local stateRemote: RemoteEvent? = nil
local eventsRemote: RemoteEvent? = nil
local globalRemote: RemoteEvent? = nil

local eventHandlers: { (Player, string, any, any) -> () } = {}
local loadedHandlers: { (Player, any) -> () } = {}
local readyHandlers: { (Player, any) -> () } = {}
local endingHandlers: { (Player, any) -> () } = {}
local joinHooks: { (Player, any) -> () } = {}
local diagnosticHandlers: { (Player?, string, string?) -> () } = {}

-- ---------------------------------------------------------------- small utilities

local function deepCopy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for k, v in value do
		out[k] = deepCopy(v)
	end
	return out
end

local function addListener<T>(list: { T }, handler: T): () -> ()
	table.insert(list, handler)
	return function()
		local index = table.find(list, handler)
		if index then
			table.remove(list, index)
		end
	end
end

local function callAll(list: { any }, label: string, ...: any)
	for _, handler in table.clone(list) do
		local ok, err = pcall(handler, ...)
		if not ok then
			warn(`[GameService] {label} observer failed: {tostring(err)}`)
		end
	end
end

local function diagnostic(player: Player?, kind: string, detail: string?)
	for _, handler in table.clone(diagnosticHandlers) do
		pcall(handler, player, kind, detail)
	end
end

local function isPrivatePath(p: string): boolean
	if string.sub(p, 1, 8) == "meta/rng" and (#p == 8 or string.sub(p, 9, 9) == "/") then
		return true
	end
	if string.sub(p, 1, 9) == "meta/seed" and (#p == 9 or string.sub(p, 10, 10) == "/") then
		return true
	end
	return false
end

local function publicCopy(state: any): any
	local copy = deepCopy(state)
	if type(copy.meta) == "table" then
		copy.meta.rng = nil
		copy.meta.seed = nil
	end
	return copy
end

local function isActive(s: Session): boolean
	return (s.status == "loaded" or s.status == "ready") and s.state ~= nil
end

-- ---------------------------------------------------------------- clock

-- Server clock: workspace:GetServerTimeNow() rounded to ms, monotonic within this server.
function GameService.now(): number
	local t = math.floor(workspace:GetServerTimeNow() * 1000 + 0.5) / 1000
	if t < lastNow then
		t = lastNow
	end
	lastNow = t
	return t
end

-- ---------------------------------------------------------------- replication

local function fireState(s: Session, kind: string, data: any)
	local remote = stateRemote
	if remote == nil then
		return
	end
	local ok, err = pcall(function()
		remote:FireClient(s.player, kind, data, GameService.now())
	end)
	if not ok then
		warn(`[GameService] State send failed for {s.userId}: {tostring(err)}`)
	end
end

local function sendFull(s: Session)
	if s.state == nil then
		return
	end
	local copy = publicCopy(s.state)
	s.lastSent = copy
	fireState(s, "full", copy)
	s.dirty = false
	s.lastPatchAt = os.clock()
end

local function sendEvents(s: Session)
	if #s.queue == 0 then
		return
	end
	local batch = s.queue
	s.queue = {}
	local remote = eventsRemote
	if remote == nil then
		return
	end
	pcall(function()
		remote:FireClient(s.player, batch)
	end)
end

local function sendPatch(s: Session)
	local state = s.state
	local lastSent = s.lastSent
	if state == nil then
		return
	end
	if lastSent == nil then
		sendFull(s)
		return
	end
	local okDiff, ops = pcall(StateDiff.diff, lastSent, state)
	if not okDiff or type(ops) ~= "table" then
		warn(`[GameService] diff failed for {s.userId}: {tostring(ops)}`)
		sendFull(s)
		return
	end
	local out = {}
	for _, op in ops do
		if type(op) == "table" and type(op.p) == "string" and not isPrivatePath(op.p) then
			table.insert(out, op)
		end
	end
	if #out == 0 then
		return
	end
	if #out > FULL_THRESHOLD then
		sendFull(s)
		return
	end
	-- StateDiff op values are deep copies (they never alias the live state), so they can be applied to the
	-- last-sent copy directly; FireClient serialises them synchronously below.
	local okApply, err = pcall(StateDiff.apply, lastSent, out)
	if not okApply then
		warn(`[GameService] patch bookkeeping failed for {s.userId}: {tostring(err)}`)
		sendFull(s)
		return
	end
	fireState(s, "patch", out)
end

-- Sends the pending patch (if the state changed) and then the queued events, at most every 0.25 s.
local function flush(s: Session, clock: number)
	if s.status ~= "ready" then
		return
	end
	if not s.dirty and #s.queue == 0 then
		return
	end
	if clock - s.lastPatchAt < PATCH_INTERVAL then
		return
	end
	if s.dirty then
		s.dirty = false
		sendPatch(s)
	end
	s.lastPatchAt = clock
	sendEvents(s)
end

local function enqueue(s: Session, name: string, payload: any)
	if #s.queue >= EVENT_QUEUE_CAP then
		table.remove(s.queue, 1)
	end
	table.insert(s.queue, { n = name, p = payload })
end

-- Logs the kernel's isolated system-hook errors and "Internal" command throws (sim:takeErrors), throttled to
-- SIM_ERR_LOG_MAX lines per SIM_ERR_WINDOW seconds per session so a broken system cannot flood the log.
local function logSimErrors(s: Session)
	local state = s.state
	if state == nil or sim == nil then
		return
	end
	local ok, errors = pcall(sim.takeErrors, sim, state)
	if not ok or type(errors) ~= "table" or #errors == 0 then
		return
	end
	local clock = os.clock()
	if clock - s.simErrWindowStart >= SIM_ERR_WINDOW then
		if s.simErrSuppressed > 0 then
			warn(`[GameService] {s.simErrSuppressed} more sim error(s) for {s.userId} were not logged`)
		end
		s.simErrWindowStart = clock
		s.simErrLogged = 0
		s.simErrSuppressed = 0
	end
	for _, message in errors do
		if s.simErrLogged < SIM_ERR_LOG_MAX then
			s.simErrLogged += 1
			local text = tostring(message)
			warn(`[GameService] sim error for {s.userId}: {text}`)
			diagnostic(s.player, "SimError", text)
		else
			s.simErrSuppressed += 1
		end
	end
end

-- Drains sim events: server observers first, then the owner's outgoing queue (only once ready).
local function drain(s: Session)
	local state = s.state
	if state == nil then
		return
	end
	logSimErrors(s)
	local ok, events = pcall(sim.drainEvents, sim, state)
	if not ok or type(events) ~= "table" then
		return
	end
	for _, e in events do
		if type(e) == "table" and type(e.name) == "string" then
			callAll(eventHandlers, "event", s.player, e.name, e.payload, state)
			if s.status == "ready" then
				enqueue(s, e.name, e.payload)
			elseif e.name == "Offline.Summary" then
				s.pendingOffline = { n = e.name, p = e.payload }
			end
		end
	end
end

local function afterMutation(s: Session, flushNow: boolean)
	drain(s)
	s.dirty = true
	s.publishDirty = true
	if flushNow then
		flush(s, os.clock())
	end
end

-- ---------------------------------------------------------------- saving

-- Assigned in the session life-cycle section (it needs kick); called after every failed save.
local stopIfLockLost: (s: Session) -> boolean

local function doSave(s: Session): boolean
	local state = s.state
	if state == nil then
		return false
	end
	s.saving = true
	pcall(sim.touch, sim, state, GameService.now())
	s.dirty = true
	local okCall, result = pcall(DataService.save, s.userId, state)
	s.saving = false
	local ok = okCall and result == true
	if not ok then
		local detail = if okCall then "save returned false" else tostring(result)
		warn(`[GameService] save failed for {s.userId}: {detail}`)
		diagnostic(s.player, "SaveFailed", detail)
		stopIfLockLost(s)
	end
	return ok
end

local function recordSaveResult(s: Session, ok: boolean)
	if s.status == "closing" then
		return
	end
	if ok then
		s.nextSaveAt = os.clock() + AUTOSAVE_INTERVAL
		if s.saveFailures >= SAVE_WARN_AFTER then
			GameService.notify(s.player, "Server.SaveStatus", { ok = true })
		end
		s.saveFailures = 0
	else
		s.saveFailures += 1
		s.nextSaveAt = os.clock() + SAVE_RETRY
		if s.saveFailures == SAVE_WARN_AFTER then
			GameService.notify(s.player, "Server.SaveStatus", { ok = false })
		end
	end
end

local function waitWhileSaving(s: Session, timeout: number): boolean
	local deadline = os.clock() + timeout
	while s.saving and os.clock() < deadline do
		task.wait(0.1)
	end
	return not s.saving
end

local function autosave(s: Session)
	if s.saving or not isActive(s) then
		return
	end
	recordSaveResult(s, doSave(s))
end

local function maybeAutosave(clock: number)
	if clock - lastGlobalSaveStart < SAVE_GLOBAL_GAP then
		return
	end
	local pick: Session? = nil
	for _, s in sessions do
		if isActive(s) and not s.saving and clock >= s.nextSaveAt then
			if pick == nil or s.nextSaveAt < pick.nextSaveAt then
				pick = s
			end
		end
	end
	if pick then
		lastGlobalSaveStart = clock
		task.spawn(autosave, pick)
	end
end

-- ---------------------------------------------------------------- stepping

local function stepSession(s: Session, nowT: number)
	local state = s.state
	if state == nil then
		return
	end
	local dt = nowT - s.lastStepAt
	if dt <= 0 then
		s.nextStepAt = os.clock() + STEP_INTERVAL
		return
	end
	if dt > MAX_STEP_DT then
		dt = MAX_STEP_DT
	end
	local stepEnd = s.lastStepAt + dt
	local ok, err = pcall(sim.step, sim, state, dt, stepEnd)
	s.lastStepAt = stepEnd
	if not ok then
		warn(`[GameService] step failed for {s.userId}: {tostring(err)}`)
		diagnostic(s.player, "StepFailed", tostring(err))
	end
	afterMutation(s, false)
	if stepEnd < nowT - 0.001 then
		s.nextStepAt = os.clock() -- backlog: continue next frame
	else
		s.nextStepAt = os.clock() + STEP_INTERVAL
	end
end

local function publish(s: Session)
	local state = s.state
	if state == nil or s.publishing then
		return
	end
	s.publishDirty = false
	s.lastPublishAt = os.clock()
	s.publishing = true
	task.spawn(function()
		local ok, err = pcall(PlotService.publish, s.player, state)
		s.publishing = false
		if not ok then
			warn(`[GameService] PlotService.publish failed: {tostring(err)}`)
		end
	end)
end

local function onHeartbeat()
	local clock = os.clock()
	local nowT = GameService.now()

	local due: { Session } = {}
	for _, s in sessions do
		if isActive(s) and clock >= s.nextStepAt then
			table.insert(due, s)
		end
	end
	if #due > 1 then
		table.sort(due, function(a, b)
			return a.nextStepAt < b.nextStepAt
		end)
	end
	local budgetEnd = clock + FRAME_BUDGET
	for i, s in due do
		if i > 1 and os.clock() > budgetEnd then
			break
		end
		stepSession(s, nowT)
		flush(s, os.clock())
	end

	local after = os.clock()
	for _, s in sessions do
		flush(s, after)
		if isActive(s) and s.publishDirty and after - s.lastPublishAt >= PUBLISH_INTERVAL then
			publish(s)
		end
	end

	maybeAutosave(after)
end

-- ---------------------------------------------------------------- session life-cycle

local function newSession(player: Player): Session
	return {
		player = player,
		userId = player.UserId,
		status = "loading",
		cancelled = false,
		catchingUp = false,
		state = nil,
		lastSent = nil,
		lastStepAt = 0,
		nextStepAt = math.huge,
		lastPatchAt = -math.huge,
		dirty = false,
		queue = {},
		pendingOffline = nil,
		offlineSummary = nil,
		loadedAt = 0,
		nextSaveAt = math.huge,
		saving = false,
		saveFailures = 0,
		lastReadyAt = -math.huge,
		wantsReady = false,
		plot = nil,
		floodCount = 0,
		floodWindowStart = 0,
		publishDirty = false,
		lastPublishAt = -math.huge,
		publishing = false,
		simErrWindowStart = -math.huge,
		simErrLogged = 0,
		simErrSuppressed = 0,
	}
end

local function kick(player: Player, message: string)
	if player.Parent == nil then
		return
	end
	pcall(function()
		player:Kick(message)
	end)
end

local function loadFailedMessage(code: string): string
	local specific = LOAD_MESSAGES[code]
	if specific then
		return `{specific} ({code})`
	end
	return `We couldn't open your ranch right now ({code}). Your progress is safe - please rejoin in a minute.`
end

-- After a failed save: when DataService reports the session lock lost (the ranch is open on another server),
-- nothing this session does can be saved any more. Stop it without saving (DataService.release(userId, nil)
-- only drops the lost session locally and never touches the store) and kick. Returns true when stopped.
stopIfLockLost = function(s: Session): boolean
	local okCall, lost = pcall(DataService.isLockLost, s.userId)
	if not okCall or lost ~= true then
		return false
	end
	if s.status == "closing" then
		return true
	end
	s.status = "closing"
	releasing[s.userId] = true
	local player = s.player
	warn(`[GameService] session lock lost for {s.userId}: stopping the session without saving`)
	diagnostic(player, "LockLost", nil)
	callAll(endingHandlers, "ending", player, s.state)
	local okPlot, errPlot = pcall(PlotService.release, player)
	if not okPlot then
		warn(`[GameService] PlotService.release failed: {tostring(errPlot)}`)
	end
	pcall(DataService.release, s.userId, nil)
	if sessions[player] == s then
		sessions[player] = nil
	end
	limiter:reset(player)
	releasing[s.userId] = nil
	kick(player, LOCK_LOST_MESSAGE)
	return true
end

-- Gives up a session whose lock is held but which never became playable: unlock without writing.
local function abandon(s: Session, code: string?)
	releasing[s.userId] = true
	sessions[s.player] = nil
	local ok, err = pcall(DataService.release, s.userId, nil)
	if not ok then
		warn(`[GameService] release (no write) failed for {s.userId}: {tostring(err)}`)
	end
	releasing[s.userId] = nil
	if code then
		diagnostic(s.player, "LoadFailed", code)
		kick(s.player, loadFailedMessage(code))
	end
end

local function runJoinHooks(s: Session)
	local hooks = table.clone(joinHooks)
	if #hooks == 0 then
		return
	end
	local remaining = #hooks
	for _, hook in hooks do
		task.spawn(function()
			local ok, err = pcall(hook, s.player, s.state)
			if not ok then
				warn(`[GameService] join hook failed: {tostring(err)}`)
			end
			remaining -= 1
		end)
	end
	local deadline = os.clock() + JOIN_HOOK_TIMEOUT
	while remaining > 0 and os.clock() < deadline do
		task.wait(0.05)
	end
end

local function sendReady(s: Session)
	local first = s.status ~= "ready"
	s.lastReadyAt = os.clock()
	s.status = "ready"
	s.wantsReady = false
	sendFull(s)
	if first then
		s.queue = {}
		local offline = s.pendingOffline
		if offline then
			s.pendingOffline = nil
			enqueue(s, offline.n, offline.p)
		end
		callAll(readyHandlers, "ready", s.player, s.state)
	end
	sendEvents(s)
end

local function beginSession(player: Player)
	if sessions[player] ~= nil then
		return
	end
	if shuttingDown then
		kick(player, "This server is restarting. Please rejoin in a moment.")
		return
	end
	local userId = player.UserId
	local s = newSession(player)
	sessions[player] = s

	-- Double-session protection: wait for an earlier session of this user to finish releasing.
	local deadline = os.clock() + RELEASE_WAIT
	while releasing[userId] and os.clock() < deadline do
		task.wait(0.25)
	end
	if releasing[userId] then
		sessions[player] = nil
		kick(player, "Your ranch is still being saved. Please rejoin in a few seconds.")
		return
	end
	if s.cancelled or player.Parent == nil then
		sessions[player] = nil
		return
	end

	local okCall, ok, data = pcall(DataService.load, userId)
	if not okCall or not ok then
		sessions[player] = nil
		local code = if okCall then tostring(data) else "LoadError"
		if not okCall then
			warn(`[GameService] DataService.load threw for {userId}: {tostring(ok)}`)
		end
		diagnostic(player, "LoadFailed", code)
		if s.cancelled then
			releasing[userId] = nil
		end
		kick(player, loadFailedMessage(code))
		return
	end
	if s.cancelled or player.Parent == nil then
		abandon(s, nil)
		return
	end

	local nowT = GameService.now()
	local okState, stateOrErr = pcall(function(): any
		if data == nil then
			return sim:createState(nowT, Random.new():NextInteger(1, 2147483646))
		end
		return sim:prepare(data, nowT)
	end)
	if not okState or type(stateOrErr) ~= "table" then
		warn(`[GameService] create/prepare failed for {userId}: {tostring(stateOrErr)}`)
		-- sim:prepare throws exactly Sim.ERR_SCHEMA_TOO_NEW (level 0) for a save written by a newer build: the
		-- save is untouched and released without a write; tell the player in the SchemaTooNew words.
		local tooNew = not okState and string.find(tostring(stateOrErr), SCHEMA_TOO_NEW, 1, true) ~= nil
		abandon(s, if tooNew then "SchemaTooNew" else "PrepareFailed")
		return
	end
	s.state = stateOrErr
	s.status = "preparing"
	s.lastStepAt = nowT

	runJoinHooks(s)
	if s.cancelled or player.Parent == nil then
		abandon(s, nil)
		return
	end

	if data ~= nil then
		-- Cooperative catch-up (K): yields one frame every CATCHUP_YIELD_EVERY sub-steps so a 9 h catch-up
		-- never hitches the server. While suspended the state is half-simulated: `catchingUp` keeps it out
		-- of getState, runServerCommand, the step loop, command routing and autosave until it returns.
		s.catchingUp = true
		local okCatch, summary = pcall(sim.catchUp, sim, s.state, GameService.now(), {
			yield = function()
				task.wait()
			end,
		})
		s.catchingUp = false
		if s.cancelled or player.Parent == nil then
			abandon(s, nil)
			return
		end
		if not okCatch then
			warn(`[GameService] catchUp failed for {userId}: {tostring(summary)}`)
			abandon(s, "CatchUpFailed")
			return
		end
		if type(summary) == "table" and type(summary.awaySeconds) == "number" and summary.awaySeconds >= 60 then
			s.offlineSummary = summary
		end
	end
	s.lastStepAt = GameService.now()
	drain(s)

	if s.cancelled or player.Parent == nil then
		abandon(s, nil)
		return
	end

	local okPlot, plot = pcall(PlotService.assign, player)
	if okPlot and type(plot) == "number" then
		s.plot = plot
	elseif not okPlot then
		warn(`[GameService] PlotService.assign failed: {tostring(plot)}`)
	end
	if s.cancelled or player.Parent == nil then
		pcall(PlotService.release, player)
		abandon(s, nil)
		return
	end

	local clock = os.clock()
	s.status = "loaded"
	s.loadedAt = clock
	s.nextStepAt = clock + STEP_INTERVAL
	s.nextSaveAt = clock + AUTOSAVE_INTERVAL + (userId % AUTOSAVE_STAGGER)
	s.publishDirty = true
	callAll(loadedHandlers, "loaded", player, s.state)
	if s.wantsReady then
		sendReady(s)
	end
end

local function finalStep(s: Session)
	local state = s.state
	if state == nil then
		return
	end
	local nowT = GameService.now()
	local steps = 0
	while nowT - s.lastStepAt > 0.001 and steps < MAX_CLOSE_STEPS do
		local dt = math.min(MAX_STEP_DT, nowT - s.lastStepAt)
		local stepEnd = s.lastStepAt + dt
		local ok, err = pcall(sim.step, sim, state, dt, stepEnd)
		s.lastStepAt = stepEnd
		steps += 1
		if not ok then
			warn(`[GameService] final step failed for {s.userId}: {tostring(err)}`)
			break
		end
	end
	drain(s)
end

local function endSession(player: Player)
	local s = sessions[player]
	if s == nil then
		return
	end
	if s.status == "loading" or s.status == "preparing" then
		-- the loader owns the lock; it releases without writing when it sees the flag
		s.cancelled = true
		releasing[s.userId] = true
		return
	end
	if s.status == "closing" then
		return
	end
	s.status = "closing"
	releasing[s.userId] = true

	finalStep(s)
	local state = s.state
	callAll(endingHandlers, "ending", player, state)
	local okPlot, errPlot = pcall(PlotService.release, player)
	if not okPlot then
		warn(`[GameService] PlotService.release failed: {tostring(errPlot)}`)
	end

	waitWhileSaving(s, SAVE_WAIT)
	if state ~= nil then
		pcall(sim.touch, sim, state, GameService.now())
	end
	local okCall, result = pcall(DataService.release, s.userId, state)
	if not okCall or result ~= true then
		local detail = if okCall then "release returned false" else tostring(result)
		warn(`[GameService] final save failed for {s.userId}: {detail}`)
		diagnostic(player, "ReleaseFailed", detail)
	end
	sessions[player] = nil
	limiter:reset(player)
	releasing[s.userId] = nil
end

-- ---------------------------------------------------------------- remotes

local function costOf(name: any): number
	if type(name) == "string" then
		local entry = serverCommands[name]
		if entry then
			return entry.cost
		end
	end
	return 1
end

local function noteFlood(player: Player, clock: number)
	local s = sessions[player]
	if s == nil then
		return
	end
	if clock - s.floodWindowStart > FLOOD_WINDOW then
		s.floodWindowStart = clock
		s.floodCount = 0
	end
	s.floodCount += 1
	if s.floodCount > FLOOD_LIMIT then
		diagnostic(player, "Flood", tostring(s.floodCount))
		kick(player, "Too many requests. Please rejoin.")
	end
end

local function onCommand(player: Player, name: any, args: any): (boolean, any, any)
	local clock = os.clock()
	if not limiter:allow(player, clock, costOf(name)) then
		noteFlood(player, clock)
		return false, "RateLimited", nil
	end
	if not RateLimiter.checkName(name) then
		return false, "BadArgs", nil
	end
	local okArgs = RateLimiter.checkArgs(args)
	if not okArgs then
		return false, "BadArgs", nil
	end
	local cleanArgs: { [string]: any } = if args == nil then {} else args
	local s = sessions[player]
	if s == nil or s.status ~= "ready" or s.state == nil then
		return false, "NotReady", nil
	end
	local commandName: string = name

	if string.sub(commandName, 1, 7) == "Server." then
		local entry = serverCommands[commandName]
		if entry == nil then
			return false, "UnknownCommand", nil
		end
		local okCall, ok, result, detail = pcall(entry.handler, player, cleanArgs, s.state)
		if not okCall then
			warn(`[GameService] {commandName} failed: {tostring(ok)}`)
			diagnostic(player, "CommandError", commandName)
			return false, "Internal", nil
		end
		return ok == true, result, detail
	end

	local okCall, ok, result, detail =
		pcall(sim.command, sim, s.state, commandName, cleanArgs, GameService.now(), { server = false })
	if not okCall then
		warn(`[GameService] sim:command {commandName} threw: {tostring(ok)}`)
		diagnostic(player, "CommandError", commandName)
		afterMutation(s, true)
		return false, "Internal", nil
	end
	afterMutation(s, true)
	return ok == true, result, detail
end

local function onReady(player: Player)
	local s = sessions[player]
	if s == nil then
		return
	end
	if s.status == "loaded" then
		sendReady(s)
	elseif s.status == "ready" then
		if os.clock() - s.lastReadyAt >= READY_RESYNC then
			sendReady(s)
		end
	elseif s.status == "loading" or s.status == "preparing" then
		s.wantsReady = true
	end
end

-- ---------------------------------------------------------------- public API

function GameService.getSim(): any
	if sim == nil then
		sim = Sim.new()
	end
	return sim
end

function GameService.getState(player: Player): any?
	local s = sessions[player]
	if s == nil or s.status == "closing" or s.status == "loading" or s.catchingUp then
		return nil
	end
	return s.state
end

function GameService.isLoaded(player: Player): boolean
	local s = sessions[player]
	return s ~= nil and isActive(s)
end

function GameService.isReady(player: Player): boolean
	local s = sessions[player]
	return s ~= nil and s.status == "ready" and s.state ~= nil
end

function GameService.getPlot(player: Player): number?
	local s = sessions[player]
	return if s then s.plot else nil
end

function GameService.loadedPlayers(): { Player }
	local out: { Player } = {}
	for player, s in sessions do
		if isActive(s) then
			table.insert(out, player)
		end
	end
	table.sort(out, function(a, b)
		return a.UserId < b.UserId
	end)
	return out
end

function GameService.getOfflineSummary(player: Player): any?
	local s = sessions[player]
	return if s then s.offlineSummary else nil
end

-- Trusted server-side command (ctx.server = true). Never yields.
function GameService.runServerCommand(player: Player, name: string, args: any): (boolean, any)
	local s = sessions[player]
	if s == nil or s.state == nil or s.status == "closing" or s.status == "loading" or s.catchingUp then
		return false, "NotReady"
	end
	local okCall, ok, result, detail =
		pcall(sim.command, sim, s.state, name, args, GameService.now(), { server = true })
	if not okCall then
		warn(`[GameService] server command {name} threw: {tostring(ok)}`)
		afterMutation(s, false)
		return false, "Internal"
	end
	afterMutation(s, false)
	return ok == true, result, detail
end

-- Purchased time skip: sim:fastForward + replication bookkeeping. Never yields.
function GameService.fastForward(player: Player, seconds: number): boolean
	local s = sessions[player]
	if s == nil or not isActive(s) or type(seconds) ~= "number" or not (seconds > 0) then
		return false
	end
	local ok, err = pcall(sim.fastForward, sim, s.state, seconds, GameService.now())
	afterMutation(s, false)
	if not ok then
		warn(`[GameService] fastForward failed for {s.userId}: {tostring(err)}`)
		diagnostic(player, "FastForwardFailed", tostring(err))
	end
	return ok
end

-- Waits for an in-flight save, then saves the state as of the call. Yields.
function GameService.saveNow(player: Player): boolean
	local s = sessions[player]
	if s == nil or not isActive(s) then
		return false
	end
	if not waitWhileSaving(s, SAVE_WAIT) then
		return false
	end
	if not isActive(s) then
		return false
	end
	local ok = doSave(s)
	recordSaveResult(s, ok)
	return ok
end

function GameService.registerCommand(name: string, handler: ServerCommandHandler, opts: { cost: number? }?)
	assert(type(name) == "string" and string.match(name, "^Server%.%a[%w_]*$") ~= nil, "registerCommand: bad name")
	assert(serverCommands[name] == nil, `registerCommand: {name} is already registered`)
	assert(type(handler) == "function", "registerCommand: handler must be a function")
	local cost = 1
	if opts and type(opts.cost) == "number" and opts.cost > 0 and opts.cost <= RATE_CAPACITY then
		cost = opts.cost
	end
	serverCommands[name] = { handler = handler, cost = cost }
end

function GameService.onEvent(handler: (player: Player, name: string, payload: any, state: any) -> ()): () -> ()
	return addListener(eventHandlers, handler)
end

function GameService.onSessionLoaded(handler: (player: Player, state: any) -> ()): () -> ()
	return addListener(loadedHandlers, handler)
end

function GameService.onSessionReady(handler: (player: Player, state: any) -> ()): () -> ()
	return addListener(readyHandlers, handler)
end

function GameService.onSessionEnding(handler: (player: Player, state: any) -> ()): () -> ()
	return addListener(endingHandlers, handler)
end

-- Runs after create/prepare and before offline catch-up; may yield (the join waits <= 3 s for all hooks).
function GameService.onJoin(handler: (player: Player, state: any) -> ()): () -> ()
	return addListener(joinHooks, handler)
end

function GameService.onDiagnostic(handler: (player: Player?, kind: string, detail: string?) -> ()): () -> ()
	return addListener(diagnosticHandlers, handler)
end

-- One client, through the Events remote. Server event names start with "Server.".
function GameService.notify(player: Player, name: string, payload: { [string]: any }?)
	local s = sessions[player]
	if s == nil or s.status ~= "ready" then
		return
	end
	enqueue(s, name, payload or {})
end

-- Global remote, all clients.
function GameService.broadcast(kind: string, payload: { [string]: any }?)
	local remote = globalRemote
	if remote == nil then
		return
	end
	pcall(function()
		remote:FireAllClients(kind, payload or {})
	end)
end

-- ---------------------------------------------------------------- start

local function onShutdown()
	shuttingDown = true
	GameService.broadcast("Shutdown", { at = GameService.now() })
	local pending = 0
	for player in sessions do
		pending += 1
		task.spawn(function()
			local ok, err = pcall(endSession, player)
			if not ok then
				warn(`[GameService] shutdown release failed: {tostring(err)}`)
			end
			pending -= 1
		end)
	end
	local deadline = os.clock() + SHUTDOWN_WAIT
	while (pending > 0 or next(releasing) ~= nil) and os.clock() < deadline do
		task.wait(0.1)
	end
	-- Safety net (G7): release whatever DataService still holds. A session that became playable is written
	-- with its live state; one still loading / preparing (never playable) is unlocked without a write.
	-- DataService serialises calls per userId, so a release still in flight from endSession runs first.
	local okAll, errAll = pcall(DataService.releaseAll, function(userId: number): any
		for _, s in sessions do
			if s.userId == userId and s.state ~= nil and s.status ~= "loading" and s.status ~= "preparing" then
				pcall(sim.touch, sim, s.state, GameService.now())
				return s.state
			end
		end
		return nil
	end, SHUTDOWN_RELEASE_ALL_WAIT)
	if not okAll then
		warn(`[GameService] DataService.releaseAll failed: {tostring(errAll)}`)
	end
end

function GameService.start()
	if started then
		return
	end
	started = true
	GameService.getSim()

	Remotes.setup()
	local commandRemote = Remotes.command()
	stateRemote = Remotes.state()
	eventsRemote = Remotes.events()
	globalRemote = Remotes.global()
	local readyRemote = Remotes.ready()

	commandRemote.OnServerInvoke = function(player: Player, name: any, args: any): (boolean, any, any)
		return onCommand(player, name, args)
	end
	readyRemote.OnServerEvent:Connect(function(player: Player)
		onReady(player)
	end)
	-- Drain anything a client fires on server -> client remotes.
	for _, remote in { stateRemote, eventsRemote, globalRemote } do
		(remote :: RemoteEvent).OnServerEvent:Connect(function() end)
	end

	GameService.registerCommand("Server.GetOfflineSummary", function(player: Player, _args, _state)
		return true, { summary = GameService.getOfflineSummary(player) }
	end, { cost = 1 })

	for _, moduleName in { "AnalyticsService", "SocialService" } do
		local ok, err = pcall(function()
			local module = require(Services:FindFirstChild(moduleName)) :: any
			module.init()
		end)
		if not ok then
			warn(`[GameService] {moduleName}.init failed: {tostring(err)}`)
		end
	end

	RunService.Heartbeat:Connect(onHeartbeat)
	Players.PlayerAdded:Connect(function(player: Player)
		task.spawn(beginSession, player)
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		task.spawn(endSession, player)
	end)
	game:BindToClose(onShutdown)

	for _, player in Players:GetPlayers() do
		task.spawn(beginSession, player)
	end
end

return GameService
