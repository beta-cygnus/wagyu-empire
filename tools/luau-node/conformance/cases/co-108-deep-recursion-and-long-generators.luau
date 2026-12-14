local function depth(n) if n == 0 then coroutine.yield("bottom") return 0 end return 1 + depth(n - 1) end
local co = coroutine.create(depth)
print(coroutine.resume(co, 3000))
print(coroutine.resume(co))
local gen = coroutine.wrap(function() for i = 1, 20000 do coroutine.yield(i) end return "end" end)
local s = 0
for i = 1, 20000 do s += gen() end
print(s, gen())
