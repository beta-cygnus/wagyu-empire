local t = setmetatable({}, {__index = function(_, k) return tostring(k) .. "!" end})
print(t.foo, t[1], t[true], rawget(t, "foo"))
t.foo = "real"
print(t.foo)
