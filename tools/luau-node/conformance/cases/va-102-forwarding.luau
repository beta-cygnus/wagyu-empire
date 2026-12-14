local function count(...) return select("#", ...) end
local function fwd(...) return count(...) end
local function fwd2(...) return count(..., "z") end
local function fwd3(...) return count("z", ...) end
print(fwd(), fwd(nil), fwd(nil, nil), fwd(1, nil, 3, nil))
print(fwd2(), fwd2(1, 2, 3), fwd3(), fwd3(nil, nil))
local function pack2(...) local t = table.pack(...) return t.n, t[1], t[t.n] end
print(pack2(nil, nil, "last"))
print(select(-1, "a", "b", "c"), select(-2, "a", "b", "c"))
print(select(2, "a", "b", "c"))
print((pcall(select, 0, "a")))
