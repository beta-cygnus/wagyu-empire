local amount = 12345
local tax = (amount * 825 + 5000) // 10000
print(tax, string.format("$%d.%02d", tax // 100, tax % 100))
local v = 100000
local out = {}
for m = 1, 5 do
  v = math.floor(v * 105 / 100 + 0.5)
  out[#out + 1] = v
end
print(table.concat(out, " "))
local function gcd(a, b) while b ~= 0 do a, b = b, a % b end return a end
print(gcd(48, 18), gcd(17, 5), 48 // gcd(48, 18) * 18)
