local n = 0
for _ in ipairs({1, 2, nil, 4}) do n += 1 end
print(n)
local seen = {}
for i, v in ipairs({"a", "b", "c"}) do seen[#seen + 1] = i .. v end
print(table.concat(seen, ","))
for i, v in ipairs({}) do print("never") end
local t = {1, 2, 3}
for i, v in ipairs(t) do if i == 1 then t[4] = 4 end end
print(#t)
