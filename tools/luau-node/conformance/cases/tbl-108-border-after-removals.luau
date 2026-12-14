local t = {1, 2, 3, 4, 5}
t[5] = nil
print(#t)
t[4] = nil
print(#t)
t[#t + 1] = "x"
print(#t, t[4])
local q = {}
for i = 1, 10 do q[#q + 1] = i end
for i = 10, 6, -1 do q[i] = nil end
print(#q)
