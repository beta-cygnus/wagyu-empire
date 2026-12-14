local a, b, c = 1
print(a, b, c)
local x, y = 1, 2, 3
print(x, y)
local i = 1
local t = {}
i, t[i] = i + 1, 20
print(i, t[1], t[2])
local p, q = 1, 2
p, q = q, p
print(p, q)
