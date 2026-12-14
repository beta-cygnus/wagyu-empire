local function msg(f) local ok, e = pcall(f) return (not ok) and e end
print(msg(function() return nil + 1 end):find("attempt to perform arithmetic (add) on nil", 1, true) ~= nil)
print(msg(function() return "abc" + 1 end):find("attempt to perform arithmetic (add) on string", 1, true) ~= nil)
print(msg(function() return {} * 2 end):find("attempt to perform arithmetic (mul) on table", 1, true) ~= nil)
print(msg(function() local t = nil; return -t end):find("attempt to perform arithmetic (unm) on nil", 1, true) ~= nil)
