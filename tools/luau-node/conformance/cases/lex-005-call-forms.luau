local t = {f = function(s) return s end}
local function id(...) return ... end
print(id"str", id[[long]], #id{1, 2, 3});
local s = ("x"):rep(3); print(s);
print(t.f"a" .. "b")
