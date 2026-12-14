local fib = setmetatable({[0] = 0, [1] = 1}, {__index = function(t, n)
  local v = t[n - 1] + t[n - 2]
  t[n] = v
  return v
end})
print(fib[30], fib[50])
print(rawget(fib, 20), rawget(fib, 51))
