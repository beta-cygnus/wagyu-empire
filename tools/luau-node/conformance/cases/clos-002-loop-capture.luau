local fs = {}
for i = 1, 3 do fs[#fs + 1] = function() return i end end
for _, v in ipairs({"a", "b", "c"}) do fs[#fs + 1] = function() return v end end
local j = 0
while j < 3 do
  j += 1
  local k = j * 10
  fs[#fs + 1] = function() return k end
end
local out = {}
for _, f in ipairs(fs) do out[#out + 1] = tostring(f()) end
print(table.concat(out, " "))
local gs, m = {}, 0
repeat
  m += 1
  local z = m
  gs[#gs + 1] = function() return z end
until m >= 2
print(gs[1](), gs[2]())
