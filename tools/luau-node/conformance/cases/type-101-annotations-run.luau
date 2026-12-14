type Pair<T> = {first: T, second: T}
export type Fn = (number, ...string) -> (boolean, string?)
local function swap<T>(p: Pair<T>): Pair<T>
  return {first = p.second, second = p.first}
end
local p: Pair<number> = swap({first = 1, second = 2})
print(p.first, p.second)
local x = (5 :: any) :: number
local f: Fn = function(n: number, ...: string): (boolean, string?) return n > 0, if select("#", ...) > 0 then "args" else nil end
print(f(1, "a"))
local t: {[string]: number} = {a = 1}
local u: {read x: number, write y: string}? = nil
print(x, t.a, u)
local g = function<A..., R...>(...: A...): ...any return select("#", ...) end
print(g(1, nil))
