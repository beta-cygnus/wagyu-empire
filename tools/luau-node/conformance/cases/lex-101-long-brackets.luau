local s = [==[
line1 ]] still
line2]==]
print(s)
print(#[[
]])
--[==[ multi
line ]] comment ]==] print("after comment")
print(0x10, 0b101, 1_000_000, 1e2, .5)
print(0xff, 0XFF, 0b1111_0000, 1e+2, 1E-2, 3., 0x1_0)
print("\a\b" == "\7\8", "\v\f" == "\11\12", "\"\'\\" == [["'\]])
print("tab\there")
