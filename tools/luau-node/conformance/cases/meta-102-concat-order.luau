local log = {}
local mt = {__concat = function(a, b)
  local sa = type(a) == "table" and "T" or tostring(a)
  local sb = type(b) == "table" and "T" or tostring(b)
  table.insert(log, sa .. "+" .. sb)
  return sa .. sb
end}
local t = setmetatable({}, mt)
local r = "x" .. t .. "y"
print(r)
print(table.concat(log, " "))
log = {}
print(1 .. t)
print(t .. 2.5)
print(table.concat(log, " "))
