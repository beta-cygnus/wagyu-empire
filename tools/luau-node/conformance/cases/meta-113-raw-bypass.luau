local mt = {__index = function() return "idx" end, __newindex = function() error("blocked") end, __len = function() return 99 end, __eq = function() return true end}
local t = setmetatable({1, 2}, mt)
print(rawget(t, "z"), t.z, rawlen(t), #t)
rawset(t, "z", 1)
print(t.z, rawequal(t, setmetatable({}, mt)), t == setmetatable({}, mt))
print((pcall(function() t.w = 1 end)))
