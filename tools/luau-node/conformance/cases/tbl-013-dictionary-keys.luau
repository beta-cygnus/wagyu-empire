local d = {banana = 3, apple = 1, cherry = 2}
local keys, total, n = {}, 0, 0
for k, v in pairs(d) do keys[#keys + 1] = k; total += v; n += 1 end
table.sort(keys)
print(table.concat(keys, ","), total, n)
d.apple = nil
n = 0
for _ in pairs(d) do n += 1 end
print(n, d.apple)
local inv = {}
for k, v in pairs({a = 1, b = 2}) do inv[v] = k end
print(inv[1], inv[2])
