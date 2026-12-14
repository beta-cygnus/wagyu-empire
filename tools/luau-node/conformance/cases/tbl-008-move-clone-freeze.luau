local a = {1, 2, 3}
table.move(a, 1, 3, 2)
print(table.concat(a, ","))
local b = table.move({1, 2, 3}, 2, 3, 1)
print(table.concat(b, ","))
local dst = table.move({1, 2, 3}, 1, 3, 3, {9, 9})
print(table.concat(dst, ","))
local nested = {1, {2}}
local c = table.clone(nested)
c[1] = 99
print(nested[1], c[2] == nested[2], c ~= nested)
local fr = table.freeze({1, 2})
print(table.isfrozen(fr), (pcall(function() fr[1] = 5 end)), fr[1])
print(table.concat(table.create(3, 0), ","))
local cl = {1, 2, 3}
table.clear(cl)
print(#cl, next(cl))
print(table.find({"a", "b", "c"}, "b"), table.find({"a"}, "z"), table.find({1, 2, 1}, 1, 2))
