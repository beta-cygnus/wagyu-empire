local x: number = 5
local s: string = "a"
local flag: boolean? = nil
local function f(a: number, b: string?): string
  return b or tostring(a)
end
print(x, s, flag, f(1), f(2, "z"))
local t: {number} = {1, 2, 3}
local m: {[string]: number} = {a = 1}
local fn: (number) -> number = function(n) return n + 1 end
print(#t, m.a, fn(1))
