print(("f(a(b)c) d"):match("%b()"))
print(("THE (quick) fox"):find("%f[%a]%a+%f[%A]"))
print(("x = [[a]] y"):match("%b[]"))
print(("hello big world"):gsub("%f[%w]%w", string.upper))
