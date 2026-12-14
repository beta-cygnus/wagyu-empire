# luau-node AST (HEADLESS_FRAME 3.2)

```js
import { parse, tokenize, LuauSyntaxError } from './parser.mjs'; // lexer.mjs also exports tokenize, LuauSyntaxError
const chunk = parse(source /* byte string (latin1) */, 'src/shared/Core/Sim.luau');
// throws LuauSyntaxError { message, line, col, chunkName }  (String(err) === "chunk:line:col: message")
```

Every node is a plain object `{ type, line, col, ...fields }`; `line` / `col` are 1-based and point at the
node's first token (for `Binary`, `Index`, `Call`, `MethodCall`, `TypeAssert`: the start of the leftmost
sub-expression). Type annotations are parsed fully and discarded: they never appear in the tree.
Each entry below shows a Luau line and the node it produces (positions omitted).

**Fields added beyond 3.2** (additive only): `Function.endLine` (line of the closing `end`),
`TypeAlias.typeFunction` (true for `type function`). `String.dot` is only present (true) when the
String is the key of a named index (`a.b`, and the name parts of a `function a.b:c` target).

## Statements

### Chunk `{ body: [Stmt] }`
```
print("hi")
→ { type: "Chunk", line: 1, col: 1, body: [ CallStmt ] }
```

### Local `{ names: [string], values: [Expr] }`
```
local a: number, b = 1
→ { type: "Local", names: ["a", "b"], values: [Number 1] }          -- `local x` → values: []
```

### Assign `{ targets: [Name | Index], values: [Expr] }`
```
a, t.x, t[1] = 1, 2
→ { type: "Assign", targets: [Name a, Index(t,"x"), Index(t,1)], values: [Number 1, Number 2] }
```

### CompoundAssign `{ op, target: Name | Index, value: Expr }` (op ∈ `+ - * / // % ^ ..`)
```
t.n ..= "x"
→ { type: "CompoundAssign", op: "..", target: Index(t,"n"), value: String "x" }
```

### CallStmt `{ call: Call | MethodCall }`
```
obj:Destroy()
→ { type: "CallStmt", call: MethodCall{ obj: Name obj, method: "Destroy", args: [] } }
```

### Do `{ body }`
```
do local x = 1 end
→ { type: "Do", body: [Local] }
```

### While `{ cond, body }`
```
while i < 10 do i += 1 end
→ { type: "While", cond: Binary(<), body: [CompoundAssign] }
```

### Repeat `{ body, cond }`
```
repeat local v = f() until v
→ { type: "Repeat", body: [Local], cond: Name v }      -- cond sees the body's locals
```

### If `{ clauses: [{ cond, body }], orelse: [Stmt] | null }`
```
if a then x() elseif b then y() else z() end
→ { type: "If", clauses: [{cond: a, body}, {cond: b, body}], orelse: [CallStmt] }   -- no else → null
```

### NumericFor `{ name, start, limit, step | null, body }`
```
for i: number = 10, 1, -1 do end
→ { type: "NumericFor", name: "i", start: 10, limit: 1, step: Unary(-,1), body: [] }
```

### GenericFor `{ names: [string], exprs: [Expr], body }`
```
for k, v in pairs(t) do end          -- also generalized iteration: for _, v in t do
→ { type: "GenericFor", names: ["k", "v"], exprs: [Call(pairs, t)], body: [] }
```

### FunctionStmt `{ target: Name | Index, isMethod, func: Function }`
```
function a.b:c(x) end
→ { type: "FunctionStmt", target: Index(Index(a,"b"),"c"), isMethod: true, func: Function{ params: ["self","x"], name: "c" } }
```
`function f() end` → target `Name f`, isMethod false. Every key in the target is a `String` with `dot: true`.
The statement's position is its first token (an attribute `@native` if present).

### LocalFunction `{ name, func: Function }`
```
local function go(n) return n end
→ { type: "LocalFunction", name: "go", func: Function{ params: ["n"], name: "go" } }
```

### Return `{ values: [Expr] }`
```
return x, ...
→ { type: "Return", values: [Name x, Vararg] }        -- `return` / `return;` → values: []
```

### Break `{}`
```
while true do break end
→ { type: "Break" }
```

### Continue `{}` (contextual keyword)
```
for i = 1, 3 do if i == 2 then continue end end
→ { type: "Continue" }     -- `continue = 1` and `continue()` stay an Assign / CallStmt
```

### TypeAlias `{ name, exported, typeFunction }` (runtime no-op)
```
export type Pair<T = number> = { a: T, b: T }
→ { type: "TypeAlias", name: "Pair", exported: true, typeFunction: false }
```
`type function F(t) ... end` → `{ name: "F", exported: false, typeFunction: true }` (body syntax-checked, discarded).

## Expressions

### Nil / True / False `{}`
```
return nil, true, false
→ { type: "Nil" }, { type: "True" }, { type: "False" }
```

### Number `{ value: number }`
```
return 0xFF, 0b1010, 1_000, 2.5e-3, .5
→ Number 255, Number 10, Number 1000, Number 0.0025, Number 0.5
```

### String `{ value: string, dot?: true }`
```
return "a\n\u{E9}", [[raw]]
→ { type: "String", value: "a\n\xC3\xA9" }, { type: "String", value: "raw" }
```
`value` is the decoded byte string (one UTF-16 unit per byte; `\u{}` encoded as UTF-8). Long brackets drop
a first newline and normalise `\r\n` to `\n`.

