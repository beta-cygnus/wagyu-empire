--!nonstrict
-- Report (SR): result collection for Studio test suites (server and client side).
-- See tools/studio/README.md for the suite interface. Never prints anything in a normal play session: only the
-- StudioTest scripts create reports, and they return at once when GetTestArgs() is nil.
--
--   local r = Report.new("boot", "server")
--   r:check(name, cond, message?) -> boolean      r:pass(name)   r:fail(name, message)
--   r:note(text)   r:metric(name, value)           r:addLog(kind "error"|"warning", message, source)
--   r:errorCount() / r:warningCount()             r:merge(otherReportTable, prefix)
--   r:toTable(seconds) -> the EndTest report (STUDIO_FRAME section 3 shape plus errorCount, warningCount, metrics)
--   Report.captureLogs(side, sinceUnix, sink) -> stop()   (LogService history + MessageOut + ScriptContext.Error)
--   Report.encode(t) -> json      Report.printChunked(tag, text)      Report.cap(text, n)

local HttpService = game:GetService("HttpService")
local LogService = game:GetService("LogService")
local ScriptContext = game:GetService("ScriptContext")

local Report = {}
Report.__index = Report

Report.MAX_TEXT = 400 -- characters kept per message
Report.MAX_LIST = 60 -- entries kept per list (failures, errors, warnings, notes)
Report.CHUNK = 900 -- bytes per printed line of a chunked payload

-- Cuts a string to at most n bytes without splitting a UTF-8 sequence.
local function cutUtf8(s: string, n: number): string
	if #s <= n then
		return s
	end
	local i = n
	while i > 0 do
		local b = string.byte(s, i + 1)
		if b == nil or b < 0x80 or b >= 0xC0 then
			break
		end
		i -= 1
	end
	return string.sub(s, 1, i)
end
Report.cutUtf8 = cutUtf8

function Report.cap(text: any, n: number?): string
	local s = tostring(text)
	local limit = n or Report.MAX_TEXT
	if #s > limit then
		return cutUtf8(s, limit - 3) .. "..."
	end
	return s
end

function Report.new(suite: string, side: string?)
	local self = setmetatable({}, Report)
	self.suite = suite
	self.side = side or "server"
	self.passed = 0
	self.failed = 0
	self.failures = {}
	self.notes = {}
	self.metrics = {}
	-- logs[kind][message] = { order = n, [source] = count }; source is "server", "server-sc", "client", "client-sc", ...
	self.logs = { error = {}, warning = {} }
	self.logOrder = 0
	return self
end

function Report:pass(name: string)
	self.passed += 1
end

function Report:fail(name: string, message: any?)
	self.failed += 1
	if #self.failures < Report.MAX_LIST then
		table.insert(self.failures, { name = Report.cap(name, 200), message = Report.cap(message or "failed") })
	end
end

function Report:check(name: string, cond: any, message: any?): boolean
	if cond then
		self:pass(name)
		return true
	end
	self:fail(name, message or "check failed")
	return false
end

function Report:note(text: any)
	if #self.notes < Report.MAX_LIST then
		table.insert(self.notes, Report.cap(text))
	end
end

function Report:metric(name: string, value: any)
	if type(value) ~= "number" and type(value) ~= "boolean" then
		value = Report.cap(value, 120)
	end
	self.metrics[name] = value
end

function Report:addLog(kind: string, message: any, source: string?, count: number?)
	if self.suite == "multi" and kind == "error" and type(message) == "string"
		and message:match("^Server Kick Message: Studio multi test: this player leaves on purpose; Metadata:%s*$") then
		self:note("Expected disconnect: " .. message)
		return
	end
	local bucket = self.logs[kind]
	if bucket == nil then
		return
	end
	local key = Report.cap(message)
	local e = bucket[key]
	if e == nil then
		self.logOrder += 1
		e = { order = self.logOrder }
		bucket[key] = e
	end
	local src = source or self.side
	e[src] = (e[src] or 0) + (count or 1)
end

-- Occurrences of one message: per side the larger of MessageOut and ScriptContext.Error counts (they report the
-- same error twice); overall the larger of the server side and the sum of all client sides (in play solo both
-- sides may see the same message because they share one process).
local function occurrences(e): number
	local server = math.max(e.server or 0, e["server-sc"] or 0)
	local clients = 0
	local seen = {}
	for k, v in e do
		if type(k) == "string" and k ~= "order" and string.sub(k, 1, 6) == "client" then
			local base = string.gsub(k, "%-sc$", "")
			if not seen[base] then
				seen[base] = true
				clients += math.max(e[base] or 0, e[base .. "-sc"] or 0)
			end
		end
	end
	return math.max(server, clients)
end

