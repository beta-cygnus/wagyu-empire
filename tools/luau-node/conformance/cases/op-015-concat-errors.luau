local function msg(f) local ok, e = pcall(f) return (not ok) and e end
print(msg(function() return "a" .. nil end):find("attempt to concatenate", 1, true) ~= nil)
print(msg(function() return {} .. "x" end):find("attempt to concatenate", 1, true) ~= nil)
print(msg(function() return #nil end):find("attempt to get length of a nil value", 1, true) ~= nil)
