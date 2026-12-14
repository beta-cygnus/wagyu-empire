for i, v in {"a", "b"} do print(i, v) end
local d = {x = 1}
for k, v in d do print(k, v) end
local n = 0
for _ in {1, 2, 3} do n += 1 end
print(n)
