local n = 0
local function hit() n += 1 return true end
local _ = false and hit()
local _ = true or hit()
local _ = nil and hit()
print(n)
local _ = true and hit()
local _ = false or hit()
print(n)
