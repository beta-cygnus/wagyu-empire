print(#("a\nb"):match("a.b"))
local n = 0
for line in ("l1\nl2\nl3"):gmatch("[^\n]+") do n += 1 end
print(n)
local lines = {}
for line in ("x\n\ny\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = "[" .. line .. "]" end
print(table.concat(lines))
