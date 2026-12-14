local s = string.char(200, 65, 233, 48, 32, 0, 255)
print(#s)
local counts = {}
for _, c in ipairs({"%a", "%d", "%s", "%w", "%p", "%c", "%l", "%u", "%x"}) do
  counts[#counts + 1] = select(2, string.gsub(s, c, ""))
end
print(table.concat(counts, " "))
print(string.upper(s):byte(1, -1))
print(string.lower(s):byte(1, -1))
print(s:reverse():byte(1, -1))
print("\200" > "a", "\200" < "\201", "a\0b" < "a\0c", "a\0" > "a")
print(select(2, string.gsub(s, "[\128-\255]", "?")), (string.gsub(s, "[\128-\255]", "?")):byte(1, 3))
print(string.find(s, "\0", 1, true), string.find(s, "%c"))
