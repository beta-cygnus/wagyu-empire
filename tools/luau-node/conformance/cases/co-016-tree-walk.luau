local tree = {v = 4, l = {v = 2, l = {v = 1}, r = {v = 3}}, r = {v = 6, l = {v = 5}}}
local function walk(n)
  if n then
    walk(n.l)
    coroutine.yield(n.v)
    walk(n.r)
  end
end
local out = {}
for v in coroutine.wrap(function() walk(tree) end) do out[#out + 1] = v end
print(table.concat(out, ","))
