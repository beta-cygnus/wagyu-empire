export type Point = {x: number, y: number}
type Fn = (number, number) -> number
type Union = number | string
type Opt = number?
export type Stack<T> = {items: {T}, push: (self: Stack<T>, T) -> ()}
type Default<T = number> = {T}
type Leading = | "a" | "b"
type Both = {a: number} & {b: number}
type Mode = "fast" | "slow"
local p: Point = {x = 1, y = 2}
local add: Fn = function(a, b) return a + b end
local u: Union = "str"
local o: Opt = nil
local d: Default = {1, 2}
local m: Mode = "fast"
local b: Both = {a = 1, b = 2}
print(p.x + p.y, add(2, 3), u, o, #d, m, b.a + b.b)
