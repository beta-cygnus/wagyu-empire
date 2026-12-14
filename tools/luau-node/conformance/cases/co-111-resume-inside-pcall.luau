local inner = coroutine.create(function(x)
  while true do x = coroutine.yield(x * 2) end
end)
local outer = coroutine.wrap(function()
  local results = {}
  for i = 1, 3 do
    local ok, a, b = pcall(coroutine.resume, inner, i)
    results[#results + 1] = tostring(ok) .. tostring(a) .. tostring(b)
    coroutine.yield(#results)
  end
  return table.concat(results, " ")
end)
print(outer(), outer(), outer(), outer())
