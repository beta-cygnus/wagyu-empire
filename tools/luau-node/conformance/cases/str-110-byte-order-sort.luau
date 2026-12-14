local list = {"\200a", "b", "\128", "B", "", "a\0", "a"}
table.sort(list)
local out = {}
for i, s in ipairs(list) do out[i] = #s .. ":" .. (s:byte(1) or 0) end
print(table.concat(out, " "))
