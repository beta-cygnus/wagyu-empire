local function map(t, f) local r = {} for i, v in ipairs(t) do r[i] = f(v, i) end return r end
local function filter(t, f) local r = {} for _, v in ipairs(t) do if f(v) then r[#r + 1] = v end end return r end
local function reduce(t, f, acc) for _, v in ipairs(t) do acc = f(acc, v) end return acc end
local range = {}
for i = 1, 10 do range[i] = i end
print(table.concat(map({1, 2, 3}, function(x) return x * 2 end), ","))
print(table.concat(filter(range, function(x) return x % 2 == 0 end), ","))
print(reduce(range, function(a, b) return a + b end, 0))
print(reduce(map(range, function(x) return x * x end), math.max, 0))
print(table.concat(map({"a", "b"}, function(v, i) return i .. v end), " "))
