local log = {}
local function f(name, v) log[#log + 1] = name return v end
local t = {f("a", 1), f("b", 2), f("c", 3)}
print(table.concat(log))
log = {}
local function g(...) return select("#", ...) end
print(g(f("x", 1), f("y", 2), f("z", 3)), table.concat(log))
log = {}
local r = f("l", 1) + f("r", 2) * f("s", 3)
print(r, table.concat(log))
log = {}
local ok = f("p", false) and f("q", true) or f("w", "end")
print(ok, table.concat(log))
