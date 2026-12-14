local function lvl1() error("e1") end
local function lvl2() error("e2", 2) end
local function caller() lvl2() end
local function strip(e) return (e:gsub("^.-:(%d+): ", "L%1 ")) end
print(strip(select(2, pcall(lvl1))))
print(strip(select(2, pcall(caller))))
print(strip(select(2, pcall(function() local x = {} ; return x.a.b end))))
print(strip(select(2, pcall(lvl2))))
