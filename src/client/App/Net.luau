--!strict
-- Net (G9b): app.Net (design/specs/G9b_App.md §5.2). Command wrapper (validation, ready gate, in-flight
-- de-duplication, client token bucket, 10 s timeout, friendly error toasts) and the event fan-out of the
-- `Events` and `Global` remotes (buffered until boot step 10).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Net"):WaitForChild("Remotes"))

local AppLogic = require(script.Parent.AppLogic)
local SafeSignal = require(script.Parent.SafeSignal)

local Net = {}

local TIMEOUT = 10
local BUCKET_BURST = 24
local BUCKET_REFILL = 10
local RATE_TOAST_GAP = 3
local EVENT_BUFFER_CAP = 256

export type Controller = {
	api: any,
	dispatch: (name: string, payload: any) -> (),
	receiveBatch: (batch: any) -> (),
	receiveGlobal: (kind: any, payload: any) -> (),
	release: () -> (), -- boot step 10: stop buffering, replay buffered events in order
}

type Handler = { fn: (payload: any, name: string) -> (), alive: boolean }

function Net.new(app: any): Controller
	local inFlight: { [string]: boolean } = {}
	local inFlightCount = 0
	local bucket = AppLogic.newBucket(BUCKET_BURST, BUCKET_REFILL, os.clock())
	local lastRateToast = -math.huge
	local handlers: { [string]: { Handler } } = {}
	local buffering = true
	local buffer: { { name: string, payload: any } } = {}
	local finished = SafeSignal.new("Net.finished")

	local api = {}
	api.finished = finished

	function api.inFlight(): number
		return inFlightCount
	end

	function api.errorText(code: string): string
		return AppLogic.errorText(code)
	end

	local function toastFailure(code: string, detail: any, opts: any)
		if opts and opts.silent then
			return
		end
		if code == "RateLimited" then
			local now = os.clock()
			if now - lastRateToast < RATE_TOAST_GAP then
				return
			end
			lastRateToast = now
		end
		local text: string
		if opts and type(opts.errors) == "table" and type(opts.errors[code]) == "string" then
			text = opts.errors[code]
		elseif code == "Internal" and detail == "timeout" then
			text = AppLogic.TIMEOUT_TEXT
		else
			text = AppLogic.errorText(code)
		end
		app.Toasts.show(text, AppLogic.errorKind(code))
		app.Sound.play("ui.error")
		if code == "InsufficientFunds" then
			local chip = app.Hud.anchor("yen")
			if chip then
				app.Fx.shake(chip)
			end
		end
	end

	-- Invokes the Command remote with a timeout; returns the packed reply or nil + reason.
	local function invoke(name: string, args: any): ({ [any]: any }?, string?)
		local remote = Remotes.command()
		local thread = coroutine.running()
		local settled = false
		local yielded = false
		local packed: any = nil
		local function settle(value: any)
			if settled then
				return
			end
			settled = true
			packed = value
			if yielded then
				task.spawn(thread)
			end
		end
		task.spawn(function()
			settle(table.pack(pcall(function()
				return remote:InvokeServer(name, args)
			end)))
		end)
		task.delay(TIMEOUT, function()
			settle(nil)
		end)
		if not settled then
			yielded = true
			coroutine.yield()
		end
		if packed == nil then
			return nil, "timeout"
		end
		if not packed[1] then
			warn(`[App] command {name} failed to reach the server: {tostring(packed[2])}`)
			return nil, "remote"
		end
		-- drop the pcall status: { ok, result, detail }
		local reply = { n = packed.n - 1 }
		for i = 2, packed.n do
			reply[i - 1] = packed[i]
		end
		return reply, nil
	end

	function api.command(name: string, args: { [string]: any }?, opts: any?): (boolean, any, any?)
		if type(name) ~= "string" or (args ~= nil and type(args) ~= "table") then
			warn(`[App] Net.command: bad arguments for {tostring(name)}`)
			return false, "BadArgs", "client"
		end
		if not app.State.isReady() then
			return false, "NotReady", "client"
		end
		local o = if type(opts) == "table" then opts else nil
		local key = if o and type(o.key) == "string" then o.key else AppLogic.commandKey(name, args)
		if inFlight[key] then
			return false, "Busy", "duplicate"
		end
		if not AppLogic.take(bucket, os.clock()) then
			toastFailure("RateLimited", "client", o)
			finished:fire(name, false, "RateLimited", args)
			return false, "RateLimited", "client"
		end
		inFlight[key] = true
		inFlightCount += 1
		local reply, reason = invoke(name, args)
		inFlight[key] = nil
		inFlightCount -= 1
		if reply == nil then
			local detail = reason or "remote"
			toastFailure("Internal", detail, o)
			finished:fire(name, false, "Internal", args)
			return false, "Internal", detail
		end
		local ok, resultOrCode, detail = AppLogic.parseReply(reply)
		if ok then
			finished:fire(name, true, resultOrCode, args)
			return true, resultOrCode, nil
		end
		toastFailure(resultOrCode, detail, o)
		finished:fire(name, false, resultOrCode, args)
		return false, resultOrCode, detail
	end

	function api.onEvent(name: string, handler: (payload: any, name: string) -> ()): () -> ()
		assert(type(name) == "string", "Net.onEvent expects an event name")
		assert(type(handler) == "function", "Net.onEvent expects a handler function")
		local list = handlers[name]
		if list == nil then
			list = {}
			handlers[name] = list
		end
		local h: Handler = { fn = handler, alive = true }
		table.insert(list, h)
		return function()
			if not h.alive then
				return
			end
			h.alive = false
			local l = handlers[name]
			if l then
				local i = table.find(l, h)
				if i then
					table.remove(l, i)
				end
			end
		end
	end

	local function runHandler(h: Handler, payload: any, name: string)
		local ok, err = xpcall(h.fn, debug.traceback, payload, name)
		if not ok then
			warn(`[App] event handler for {name} failed: {tostring(err)}`)
		end
	end

	local function deliver(name: string, payload: any)
		local p = if payload == nil then {} else payload
		for _, key in { name, "*" } do
			local list = handlers[key]
			if list and #list > 0 then
				for _, h in table.clone(list) do
					if h.alive then
						task.spawn(runHandler, h, p, name)
					end
				end
			end
		end
	end

	local function dispatch(name: string, payload: any)
		if type(name) ~= "string" then
			return
		end
		if buffering then
			if #buffer >= EVENT_BUFFER_CAP then
				table.remove(buffer, 1)
			end
			table.insert(buffer, { name = name, payload = payload })
			return
		end
		deliver(name, payload)
	end

	local function receiveBatch(batch: any)
		if type(batch) ~= "table" then
			return
		end
		for _, ev in batch do
			if type(ev) == "table" and type(ev.n) == "string" then
				dispatch(ev.n, ev.p)
			end
		end
	end

	local function receiveGlobal(kind: any, payload: any)
		if type(kind) ~= "string" then
			return
		end
		local name = if string.sub(kind, 1, 7) == "Global." then kind else "Global." .. kind
		dispatch(name, payload)
	end

	local function release()
		if not buffering then
			return
		end
		buffering = false
		local pending = buffer
		buffer = {}
		for _, ev in pending do
			deliver(ev.name, ev.payload)
		end
	end

	return {
		api = api,
		dispatch = dispatch,
		receiveBatch = receiveBatch,
		receiveGlobal = receiveGlobal,
		release = release,
	}
end

return Net
