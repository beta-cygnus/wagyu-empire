local function makeAdders()
  local adders = {}
  for i = 1, 3 do
    for j = 1, 2 do
      adders[#adders + 1] = function(x) return x + i * 10 + j end
    end
  end
  return adders
end
local out = {}
for _, f in ipairs(makeAdders()) do out[#out + 1] = f(0) end
print(table.concat(out, ","))
