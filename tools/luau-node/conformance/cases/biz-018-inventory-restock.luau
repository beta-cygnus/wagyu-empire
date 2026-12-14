local stock = {wagyu = 3, rice = 10, sake = 0}
local minimum = {wagyu = 5, rice = 8, sake = 2}
local orders = {}
for item, min in pairs(minimum) do
  local have = stock[item] or 0
  if have < min then orders[#orders + 1] = {item = item, qty = min - have} end
end
table.sort(orders, function(a, b) return a.item < b.item end)
for _, o in ipairs(orders) do print(o.item, o.qty) end
print(#orders)
