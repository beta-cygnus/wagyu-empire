-- UNCERTAIN: yielding inside __index; supported by Luau but unverified here
local t = setmetatable({}, {__index = function(_, k) return coroutine.yield(k) end})
local co = coroutine.wrap(function() return "got " .. t.foo end)
print(co())
print(co("bar"))
