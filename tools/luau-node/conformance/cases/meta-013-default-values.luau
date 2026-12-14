local counts = setmetatable({}, {__index = function() return 0 end})
for w in ("a b a c a b"):gmatch("%a") do counts[w] += 1 end
print(counts.a, counts.b, counts.c, counts.z, rawget(counts, "z"))
local nested = setmetatable({}, {__index = function(t, k) local v = {} rawset(t, k, v) return v end})
nested.x.y = 1
nested.x.z = 2
print(nested.x.y, nested.x.z, rawget(nested, "w"))
