@native
local function add(a: number, b: number): number
  return a + b
end
print(add(2, 3))
local M = {}
@native
function M.mul(a: number, b: number): number return a * b end
print(M.mul(4, 5))
