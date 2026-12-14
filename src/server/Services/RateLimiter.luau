--!strict
-- RateLimiter (G8): pure token bucket + Command payload shape checks.
-- No Roblox API and no requires, so it runs headless under tests/specs/RateLimiter.spec.luau.
--
--   tokens = min(capacity, tokens + max(0, now - last) * refillPerSecond);  last = max(last, now)
--   allow  = tokens >= cost;  if allow then tokens -= cost
-- A new key starts full. A clock that goes backwards never refills and never rewinds `last`.

export type Limits = { maxDepth: number, maxNodes: number, maxString: number, maxKey: number }

type Bucket = { tokens: number, last: number }

export type Limiter = {
	capacity: number,
	refillPerSecond: number,
	buckets: { [any]: Bucket },
	allow: (self: Limiter, key: any, now: number, cost: number?) -> boolean,
	available: (self: Limiter, key: any, now: number) -> number,
	retryAfter: (self: Limiter, key: any, now: number, cost: number?) -> number,
	reset: (self: Limiter, key: any) -> (),
}

local RateLimiter = {}

RateLimiter.DEFAULT_LIMITS = { maxDepth = 4, maxNodes = 256, maxString = 256, maxKey = 64 } :: Limits
RateLimiter.NAME_MIN = 3
RateLimiter.NAME_MAX = 64

local function isFinite(x: any): boolean
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

local function sanitizeCost(cost: number?): number
	if cost == nil or not isFinite(cost) or cost < 0 then
		return 1
	end
	return cost
end

local function refill(self: Limiter, key: any, now: number): Bucket
	local bucket = self.buckets[key]
	if bucket == nil then
		local fresh: Bucket = { tokens = self.capacity, last = if isFinite(now) then now else 0 }
		self.buckets[key] = fresh
		return fresh
	end
	if isFinite(now) then
		local elapsed = now - bucket.last
		if elapsed > 0 then
			bucket.tokens = math.min(self.capacity, bucket.tokens + elapsed * self.refillPerSecond)
			bucket.last = now
		end
	end
	return bucket
end

local function allow(self: Limiter, key: any, now: number, cost: number?): boolean
	local c = sanitizeCost(cost)
	local bucket = refill(self, key, now)
	if bucket.tokens >= c then
		bucket.tokens -= c
		return true
	end
	return false
end

local function available(self: Limiter, key: any, now: number): number
	return refill(self, key, now).tokens
end

local function retryAfter(self: Limiter, key: any, now: number, cost: number?): number
	local c = sanitizeCost(cost)
	local bucket = refill(self, key, now)
	if bucket.tokens >= c then
		return 0
	end
	if c > self.capacity or self.refillPerSecond <= 0 then
		return math.huge
	end
	return (c - bucket.tokens) / self.refillPerSecond
end

local function reset(self: Limiter, key: any)
	self.buckets[key] = nil
end

function RateLimiter.new(capacity: number, refillPerSecond: number): Limiter
	assert(isFinite(capacity) and capacity > 0, "RateLimiter.new: capacity must be a positive number")
	assert(isFinite(refillPerSecond) and refillPerSecond >= 0, "RateLimiter.new: refillPerSecond must be >= 0")
	local limiter: Limiter = {
		capacity = capacity,
		refillPerSecond = refillPerSecond,
		buckets = {},
		allow = allow,
		available = available,
		retryAfter = retryAfter,
		reset = reset,
	}
	return limiter
end

-- "System.Command" / "Server.Command": 3..64 bytes, letters first in both halves.
function RateLimiter.checkName(name: any): boolean
	if type(name) ~= "string" then
		return false
	end
	local n = #name
	if n < RateLimiter.NAME_MIN or n > RateLimiter.NAME_MAX then
		return false
	end
	return string.match(name, "^%a[%w_]*%.%a[%w_]*$") ~= nil
end

-- Walks a client-supplied args value. Returns (true) or (false, reason).
-- Accepts nil (treated as {} by the caller). Tables must be dense arrays 1..n or string-keyed
-- dictionaries (never mixed); values may be boolean, finite number, string or table.
function RateLimiter.checkArgs(args: any, limits: Limits?): (boolean, string?)
	if args == nil then
		return true, nil
	end
	if type(args) ~= "table" then
		return false, "args must be a table"
	end
	local lim = limits or RateLimiter.DEFAULT_LIMITS
	local nodes = 0
	local visited: { [any]: boolean } = {}

	local function walk(t: { [any]: any }, depth: number): (boolean, string?)
		if depth > lim.maxDepth then
			return false, "too deep"
		end
		if visited[t] then
			return false, "cycle"
		end
		visited[t] = true
		nodes += 1
		if nodes > lim.maxNodes then
			return false, "too many nodes"
		end
		local hasString = false
		local hasNumber = false
		local count = 0
		local maxIndex = 0
		for k, v in t do
			count += 1
			nodes += 1
			if nodes > lim.maxNodes then
				return false, "too many nodes"
			end
			local kt = type(k)
			if kt == "string" then
				hasString = true
				if #k > lim.maxKey then
					return false, "key too long"
				end
			elseif kt == "number" then
				hasNumber = true
				if not isFinite(k) or k < 1 or math.floor(k) ~= k then
					return false, "bad array index"
				end
				if k > maxIndex then
					maxIndex = k
				end
			else
				return false, "bad key type"
			end
			if hasString and hasNumber then
				return false, "mixed table"
			end
			local vt = type(v)
			if vt == "number" then
				if not isFinite(v) then
					return false, "non-finite number"
				end
			elseif vt == "string" then
				if #v > lim.maxString then
					return false, "string too long"
				end
			elseif vt == "table" then
				local ok, reason = walk(v, depth + 1)
				if not ok then
					return false, reason
				end
			elseif vt ~= "boolean" then
				return false, "bad value type"
			end
		end
		if hasNumber and maxIndex ~= count then
			return false, "sparse array"
		end
		return true, nil
	end

	return walk(args, 1)
end

return RateLimiter
