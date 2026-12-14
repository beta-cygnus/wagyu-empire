local out = {}
for k, v in string.gmatch("a=1, b=2, c=3", "(%w+)=(%w+)") do out[#out + 1] = k .. v end
print(table.concat(out, " "))
out = {}
for w in ("one two  three"):gmatch("%S+") do out[#out + 1] = w end
print(#out, out[3])
out = {}
for pos in ("abcabc"):gmatch("()b") do out[#out + 1] = pos end
print(table.concat(out, ","))
local it = ("x1y2"):gmatch("%d")
print(it(), it(), it())
