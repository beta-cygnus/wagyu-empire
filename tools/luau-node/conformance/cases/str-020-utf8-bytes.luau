print(#utf8.char(72, 8364), utf8.len("h\u{20AC}"), utf8.codepoint("\u{20AC}"))
for p, c in utf8.codes("a\u{20AC}") do print(p, c) end
print(utf8.offset("a\u{20AC}b", 3))
print(utf8.len("\xff"))
print(utf8.char(8364) == "\u{20AC}", utf8.len(""))
