local function relay(...) return coroutine.yield(...) end
local co = coroutine.create(function(...)
  local a, b, c = relay(...)
  local n = select("#", relay())
  return a, b, c, n
end)
print(coroutine.resume(co, 1, 2))
print(coroutine.resume(co, "x", nil, "z"))
print(coroutine.resume(co, nil, nil, nil, nil))
