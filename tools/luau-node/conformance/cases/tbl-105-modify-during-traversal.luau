local t = {}
for i = 1, 10 do t["k" .. i] = i end
local sum = 0
for k, v in pairs(t) do
  t[k] = nil
  sum += v
end
print(sum, next(t))
local u = {10, 20, 30, x = 1}
for k, v in pairs(u) do u[k] = v * 2 end
print(u[1], u[2], u[3], u.x)
print(next({}), type(next))
