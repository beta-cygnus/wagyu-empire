local Base = {}
Base.__index = Base
Base.__tostring = function() return "BASE" end
Base.__add = function() return "added" end
local Derived = setmetatable({}, {__index = Base})
Derived.__index = Derived
local obj = setmetatable({}, Derived)
print(tostring(obj):sub(1, 6), pcall(function() return obj + 1 end) == false)
local direct = setmetatable({}, Base)
print(tostring(direct), direct + 1)
