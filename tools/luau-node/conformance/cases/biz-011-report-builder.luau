local rows = {{"Wagyu A5", 3, 12000}, {"Rice", 20, 150}, {"Sake", 5, 2300}}
local lines = {string.format("%-10s %3s %9s", "Item", "Qty", "Total")}
local grand = 0
for _, r in ipairs(rows) do
  local total = r[2] * r[3]
  grand += total
  lines[#lines + 1] = string.format("%-10s %3d %9d", r[1], r[2], total)
end
lines[#lines + 1] = string.rep("-", 24)
lines[#lines + 1] = string.format("%-10s %3s %9d", "Sum", "", grand)
print(table.concat(lines, "\n"))
