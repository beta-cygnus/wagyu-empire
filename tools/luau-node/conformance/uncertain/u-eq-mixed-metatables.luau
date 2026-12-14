-- UNCERTAIN: __eq when only one operand has the metamethod (Lua 5.1 rule: both must share it)
local mt = {__eq = function() return true end}
local a = setmetatable({}, mt)
local b = {}
print(a == b, b == a)
