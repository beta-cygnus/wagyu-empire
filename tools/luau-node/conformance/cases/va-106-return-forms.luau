local function three() return 1, 2, 3 end
local function a() return three() end
local function b() return (three()) end
local function c() return three(), 10 end
local function d() return 10, three() end
print(a())
print(b())
print(c())
print(d())
print(select("#", b()))
