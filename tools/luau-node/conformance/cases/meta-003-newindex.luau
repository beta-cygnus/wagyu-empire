local log = {}
local t = setmetatable({}, {__newindex = function(tbl, k, v) log[#log + 1] = k .. "=" .. tostring(v); rawset(tbl, k, v) end})
t.a = 1
t.a = 2
t.b = nil
t.c = 3
print(table.concat(log, ","), t.a, t.c)
local sink = {}
local r = setmetatable({}, {__newindex = sink})
r.x = 5
print(rawget(r, "x"), sink.x)
