local i = 0
while i < 5 do
  i += 1
  if i == 3 then continue end
  print(i)
end
local t = {"a", "b", "c", "d"}
for idx, v in ipairs(t) do
  if v == "b" or v == "c" then continue end
  print(idx, v)
end
