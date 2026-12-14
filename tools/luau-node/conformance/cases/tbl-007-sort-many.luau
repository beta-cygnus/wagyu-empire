local x = 1
local t = {}
local sum = 0
for i = 1, 200 do
  x = (x * 75 + 74) % 65537
  t[i] = x
  sum += x
end
table.sort(t)
local ok, total = true, 0
for i = 1, #t do
  total += t[i]
  if i > 1 and t[i - 1] > t[i] then ok = false end
end
print(ok, #t, total == sum)
table.sort(t, function(a, b) return a > b end)
local ok2 = true
for i = 2, #t do if t[i - 1] < t[i] then ok2 = false end end
print(ok2)
