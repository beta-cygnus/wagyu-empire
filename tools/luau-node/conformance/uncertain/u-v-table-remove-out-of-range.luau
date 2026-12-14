-- Doubt: Lua 5.1 tremove returns no value when pos is outside 1..#t; 5.3 returns t[#t+1] (one nil)
-- and checks bounds. Luau is believed to keep the 5.1 rule.
local t = {1}
print(select("#", table.remove(t, 2)))
print(select("#", table.remove({})))
