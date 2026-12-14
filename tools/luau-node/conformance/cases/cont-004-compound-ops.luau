local x = 10
x += 5 print(x)
x -= 3 print(x)
x *= 2 print(x)
x /= 4 print(x)
x //= 4 print(x)
x = 3
x ^= 2 print(x)
x %= 4 print(x)
local s = "a"
s ..= "b" s ..= 1 print(s)
local t = {n = 1, list = {5}}
t.n += 1
t.list[1] *= 3
t["n"] -= 0.5
print(t.n, t.list[1])
