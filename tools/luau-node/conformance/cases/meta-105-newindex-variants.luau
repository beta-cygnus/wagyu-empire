local store = {}
local t = setmetatable({existing = 1}, {__newindex = store})
t.existing = 2
t.new = 3
print(t.existing, rawget(t, "new"), store.new)
local log = {}
local u = setmetatable({}, {__newindex = function(tt, k, v) table.insert(log, k .. "=" .. tostring(v)); rawset(tt, k, v * 2) end})
u.a = 1
u.a = 5
u.b = 2
print(u.a, u.b, table.concat(log, ","))
rawset(t, "direct", true)
print(t.direct, store.direct)
