local function msg(f) local ok, e = pcall(f) assert(not ok) return e end
print(msg(function() local t = nil; return t.x end):find("attempt to index nil with 'x'", 1, true) ~= nil)
print(msg(function() local f; f() end):find("attempt to call a nil value", 1, true) ~= nil)
print(msg(function() local t = {}; t.x.y = 1 end):find("attempt to index nil with 'y'", 1, true) ~= nil)
print(msg(function() local t = {}; t() end):find("attempt to call a table value", 1, true) ~= nil)
print(msg(function() local n = 5; return n.x end):find("attempt to index number with 'x'", 1, true) ~= nil)
-- integrator fix: real Luau compiles `obj:m()` to NAMECALL, whose failure is reported by luaG_methoderror as
-- "attempt to call missing method 'nope' of string" (not the generic "attempt to call a nil value").
print(msg(function() return ("x"):nope() end):find("attempt to call missing method 'nope' of string", 1, true) ~= nil)
print(msg(function() undefinedGlobal() end):find("attempt to call a nil value", 1, true) ~= nil)
