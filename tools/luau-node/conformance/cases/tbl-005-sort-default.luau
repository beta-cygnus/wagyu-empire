local n = {5, 2, 8, 1, 9, 3, 7, 3}
table.sort(n)
print(table.concat(n, ","))
local s = {"pear", "fig", "apple", "kiwi"}
table.sort(s)
print(table.concat(s, ","))
local f = {2.5, -1, 0, 10, 1e3, -0.5}
table.sort(f)
print(table.concat(f, ","))
