local function none() end
print(none())
print((none()))
print(type((none())))
print(select("#", none()), select("#", (none())))
local t = {none()}
print(#t)
local x = none()
print(x)
print(none(), 1)
