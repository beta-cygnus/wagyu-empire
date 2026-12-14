local found
for i = 1, 5 do
  for j = 1, 5 do
    if i * j == 12 then found = i .. "x" .. j break end
  end
  if found then break end
end
print(found)
local c = 0
for i = 1, 3 do
  for j = 1, 3 do
    if j == 2 then break end
    c += 1
  end
end
print(c)
