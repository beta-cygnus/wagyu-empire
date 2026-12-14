print(pcall(function() return ("x"):nope() end))
local function depth(n) if n == 0 then return 0 end return 1 + depth(n - 1) end
for _, d in {1000, 2000, 3000, 5000, 10000, 20000} do print(d, pcall(depth, d)) end