### Vararg `{}`
```
local a, b = ...
→ { type: "Vararg" }       -- only legal in the chunk or a vararg function
```

### InterpString `{ parts: [string | Expr] }`
```
return `n={n + 1}!`
→ { type: "InterpString", parts: ["n=", Binary(+, n, 1), "!"] }
```
Parts always alternate string, Expr, string, ... starting and ending with a (possibly empty) string;
a string without braces gives `parts: ["text"]`.

### Function `{ params: [string], isVararg, body, name: string | null, attributes: [string], endLine }`
```
local f = @native function(a: number, ...: any): number return a end
→ { type: "Function", params: ["a"], isVararg: true, body: [Return], name: "f", attributes: ["native"], endLine: 1 }
```
`name` is the debug name: the declared name for `function`/`local function` statements (last component
for `function a.b:c`), the local / global / dotted field name or table-constructor key the function
expression is directly assigned to, otherwise null. Position = the `function` keyword. Method functions
get the implicit leading `self` param.

### Name `{ name }`
```
return foo
→ { type: "Name", name: "foo" }
```

### Index `{ obj, key: Expr }`
```
return a.b, a["b"]
→ Index{ obj: a, key: String{ value: "b", dot: true } }, Index{ obj: a, key: String{ value: "b" } }
```

### Call `{ callee, args: [Expr] }`
```
f(1)("x"){ y = 2 }
→ Call{ callee: Call{ callee: Call{ callee: f, args: [1] }, args: ["x"] }, args: [Table] }
```
Explicit type instantiation `f<<T>>(x)` is parsed and discarded (same node as `f(x)`).

### MethodCall `{ obj, method: string, args: [Expr] }`
```
return s:rep(3)
→ { type: "MethodCall", obj: Name s, method: "rep", args: [Number 3] }
```

### Binary `{ op, left, right }` (op ∈ `+ - * / // % ^ .. == ~= < <= > >= and or`)
```
return a + b * c ^ d ^ e
→ Binary(+, a, Binary(*, b, Binary(^, c, Binary(^, d, e))))
```
Priorities (low→high): `or` < `and` < comparisons < `..` (right-assoc) < `+ -` < `* / // %` < unary
(`not - #`) < `^` (right-assoc). So `-x^2` is `-(x^2)` and `a < b < c` is `(a < b) < c`.

### Unary `{ op, operand }` (op ∈ `- not #`)
```
return not a, -b, #t
→ Unary(not, a), Unary(-, b), Unary(#, t)
```

### Table `{ items: [{kind:"pos", value} | {kind:"named", key: string, value} | {kind:"expr", key: Expr, value}] }`
```
return { 1, x = 2, ["y"] = 3 }
→ { type: "Table", items: [{kind:"pos", value: 1}, {kind:"named", key:"x", value: 2}, {kind:"expr", key: String y, value: 3}] }
```

### IfExpr `{ clauses: [{ cond, value }], orelse }`
```
return if a then 1 elseif b then 2 else 3
→ { type: "IfExpr", clauses: [{cond: a, value: 1}, {cond: b, value: 2}], orelse: Number 3 }
```

### Paren `{ expr }`
```
return (f())
→ { type: "Paren", expr: Call f }     -- truncates multiple results to one
```

### TypeAssert `{ expr }`
```
return x :: number
→ { type: "TypeAssert", expr: Name x }     -- binds tighter than any binary/unary operator
```

## Tokens (`tokenize(source, chunkName)`)

`{ k, v, line, col, endLine, pos, end }` with `k` ∈ `name kw num str op eof istr_simple istr_begin
istr_mid istr_end`. `continue`, `type`, `export`, `typeof`, `read`, `write` are `name` tokens (contextual).
Interpolated strings: `` `a{x}b{y}c` `` → `istr_begin "a"`, tokens of `x`, `istr_mid "b"`, tokens of `y`,
`istr_end "c"`; without braces → one `istr_simple`.

## Accepted surface (summary)

Lua 5.1 statements and expressions; `continue`; compound assignment; `if` expressions; `//`; string
interpolation; attributes `@native @checked @deprecated` and `@[a, b(...)]` on function statements,
local functions and function expressions; numeric literals with hex / binary / `_` / exponents; every
string escape (`\a\b\f\n\r\t\v\\\"\'`, `\<newline>`, `\z`, `\xXX`, `\ddd`, `\u{X}`); long strings and
comments of any level; `#!` first line. Types: unions / intersections (leading `|` `&`), `?`, singleton
strings and booleans, `typeof(expr)`, qualified names `M.T<…>`, generic arguments with packs (`T...`,
`...T`, `(A, B)`, `()`), function types (generic, named params, variadics, pack returns), table types
(props, indexers, `read`/`write`, `{T}` arrays), generic declarations with defaults (aliases only),
`type` / `export type` / `type function`, explicit instantiation `f<<T>>()` / `o:m<<T>>()`, `>=`
split after `>` in types (`local x: Array<number>= {}`).

Errors follow Luau's wording where known: `Expected 'end' (to close 'function' at line 3), got <eof>`,
`Expected identifier when parsing expression, got ')'`, `Incomplete statement: expected assignment or a
function call`, `Ambiguous syntax: this looks like an argument list for a function call…`, `Malformed
number`, `Unfinished string`, `String literal contains malformed escape sequence`, `Cannot use '...'
outside of a vararg function`. `return`, `break` and `continue` must be the last statement of a block.
