local s = "hello"
local function p(x) print("[" .. x .. "]") end
p(s:sub(2, 4)) p(s:sub(2)) p(s:sub(-3)) p(s:sub(-3, -2)) p(s:sub(0)) p(s:sub(10))
p(s:sub(3, 2)) p(s:sub(-100, 2)) p(s:sub(2, 100)) p(s:sub(1, 0)) p(s:sub(5, 5)) p(s:sub(-1))
