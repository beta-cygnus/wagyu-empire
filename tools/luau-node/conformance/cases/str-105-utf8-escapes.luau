local cow = "\u{1F404}"
print(#cow, cow:byte(1, -1))
print(utf8.len("h\u{E9}llo"), #"h\u{E9}llo")
print(utf8.char(233, 0x4E2D):byte(1, -1))
print(utf8.codepoint("\u{E9}"), utf8.len("\255"))
print("\x41\66\u{43}\z
       D")
print(("\65\066\0677"):byte(1, -1))
local parts = {}
for p, c in utf8.codes("a\u{E9}b") do parts[#parts + 1] = p .. ":" .. c end
print(table.concat(parts, " "))
print(utf8.offset("a\u{E9}b", 3), utf8.codepoint("a\u{E9}b", 1, -1))
