--!strict
-- SafeSignal (G9b): Lib/Signal-compatible signal used for every App signal. Handlers run in connection
-- order, each in its own thread (task.spawn: synchronous until its first yield), so a handler may yield and a
-- failing handler never affects the others or the code that fired. Errors print with a traceback, prefix [App].

local SafeSignal = {}

export type Connection = { connected: boolean, disconnect: (...any) -> () }
export type SafeSignal = {
	connect: (self: SafeSignal, fn: (...any) -> ()) -> Connection,
	once: (self: SafeSignal, fn: (...any) -> ()) -> Connection,
	fire: (self: SafeSignal, ...any) -> (),
	destroy: (self: SafeSignal) -> (),
	connectionCount: (self: SafeSignal) -> number,
}

type Slot = { fn: (...any) -> (), conn: Connection }

local function report(label: string, err: any)
	warn(`[App] {label} handler failed: {tostring(err)}`)
end

local function runHandler(label: string, fn: (...any) -> (), ...: any)
	local ok, err = xpcall(fn, debug.traceback, ...)
	if not ok then
		report(label, err)
	end
end

function SafeSignal.new(label: string?): SafeSignal
	local name = label or "signal"
	local slots: { Slot } = {}
	local destroyed = false
	local self = {} :: any

	local function remove(slot: Slot)
		local index = table.find(slots, slot)
		if index then
			table.remove(slots, index)
		end
	end

	function self.connect(_: any, fn: (...any) -> ()): Connection
		assert(type(fn) == "function", "SafeSignal:connect expects a function")
		local conn = { connected = true } :: any
		local slot: Slot = { fn = fn, conn = conn }
		conn.disconnect = function(...: any)
			if conn.connected then
				conn.connected = false
				remove(slot)
			end
		end
		if destroyed then
			conn.connected = false
			return conn
		end
		table.insert(slots, slot)
		return conn
	end

	function self.once(selfRef: any, fn: (...any) -> ()): Connection
		local conn: Connection
		conn = self.connect(selfRef, function(...: any)
			conn.disconnect()
			fn(...)
		end)
		return conn
	end

	function self.fire(_: any, ...: any)
		if destroyed or #slots == 0 then
			return
		end
		local snapshot = table.clone(slots)
		for _, slot in snapshot do
			if slot.conn.connected then
				task.spawn(runHandler, name, slot.fn, ...)
			end
		end
	end

	function self.destroy(_: any)
		destroyed = true
		for _, slot in slots do
			slot.conn.connected = false
		end
		table.clear(slots)
	end

	function self.connectionCount(_: any): number
		return #slots
	end

	return self :: SafeSignal
end

return SafeSignal
