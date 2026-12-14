--!nonstrict
-- RealSaves (SD): the --real-saves half of the Studio driver plus pure helpers shared with the saves suite.
-- Not a suite (it has no run function). tools/studio/driver.template.luau requires it in EDIT mode when run.mjs
-- was given --real-saves and calls, in this order:
--   before(CONFIG, say)       sets the place / universe ids of the owner's private place, then protects the
--                             owner's own keys with a GUARD: a backup in the dedicated key
--                             WE_StudioTest_Guard_v1/owner_backup_v1 written BEFORE any session. A guard left
--                             "pending" by a crashed or timed-out run is restored first and reused (never replaced
--                             by the current, possibly test-polluted values).
--   play(CONFIG, args, say)   runs the suite's session plan (suite module field `plan`, else one session): per
--                             session prep(api) in edit mode, StudioTestService:ExecutePlayModeAsync(args), then
--                             after(api, report) in edit mode; returns one merged report.
--   after(CONFIG, say)        restores every protected key from the guard, waits, re-reads and compares (presence,
--                             canonical size, hash); only then marks the guard "restored".
-- The driver prints "STUDIO-DRIVER guard <state> ..." lines; run.mjs fails the run unless the last one is
-- "guard restored". Never prints ids: user keys appear only as hashes.

local HttpService = game:GetService("HttpService")

local RealSaves = {}

RealSaves.PROFILE_STORE = "WagyuEmpire_Players_v1" -- DataService.DEFAULT_STORE_NAME
RealSaves.LB_STORES = { "WE_LB_earnings_v1", "WE_LB_bestSale_v1", "WE_LB_legacy_v1", "WE_LB_a5_v1" }
RealSaves.GUARD_STORE = "WE_StudioTest_Guard_v1"
RealSaves.GUARD_KEY = "owner_backup_v1"
RealSaves.TEST_STORE = "WE_StudioTest_Engine_v1"
RealSaves.MAX_VALUE = 4194304

-- ---------------------------------------------------------------------------------------------------------
-- pure helpers (edit mode and play sessions)
-- ---------------------------------------------------------------------------------------------------------

-- Canonical JSON-like text with sorted keys; `digits` significant digits for numbers (17 = exact doubles).
local function canonInto(v, out, digits, depth)
	local t = type(v)
	if depth > 80 then
		table.insert(out, "<deep>")
		return
	end
	if t == "table" then
		local n, count = #v, 0
		for _ in v do
			count += 1
		end
		if n > 0 and n == count then
			table.insert(out, "[")
			for i = 1, n do
				if i > 1 then
					table.insert(out, ",")
				end
				canonInto(v[i], out, digits, depth + 1)
			end
			table.insert(out, "]")
			return
		end
		local keys = {}
		for k in v do
			table.insert(keys, { s = (if type(k) == "string" then "s:" else "n:") .. tostring(k), k = k })
		end
		table.sort(keys, function(a, b)
			return a.s < b.s
		end)
		table.insert(out, "{")
		for i, e in keys do
			if i > 1 then
				table.insert(out, ",")
			end
			table.insert(out, e.s)
			table.insert(out, "=")
			canonInto(v[e.k], out, digits, depth + 1)
		end
		table.insert(out, "}")
	elseif t == "number" then
		if v ~= v then
			table.insert(out, "nan")
		elseif v == math.floor(v) and math.abs(v) < 2 ^ 53 then
			table.insert(out, string.format("%d", v))
		else
			table.insert(out, string.format("%." .. digits .. "g", v))
		end
	elseif t == "string" then
		table.insert(out, string.format("%q", v))
	else
		table.insert(out, tostring(v))
	end
end

function RealSaves.canon(v, digits: number?): string
	local out = {}
	canonInto(v, out, digits or 17, 0)
	return table.concat(out)
end

