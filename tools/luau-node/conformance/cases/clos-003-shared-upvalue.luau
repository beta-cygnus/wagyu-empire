local function make()
  local v = 0
  return function() return v end, function(x) v = x end
end
local get, set = make()
set(5)
print(get())
set(get() * 2)
print(get())
local x = 1
local f = function() return x end
x = 2
print(f())
local g = (function() local y = 1 local function h() y += 1 return y end return h end)()
print(g(), g())
