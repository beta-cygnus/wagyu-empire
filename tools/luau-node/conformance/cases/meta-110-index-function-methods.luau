local Class = {}
Class.__index = function(self, k)
  if k == "greet" then return function(s, who) return "hi " .. who .. " from " .. s.name end end
  return nil
end
local o = setmetatable({name = "o"}, Class)
print(o:greet("you"))
print(o.missing)
local function make(n)
  return setmetatable({n = n}, {__call = function(self, x) return make(self.n + x) end, __tostring = function(s) return "M" .. s.n end})
end
print(tostring(make(1)(2)(3)))
