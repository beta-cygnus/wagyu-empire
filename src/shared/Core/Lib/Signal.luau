--!strict
-- Minimal pure signal (TECH_FRAME §3.6). No Roblox API.
--   local s = Signal.new()
--   local conn = s:connect(function(a, b) ... end)   -- conn.connected, conn:disconnect() or conn.disconnect()
--   s:once(fn) ; s:fire(...) ; s:destroy()
-- fire() calls every handler connected when it started (in connection order), even if one throws; the first
-- error is re-raised after all handlers ran. Handlers disconnected during a fire are skipped.
local Signal = {}
Signal.__index = Signal

export type Connection = {
	connected: boolean,
	disconnect: (...any) -> (),
}

export type Signal = {
	connect: (self: Signal, fn: (...any) -> ()) -> Connection,
	once: (self: Signal, fn: (...any) -> ()) -> Connection,
	fire: (self: Signal, ...any) -> (),
	destroy: (self: Signal) -> (),
	connectionCount: (self: Signal) -> number,
}

function Signal.new(): Signal
	local self = setmetatable({ _handlers = {} :: { any }, _destroyed = false }, Signal)
	return self :: any
end

function Signal.connect(self: any, fn: (...any) -> ()): Connection
	if type(fn) ~= "function" then
		error("Signal:connect expects a function", 2)
	end
	local conn: any = { connected = false, _fn = fn }
	if self._destroyed then
		conn.disconnect = function() end
		return conn
	end
	conn.connected = true
	conn.disconnect = function()
		if not conn.connected then
			return
		end
		conn.connected = false
		local handlers = self._handlers
		local i = table.find(handlers, conn)
		if i then
			table.remove(handlers, i)
		end
	end
	table.insert(self._handlers, conn)
	return conn
end

function Signal.once(self: any, fn: (...any) -> ()): Connection
	local conn: any
	conn = Signal.connect(self, function(...)
		conn.disconnect()
		fn(...)
	end)
	return conn
end

function Signal.fire(self: any, ...: any)
	local handlers = self._handlers
	if #handlers == 0 then
		return
	end
	local snapshot = table.clone(handlers)
	local firstError: any = nil
	for _, conn in snapshot do
		if conn.connected then
			local ok, err = pcall(conn._fn, ...)
			if not ok and firstError == nil then
				firstError = err
			end
		end
	end
	if firstError ~= nil then
		error(firstError, 0)
	end
end

function Signal.connectionCount(self: any): number
	return #self._handlers
end

-- Disconnect everything; later connects return already-disconnected connections.
function Signal.destroy(self: any)
	local handlers = self._handlers
	self._handlers = {}
	self._destroyed = true
	for _, conn in handlers do
		conn.connected = false
	end
end

return Signal
