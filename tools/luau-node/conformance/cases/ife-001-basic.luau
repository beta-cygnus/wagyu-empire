local x = if true then 1 else 2
print(x)
local function grade(s) return if s >= 90 then "A" elseif s >= 80 then "B" elseif s >= 70 then "C" else "F" end
print(grade(95), grade(85), grade(70), grade(10))
print(if nil then "a" else "b", if 0 then "t" else "f", if "" then "t" else "f")
print(1 + if false then 1 else 2)
print(if false then 1 else 2 + 10)
local n = 0
local function hit() n += 1 return n end
local v = if true then "yes" else hit()
print(v, n)
print(if 1 > 2 then "a" elseif 2 > 1 then "b" else "c")
