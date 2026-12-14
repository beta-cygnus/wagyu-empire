--!strict
-- SessionLock (G7) — PURE decision logic for session-locked player saves.
--
-- No Roblox API, no clock, no randomness: every input (now, random draws, stored values) is passed in.
-- DataService owns all platform access and calls these functions from inside its UpdateAsync transforms.
--
-- Stored value at the player key (the "envelope"):
--   { schema = 1, session = { id = string, at = number } | nil, savedAt = number, seq = number, data = any }
--   * session  : the server session that currently owns the player (nil = unlocked). `at` = unix seconds of the
--                owner's last write; a lock whose `at` is older than STALE_AFTER is stale and may be taken over.
--   * savedAt  : unix seconds of the last write that carried player data.
--   * seq      : +1 on every write to the key (claim, save, release). Diagnostics / regression detection.
--   * data     : the player state without its `derived` slice; nil for a player who has never been saved.

local SessionLock = {}

export type Session = { id: string, at: number }
export type Envelope = { schema: number, session: Session?, savedAt: number, seq: number, data: any }
export type AcquireVerdict = "free" | "own" | "stale" | "held"

SessionLock.SCHEMA = 1
-- A live owner refreshes `session.at` on every autosave (every 90 s, retried after 30 s). Five minutes covers
-- several missed autosaves before another server may take a crashed server's lock over.
SessionLock.STALE_AFTER = 300
-- Roblox allows one write per key every 6 s; keep a safety margin.
SessionLock.WRITE_COOLDOWN = 6.5
-- Roblox's per-key value limit is 4,194,304 characters. Refuse well below it; warn earlier still.
SessionLock.MAX_BYTES = 4000000
SessionLock.WARN_BYTES = 3000000
SessionLock.ENVELOPE_OVERHEAD = 256
SessionLock.MAX_DEPTH = 64
-- Rolling backups: every BACKUP_EVERY successful data writes, into one of BACKUP_SLOTS keys chosen from seq.
SessionLock.BACKUP_EVERY = 10
SessionLock.BACKUP_SLOTS = 2
SessionLock.KEY_PREFIX = "u_"

