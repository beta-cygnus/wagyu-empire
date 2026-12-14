local n = 0
local t = setmetatable({x = 1}, {__newindex = function(tbl, k, v) n += 1 rawset(tbl, k, v) end})
t.x = 2
t.y = 1
t.y = 2
t.x = nil
t.x = 5
print(n, t.x, t.y)
