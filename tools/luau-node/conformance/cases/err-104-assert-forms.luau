print(select("#", assert(1, 2, 3)), assert("v", "m"))
print(pcall(assert, false))
print(pcall(assert, nil, "custom message"))
local t = {}
local ok, e = pcall(assert, false, t)
print(ok, e == t)
print(pcall(assert, 0))
