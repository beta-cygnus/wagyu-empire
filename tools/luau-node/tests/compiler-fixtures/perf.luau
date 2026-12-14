local t = { x = 0, y = 1 }
local start = os.clock()
for i = 1, 10000000 do
	t.x = t.x + i % 7 * t.y
end
print(t.x, string.format("%.3f", os.clock() - start))
