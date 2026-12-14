local function f(n) return 1 + f(n + 1) end
local t = os.clock()
print(pcall(f, 1))
print(os.clock() - t < 5)
f(1)
