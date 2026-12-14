--!nonstrict
-- Deterministic cooperative scheduler on a virtual clock.
-- Every thread carries a realm ("server" or "client:<userId>").
local Scheduler = {}
Scheduler.__index = Scheduler

local DEFER_LIMIT = 200000

function Scheduler.new(opts)
	opts = opts or {}
	local self = setmetatable({
		epoch = opts.now or 1765000000, -- unix seconds at clock 0
		clock = 0, -- virtual seconds since world start
		seq = 0,
		timers = {}, -- sorted by (at, seq)
		deferred = {},
		dhead = 1,
		dtail = 0,
		realmOf = setmetatable({}, { __mode = "k" }),
		cancelled = setmetatable({}, { __mode = "k" }),
		stack = {}, -- realms of threads currently being resumed by the scheduler
		dead = {}, -- realm -> true once a client left
		gen = {}, -- realm -> session generation; bumped when the realm is killed (stale connections stay dead)
		mainRealm = "server",
		onError = opts.onError,
		deferSignals = opts.deferSignals == true,
		frame = 0,
	}, Scheduler)
	return self
end

-- Unix time (float) as every game-visible clock sees it.
function Scheduler:now(): number
	return self.epoch + self.clock
end

function Scheduler:elapsed(): number
	return self.clock
end

function Scheduler:currentRealm(): string
	local co = coroutine.running()
	local r = co and self.realmOf[co]
	if r then
		return r
	end
	local n = #self.stack
	if n > 0 then
		return self.stack[n]
	end
	return self.mainRealm
end

function Scheduler:isManaged(): boolean
	local co = coroutine.running()
	return (co ~= nil and self.realmOf[co] ~= nil) or #self.stack > 0
end

function Scheduler:realmOfThread(co)
	return self.realmOf[co]
end

function Scheduler:_report(co, err, realm)
	local msg = tostring(err)
	local tb = msg
	local ok, res = pcall(debug.traceback, co, msg)
	if ok and type(res) == "string" then
		tb = res
	end
	if self.onError then
		self.onError(msg, tb, realm)
	end
end

-- Resume a suspended thread; errors are reported, never propagated.
function Scheduler:resume(co, ...)
	if self.cancelled[co] then
		return false
	end
	if coroutine.status(co) ~= "suspended" then
		return false
	end
	local realm = self.realmOf[co]
	if realm == nil then
		realm = self:currentRealm()
		self.realmOf[co] = realm
	end
	if self.dead[realm] then
		return false
	end
	table.insert(self.stack, realm)
	local ok, err = coroutine.resume(co, ...)
	table.remove(self.stack)
	if not ok then
		self:_report(co, err, realm)
	end
	return true
end

local function toThread(self, f, realm)
	local co
	if type(f) == "thread" then
		co = f
	elseif type(f) == "function" then
		co = coroutine.create(f)
	else
		error("invalid argument #1 (function or thread expected, got " .. type(f) .. ")", 3)
	end
	if realm ~= nil then
		self.realmOf[co] = realm
	elseif self.realmOf[co] == nil then
		self.realmOf[co] = self:currentRealm()
	end
	return co
end

function Scheduler:spawn(f, ...)
	local co = toThread(self, f, nil)
	self:resume(co, ...)
	return co
end

function Scheduler:spawnRealm(realm: string, f, ...)
	local co = toThread(self, f, realm)
	self:resume(co, ...)
	return co
end

function Scheduler:defer(f, ...)
	local co = toThread(self, f, nil)
	self:_push(co, table.pack(...))
	return co
end

function Scheduler:deferRealm(realm: string, f, ...)
	local co = toThread(self, f, realm)
	self:_push(co, table.pack(...))
	return co
end

-- Queue a resume of an already suspended thread at the next resumption point.
function Scheduler:resumeLater(co, ...)
	self:_push(co, table.pack(...))
end

function Scheduler:_addTimer(co, at, args)
	self.seq = self.seq + 1
	local entry = { co = co, at = at, seq = self.seq, args = args }
	local list = self.timers
	local i = #list
	while i >= 1 do
		local e = list[i]
		if e.at < at or (e.at == at and e.seq < entry.seq) then
			break
		end
		i = i - 1
	end
	table.insert(list, i + 1, entry)
	return entry
end

