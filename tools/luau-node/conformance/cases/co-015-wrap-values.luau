local w = coroutine.wrap(function(a, b)
  local c, d = coroutine.yield(a + b, a * b)
  return c .. d
end)
print(w(3, 4))
print(w("x", "y"))
