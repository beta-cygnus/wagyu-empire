local t = {}
local k = {}
t[1] = "int"; t["1"] = "str"; t[true] = "bool"; t[1.5] = "float"; t[k] = "tbl"
print(t[1], t["1"], t[true], t[1.5], t[k], t[{}], t[false])
t[print] = "fn"
print(t[print])
