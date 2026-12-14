local t = {}
table.insert(t, "a")
table.insert(t, 1, "b")
table.insert(t, #t + 1, "c")
print(table.concat(t, ","))
print(table.remove(t, 1), table.concat(t, ","))
print(table.remove(t), table.concat(t, ","))
print(table.remove({}), #t)
local q = {1, 2, 3, 4, 5}
for i = #q, 1, -1 do if q[i] % 2 == 0 then table.remove(q, i) end end
print(table.concat(q, ","))
local m = {1, 2, 3}
table.insert(m, 2, "x")
print(table.concat(m, ","), #m)
