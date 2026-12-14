local i = 0
repeat
  local done = i >= 3
  i += 1
until done
print(i)
local n = 0
while true do
  n += 1
  if n >= 5 then break end
end
print(n)
local j = 10
while j > 0 do j -= 3 end
print(j)
local k = 0
repeat k += 1 until k * k > 50
print(k)
