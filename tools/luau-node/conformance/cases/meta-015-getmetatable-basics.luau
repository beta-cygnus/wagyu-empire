print(getmetatable({}), getmetatable("").__index == string, getmetatable(1), getmetatable(print))
local t = {}
print(setmetatable(t, {}) == t, getmetatable(t) ~= nil)
setmetatable(t, nil)
print(getmetatable(t))
