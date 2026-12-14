local log = {}
local function s(x) log[#log + 1] = x return x end
local str = s("a") .. s("b") .. s("c")
print(str, table.concat(log))
local obj = {v = 0}
function obj:inc(n) self.v += n return self end
obj:inc(1):inc(2):inc(3)
print(obj.v)
