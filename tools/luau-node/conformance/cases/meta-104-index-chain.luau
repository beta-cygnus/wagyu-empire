local A = {foo = "A.foo"}
local B = setmetatable({bar = "B.bar"}, {__index = A})
local C = setmetatable({}, {__index = B})
local D = setmetatable({}, {__index = function(t, k) return "fn:" .. k end})
local E = setmetatable({}, {__index = D})
print(C.foo, C.bar, C.baz)
print(E.anything, rawget(E, "anything"))
print(rawget(C, "foo"))
