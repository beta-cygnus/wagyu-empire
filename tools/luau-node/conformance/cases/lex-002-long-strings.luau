local a = [[
first newline skipped]]
print(a)
local b = [==[a]]b]==]
print(b)
print(#[[

x]])
local c = [=[
]=]
print(#c)
