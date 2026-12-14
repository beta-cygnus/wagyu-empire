local fns = {}
local co = coroutine.wrap(function()
  for i = 1, 3 do
    local ok, v = pcall(function()
      local got = coroutine.yield(i)
      fns[i] = function() return i .. got end
      if got == "bad" then error("bad" .. i, 0) end
      return got
    end)
    coroutine.yield(tostring(ok) .. v)
  end
  return "fin"
end)
local trace = {}
trace[#trace + 1] = co()
trace[#trace + 1] = co("a")
trace[#trace + 1] = co()
trace[#trace + 1] = co("bad")
trace[#trace + 1] = co()
trace[#trace + 1] = co("c")
trace[#trace + 1] = co()
print(table.concat(trace, " "))
print(fns[1](), fns[2](), fns[3]())
