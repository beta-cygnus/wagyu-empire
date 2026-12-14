-- UNCERTAIN: Luau may reuse closures without upvalues created from the same prototype
local fs = {}
for i = 1, 2 do fs[i] = function() return 1 end end
print(fs[1] == fs[2])
print((function() end) == (function() end))
