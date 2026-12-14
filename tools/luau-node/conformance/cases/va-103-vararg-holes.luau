local function f(...)
  local t = {...}
  local n = select("#", ...)
  local parts = {}
  for i = 1, n do parts[#parts + 1] = tostring(t[i]) end
  return table.concat(parts, ",")
end
print(f(1, nil, 3), f(), f(nil))
local function g(...) local a, b = ... return a, b end
print(g(1), g(1, 2, 3))
local function h(...) return ... end
print(h(1, nil, nil))
print(select("#", h(1, nil, nil)))
