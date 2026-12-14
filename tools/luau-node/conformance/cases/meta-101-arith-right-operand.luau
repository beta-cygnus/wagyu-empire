local mt = {}
mt.__add = function(a, b) return "add(" .. type(a) .. "," .. type(b) .. ")" end
mt.__sub = function(a, b) return "sub" end
local t = setmetatable({}, mt)
print(5 + t)
print(t + 5)
print(t + t)
print("3" + 4)
print(10 - t)
