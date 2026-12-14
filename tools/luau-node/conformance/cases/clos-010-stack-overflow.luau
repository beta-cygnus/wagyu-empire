local function inf(n) return 1 + inf(n + 1) end
local ok, e = pcall(inf, 1)
print(ok, tostring(e):find("stack overflow", 1, true) ~= nil)
print(pcall(function() return 1 end))
