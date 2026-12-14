local t = {5, 2, 8, 1, 9, 3}
table.sort(t, function(a, b) return a > b end)
print(table.concat(t, " "))
local words = {"banana", "Apple", "cherry", "apple", "Banana"}
table.sort(words)
print(table.concat(words, " "))
table.sort(words, function(a, b) return a:lower() < b:lower() or (a:lower() == b:lower() and a < b) end)
print(table.concat(words, " "))
local recs = {{n = "c", v = 2}, {n = "a", v = 2}, {n = "b", v = 1}}
table.sort(recs, function(x, y) if x.v ~= y.v then return x.v < y.v end return x.n < y.n end)
local r = {} for i, x in ipairs(recs) do r[i] = x.n end
print(table.concat(r))
print((pcall(table.sort, {3, "a", 1})))
local ok, e = pcall(table.sort, {3, 2, 1}, function(a, b) error("cmp fail", 0) end)
print(ok, e)
local one = {42}; table.sort(one, function() error("never") end); print(one[1])
local empty = {}; table.sort(empty); print(#empty)
