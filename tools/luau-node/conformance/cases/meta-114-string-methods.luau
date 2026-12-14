local s = "hello"
print(s:upper(), s:len(), ("%d-%d"):format(1, 2), s.len == string.len)
print(#s, s:sub(2, 3), ("x"):rep(3))
print((pcall(function() local n = 5; return n:foo() end)))
