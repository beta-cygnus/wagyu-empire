print(assert(true, "x"))
print(assert(1, 2, 3))
print(pcall(assert, false))
print(pcall(assert, false, "custom"))
print(pcall(assert, nil))
local t = {}
local _, e = pcall(assert, false, t)
print(e == t)
print(select("#", pcall(assert, 1, 2, 3)))
