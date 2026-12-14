local mt = {}
mt.__lt = function(a, b) return a.v < b.v end
mt.__le = function(a, b) return a.v <= b.v end
local function V(x) return setmetatable({v = x}, mt) end
local x, y = V(1), V(2)
print(x < y, x > y, x <= y, x >= y, y <= y)
local log = {}
local mt2 = {__lt = function(a, b) table.insert(log, a.n .. "<" .. b.n); return false end}
local p = setmetatable({n = "p"}, mt2)
local q = setmetatable({n = "q"}, mt2)
local _ = p > q
print(table.concat(log))
