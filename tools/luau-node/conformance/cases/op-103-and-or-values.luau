local function two() return 1, 2 end
print(two() and two())
print(nil or two())
print((two()) or 5)
local x = false or (nil and 1) or "d"
print(x)
local function f() return nil end
print(f() == nil, select("#", f() or nil))
