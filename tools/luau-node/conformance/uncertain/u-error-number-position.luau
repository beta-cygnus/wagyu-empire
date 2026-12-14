-- UNCERTAIN: error() with a number value: is the position prefix added (lua_isstring is true for numbers)?
local ok, e = pcall(function() error(42) end)
print(ok, type(e))
