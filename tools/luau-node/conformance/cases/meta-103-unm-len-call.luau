local mt = {
  __unm = function(a) return "neg" end,
  __len = function(a) return 42 end,
  __call = function(self, a, b) return a, b, "called" end,
}
local t = setmetatable({1, 2, 3}, mt)
print(-t)
print(#t)
print(t(1, 2))
print(select("#", t()))
print(rawlen(t))
print(#"abc")
