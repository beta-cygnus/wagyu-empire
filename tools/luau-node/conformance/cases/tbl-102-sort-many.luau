local seed = 12345
local function rnd() seed = (seed * 1103515 + 12345) % 2147483648 return seed end
local t = {}
for i = 1, 2000 do t[i] = rnd() % 1000 end
table.sort(t)
local ok = true
for i = 2, #t do if t[i - 1] > t[i] then ok = false end end
print(ok, #t)
local objs = {}
for i = 1, 500 do objs[i] = {k = rnd() % 100, id = i} end
table.sort(objs, function(a, b) if a.k ~= b.k then return a.k < b.k end return a.id < b.id end)
ok = true
for i = 2, #objs do local a, b = objs[i-1], objs[i]; if a.k > b.k or (a.k == b.k and a.id > b.id) then ok = false end end
print(ok)
local mt = {__lt = function(a, b) return a.v < b.v end}
local vs = {}
for i = 1, 300 do vs[i] = setmetatable({v = rnd() % 977}, mt) end
table.sort(vs)
ok = true
for i = 2, #vs do if vs[i].v < vs[i - 1].v then ok = false end end
print(ok)
