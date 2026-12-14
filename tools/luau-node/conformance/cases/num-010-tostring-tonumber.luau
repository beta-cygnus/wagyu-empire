print(tostring(42), tostring(-0.5), tostring(true), tostring(nil))
print(tonumber("42"), tonumber("  7  "), tonumber("1e2"), tonumber("0x1F"), tonumber("5."), tonumber(".5"))
print(tonumber("abc"), tonumber("12abc"), tonumber(""), tonumber("  "), tonumber("1 2"))
print(tonumber(5), tonumber(nil), tonumber(true))
