print(xpcall(function() error("oops", 0) end, function(m) return "handled: " .. m end))
print(xpcall(function(a, b) return a * b end, print, 6, 7))
print(xpcall(function() return "fine" end, function() return "never" end))
local tb
xpcall(function() error("deep", 0) end, function(m) tb = debug.traceback(m) return m end)
print(type(tb), tb:sub(1, 4))
