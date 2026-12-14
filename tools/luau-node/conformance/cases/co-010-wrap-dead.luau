local w = coroutine.wrap(function() return 1 end)
print(w())
local ok, e = pcall(w)
print(ok, e:find("cannot resume dead coroutine", 1, true) ~= nil)
