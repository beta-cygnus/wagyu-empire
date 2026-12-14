-- Doubt: Lua 5.1 clamps init to #s+1 (would print "4 3" twice); Lua 5.2+ returns nil when init > #s + 1.
-- Luau is believed to follow the 5.2+ rule.
print(string.find("abc", "", 5))
print(string.find("abc", "", 4))
