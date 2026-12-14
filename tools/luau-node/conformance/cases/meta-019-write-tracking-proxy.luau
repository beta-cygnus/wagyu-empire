local function track(t)
  local writes = 0
  local proxy = setmetatable({}, {__index = t, __newindex = function(_, k, v) writes += 1 t[k] = v end})
  return proxy, function() return writes end
end
local p, getWrites = track({x = 1})
p.x = 2 p.y = 3 p.x = 4
print(p.x, p.y, getWrites(), rawget(p, "x"))
