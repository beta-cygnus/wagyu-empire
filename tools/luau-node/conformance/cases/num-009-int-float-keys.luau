local t = {}
t[1.0] = "a"
t[2] = "b"
print(t[1], t[2.0], #t, 3 == 3.0, 1/2 == 0.5)
local u = {}
u[2^1] = "x"
print(u[2])
