local callable = setmetatable({}, {__call = function(self, x) local y = coroutine.yield(x * 2) return y + 1 end})
local iterable = setmetatable({}, {__iter = function()
  local i = 0
  return function() i += 1; if i <= 2 then return i, coroutine.yield("it" .. i) end end
end})
local co = coroutine.wrap(function()
  local r = callable(5)
  local got = {}
  for i, v in iterable do got[#got + 1] = i .. "=" .. tostring(v) end
  return r, table.concat(got, ",")
end)
print(co())
print(co(10))
print(co("a"))
print(co("b"))