function Scheduler:delay(t, f, ...)
	t = tonumber(t) or 0
	if t ~= t or t < 0 then
		t = 0
	end
	local co = toThread(self, f, nil)
	self:_addTimer(co, self.clock + t, table.pack(...))
	return co
end

function Scheduler:delayRealm(realm, t, f, ...)
	t = tonumber(t) or 0
	if t ~= t or t < 0 then
		t = 0
	end
	local co = toThread(self, f, realm)
	self:_addTimer(co, self.clock + t, table.pack(...))
	return co
end

-- Returns the running thread if the scheduler may suspend it, else errors.
function Scheduler:yieldable(what: string?)
	local co = coroutine.running()
	if co == nil or (self.realmOf[co] == nil and #self.stack == 0) then
		error(
			(what or "yield")
				.. ": cannot yield the main thread; run this inside a scheduler thread (world:inRealm or task.spawn)",
			3
		)
	end
	if self.realmOf[co] == nil then
		self.realmOf[co] = self:currentRealm()
	end
	return co
end

function Scheduler:yield()
	return coroutine.yield()
end

function Scheduler:wait(t)
	t = tonumber(t) or 0
	if t ~= t or t < 0 then
		t = 0
	end
	local co = self:yieldable("task.wait")
	local start = self.clock
	self:_addTimer(co, self.clock + t, nil)
	coroutine.yield()
	return self.clock - start
end

function Scheduler:cancel(co)
	if type(co) ~= "thread" then
		error("invalid argument #1 to 'cancel' (thread expected)", 2)
	end
	self.cancelled[co] = true
	if coroutine.status(co) == "suspended" and coroutine.close then
		pcall(coroutine.close, co)
	end
end

-- A client left: its realm stops. Every thread of that session is cancelled and its timers dropped, so a
-- later client with the same realm (a rejoin) starts clean instead of reviving the old session's threads.
function Scheduler:killRealm(realm: string)
	self.dead[realm] = true
	self.gen[realm] = (self.gen[realm] or 0) + 1
	for co, r in pairs(self.realmOf) do
		if r == realm then
			self.cancelled[co] = true
		end
	end
	local keep = {}
	for _, e in ipairs(self.timers) do
		if not self.cancelled[e.co] then
			table.insert(keep, e)
		end
	end
	self.timers = keep
end

-- A new session for a realm that was killed (same user rejoins).
function Scheduler:reviveRealm(realm: string)
	self.dead[realm] = nil
end

function Scheduler:generation(realm: string): number
	return self.gen[realm] or 0
end

function Scheduler:isDead(realm: string): boolean
	return self.dead[realm] == true
end

function Scheduler:_push(co, args)
	self.dtail = self.dtail + 1
	self.deferred[self.dtail] = { co = co, args = args }
end

-- Run deferred threads until the queue is quiet.
function Scheduler:runDeferred()
	local count = 0
	while self.dhead <= self.dtail do
		local item = self.deferred[self.dhead]
		self.deferred[self.dhead] = nil
		self.dhead = self.dhead + 1
		count = count + 1
		if count > DEFER_LIMIT then
			self.deferred = {}
			self.dhead = 1
			self.dtail = 0
			if self.onError then
				self.onError("deferred thread limit exceeded (infinite task.defer loop?)", "", "scheduler")
			end
			return
		end
		local args = item.args
		self:resume(item.co, table.unpack(args, 1, args.n))
	end
	self.deferred = {}
	self.dhead = 1
	self.dtail = 0
end

-- Advance virtual time and resume every timer that is due (FIFO by due time, then creation order).
function Scheduler:advance(dt: number)
	dt = tonumber(dt) or 0
	if dt < 0 or dt ~= dt then
		dt = 0
	end
	self.clock = self.clock + dt
	self.frame = self.frame + 1
	local due = {}
	local list = self.timers
	local limit = self.clock + 1e-9
	local n = 0
	while list[n + 1] and list[n + 1].at <= limit do
		n = n + 1
	end
	if n > 0 then
		for i = 1, n do
			due[i] = list[i]
		end
		local total = #list
		local rest = {}
		for i = n + 1, total do
			rest[i - n] = list[i]
		end
		self.timers = rest
	end
	for _, e in ipairs(due) do
		if e.args then
			self:resume(e.co, table.unpack(e.args, 1, e.args.n))
		else
			self:resume(e.co)
		end
	end
end

function Scheduler:pendingTimers(): number
	return #self.timers
end

return Scheduler
