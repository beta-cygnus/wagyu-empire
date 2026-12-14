local function lcg(seed)
  local s = seed
  return function() s = (s * 75 + 74) % 65537 return s end
end
local r = lcg(1)
local out = {}
for i = 1, 5 do out[i] = r() end
print(table.concat(out, " "))
local r2 = lcg(1)
print(r2() == out[1], r2() == out[2])
