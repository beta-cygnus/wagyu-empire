local co = coroutine.wrap(function()
  local function iter(_, i)
    i += 1
    if i > 3 then return nil end
    coroutine.yield("tick" .. i)
    return i
  end
  for i in iter, nil, 0 do print("body", i) end
  return "finished"
end)
print(co()) print(co()) print(co()) print(co())
