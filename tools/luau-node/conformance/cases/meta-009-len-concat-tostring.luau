local mt = {
  __len = function() return 42 end,
  __concat = function(a, b)
    local x = type(a) == "table" and "T" or tostring(a)
    local y = type(b) == "table" and "T" or tostring(b)
    return x .. "+" .. y
  end,
  __tostring = function() return "OBJ" end,
}
local o = setmetatable({}, mt)
print(#o, o .. "s", "s" .. o, o .. o, 1 .. o)
print(tostring(o), o)
print(("x"):rep(2) .. o .. "end")
