local function bsearch(t, x)
  local lo, hi = 1, #t
  while lo <= hi do
    local mid = (lo + hi) // 2
    if t[mid] == x then return mid elseif t[mid] < x then lo = mid + 1 else hi = mid - 1 end
  end
  return nil
end
local arr = {2, 4, 6, 8, 10, 12}
print(bsearch(arr, 8), bsearch(arr, 2), bsearch(arr, 12), bsearch(arr, 5))
local sieve, primes = {}, {}
for i = 2, 50 do
  if not sieve[i] then
    primes[#primes + 1] = i
    for j = i * i, 50, i do sieve[j] = true end
  end
end
print(table.concat(primes, " "))
