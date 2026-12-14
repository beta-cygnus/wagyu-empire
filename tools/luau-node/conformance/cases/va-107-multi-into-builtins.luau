local function two() return "a", "b" end
print(string.format("%s-%s", two()))
print(string.format("%s-%s", two(), "c"))
print(math.max(two and 1, 5, 3))
print(math.max(table.unpack({4, 9, 2})))
