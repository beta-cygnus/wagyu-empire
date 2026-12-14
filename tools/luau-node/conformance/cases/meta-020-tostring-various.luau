local obj = setmetatable({name = "n"}, {__tostring = function(s) return "Obj<" .. s.name .. ">" end})
local list = {obj, obj}
local parts = {}
for _, o in ipairs(list) do parts[#parts + 1] = tostring(o) end
print(table.concat(parts, ","), `{obj}`, string.format("%s|%5s", obj, "x"))
