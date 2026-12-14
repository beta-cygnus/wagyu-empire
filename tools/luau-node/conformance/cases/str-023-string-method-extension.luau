function string.shout(s) return s:upper() .. "!" end
print(("hi"):shout())
print(("x").nothing)
print(select("#", pcall(function() return ("x"):nope() end)))
print(pcall(function() return ("x"):nope() end) == false)
