-- Doubt: Lua 5.1 gsub allows an empty match right after a non-empty one ("xx 2");
-- Lua 5.3.6+/5.4 (lastmatch) do not ("x 1"). Luau's lstrlib is believed to carry the newer loop.
print(string.gsub("abc", "%w*", "x"))
print(string.gsub("hello world", "%w*", "x"))
print(string.gsub("abc", "b*", "-"))
