--!nonstrict
-- RBXScriptSignal / RBXScriptConnection mock. Each connection remembers the realm it was made in and its
-- handler runs in a new thread of that realm. Engine-side operations are module functions (Signal.fire …)
-- so game code cannot reach them through the signal object.
local Signal = {}

local SignalMT = { __type = "RBXScriptSignal" }
SignalMT.__index = SignalMT
SignalMT.__tostring = function(self)
	return "Signal " .. tostring(rawget(self, "_name") or "")
end

local ConnMT = { __type = "RBXScriptConnection" }
ConnMT.__index = ConnMT
ConnMT.__tostring = function()
	return "Connection"
end

-- E2: per-realm count of connected connections, kept on the scheduler (sched.connCount[realm]) so tests can
-- compare the number of live connections before and after (leak checks). Signal.liveCount(sched, realm).
local function countConn(sched, realm, delta)
	if type(sched) ~= "table" or realm == nil then
		return
	end
	local cc = rawget(sched, "connCount")
	if cc == nil then
		cc = {}
		rawset(sched, "connCount", cc)
	end
	cc[realm] = (cc[realm] or 0) + delta
end

function ConnMT.Disconnect(self)
	if not rawget(self, "Connected") then
		return
	end
	rawset(self, "Connected", false)
	countConn(rawget(rawget(self, "_sig"), "_sched"), rawget(self, "_realm"), -1)
	local sig = rawget(self, "_sig")
	local list = sig._conns
	for i = #list, 1, -1 do
		if list[i] == self then
			table.remove(list, i)
			break
		end
	end
	if sig._onDisconnect then
		sig._onDisconnect(sig, self)
	end
end
ConnMT.disconnect = ConnMT.Disconnect

function Signal.new(sched, name: string?)
	return setmetatable({ _sched = sched, _name = name, _conns = {}, _waiters = {} }, SignalMT)
end

function Signal.is(v): boolean
	return type(v) == "table" and getmetatable(v) == SignalMT
end

local function connect(self, fn, once)
	if type(fn) ~= "function" then
		error("Attempt to connect failed: Passed value is not a function", 3)
	end
	local conn = setmetatable({
		Connected = true,
		_sig = self,
		_fn = fn,
		_once = once,
		_realm = self._sched:currentRealm(),
	}, ConnMT)
	conn._gen = self._sched.gen and (self._sched.gen[conn._realm] or 0) or 0
	table.insert(self._conns, conn)
	countConn(self._sched, conn._realm, 1)
	if self._onConnect then
		self._onConnect(self, conn)
	end
	return conn
end

function SignalMT.Connect(self, fn)
	return connect(self, fn, false)
end
SignalMT.connect = SignalMT.Connect
SignalMT.ConnectParallel = SignalMT.Connect

function SignalMT.Once(self, fn)
	return connect(self, fn, true)
end

function SignalMT.Wait(self)
	local sched = self._sched
	local co = sched:yieldable("Wait")
	table.insert(self._waiters, { co = co, realm = sched.realmOf[co] })
	if self._onConnect then
		self._onConnect(self, nil)
	end
	return coroutine.yield()
end
SignalMT.wait = SignalMT.Wait

-- Fire to every connection / waiter whose realm satisfies `pred` (nil = all).
function Signal.fireFiltered(self, pred, ...)
	local sched = self._sched
	local conns = self._conns
	if #conns > 0 then
		local snapshot = table.clone(conns)
		for _, c in ipairs(snapshot) do
			local stale = sched.gen ~= nil and (sched.gen[c._realm] or 0) ~= c._gen
			if stale and rawget(c, "Connected") then
				c:Disconnect() -- made by a client session that has ended
			elseif rawget(c, "Connected") and not sched.dead[c._realm] and (pred == nil or pred(c._realm)) then
				if c._once then
					c:Disconnect()
				end
				if sched.deferSignals then
					sched:deferRealm(c._realm, c._fn, ...)
				else
					sched:spawnRealm(c._realm, c._fn, ...)
				end
			end
		end
	end
	local waiters = self._waiters
	if #waiters > 0 then
		local keep = {}
		self._waiters = keep
		for _, w in ipairs(waiters) do
			if pred == nil or pred(w.realm) then
				if sched.deferSignals then
					sched:resumeLater(w.co, ...)
				else
					sched:resume(w.co, ...)
				end
			else
				table.insert(keep, w)
			end
		end
	end
end

function Signal.fire(self, ...)
	Signal.fireFiltered(self, nil, ...)
end

function Signal.fireRealm(self, realm: string, ...)
	Signal.fireFiltered(self, function(r)
		return r == realm
	end, ...)
end

-- A connection is live while connected and made by the current session of its realm.
function Signal.connLive(c): boolean
	if not rawget(c, "Connected") then
		return false
	end
	local sched = rawget(c, "_sig")._sched
	return sched.gen == nil or (sched.gen[c._realm] or 0) == c._gen
end

-- Number of live connections (optionally only those of one realm).
function Signal.count(self, realm: string?): number
	local n = 0
	for _, c in ipairs(self._conns) do
		if realm == nil or c._realm == realm then
			n = n + 1
		end
	end
	return n
end

function Signal.hasWaiters(self): boolean
	return #self._waiters > 0
end

function Signal.disconnectAll(self)
	local conns = self._conns
	self._conns = {}
	for _, c in ipairs(conns) do
		if rawget(c, "Connected") then
			countConn(self._sched, rawget(c, "_realm"), -1)
		end
		rawset(c, "Connected", false)
	end
	self._waiters = {}
end

-- Number of connections made in `realm` (all realms when nil) that are still connected, across every signal
-- of the scheduler `sched` (E2 leak checks).
function Signal.liveCount(sched, realm: string?): number
	local cc = type(sched) == "table" and rawget(sched, "connCount") or nil
	if cc == nil then
		return 0
	end
	if realm ~= nil then
		return cc[realm] or 0
	end
	local n = 0
	for _, v in pairs(cc) do
		n += v
	end
	return n
end

-- Engine hook: called with (signal, connection) whenever a connection is made.
function Signal.onConnect(self, fn)
	self._onConnect = fn
end

return Signal
