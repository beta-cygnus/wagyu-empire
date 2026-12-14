local function f() return 1, 2, 3 end
print(f())
print((f()))
print(f(), 10)
print(10, f())
local a, b = f()
local c, d, e, g = f()
print(a, b, c, d, e, g)
local t = {f(), f()}
print(#t)
print(#{f(), nil}, #{(f())})
local function tail() return f() end
local function paren() return (f()) end
print(select("#", tail()), select("#", paren()))
print(string.format("%d %d", f()))
print(math.max(f()), math.min(0, f()))
