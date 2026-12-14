local acc = coroutine.wrap(function(first)
  local total = first
  while true do
    local n = coroutine.yield(total)
    total += n
  end
end)
print(acc(10), acc(5), acc(7), acc(-2))
