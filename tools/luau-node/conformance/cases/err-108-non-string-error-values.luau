for _, v in ipairs({true, false}) do
  local ok, e = pcall(error, v)
  print(ok, type(e), tostring(e))
end
local ok, e = pcall(error, setmetatable({}, {__index = function() return "meta" end}))
print(ok, e.anything)
local ok2, e2 = pcall(function() error(nil) end)
print(ok2, e2)
