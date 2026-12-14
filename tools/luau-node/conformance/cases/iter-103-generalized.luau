local t = {10, 20, 30}
local s = {}
for i, v in t do s[#s + 1] = i .. "=" .. v end
print(table.concat(s, " "))
local d = {x = 1}
for k, v in d do print(k, v) end
local ok = pcall(function() for k in 5 do end end)
print(ok)
local cnt = 0
for _ in pairs(setmetatable({}, {__index = {a = 1}})) do cnt += 1 end
print(cnt)
