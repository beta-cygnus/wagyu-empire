local t = {}
t[1] = "int"; t[1.0] = "float"
t[2^53] = "big"
print(t[1], #t, t[2^53])
t["1"] = "str"
print(t[1], t["1"])
print(1 == 1.0, "1" == 1, 0.1 + 0.2 == 0.3)
print(-0 == 0, 1 < 1.5, "10" < "9", "a" < "b", "Z" < "a", "" < "a")
print(math.maxinteger, math.mininteger)
