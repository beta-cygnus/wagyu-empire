local gen = coroutine.wrap(function(a)
	for i = 1, 3 do
		local ok, v = pcall(function() return coroutine.yield(i * a) end)
		a = v or a
	end
	return "end"
end)
print(gen(10), gen(1), gen(2), gen(3))
local co = coroutine.create(function() coroutine.yield(1) end)
print(coroutine.resume(co)); print(coroutine.resume(co)); print(coroutine.resume(co))
print(pcall(coroutine.yield))
local mt = { __index = function(t, k) return coroutine.yield(k) end }
local c2 = coroutine.wrap(function() local o = setmetatable({}, mt); return "got " .. o.foo end)
print(c2(), c2("bar"))
