local t = {}
for i = 1, 100 do t[i] = i end
print(select("#", table.unpack(t)), (select(100, table.unpack(t))))
print(select("#", table.unpack({}, 1, 200)))
