local function count(...) return select("#", ...) end
local function tableLen(...) local t = {...} return #t end
print(count(), count(nil), count(1, nil), count(nil, nil, nil))
print(tableLen(1, 2, 3), tableLen())
local function pass(...) return ... end
print(count(pass(1, nil, nil)), count(pass()), count(pass(nil)))
local p = table.pack(pass(nil, 2, nil))
print(p.n, p[2])
