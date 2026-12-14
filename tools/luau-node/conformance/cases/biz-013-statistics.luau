local data = {2, 4, 4, 4, 5, 5, 7, 9}
local sum = 0
for _, v in ipairs(data) do sum += v end
local mean = sum / #data
local var = 0
for _, v in ipairs(data) do var += (v - mean) ^ 2 end
var /= #data
local sorted = table.clone(data)
table.sort(sorted)
local n = #sorted
local median = n % 2 == 1 and sorted[(n + 1) // 2] or (sorted[n // 2] + sorted[n // 2 + 1]) / 2
print(mean, var, math.sqrt(var), median)
