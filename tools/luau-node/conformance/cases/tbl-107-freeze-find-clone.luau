local f = table.freeze({1, 2, x = 3})
print(table.isfrozen(f), (pcall(function() f.y = 1 end)), (pcall(rawset, f, "y", 1)))
print(table.find({"a", "b", "c", "b"}, "b"), table.find({"a", "b", "c", "b"}, "b", 3), table.find({1}, 2))
local orig = {1, {2}, k = "v"}
local cl = table.clone(orig)
print(cl ~= orig, cl[2] == orig[2], cl.k, #cl)
print(table.maxn({1, 2, nil, 4}), table.maxn({[1.5] = true, [3] = 1}))
