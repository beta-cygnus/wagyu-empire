local out = {}
for i = 1, 3, 0.5 do out[#out + 1] = i end
print(table.concat(out, " "))
out = {}
for i = 10, 1, -3 do out[#out + 1] = i end
print(table.concat(out, " "))
out = {}
for i = 1, 0 do out[#out + 1] = i end
print(#out)
out = {}
for i = 0.1, 0.5, 0.1 do out[#out + 1] = i end
print(#out)
out = {}
local n = 3
for i = 1, n do n = 10 out[#out + 1] = i end
print(#out)
for i = 3, 1 do print("never") end
