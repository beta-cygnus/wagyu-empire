local log = {}
local ok = pcall(function()
  local ok2, e = pcall(function() error("inner", 0) end)
  log[#log + 1] = tostring(ok2) .. ":" .. e
  error("outer", 0)
end)
log[#log + 1] = tostring(ok)
print(table.concat(log, ","))
local function risky(n)
  if n == 0 then error("bottom", 0) end
  return risky(n - 1)
end
print(pcall(risky, 50))
local count = 0
for i = 1, 1000 do
  if not pcall(error, "x") then count += 1 end
end
print(count)
