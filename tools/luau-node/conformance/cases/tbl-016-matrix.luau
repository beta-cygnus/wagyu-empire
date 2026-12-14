local n = 3
local m = {}
for i = 1, n do
  m[i] = {}
  for j = 1, n do m[i][j] = (i == j) and 1 or 0 end
end
local tr = 0
for i = 1, n do tr += m[i][i] end
print(tr)
local g = {{1, 2, 3}, {4, 5, 6}}
local tp = {}
for j = 1, 3 do
  tp[j] = {}
  for i = 1, 2 do tp[j][i] = g[i][j] end
end
for _, row in ipairs(tp) do print(table.concat(row, " ")) end
