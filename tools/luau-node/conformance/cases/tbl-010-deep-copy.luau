local function deepCopy(v, seen)
  if type(v) ~= "table" then return v end
  seen = seen or {}
  if seen[v] then return seen[v] end
  local c = {}
  seen[v] = c
  for k, x in pairs(v) do c[deepCopy(k, seen)] = deepCopy(x, seen) end
  return setmetatable(c, getmetatable(v))
end
local mt = {__index = {kind = "base"}}
local orig = setmetatable({a = 1, list = {1, 2, {3}}}, mt)
orig.self = orig
local c = deepCopy(orig)
c.list[3][1] = 99
print(orig.list[3][1], c.list[3][1], c.self == c, c.self ~= orig, c ~= orig)
print(c.kind, getmetatable(c) == mt, c.a, #c.list)
