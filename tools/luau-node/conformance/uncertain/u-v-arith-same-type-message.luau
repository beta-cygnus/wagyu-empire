-- Doubt: Luau's luaG_aritherror is believed to name the type once when both operands share it.
local _, e = pcall(function() return {} + {} end)
print((e:gsub("^.-:%d+: ", "")))
