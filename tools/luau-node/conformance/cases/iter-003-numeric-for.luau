local function run(a, b, c) local r = {} for i = a, b, c do r[#r + 1] = i end return table.concat(r, " ") end
print(run(1, 3, 1))
print(run(3, 1, -1))
print("[" .. run(1, 0, 1) .. "]")
print(run(0, 1, 0.25))
print(run(10, 1, -3))
print(run(1, 3.5, 1))
print(run(5, 5, 1))
local n = 3
local c = 0
for i = 1, n do n = 10; c += 1 end
print(c)
