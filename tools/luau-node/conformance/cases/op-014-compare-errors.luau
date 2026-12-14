local function msg(f) local ok, e = pcall(f) return (not ok) and e end
print(msg(function() return 1 < "2" end):find("attempt to compare number < string", 1, true) ~= nil)
print(msg(function() return {} < {} end):find("attempt to compare two table values", 1, true) ~= nil)
print(msg(function() return nil < 1 end):find("attempt to compare nil < number", 1, true) ~= nil)
