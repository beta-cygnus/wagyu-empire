local t = setmetatable({}, {__tostring = function(self) return "Obj<" .. self.n .. ">" end})
t.n = 7
print(t)
print(tostring(t))
print(string.format("%s|%s", t, 5))
print(`[{t}]`)
local ok = pcall(tostring, setmetatable({}, {__tostring = function() return {} end}))
print(ok)
