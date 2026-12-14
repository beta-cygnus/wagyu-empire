local r = (function(a) return a * 2 end)(21)
print(r)
local t = {fn = function(...) return select("#", ...) end}
print(t.fn(), t.fn(nil), t.fn(nil, nil));
(function() print("iife stmt") end)()
