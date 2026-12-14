local function inner(t)
  return t.missing.field
end
local function middle(t)
  return inner(t)
end
local ok, e = pcall(middle, {})
print(ok, e:match(":(%d+): (.*)$"))
local ok2, e2 = pcall(function()
  local ok3, e3 = pcall(inner, {})
  error(e3, 0)
end)
print(ok2, e2:match(":(%d+): (.*)$"))
local ok4, e4 = pcall(function()
  local ok5, e5 = pcall(inner, {})
  error(e5)
end)
print(ok4, select(2, e4:gsub(":%d+: ", "")))
print(ok4, e4:match(":(%d+): "))
