local co = coroutine.create(function()
  local ok, e = pcall(function()
    coroutine.yield()
    local t = nil
    return t.field
  end)
  return ok, e
end)
coroutine.resume(co)
local _, ok, e = coroutine.resume(co)
print(ok, e:match(":(%d+): (.*)$"))
local co2 = coroutine.create(function() coroutine.yield() error("after yield") end)
coroutine.resume(co2)
local ok2, e2 = coroutine.resume(co2)
print(ok2, e2:match(":(%d+): (.*)$"))
print(coroutine.status(co2))
