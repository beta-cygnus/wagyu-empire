local co = coroutine.create(function(...)
  print("args", select("#", ...), ...)
  local a, b = coroutine.yield()
  print("resumed with", a, b)
  return
end)
print(select("#", coroutine.resume(co, 1, nil, 3)))
print(select("#", coroutine.resume(co, "x")))
