local function greet(name, greeting)
  greeting = greeting or "Hello"
  return greeting .. ", " .. (name or "world")
end
print(greet(), greet("Bob"), greet("Bob", "Hi"))
local function opt(x, flag)
  if flag == nil then flag = true end
  return flag
end
print(opt(1), opt(1, false), opt(1, true))
local function withTable(opts)
  opts = opts or {}
  local size = opts.size or 10
  return size
end
print(withTable(), withTable({size = 3}), withTable({}))
