local Inventory = {}
Inventory.__index = Inventory
function Inventory.new() return setmetatable({items = {}, count = 0}, Inventory) end
function Inventory:add(name, qty, price)
  local it = self.items[name]
  if it then it.qty += qty else self.items[name] = {qty = qty, price = price}; self.count += 1 end
  return self
end
function Inventory:remove(name, qty)
  local it = self.items[name]
  if not it or it.qty < qty then return false end
  it.qty -= qty
  if it.qty == 0 then self.items[name] = nil; self.count -= 1 end
  return true
end
function Inventory:value()
  local v = 0
  for _, it in pairs(self.items) do v += it.qty * it.price end
  return v
end
local inv = Inventory.new():add("wagyu", 3, 100):add("rice", 10, 2):add("wagyu", 2, 100)
print(inv.count, inv:value(), inv.items.wagyu.qty)
print(inv:remove("rice", 11), inv:remove("rice", 10), inv.count, inv:value())
