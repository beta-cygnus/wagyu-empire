local function collect(t)
  return coroutine.wrap(function()
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do coroutine.yield(k, t[k]) end
  end)
end
local parts = {}
for k, v in collect({b = 2, a = 1, c = 3}) do parts[#parts + 1] = k .. v end
print(table.concat(parts, " "))
