type R = {read name: string, write age: number}
type Dict = {[string]: number}
type Arr = {number}
type Callbacks = {onDone: (string) -> (), onError: ((string) -> ())?}
type Nested = {inner: {deep: {value: number}}}
local r: R = {name = "n", age = 3}
local d: Dict = {k = 1}
local a: Arr = {1}
local c: Callbacks = {onDone = function(s: string) print("done " .. s) end}
local n: Nested = {inner = {deep = {value = 9}}}
c.onDone("ok")
print(r.name, r.age, d.k, a[1], c.onError, n.inner.deep.value)
