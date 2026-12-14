local function three() return 1, 2, 3 end
local function none() end
print(three(), three())
print((three()))
print(three(), "x")
print(#{three(), three()})
local a, b, c, d = three()
print(a, b, c, d)
local e, f = (three())
print(e, f)
print(select("#", none()), select("#", (none())), select("#", none(), none()))
print(#{none(), none()})
local t = {three(), nil}
print(#t)
