local a, b = 1, 2
a, b = b, a
print(a, b)
local t = {1, 2, 3}
t[1], t[3] = t[3], t[1]
print(table.concat(t, ","))
local x, y, z = 1, 2
print(x, y, z)
local p, q = (function() return 7, 8, 9 end)()
print(p, q)
local u = 1, 2
print(u)
