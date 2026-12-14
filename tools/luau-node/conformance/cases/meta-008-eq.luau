local calls = 0
local mt = {__eq = function(a, b) calls += 1 return a.id == b.id end}
local a, b, c = setmetatable({id = 1}, mt), setmetatable({id = 1}, mt), setmetatable({id = 2}, mt)
print(a == b, a == c, a ~= c, a == a, calls)
print(a == 1, rawequal(a, b), calls)
