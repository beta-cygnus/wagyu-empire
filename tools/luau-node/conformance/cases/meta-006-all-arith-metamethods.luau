local mt = {}
for _, name in ipairs({"add", "sub", "mul", "div", "mod", "pow", "idiv", "concat", "unm"}) do
  mt["__" .. name] = function(a, b) return name end
end
local o = setmetatable({}, mt)
print(o + 1, 1 - o, o * o, o / 2, o % 2, o ^ 2, o // 2, o .. "x", "x" .. o, -o)
