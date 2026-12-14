local function deferred(...)
  local args = table.pack(...)
  return function() return table.unpack(args, 1, args.n) end
end
local f = deferred(1, nil, 3, nil)
print(select("#", f()), f())