function Report:_list(kind: string): ({ string }, number)
	local entries = {}
	local total = 0
	for message, e in self.logs[kind] do
		local n = occurrences(e)
		if n > 0 then
			total += n
			table.insert(entries, { message = message, n = n, order = e.order })
		end
	end
	table.sort(entries, function(a, b)
		return a.order < b.order
	end)
	local out = {}
	for i, e in entries do
		if i > Report.MAX_LIST then
			table.insert(out, string.format("... %d more distinct messages", #entries - Report.MAX_LIST))
			break
		end
		table.insert(out, if e.n > 1 then string.format("%s (x%d)", e.message, e.n) else e.message)
	end
	return out, total
end

function Report:errorCount(): number
	local _, n = self:_list("error")
	return n
end

function Report:warningCount(): number
	local _, n = self:_list("warning")
	return n
end

function Report:errorSummary(max: number?): string
	local list = self:_list("error")
	local parts = {}
	for i, m in list do
		if i > (max or 3) then
			break
		end
		table.insert(parts, m)
	end
	return table.concat(parts, " | ")
end

-- Merges a report table produced by another side (a client suite) into this one.
function Report:merge(other: any, prefix: string?)
	if type(other) ~= "table" then
		return
	end
	local p = prefix or ""
	self.passed += tonumber(other.passed) or 0
	local failedBefore = #self.failures
	for _, f in (if type(other.failures) == "table" then other.failures else {}) do
		if #self.failures < Report.MAX_LIST then
			table.insert(self.failures, { name = Report.cap(p .. tostring(f.name), 200), message = Report.cap(f.message) })
		end
	end
	local otherFailed = tonumber(other.failed) or 0
	self.failed += math.max(otherFailed, #self.failures - failedBefore)
	for _, n in (if type(other.notes) == "table" then other.notes else {}) do
		self:note(p .. tostring(n))
	end
	for k, v in (if type(other.metrics) == "table" then other.metrics else {}) do
		self.metrics[k] = v
	end
end

function Report:toTable(seconds: number?)
	local errors, errorCount = self:_list("error")
	local warnings, warningCount = self:_list("warning")
	return {
		suite = self.suite,
		side = self.side,
		passed = self.passed,
		failed = self.failed,
		failures = self.failures,
		errors = errors,
		warnings = warnings,
		errorCount = errorCount,
		warningCount = warningCount,
		notes = self.notes,
		metrics = self.metrics,
		seconds = math.floor((seconds or 0) * 10 + 0.5) / 10,
	}
end

-- Calls sink(kind, message, source) for every error and warning of this side: first the LogService history
-- (entries stamped at or after sinceUnix), then live MessageOut, and ScriptContext.Error (source side.."-sc").
-- Returns a function that stops the capture.
function Report.captureLogs(side: string, sinceUnix: number?, sink: (string, string, string) -> ())
	local function kindOf(mtype): string?
		if mtype == Enum.MessageType.MessageError then
			return "error"
		elseif mtype == Enum.MessageType.MessageWarning then
			return "warning"
		end
		return nil
	end
	local ok, history = pcall(function()
		return LogService:GetLogHistory()
	end)
	if ok and type(history) == "table" then
		for _, h in history do
			local kind = kindOf(h.messageType)
			if kind and (sinceUnix == nil or (tonumber(h.timestamp) or 0) >= sinceUnix) then
				sink(kind, tostring(h.message), side)
			end
		end
	end
	local c1 = LogService.MessageOut:Connect(function(message, mtype)
		local kind = kindOf(mtype)
		if kind then
			sink(kind, tostring(message), side)
		end
	end)
	local c2 = ScriptContext.Error:Connect(function(message)
		sink("error", tostring(message), side .. "-sc")
	end)
	return function()
		c1:Disconnect()
		c2:Disconnect()
	end
end

function Report.encode(t: any): string
	local ok, json = pcall(function()
		return HttpService:JSONEncode(t)
	end)
	if ok then
		return json
	end
	return HttpService:JSONEncode({ encodeError = Report.cap(json) })
end

-- Prints `<tag> <text>` when short, otherwise `<tag>-PART i/n <chunk>` lines (no chunk splits a UTF-8 sequence).
function Report.printChunked(tag: string, text: string)
	if #text <= Report.CHUNK then
		print(tag .. " " .. text)
		return
	end
	local chunks = {}
	local rest = text
	while #rest > 0 do
		local piece = cutUtf8(rest, Report.CHUNK)
		if #piece == 0 then
			piece = string.sub(rest, 1, Report.CHUNK)
		end
		table.insert(chunks, piece)
		rest = string.sub(rest, #piece + 1)
	end
	for i, c in chunks do
		print(string.format("%s-PART %d/%d %s", tag, i, #chunks, c))
	end
end

return Report
