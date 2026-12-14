local stack = {}
for i = 1, 3 do stack[#stack + 1] = i * 10 end
print(table.remove(stack), table.remove(stack), #stack)
local q = {first = 1, last = 0, items = {}}
local function push(v) q.last += 1; q.items[q.last] = v end
local function pop() local v = q.items[q.first]; q.items[q.first] = nil; q.first += 1; return v end
push("a") push("b") push("c")
print(pop(), pop(), q.last - q.first + 1)
push("d")
print(pop(), pop(), pop() == nil)
