-- debug.traceback(thread, msg) describes THAT thread, not the caller (rbxmock's scheduler relies on it
-- to report where a game thread died).
local function inner()
	local t = nil
	return t.x -- line 5
end
local function outer()
	inner()
end
local co = coroutine.create(outer)
local ok, err = coroutine.resume(co)
print(ok, string.match(err, ":(%d+: .*)$"))
local tb = debug.traceback(co, "msg")
print(string.sub(tb, 1, 4) == "msg\n")
print(string.find(tb, ":5", 1, true) ~= nil)
-- the caller's own line (13, the debug.traceback call) must not appear in the dead thread's traceback
print(string.find(tb, ":13", 1, true) == nil)
-- a non-string message is returned unchanged
local t = {}
print(debug.traceback(co, t) == t)
