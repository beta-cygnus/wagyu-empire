local t = {a = 1, b = 2, c = 3, d = 4}
for k, v in pairs(t) do
  if v % 2 == 1 then t[k] = nil end
end
local keys = {}
for k in pairs(t) do keys[#keys + 1] = k end
table.sort(keys)
print(table.concat(keys, ","))
local arr = {1, 2, 3, 4, 5, 6}
for i = #arr, 1, -1 do
  if arr[i] % 2 == 0 then table.remove(arr, i) end
end
print(table.concat(arr, ","))
