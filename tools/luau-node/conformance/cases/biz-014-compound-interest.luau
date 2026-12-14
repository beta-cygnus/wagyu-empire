local b = 1000
local hist = {}
for y = 1, 3 do
  b = b * 1.25
  hist[#hist + 1] = string.format("%.1f", b)
end
print(table.concat(hist, " "), b, string.format("%.3f", b))
