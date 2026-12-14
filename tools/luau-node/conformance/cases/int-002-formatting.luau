local price, qty = 12.5, 4
print(`total: {price * qty}`)
print(`{string.format("%.2f", 3.14159)} and {string.format("%03d", 7)}`)
local obj = setmetatable({}, {__tostring = function() return "OBJ" end})
print(`obj={obj}`)
local function dollars(n) return `${n // 100}.{string.format("%02d", n % 100)}` end
print(dollars(12345), dollars(5))
print(`{"%d"}%`)
