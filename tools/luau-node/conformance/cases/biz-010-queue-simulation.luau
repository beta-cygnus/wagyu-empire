local arrivals = {0, 3, 6, 9}
local service = 4
local free = 0
local waits, ends = {}, {}
for i, a in ipairs(arrivals) do
  local start = math.max(a, free)
  waits[i] = start - a
  free = start + service
  ends[i] = free
end
local total = 0
for _, w in ipairs(waits) do total += w end
print(table.concat(waits, ","), table.concat(ends, ","), total / #waits)
