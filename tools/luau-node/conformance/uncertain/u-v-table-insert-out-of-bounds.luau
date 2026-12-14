-- Doubt: Lua 5.1 does not check the position of table.insert; Lua 5.3+ raises
-- "position out of bounds". Luau is believed to raise.
print((pcall(table.insert, {1}, 5, "x")))
print((pcall(table.insert, {1}, 0, "x")))
