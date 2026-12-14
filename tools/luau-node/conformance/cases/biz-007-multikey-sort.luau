local emps = {
  {n = "Zed", d = "ops", s = 50}, {n = "Amy", d = "dev", s = 90}, {n = "Bob", d = "dev", s = 90},
  {n = "Cat", d = "ops", s = 70}, {n = "Dan", d = "dev", s = 60},
}
table.sort(emps, function(a, b)
  if a.d ~= b.d then return a.d < b.d end
  if a.s ~= b.s then return a.s > b.s end
  return a.n < b.n
end)
local out = {}
for _, e in ipairs(emps) do out[#out + 1] = e.n end
print(table.concat(out, " "))
