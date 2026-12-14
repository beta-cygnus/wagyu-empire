local out = {}
for i = 1, 3 do
  for j = 1, 3 do
    if j == 2 then continue end
    if i == 3 then break end
    table.insert(out, function() return i * 10 + j end)
  end
end
local r = {}
for _, f in ipairs(out) do table.insert(r, f()) end
print(table.concat(r, " "))
