local t = {1, 2, [10] = "ten", x = "ex", [1 + 1 .. ""] = "s2", 3}
print(#t, t[3], t[10], t.x, t["2"])
local function f() return 1, 2, 3 end
print(#{f()}, #{f(), f()}, #{(f())}, #{f(), 10}, #{10, f()})
local nested = {{}, {{}}}
print(#nested, #nested[2], #nested[2][1])
