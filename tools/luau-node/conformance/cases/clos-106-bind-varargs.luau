local function bind(f, ...)
  local args = table.pack(...)
  return function(...)
    local more = table.pack(...)
    local all = {}
    for i = 1, args.n do all[i] = args[i] end
    for i = 1, more.n do all[args.n + i] = more[i] end
    return f(table.unpack(all, 1, args.n + more.n))
  end
end
local function show(...) return select("#", ...), ... end
print(bind(show, 1, nil)(nil, 4))
print(bind(show)())
