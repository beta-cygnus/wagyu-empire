local adder = setmetatable({}, {__call = function(self, a, b) return a + b, self end})
local r, s = adder(2, 3)
print(r, s == adder)
local Class = {}
Class.__index = Class
setmetatable(Class, {__call = function(cls, ...) local o = setmetatable({}, cls); o:init(...); return o end})
function Class:init(x, y) self.x, self.y = x, y end
local o = Class(3, 4)
print(o.x, o.y, getmetatable(o) == Class)
print(select("#", pcall(adder, 1, 1)))
