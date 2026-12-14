local eqcalls = 0
local mt = {__eq = function(a, b) eqcalls += 1; return a.id == b.id end}
local a = setmetatable({id = 1}, mt)
local b = setmetatable({id = 1}, mt)
local c = setmetatable({id = 2}, mt)
print(a == b, a ~= b, a == c, eqcalls)
print(a == a, eqcalls)
print(a == 1, eqcalls)
print(rawequal(a, b))
local t = {}
t[a] = "a"
print(t[b])
