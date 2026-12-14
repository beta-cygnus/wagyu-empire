local t = {}
for i = 1, 100000 do t[i] = i end
print(#t, t[100000])
local s = 0
for _, v in ipairs(t) do s += v end
print(s)
local h = {}
for i = 1, 50000 do h["key" .. i] = i end
local n = 0
for _ in pairs(h) do n += 1 end
print(n, h.key25000)
for i = 1, 50000, 2 do h["key" .. i] = nil end
n = 0
for _ in pairs(h) do n += 1 end
print(n)
local c = table.create(1000, 7)
print(#c, c[1000])
table.clear(c)
print(#c, next(c))
local r = {}
for i = 1000, 1, -1 do r[i] = i end
print(#r)
