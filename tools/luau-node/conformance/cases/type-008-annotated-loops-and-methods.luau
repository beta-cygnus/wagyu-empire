local total: number = 0
for i: number = 1, 3 do total += i end
local t: {[string]: number} = {a = 1, b = 2}
local sum = 0
for k: string, v: number in pairs(t) do sum += v end
print(total, sum)
local Obj = {}
Obj.__index = Obj
function Obj.new(): typeof(setmetatable({} :: {v: number}, Obj)) return setmetatable({v = 1}, Obj) end
function Obj:method(x: number): number return self.v + x end
local o = Obj.new()
print(o:method(2))
local function opt(a: number, b: number?, c: string?): string return a .. tostring(b) .. tostring(c) end
print(opt(1), opt(1, 2, "x"))
