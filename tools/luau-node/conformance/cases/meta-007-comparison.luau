local M = {}
M.__index = M
M.__lt = function(a, b) return a.v < b.v end
M.__le = function(a, b) return a.v <= b.v end
local function new(v) return setmetatable({v = v}, M) end
local a, b = new(1), new(2)
print(a < b, a <= b, a > b, a >= b, b > a, b >= a, a < a, a <= a)
local list = {new(3), new(1), new(2)}
table.sort(list)
print(list[1].v, list[2].v, list[3].v)
table.sort(list, function(x, y) return x > y end)
print(list[1].v, list[2].v, list[3].v)
