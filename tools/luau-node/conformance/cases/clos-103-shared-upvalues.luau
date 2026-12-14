local function counterPair()
  local n = 0
  return function() n += 1 return n end, function() return n end
end
local inc1, get1 = counterPair()
local inc2, get2 = counterPair()
inc1() inc1() inc2()
print(get1(), get2())
local fns = {}
do
  local x = 1
  fns.a = function() x = x * 2 return x end
  fns.b = function() return x end
  x = 5
end
print(fns.a(), fns.b())
