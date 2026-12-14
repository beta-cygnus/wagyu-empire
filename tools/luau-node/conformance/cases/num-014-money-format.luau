local function money(n)
  local neg = n < 0
  if neg then n = -n end
  local cents = math.floor(n * 100 + 0.5)
  local whole, frac = cents // 100, cents % 100
  local s = tostring(whole)
  while true do
    local r, k = s:gsub("^(%d+)(%d%d%d)", "%1,%2")
    s = r
    if k == 0 then break end
  end
  return (neg and "-$" or "$") .. s .. string.format(".%02d", frac)
end
print(money(0), money(5), money(1234.5), money(1234567.891), money(-999.999), money(1000))
