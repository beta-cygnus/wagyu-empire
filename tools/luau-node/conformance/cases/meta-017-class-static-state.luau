local Counter = {count = 0}
Counter.__index = Counter
function Counter.new() Counter.count += 1 return setmetatable({id = Counter.count}, Counter) end
local a, b, c = Counter.new(), Counter.new(), Counter.new()
print(a.id, b.id, c.id, Counter.count, a.count)
a.count = 99
print(a.count, Counter.count, b.count)
