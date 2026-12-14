local obj = setmetatable({}, {__tostring = function() return "OBJ" end})
print(string.format("%s|%s", obj, 12), tostring(obj), #tostring(obj))
print(tostring(print):sub(1, 9))
print(type(tostring({})), tostring({}):sub(1, 6))
