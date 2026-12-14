local function gen(n)
  return coroutine.wrap(function()
    for i = 1, n do coroutine.yield(i, i * i) end
  end)
end
for i, sq in gen(3) do print(i, sq) end
local consumer = coroutine.create(function()
  local total = 0
  local function it(_, c)
    local v = coroutine.yield("need")
    if v then return (c or 0) + 1, v end
  end
  for i, v in it do total += v end
  return total
end)
print(coroutine.resume(consumer))
print(coroutine.resume(consumer, 5))
print(coroutine.resume(consumer, 7))
print(coroutine.resume(consumer, nil))
