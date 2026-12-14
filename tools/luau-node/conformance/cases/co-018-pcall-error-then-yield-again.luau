local co = coroutine.wrap(function()
  for i = 1, 3 do
    local ok, err = pcall(function()
      coroutine.yield("before" .. i)
      if i == 2 then error("fail" .. i, 0) end
      return "ok"
    end)
    coroutine.yield(tostring(ok) .. (ok and "" or ":" .. err))
  end
  return "end"
end)
local out = {}
for i = 1, 7 do out[#out + 1] = co() end
print(table.concat(out, " "))
