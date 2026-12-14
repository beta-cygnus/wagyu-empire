local log = {}
local function task(name, n)
  return coroutine.create(function()
    for i = 1, n do
      log[#log + 1] = name .. i
      coroutine.yield()
    end
  end)
end
local tasks = {task("A", 3), task("B", 1), task("C", 2)}
local alive = #tasks
while alive > 0 do
  alive = 0
  for _, t in ipairs(tasks) do
    if coroutine.status(t) ~= "dead" then
      coroutine.resume(t)
      if coroutine.status(t) ~= "dead" then alive += 1 end
    end
  end
end
print(table.concat(log, " "))
