local function sum(...) local s = 0 for _, v in ipairs({...}) do s += v end return s end
local function avg(...) local n = select("#", ...) if n == 0 then return 0 end return sum(...) / n end
local function maxOf(first, ...)
  local m = first
  for i = 1, select("#", ...) do
    local v = select(i, ...)
    if v > m then m = v end
  end
  return m
end
print(sum(), sum(1, 2, 3), avg(2, 4, 9), avg(), maxOf(3, 9, 2), maxOf(5))
print(math.max(table.unpack({4, 8, 1})), sum(table.unpack({1, 2, 3, 4}, 2, 3)))
