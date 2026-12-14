local Gen = {}
Gen.__index = Gen
function Gen.new(n) return setmetatable({n = n}, Gen) end
function Gen:step(i) coroutine.yield(i * self.n) end
function Gen:run() for i = 1, 3 do self:step(i) end return "done" end
local g = Gen.new(10)
local co = coroutine.wrap(function() return g:run() end)
print(co(), co(), co(), co())
