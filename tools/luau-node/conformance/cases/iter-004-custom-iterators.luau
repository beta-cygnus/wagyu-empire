local function range(n)
  local i = 0
  return function() i += 1 if i <= n then return i end end
end
local s = 0
for x in range(4) do s += x end
print(s)
local function iter(t, i)
  i += 1
  local v = t[i]
  if v then return i, v end
end
for i, v in iter, {"x", "y"}, 0 do print(i, v) end
local function chars(str)
  local i = 0
  return function() i += 1 if i <= #str then return i, str:sub(i, i) end end
end
for i, c in chars("hey") do print(i .. c) end
