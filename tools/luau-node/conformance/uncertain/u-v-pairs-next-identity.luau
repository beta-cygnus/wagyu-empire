-- Doubt: in Lua 5.1 pairs returns its own copy of next (rawequal false); unknown in Luau.
print(rawequal(next, (pairs({}))))
