local function lvl2() error("e2", 2) end
local function f() print(debug.traceback()) error("x") end
print(pcall(lvl2))
print(pcall(f))
