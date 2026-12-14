local inc, get = {}, {}
for i = 1, 3 do
  inc[i] = function() i = i + 100 end
  get[i] = function() return i end
end
inc[2]()
print(get[1](), get[2](), get[3]())
for i = 1, 3 do
  local before = i
  i = i * 10
  print(before, i)
end
