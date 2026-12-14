local obj = {name = "o"}
function obj:m(...) return self.name, select("#", ...), ... end
print(obj:m())
print(obj:m(nil))
print(obj.m(obj, 1, 2))
print(obj.m({name = "other"}, "x"))
