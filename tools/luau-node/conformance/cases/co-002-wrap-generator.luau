local gen = coroutine.wrap(function()
  for i = 1, 3 do coroutine.yield(i, i * i) end
end)
for a, b in gen do print(a, b) end
local gen2 = coroutine.wrap(function() coroutine.yield("x") end)
print(gen2(), gen2())
