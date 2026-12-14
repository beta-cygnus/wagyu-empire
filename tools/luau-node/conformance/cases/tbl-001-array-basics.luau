local t = {10, 20, 30}
print(#t, t[1], t[#t])
t[#t + 1] = 40
print(#t)
t[#t] = nil
print(#t, t[4])
t[0] = "zero"
print(#t, t[0])
