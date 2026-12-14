local Heap = {}
Heap.__index = Heap
function Heap.new(cmp) return setmetatable({items = {}, cmp = cmp or function(a, b) return a < b end}, Heap) end
function Heap:push(v)
  local items = self.items
  items[#items + 1] = v
  local i = #items
  while i > 1 do
    local p = i // 2
    if self.cmp(items[i], items[p]) then
      items[i], items[p] = items[p], items[i]
      i = p
    else
      break
    end
  end
end
function Heap:pop()
  local items = self.items
  local n = #items
  if n == 0 then return nil end
  local top = items[1]
  items[1] = items[n]
  items[n] = nil
  n -= 1
  local i = 1
  while true do
    local l, r, s = i * 2, i * 2 + 1, i
    if l <= n and self.cmp(items[l], items[s]) then s = l end
    if r <= n and self.cmp(items[r], items[s]) then s = r end
    if s == i then break end
    items[i], items[s] = items[s], items[i]
    i = s
  end
  return top
end
local h = Heap.new()
for _, v in ipairs({5, 3, 8, 1, 9, 2, 7}) do h:push(v) end
local out = {}
while true do
  local v = h:pop()
  if v == nil then break end
  out[#out + 1] = v
end
print(table.concat(out, ","))
local mh = Heap.new(function(a, b) return a.p > b.p end)
mh:push({p = 1, n = "low"}) mh:push({p = 9, n = "high"}) mh:push({p = 5, n = "mid"})
print(mh:pop().n, mh:pop().n, mh:pop().n, mh:pop())
