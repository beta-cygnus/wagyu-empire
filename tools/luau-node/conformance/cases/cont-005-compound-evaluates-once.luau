local calls = 0
local t = {5}
local function idx() calls += 1 return 1 end
t[idx()] += 10
print(t[1], calls)
local objCalls = 0
local function obj() objCalls += 1 return t end
obj()[1] -= 1
print(t[1], objCalls)
