local function sum(...: number): number
  local s = 0
  for _, v in {...} do s += v end
  return s
end
print(sum(1, 2, 3), sum())
local function call<T..., R...>(f: (T...) -> R..., ...: T...): R...
  return f(...)
end
print(call(math.max, 1, 5, 3))
type VarFn = (...number) -> ...number
local function id(...: any): ...any return ... end
local vf: VarFn = id
print(vf(4, 5))
local function wrap<T...>(f: (T...) -> ()): (T...) -> ()
  return function(...: T...) f(...) end
end
wrap(function(a: number, b: number) print(a + b) end)(3, 4)
