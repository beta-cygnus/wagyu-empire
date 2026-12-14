local Logger = {}
Logger.__index = Logger
function Logger.new() return setmetatable({lines = {}}, Logger) end
function Logger:log(fmt, ...) self.lines[#self.lines + 1] = string.format(fmt, ...) return self end
local l = Logger.new()
l:log("a=%d", 1):log("%s-%s", "x", "y"):log("plain")
print(table.concat(l.lines, "|"))
local function wrap(f) return function(...) return f(...) end end
print(wrap(math.max)(1, 9, 3), select("#", wrap(function(...) return ... end)(nil, nil)))
