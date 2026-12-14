local base = {a = 1}
local mid = setmetatable({b = 2}, {__index = base})
local obj = setmetatable({c = 3}, {__index = mid})
print(obj.a, obj.b, obj.c, obj.d, rawget(obj, "a"))
base.a = 10
print(obj.a)
obj.a = 5
print(obj.a, base.a)