local function isFiniteNumber(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- Data key for a player.
function SessionLock.keyFor(userId: number, prefix: string?): string
	return (prefix or SessionLock.KEY_PREFIX) .. string.format("%d", userId)
end

-- Rolling backup key `<key>_b<slot>`.
function SessionLock.backupKey(key: string, slot: number): string
	return key .. "_b" .. tostring(slot)
end

-- Forensic copy of an unreadable value found at the main key.
function SessionLock.corruptKey(key: string): string
	return key .. "_corrupt"
end

-- Which backup slot (1..slots) a write with this seq goes to.
function SessionLock.backupSlot(seq: number, every: number?, slots: number?): number
	local e = math.max(1, math.floor(every or SessionLock.BACKUP_EVERY))
	local s = math.max(1, math.floor(slots or SessionLock.BACKUP_SLOTS))
	local n = if isFiniteNumber(seq) then math.max(0, math.floor(seq)) else 0
	return (n // e) % s + 1
end

-- True when the n-th successful data write of a session should also refresh a backup.
function SessionLock.backupDue(writeCount: number, every: number?): boolean
	local e = math.max(1, math.floor(every or SessionLock.BACKUP_EVERY))
	return writeCount > 0 and writeCount % e == 0
end

-- Turns whatever is stored at a key into an Envelope.
--   nil                       -> nil, nil            (key never written: new player)
--   valid envelope            -> envelope, nil
--   table without `schema`    -> envelope wrapping it as legacy data (unlocked), nil
--   schema newer than ours    -> nil, "SchemaTooNew" (written by a newer game version: never overwrite)
--   no data but savedAt > 0   -> nil, "Corrupt"      (data was written once and is gone: not a new player)
--   anything else             -> nil, "Corrupt"
-- A malformed `session` field is dropped (treated as unlocked) because data is what must be preserved.
function SessionLock.normalize(raw: any): (Envelope?, string?)
	if raw == nil then
		return nil, nil
	end
	if type(raw) ~= "table" then
		return nil, "Corrupt"
	end
	local schema = raw.schema
	if schema == nil then
		-- A bare state table saved without an envelope: adopt it.
		return {
			schema = SessionLock.SCHEMA,
			session = nil,
			savedAt = 0,
			seq = 0,
			data = raw,
		}, nil
	end
	if not isFiniteNumber(schema) or schema < 1 or schema ~= math.floor(schema) then
		return nil, "Corrupt"
	end
	if schema > SessionLock.SCHEMA then
		return nil, "SchemaTooNew"
	end
	local data = raw.data
	if data ~= nil and type(data) ~= "table" then
		return nil, "Corrupt"
	end
	-- A never-saved player's envelope always has savedAt == 0 (claim and data-less unlock keep it; only a write
	-- that carries data sets it). An envelope that records a data write (savedAt > 0) but has no data lost its
	-- data: it is unreadable, never a new player (STUDIO saves/noData). Starting fresh here would overwrite a
	-- ranch; Corrupt makes DataService preserve the value, try the backups and otherwise refuse.
	if data == nil and isFiniteNumber(raw.savedAt) and raw.savedAt > 0 then
		return nil, "Corrupt"
	end
	local session: Session? = nil
	local s = raw.session
	if type(s) == "table" and type(s.id) == "string" and s.id ~= "" and isFiniteNumber(s.at) then
		session = { id = s.id, at = s.at }
	end
	return {
		schema = schema,
		session = session,
		savedAt = if isFiniteNumber(raw.savedAt) then raw.savedAt else 0,
		seq = if isFiniteNumber(raw.seq) and raw.seq >= 0 then math.floor(raw.seq) else 0,
		data = data,
	}, nil
end

-- A lock is stale when its owner has not written for `staleAfter` seconds. A timestamp absurdly far in the
-- future (clock garbage) also counts as stale, otherwise it would block the player forever.
function SessionLock.isStale(session: Session?, now: number, staleAfter: number?): boolean
	if session == nil then
		return true
	end
	local limit = staleAfter or SessionLock.STALE_AFTER
	local age = now - session.at
	return age >= limit or age <= -limit
end

-- Decide whether `sessionId` may take the lock right now.
--   "free"  : no owner                 -> claim
--   "own"   : already ours             -> claim (refresh)
--   "stale" : owner stopped writing    -> claim (take over; holder returned for logging)
--   "held"  : another live owner       -> do not write; retry later (holder returned)
function SessionLock.decideAcquire(env: Envelope?, sessionId: string, now: number, staleAfter: number?): (AcquireVerdict, Session?)
	if env == nil or env.session == nil then
		return "free", nil
	end
	local holder = env.session :: Session
	if holder.id == sessionId then
		return "own", holder
	end
	if SessionLock.isStale(holder, now, staleAfter) then
		return "stale", holder
	end
	return "held", holder
end

-- Save and release may write only while this session still owns the lock. A missing envelope, an unlocked
-- key or another owner all mean the lock was lost (taken over after a timeout, released, or wiped) and the
-- key now holds data that must not be overwritten.
function SessionLock.ownedBy(env: Envelope?, sessionId: string): boolean
	return env ~= nil and env.session ~= nil and (env.session :: Session).id == sessionId
end

-- New envelope that takes the lock and keeps the stored data.
function SessionLock.claim(env: Envelope?, sessionId: string, now: number): Envelope
	return {
		schema = SessionLock.SCHEMA,
		session = { id = sessionId, at = now },
		savedAt = if env then env.savedAt else 0,
		seq = (if env then env.seq else 0) + 1,
		data = if env then env.data else nil,
	}
end

-- New envelope for an autosave: keeps the lock, refreshes its timestamp, replaces the data.
function SessionLock.stamp(env: Envelope, sessionId: string, now: number, data: any): Envelope
	return {
		schema = SessionLock.SCHEMA,
		session = { id = sessionId, at = now },
		savedAt = now,
		seq = env.seq + 1,
		data = data,
	}
end

-- New envelope for a release: clears the lock; replaces the data when `hasData`, otherwise keeps it.
function SessionLock.unlock(env: Envelope, now: number, hasData: boolean, data: any): Envelope
	return {
		schema = SessionLock.SCHEMA,
		session = nil,
		savedAt = if hasData then now else env.savedAt,
		seq = env.seq + 1,
		data = if hasData then data else env.data,
	}
end

-- Exponential backoff with "equal jitter": half fixed, half random. attempt >= 1, r in [0, 1).
function SessionLock.backoff(attempt: number, base: number, cap: number, r: number): number
	local a = math.max(1, math.floor(attempt))
	local raw = math.min(cap, base * 2 ^ (a - 1))
	local rr = if isFiniteNumber(r) then math.clamp(r, 0, 1) else 0.5
	return raw * (0.5 + 0.5 * rr)
end

-- Seconds to wait before the next write to a key last written at `lastWriteAt`.
function SessionLock.throttleDelay(lastWriteAt: number?, now: number, cooldown: number?): number
	if lastWriteAt == nil then
		return 0
	end
	local cd = cooldown or SessionLock.WRITE_COOLDOWN
	local elapsed = now - lastWriteAt
	if elapsed < 0 then
		-- Clock went backwards: wait the full cooldown rather than risk a throttled write.
		return cd
	end
	return math.max(0, cd - elapsed)
end

-- ---------------------------------------------------------------------------------------------------------
-- Snapshot: deep copy + JSON validation + size measurement in one pass.
-- ---------------------------------------------------------------------------------------------------------

-- size: running JSON length estimate. repair: snapshot mode (invalid UTF-8 string VALUES are repaired instead
-- of refused). repaired / firstRepair: how many were repaired and where the first one was.
type Acc = { size: number, repair: boolean?, repaired: number?, firstRepair: string? }

local function stringCost(s: string): number
	-- Quotes plus one extra character for every character JSON must escape. Non-ASCII bytes are counted
	-- once each (UTF-8 bytes), which matches or over-estimates the encoder's output.
	local _, escapes = string.gsub(s, '[%c"\\]', "")
	return #s + 2 + escapes * 5
end

-- The real engine refuses a whole write (error 104 CantStoreValue) when any string in it is not valid UTF-8
-- (STUDIO engine probe, run 20261213-221945), so the mock and the snapshot must never accept one.
function SessionLock.isValidUtf8(s: string): boolean
	return utf8.len(s) ~= nil
end

-- Drops every byte that does not start a valid UTF-8 sequence (a byte-truncated multi-byte character loses
-- its broken tail; valid text is untouched).
function SessionLock.repairUtf8(s: string): string
	local parts = {}
	local i = 1
	local n = #s
	while i <= n do
		local count, bad = utf8.len(s, i)
		if count ~= nil then
			table.insert(parts, string.sub(s, i))
			break
		end
		local b = bad :: number
		if b > i then
			table.insert(parts, string.sub(s, i, b - 1))
		end
		i = b + 1
	end
	return table.concat(parts)
end

local copyValue: (v: any, path: string, depth: number, acc: Acc) -> (any, string?)

copyValue = function(v: any, path: string, depth: number, acc: Acc): (any, string?)
	local t = type(v)
	if t == "number" then
		if v ~= v then
			return nil, `NaN at {path}`
		end
		if v == math.huge or v == -math.huge then
			return nil, `infinite number at {path}`
		end
		acc.size += #tostring(v)
		return v, nil
	elseif t == "string" then
		local s = v :: string
		if utf8.len(s) == nil then
			if not acc.repair then
				return nil, `invalid UTF-8 string at {path}`
			end
			s = SessionLock.repairUtf8(s)
			acc.repaired = (acc.repaired or 0) + 1
			if acc.firstRepair == nil then
				acc.firstRepair = path
			end
		end
		acc.size += stringCost(s)
		return s, nil
	elseif t == "boolean" then
		acc.size += if v then 4 else 5
		return v, nil
	elseif t == "table" then
		if depth > SessionLock.MAX_DEPTH then
			return nil, `nesting deeper than {SessionLock.MAX_DEPTH} (cycle?) at {path}`
		end
		local n = #v
		local total = 0
		local allStrings = true
		for k in v do
			total += 1
			if type(k) ~= "string" then
				allStrings = false
			end
		end
		acc.size += 2
		if total == 0 then
			return {}, nil
		end
		if n == total then
			-- Dense array 1..n.
			local out = table.create(n)
			for i = 1, n do
				local item = v[i]
				if item == nil then
					return nil, `sparse array at {path}`
				end
				local c, err = copyValue(item, `{path}/{i}`, depth + 1, acc)
				if err then
					return nil, err
				end
				out[i] = c
			end
			acc.size += n - 1
			return out, nil
		end
		if not allStrings then
			return nil, `mixed or non-string keys at {path}`
		end
		local out = {}
		for k, item in v do
			local key = k :: string
			if utf8.len(key) == nil then
				-- Keys are never repaired: a repaired key could collide with another one.
				return nil, `invalid UTF-8 key at {path}`
			end
			acc.size += stringCost(key) + 1
			local c, err = copyValue(item, `{path}/{key}`, depth + 1, acc)
			if err then
				return nil, err
			end
			out[key] = c
		end
		acc.size += total - 1
		return out, nil
	end
	return nil, `unsupported {t} at {path}`
end

-- Approximate JSON length of a value (nil, err) when it cannot be stored.
function SessionLock.measure(value: any): (number?, string?)
	if value == nil then
		return 4, nil
	end
	local acc: Acc = { size = 0 }
	local _, err = copyValue(value, "", 0, acc)
	if err then
		return nil, err
	end
	return acc.size, nil
end

-- Deep copy of a player state ready to store: the top-level `derived` slice is dropped (it is recomputed on
-- load and must never be trusted), the caller's table is never mutated, and the value is validated as
-- JSON-storable. Returns (copy, bytes, nil, note?) or (nil, bytes, errCode, detail) with errCode "BadState" |
-- "Unserializable" | "TooLarge". A string value that is not valid UTF-8 (e.g. a name cut inside a multi-byte
-- character) would make the engine refuse the whole save forever, so the COPY gets it repaired (invalid bytes
-- dropped) and `note` says how many and where; the caller's table is untouched. Invalid UTF-8 keys are refused.
function SessionLock.snapshot(state: any, maxBytes: number?): (any, number, string?, string?)
	if type(state) ~= "table" then
		return nil, 0, "BadState", "state is not a table"
	end
	local acc: Acc = { size = SessionLock.ENVELOPE_OVERHEAD + 2, repair = true }
	local out = {}
	local count = 0
	for k, v in state do
		if type(k) ~= "string" then
			return nil, acc.size, "Unserializable", "non-string top-level key"
		end
		if utf8.len(k) == nil then
			return nil, acc.size, "Unserializable", "invalid UTF-8 top-level key"
		end
		if k == "derived" then
			continue
		end
		acc.size += stringCost(k) + 2
		local c, err = copyValue(v, k, 1, acc)
		if err then
			return nil, acc.size, "Unserializable", err
		end
		out[k] = c
		count += 1
	end
	local limit = maxBytes or SessionLock.MAX_BYTES
	if acc.size > limit then
		return nil, acc.size, "TooLarge", `{acc.size} bytes > limit {limit}`
	end
	local note: string? = nil
	if acc.repaired then
		note = `repaired {acc.repaired} string(s) with invalid UTF-8 (first at {acc.firstRepair})`
	end
	return out, acc.size, nil, note
end

-- Deep copy of an arbitrary JSON-able value (used by the mock store); errors on unstorable values.
function SessionLock.copy(value: any): (any, number?, string?)
	if value == nil then
		return nil, 4, nil
	end
	local acc: Acc = { size = 0 }
	local c, err = copyValue(value, "", 0, acc)
	if err then
		return nil, nil, err
	end
	return c, acc.size, nil
end

-- Pick the best of several candidate envelopes (backups): highest seq, then newest savedAt, data required.
function SessionLock.newest(candidates: { Envelope }): Envelope?
	local best: Envelope? = nil
	for _, env in candidates do
		if env.data == nil then
			continue
		end
		if best == nil then
			best = env
		else
			local b = best :: Envelope
			if env.seq > b.seq or (env.seq == b.seq and env.savedAt > b.savedAt) then
				best = env
			end
		end
	end
	return best
end

return SessionLock
