local t = {"a", "b", "c"}
local out = {}
for i = #t, 1, -1 do out[#out + 1] = t[i] end
print(table.concat(out))
local s = "xyz"
local r = {}
for i = 1, #s do r[#r + 1] = s:sub(i, i):upper() end
print(table.concat(r, "-"))
local cs = {}
for c in s:gmatch(".") do cs[#cs + 1] = c:byte() end
print(table.concat(cs, " "))
