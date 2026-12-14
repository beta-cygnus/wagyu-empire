local t = {a = if true then 1 else 2, if false then "x" else "y"}
print(t.a, t[1])
local function f(x) return x end
print(f(if 3 > 2 then "big" else "small"))
local name = nil
print("hi " .. (if name then name else "stranger"))
local count = 3
print(`{count} item{if count == 1 then "" else "s"}`)
