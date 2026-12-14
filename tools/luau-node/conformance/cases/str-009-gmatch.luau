local words = {}
for w in ("one two  three"):gmatch("%a+") do words[#words + 1] = w end
print(table.concat(words, ","))
for k, v in ("a=1, b=2, c=3"):gmatch("(%w+)=(%w+)") do print(k, v) end
local n = 0
for _ in ("abcabc"):gmatch("b") do n += 1 end
print(n)
local digits = {}
for d in ("a1b22c333"):gmatch("%d+") do digits[#digits + 1] = #d end
print(table.concat(digits, " "))
