local t = {10, 20, 30}
local out = {}
for k, v in pairs(t) do out[#out + 1] = k .. "=" .. v end
print(table.concat(out, " "))
local out2 = {}
for k, v in next, t do out2[#out2 + 1] = k .. "=" .. v end
print(table.concat(out2, " "))
local n = 0
for k in pairs({a = 1, b = 2, c = 3, 1, 2}) do n += 1 end
print(n)
