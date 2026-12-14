print(next({}))
print(next({5}))
local t = {a = 1}
local k, v = next(t)
print(k, v, next(t, k))
local mt = setmetatable({}, {__index = function() return "dflt" end, __newindex = function() error("no") end, __len = function() return 7 end})
print(mt.x, rawget(mt, "x"), #mt, rawlen(mt))
rawset(mt, "y", 1)
print(rawget(mt, "y"), rawequal(mt, mt), rawequal({}, {}), rawequal("a", "a"))