-- FNV-1a 32 bit, written with letters a..p (no digits, so the runner's id masking never hides it)
function RealSaves.hashText(s: string): string
	local h = 2166136261
	for i = 1, #s do
		h = bit32.bxor(h, string.byte(s, i))
		-- h * 16777619 mod 2^32 exactly in doubles: 16777619 = 2^24 + 403
		h = (h * 403 + bit32.lshift(h, 24)) % 4294967296
	end
	local letters = {}
	for i = 7, 0, -1 do
		local nib = bit32.band(bit32.rshift(h, i * 4), 15)
		table.insert(letters, string.char(97 + nib))
	end
	return table.concat(letters)
end

function RealSaves.hash(v, digits: number?): string
	return RealSaves.hashText(RealSaves.canon(v, digits))
end

-- 1234567 -> "1,234,567" (digit runs stay short, so the runner's masking keeps sizes readable)
function RealSaves.fmt(n: number?): string
	if type(n) ~= "number" then
		return tostring(n)
	end
	local s = string.format("%d", math.floor(n))
	local neg = string.sub(s, 1, 1) == "-"
	if neg then
		s = string.sub(s, 2)
	end
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	if string.sub(out, 1, 1) == "," then
		out = string.sub(out, 2)
	end
	return (if neg then "-" else "") .. out
end

function RealSaves.jsonSize(v): number?
	if v == nil then
		return 0
	end
	local ok, s = pcall(function()
		return HttpService:JSONEncode(v)
	end)
	return if ok then #s else nil
end

-- { present, type, json (JSONEncode length), hash (exact canon), loose (10 significant digits) }
function RealSaves.describe(v)
	return {
		present = v ~= nil,
		type = type(v),
		json = RealSaves.jsonSize(v),
		hash = RealSaves.hash(v),
		loose = RealSaves.hash(v, 10),
	}
end

function RealSaves.descText(d): string
	if not d.present then
		return "absent"
	end
	return string.format("%s json=%s hash=%s", d.type, RealSaves.fmt(d.json), d.hash)
end

-- test-store key where a session mirrors its results (read when Studio ended the session before EndTest)
function RealSaves.shadowKey(sessionName: string): string
	return "shadow_" .. tostring(sessionName)
end

function RealSaves.keyFor(userId: number): string
	return "u_" .. string.format("%d", userId)
end

function RealSaves.keyHash(userId: number): string
	return RealSaves.hashText("key:" .. RealSaves.keyFor(userId))
end

-- Every key the game writes for one user (DataService main key, rolling backups, forensic copy; the four boards).
function RealSaves.protectedEntries(userId: number)
	local key = RealSaves.keyFor(userId)
	local list = {}
	for _, k in { key, key .. "_b1", key .. "_b2", key .. "_corrupt" } do
		table.insert(list, { store = RealSaves.PROFILE_STORE, ordered = false, key = k })
	end
	for _, s in RealSaves.LB_STORES do
		table.insert(list, { store = s, ordered = true, key = string.format("%d", userId) })
	end
	return list
end

-- ---------------------------------------------------------------------------------------------------------
-- edit-mode driver part
-- ---------------------------------------------------------------------------------------------------------

local state = { guardOk = false, backup = nil, userId = nil, runId = nil, idsSet = false }

local function retry(label: string, fn, attempts: number?)
	local last
	for i = 1, attempts or 4 do
		local ok, a, b = pcall(fn)
		if ok then
			return true, a, b
		end
		last = a
		if i < (attempts or 4) then
			task.wait(math.min(8, 2 ^ i))
		end
	end
	return false, label .. ": " .. tostring(last)
end

local function DSS()
	return game:GetService("DataStoreService")
end

local function uncached()
	local opts = Instance.new("DataStoreGetOptions")
	opts.UseCache = false
	return opts
end

function RealSaves.readEntry(e)
	if e.ordered then
		local store = DSS():GetOrderedDataStore(e.store)
		return retry("read " .. e.store, function()
			return store:GetAsync(e.key), nil
		end)
	end
	local store = DSS():GetDataStore(e.store)
	return retry("read " .. e.store, function()
		local v, info = store:GetAsync(e.key, uncached())
		local userIds, metadata = nil, nil
		if info then
			pcall(function()
				userIds = info:GetUserIds()
				metadata = info:GetMetadata()
			end)
		end
		return v, { userIds = userIds, metadata = metadata }
	end)
end

function RealSaves.writeEntry(e, present: boolean, value, extra)
	if e.ordered then
		local store = DSS():GetOrderedDataStore(e.store)
		return retry("write " .. e.store, function()
			if present then
				store:SetAsync(e.key, value)
			else
				store:RemoveAsync(e.key)
			end
		end)
	end
	local store = DSS():GetDataStore(e.store)
	return retry("write " .. e.store, function()
		if present then
			local userIds = if extra and type(extra.userIds) == "table" and #extra.userIds > 0 then extra.userIds else nil
			local opts = nil
			if extra and type(extra.metadata) == "table" and next(extra.metadata) ~= nil then
				opts = Instance.new("DataStoreSetOptions")
				opts:SetMetadata(extra.metadata)
			end
			store:SetAsync(e.key, value, userIds, opts)
		else
			store:RemoveAsync(e.key)
		end
	end)
end

local function setIds(cfg, on: boolean)
	local p = if on then cfg.placeId else 0
	local u = if on then cfg.universeId else 0
	local ok1 = pcall(function()
		game:SetPlaceId(p)
	end)
	local ok2 = pcall(function()
		game:SetUniverseId(u)
	end)
	return ok1 and ok2 and game.PlaceId == p and game.GameId == u
end

local function backupHash(backup): string
	local parts = {}
	for _, e in backup.entries do
		table.insert(parts, { e.store, e.key, e.present, RealSaves.canon(e.value, 12) })
	end
	return RealSaves.hash(parts, 12)
end

-- Restores every entry of a backup, waits, re-reads and compares. Returns (allOk, lines).
local function restoreAll(backup, say)
	local bad = {}
	for round = 1, 3 do
		local todo = if round == 1 then backup.entries else bad
		bad = {}
		for _, e in todo do
			local ok, err = RealSaves.writeEntry(e, e.present, e.value, e.extra)
			if not ok then
				say("guard restore write failed (" .. e.store .. "): " .. tostring(err))
			end
		end
		task.wait(7) -- let late or queued writes land, then verify from the store (no cache)
		for _, e in backup.entries do
			local ok, v = RealSaves.readEntry(e)
			local d = RealSaves.describe(v)
			e.after = d
			if not ok or d.present ~= e.present or d.hash ~= e.desc.hash then
				table.insert(bad, e)
			end
		end
		if #bad == 0 then
			return true
		end
		say(string.format("guard restore round %d: %d key(s) differ, retrying", round, #bad))
	end
	return false
end

function RealSaves.before(cfg, say)
	local rs = cfg.realSaves
	state.runId = cfg.runId
	if not setIds(rs, true) then
		say("guard failed: SetPlaceId / SetUniverseId did not take effect")
		setIds(rs, false)
		return false
	end
	state.idsSet = true
	local okUser, userId = pcall(function()
		return game:GetService("StudioService"):GetUserId()
	end)
	if not okUser or type(userId) ~= "number" or userId <= 0 then
		say("guard failed: StudioService:GetUserId() unavailable (" .. tostring(userId) .. ")")
		state.idsSet = not setIds(rs, false)
		return false
	end
	state.userId = userId
	local guardStore
	local okG, guard = retry("guard read", function()
		guardStore = DSS():GetDataStore(RealSaves.GUARD_STORE)
		return guardStore:GetAsync(RealSaves.GUARD_KEY, uncached())
	end, 2)
	if not okG then
		say("guard failed: edit-mode DataStore access: " .. tostring(guard))
		state.idsSet = not setIds(rs, false)
		return false
	end
	say("guard edit-mode DataStore access ok")

	local entries = RealSaves.protectedEntries(userId)
	if type(guard) == "table" and guard.state == "pending" and type(guard.entries) == "table" then
		-- a crashed / timed-out run left the owner's keys modified: restore them before anything else
		say(string.format("guard repair: pending backup of run %s found (%d keys): restoring it first", tostring(guard.runId), #guard.entries))
		for _, e in guard.entries do
			e.desc = RealSaves.describe(e.value)
		end
		if backupHash(guard) ~= guard.hash then
			say("guard failed: the pending backup does not match its own hash; not touching anything")
			state.idsSet = not setIds(rs, false)
			return false
		end
		if not restoreAll(guard, say) then
			say("guard failed: repair of the pending backup could not be verified")
			state.idsSet = not setIds(rs, false)
			return false
		end
		say("guard repaired: the owner's keys equal the pending backup again")
		state.backup = guard
	else
		local backup = { state = "pending", runId = cfg.runId, at = os.time(), entries = {} }
		for _, e in entries do
			local ok, v, extra = RealSaves.readEntry(e)
			if not ok then
				say("guard failed: could not read a protected key (" .. e.store .. "): " .. tostring(v))
				state.idsSet = not setIds(rs, false)
				return false
			end
			table.insert(backup.entries, { store = e.store, ordered = e.ordered, key = e.key, present = v ~= nil, value = v, extra = extra })
		end
		backup.hash = backupHash(backup)
		local okW, errW = retry("guard write", function()
			guardStore:SetAsync(RealSaves.GUARD_KEY, backup)
		end)
		if not okW then
			say("guard failed: could not write the backup: " .. tostring(errW))
			state.idsSet = not setIds(rs, false)
			return false
		end
		local okR, back = retry("guard read-back", function()
			return guardStore:GetAsync(RealSaves.GUARD_KEY, uncached())
		end)
		if not okR or type(back) ~= "table" or back.hash ~= backup.hash or backupHash(back) ~= backup.hash then
			say("guard failed: the backup did not read back identically")
			state.idsSet = not setIds(rs, false)
			return false
		end
		for _, e in backup.entries do
			e.desc = RealSaves.describe(e.value)
		end
		state.backup = backup
	end
	local present = 0
	for _, e in state.backup.entries do
		if e.present then
			present += 1
		end
	end
	local main = state.backup.entries[1]
	say(string.format("guard pending keys=%d present=%d ownerKey(before)=%s", #state.backup.entries, present, RealSaves.descText(main.desc)))
	state.guardOk = true
	return true
end

-- edit-mode api for plan prep / after functions
local function makeApi(cfg, merged, prefix, carry)
	local userId = state.userId
	local api = { carry = carry, key = if userId then RealSaves.keyFor(userId) else nil, keyHash = if userId then RealSaves.keyHash(userId) else nil }
	local profile = DSS():GetDataStore(RealSaves.PROFILE_STORE)
	function api.now(): number
		return DateTime.now().UnixTimestampMillis / 1000
	end
	function api.read(key: string?)
		local ok, v, info = retry("read", function()
			local value, keyInfo = profile:GetAsync(key or api.key, uncached())
			return value, keyInfo
		end)
		if not ok then
			error(v, 0)
		end
		return v, info
	end
	function api.write(key: string?, value)
		local ok, err = retry("write", function()
			if value == nil then
				profile:RemoveAsync(key or api.key)
			else
				profile:SetAsync(key or api.key, value)
			end
		end)
		if not ok then
			error(err, 0)
		end
	end
	function api.readBoard(storeName: string)
		local ok, v = retry("read board", function()
			return DSS():GetOrderedDataStore(storeName):GetAsync(string.format("%d", userId))
		end)
		if not ok then
			error(v, 0)
		end
		return v
	end
	function api.writeBoard(storeName: string, value)
		local ok, err = retry("write board", function()
			local s = DSS():GetOrderedDataStore(storeName)
			if value == nil then
				s:RemoveAsync(string.format("%d", userId))
			else
				s:SetAsync(string.format("%d", userId), value)
			end
		end)
		if not ok then
			error(err, 0)
		end
	end
	function api.check(name: string, cond, msg)
		if cond then
			merged.passed += 1
		else
			merged.failed += 1
			table.insert(merged.failures, { name = prefix .. name, message = string.sub(tostring(msg or "check failed"), 1, 400) })
		end
		return cond and true or false
	end
	function api.note(text)
		table.insert(merged.notes, prefix .. string.sub(tostring(text), 1, 400))
	end
	function api.metric(name: string, value)
		merged.metrics[prefix .. name] = value
		carry[name] = value
	end
	api.describe = RealSaves.describe
	api.descText = RealSaves.descText
	api.hash = RealSaves.hash
	api.fmt = RealSaves.fmt
	return api
end

local function mergeReport(merged, r, prefix)
	merged.passed += tonumber(r.passed) or 0
	merged.failed += tonumber(r.failed) or 0
	for _, f in r.failures or {} do
		table.insert(merged.failures, { name = prefix .. tostring(f.name), message = f.message })
	end
	for _, e in r.errors or {} do
		table.insert(merged.errors, prefix .. tostring(e))
	end
	for _, w in r.warnings or {} do
		table.insert(merged.warnings, prefix .. tostring(w))
	end
	merged.errorCount += tonumber(r.errorCount) or 0
	merged.warningCount += tonumber(r.warningCount) or 0
	for _, n in r.notes or {} do
		table.insert(merged.notes, prefix .. tostring(n))
	end
	for k, v in r.metrics or {} do
		merged.metrics[prefix .. k] = v
	end
	if r.clients and #merged.clients == 0 then
		merged.clients = r.clients
	end
end

function RealSaves.play(cfg, args, say)
	local t0 = os.clock()
	local merged = {
		suite = cfg.suite, side = "server", mode = cfg.mode, passed = 0, failed = 0, failures = {}, errors = {},
		warnings = {}, errorCount = 0, warningCount = 0, notes = {}, metrics = {}, clients = {}, seconds = 0,
	}
	if cfg.realSaves.restoreOnly then
		table.insert(merged.notes, "restore only: no play session")
		return merged
	end
	if not state.guardOk then
		if game.PlaceId ~= 0 then
			error("guard failed and the place id could not be reset: no play session", 0)
		end
		table.insert(merged.notes, "GUARD FAILED: sessions run on the in-memory mock (no real saves)")
	end
	local suites = script.Parent
	local plan = nil
	local mod = suites:FindFirstChild(cfg.suite)
	if mod then
		local ok, m = pcall(require, mod)
		if ok and type(m) == "table" and type(m.plan) == "table" then
			plan = m.plan
		end
	end
	plan = plan or { { name = "main" } }
	local only = args.only -- optional: comma list of session names to run
	local carry = {}
	local STS = game:GetService("StudioTestService")
	for i, sess in plan do
		if type(only) == "string" and not string.find("," .. only .. ",", "," .. sess.name .. ",", 1, true) then
			continue
		end
		local prefix = string.format("[%d:%s] ", i, sess.name)
		local api = makeApi(cfg, merged, prefix .. "edit: ", carry)
		local a = table.clone(args)
		a.session = i
		a.sessionName = sess.name
		a.realSaves = state.guardOk
		a.guardKeyHash = api.keyHash
		for k, v in sess.args or {} do
			a[k] = v
		end
		if sess.prep and state.guardOk then
			local okP, extra = pcall(sess.prep, api)
			if not okP then
				api.check("prep", false, extra)
			elseif type(extra) == "table" then
				for k, v in extra do
					a[k] = v
				end
			end
		end
		local flat = {}
		for k, v in carry do
			if type(v) ~= "table" then
				flat[k] = v
			end
		end
		a.carry = flat
		local testStore = DSS():GetDataStore(RealSaves.TEST_STORE)
		pcall(function()
			testStore:RemoveAsync(RealSaves.shadowKey(sess.name))
		end)
		say(string.format("session %d %s start", i, sess.name))
		local s0 = os.clock()
		local okS, value = pcall(function()
			return STS:ExecutePlayModeAsync(a)
		end)
		local secs = os.clock() - s0
		if okS and type(value) == "string" then
			local okJ, decoded = pcall(function()
				return HttpService:JSONDecode(value)
			end)
			if okJ then
				value = decoded
			end
		end
		say(string.format("session %d %s end ok=%s seconds=%.1f type=%s", i, sess.name, tostring(okS), secs, typeof(value)))
		merged.metrics[prefix .. "seconds"] = math.floor(secs * 10 + 0.5) / 10
		local report = nil
		if okS and type(value) == "table" and value.passed ~= nil then
			report = value
			mergeReport(merged, value, prefix)
			for k, v in value.metrics or {} do
				carry[sess.name .. "." .. k] = v
			end
		else
			-- Studio ends a play test ~1 s after the game kicked its only player: take the session's mirrored results
			local okSh, shadow = pcall(function()
				return testStore:GetAsync(RealSaves.shadowKey(sess.name), uncached())
			end)
			if okSh and type(shadow) == "table" and shadow.passed ~= nil then
				report = shadow
				mergeReport(merged, shadow, prefix)
				for k, v in shadow.metrics or {} do
					carry[sess.name .. "." .. k] = v
				end
				table.insert(merged.notes, prefix .. string.format("Studio ended this session %.1f s after start without EndTest (the kicked player left); results mirrored by the session to the test store", secs))
			else
				merged.failed += 1
				table.insert(merged.failures, { name = prefix .. "session report", message = string.format("ExecutePlayModeAsync ok=%s returned %s after %.1f s (no EndTest report, no mirrored results)", tostring(okS), if okS then typeof(value) else tostring(value), secs) })
			end
		end
		if sess.after and state.guardOk then
			local okA, errA = pcall(sess.after, api, report)
			if not okA then
				api.check("after", false, errA)
			end
		end
		task.wait(sess.gap or 3)
	end
	merged.seconds = math.floor((os.clock() - t0) * 10 + 0.5) / 10
	return merged
end

function RealSaves.after(cfg, say)
	local backup = state.backup
	if backup == nil then
		if state.idsSet then
			say("guard pending (no backup was taken although the ids were set)")
		else
			say("guard untouched (no backup and no real-saves session: the owner's keys were not touched)")
		end
		return
	end
	local ok = restoreAll(backup, say)
	local main = backup.entries[1]
	say(string.format("guard compare ownerKey before=%s after=%s", RealSaves.descText(main.desc), if main.after then RealSaves.descText(main.after) else "?"))
	local same = 0
	for _, e in backup.entries do
		if e.after and e.after.present == e.present and e.after.hash == e.desc.hash then
			same += 1
		end
	end
	say(string.format("guard compare keys=%d identical=%d", #backup.entries, same))
	if not ok then
		say("guard pending (restore not verified; the backup stays pending for the next run)")
		return
	end
	local okM, errM = retry("guard mark", function()
		local store = DSS():GetDataStore(RealSaves.GUARD_STORE)
		store:UpdateAsync(RealSaves.GUARD_KEY, function(cur)
			if type(cur) ~= "table" then
				return nil
			end
			cur.state = "restored"
			cur.restoredAt = os.time()
			cur.restoredBy = cfg.runId
			return cur
		end)
	end)
	if not okM then
		say("guard pending (keys restored and verified, but the guard could not be marked: " .. tostring(errM) .. ")")
		return
	end
	say("guard restored keys=" .. #backup.entries .. " verified")
end

RealSaves._state = state

return RealSaves
