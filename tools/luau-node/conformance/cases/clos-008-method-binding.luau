local obj = {name = "o"}
function obj:greet(g) return g .. " " .. self.name end
local f = obj.greet
print(obj:greet("hi"), f(obj, "yo"), obj.greet(obj, "hey"))
print((pcall(f, nil, "x")))
local bound = function(...) return obj:greet(...) end
print(bound("bound"))
