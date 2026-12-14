local items = {{n = "b", v = 2}, {n = "a", v = 2}, {n = "c", v = 1}, {n = "d", v = 3}}
table.sort(items, function(x, y)
  if x.v ~= y.v then return x.v > y.v end
  return x.n < y.n
end)
local out = {}
for _, it in ipairs(items) do out[#out + 1] = it.n .. ":" .. it.v end
print(table.concat(out, " "))
local nums = {3, 1, 2}
table.sort(nums, function(a, b) return a > b end)
print(table.concat(nums, ""))
local words = {"ccc", "a", "bb", "dddd"}
table.sort(words, function(a, b) return #a < #b end)
print(table.concat(words, " "))
