// Generates the adversarial conformance cases (verifier role V) into cases/ and uncertain/.
//   node tools/luau-node/conformance/gen-adversarial.mjs
// Sources are String.raw (Luau escapes stay literal); '§' stands for a backtick.
// In expectations "\t" (two characters) becomes a TAB. Every case ends with a newline.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
const here = path.dirname(fileURLToPath(import.meta.url));
const R = String.raw;
const C = [];
const U = [];
const add = (name, src, exp) => C.push({ name, src, exp });
const unc = (name, src, exp) => U.push({ name, src, exp });

// ------------------------------------------------------------------ metatables
add('meta-101-arith-right-operand', R`
local mt = {}
mt.__add = function(a, b) return "add(" .. type(a) .. "," .. type(b) .. ")" end
mt.__sub = function(a, b) return "sub" end
local t = setmetatable({}, mt)
print(5 + t)
print(t + 5)
print(t + t)
print("3" + 4)
print(10 - t)`, R`
add(number,table)
add(table,number)
add(table,table)
7
sub`);
add('meta-102-concat-order', R`
local log = {}
local mt = {__concat = function(a, b)
  local sa = type(a) == "table" and "T" or tostring(a)
  local sb = type(b) == "table" and "T" or tostring(b)
  table.insert(log, sa .. "+" .. sb)
  return sa .. sb
end}
local t = setmetatable({}, mt)
local r = "x" .. t .. "y"
print(r)
print(table.concat(log, " "))
log = {}
print(1 .. t)
print(t .. 2.5)
print(table.concat(log, " "))`, R`
xTy
T+y
1T
T2.5
1+T T+2.5`);
add('meta-103-unm-len-call', R`
local mt = {
  __unm = function(a) return "neg" end,
  __len = function(a) return 42 end,
  __call = function(self, a, b) return a, b, "called" end,
}
local t = setmetatable({1, 2, 3}, mt)
print(-t)
print(#t)
print(t(1, 2))
print(select("#", t()))
print(rawlen(t))
print(#"abc")`, R`
neg
42
1\t2\tcalled
3
3
3`);
add('meta-104-index-chain', R`
local A = {foo = "A.foo"}
local B = setmetatable({bar = "B.bar"}, {__index = A})
local C = setmetatable({}, {__index = B})
local D = setmetatable({}, {__index = function(t, k) return "fn:" .. k end})
local E = setmetatable({}, {__index = D})
print(C.foo, C.bar, C.baz)
print(E.anything, rawget(E, "anything"))
print(rawget(C, "foo"))`, R`
A.foo\tB.bar\tnil
fn:anything\tnil
nil`);
add('meta-105-newindex-variants', R`
local store = {}
local t = setmetatable({existing = 1}, {__newindex = store})
t.existing = 2
t.new = 3
print(t.existing, rawget(t, "new"), store.new)
local log = {}
local u = setmetatable({}, {__newindex = function(tt, k, v) table.insert(log, k .. "=" .. tostring(v)); rawset(tt, k, v * 2) end})
u.a = 1
u.a = 5
u.b = 2
print(u.a, u.b, table.concat(log, ","))
rawset(t, "direct", true)
print(t.direct, store.direct)`, R`
2\tnil\t3
5\t4\ta=1,b=2
true\tnil`);
add('meta-106-eq-semantics', R`
local eqcalls = 0
local mt = {__eq = function(a, b) eqcalls += 1; return a.id == b.id end}
local a = setmetatable({id = 1}, mt)
local b = setmetatable({id = 1}, mt)
local c = setmetatable({id = 2}, mt)
print(a == b, a ~= b, a == c, eqcalls)
print(a == a, eqcalls)
print(a == 1, eqcalls)
print(rawequal(a, b))
local t = {}
t[a] = "a"
print(t[b])`, R`
true\tfalse\tfalse\t3
true\t3
false\t3
false
nil`);
add('meta-107-lt-le-swaps', R`
local mt = {}
mt.__lt = function(a, b) return a.v < b.v end
mt.__le = function(a, b) return a.v <= b.v end
local function V(x) return setmetatable({v = x}, mt) end
local x, y = V(1), V(2)
print(x < y, x > y, x <= y, x >= y, y <= y)
local log = {}
local mt2 = {__lt = function(a, b) table.insert(log, a.n .. "<" .. b.n); return false end}
local p = setmetatable({n = "p"}, mt2)
local q = setmetatable({n = "q"}, mt2)
local _ = p > q
print(table.concat(log))`, R`
true\tfalse\ttrue\tfalse\ttrue
q<p`);
add('meta-108-protected-metatable', R`
local t = setmetatable({}, {__metatable = "locked"})
print(getmetatable(t))
local ok, e = pcall(setmetatable, t, {})
print(ok, e)
print(getmetatable("abc").__index == string)`, R`
locked
false\tcannot change a protected metatable
true`);
add('meta-109-tostring-paths', R`
local t = setmetatable({}, {__tostring = function(self) return "Obj<" .. self.n .. ">" end})
t.n = 7
print(t)
print(tostring(t))
print(string.format("%s|%s", t, 5))
print(§[{t}]§)
local ok = pcall(tostring, setmetatable({}, {__tostring = function() return {} end}))
print(ok)`, R`
Obj<7>
Obj<7>
Obj<7>|5
[Obj<7>]
false`);
add('meta-110-index-function-methods', R`
local Class = {}
Class.__index = function(self, k)
  if k == "greet" then return function(s, who) return "hi " .. who .. " from " .. s.name end end
  return nil
end
local o = setmetatable({name = "o"}, Class)
print(o:greet("you"))
print(o.missing)
local function make(n)
  return setmetatable({n = n}, {__call = function(self, x) return make(self.n + x) end, __tostring = function(s) return "M" .. s.n end})
end
print(tostring(make(1)(2)(3)))`, R`
hi you from o
nil
M6`);
add('meta-111-string-coercion-arith', R`
print("10" + 5, "3" * "4", "2" ^ 3, "7" // 2, "7" % 3, -"2")
print("0x10" + 0, " 5 " + 1, "1e2" * 1)
print(10 .. 20)
print((pcall(function() return "abc" + 1 end)))`, R`
15\t12\t8\t3\t1\t-2
16\t6\t100
1020
false`);
add('meta-112-iter-metamethod', R`
local obj = setmetatable({data = {"a", "b", "c"}}, {
  __iter = function(self)
    local i = 0
    return function()
      i += 1
      if self.data[i] then return i, self.data[i] end
    end
  end,
})
for i, v in obj do print(i, v) end
local plain = {10, 20, 30}
local s = 0
for _, v in plain do s += v end
print(s)`, R`
1\ta
2\tb
3\tc
60`);
add('meta-113-raw-bypass', R`
local mt = {__index = function() return "idx" end, __newindex = function() error("blocked") end, __len = function() return 99 end, __eq = function() return true end}
local t = setmetatable({1, 2}, mt)
print(rawget(t, "z"), t.z, rawlen(t), #t)
rawset(t, "z", 1)
print(t.z, rawequal(t, setmetatable({}, mt)), t == setmetatable({}, mt))
print((pcall(function() t.w = 1 end)))`, R`
nil\tidx\t2\t99
1\tfalse\ttrue
false`);
add('meta-114-string-methods', R`
local s = "hello"
print(s:upper(), s:len(), ("%d-%d"):format(1, 2), s.len == string.len)
print(#s, s:sub(2, 3), ("x"):rep(3))
print((pcall(function() local n = 5; return n:foo() end)))`, R`
HELLO\t5\t1-2\ttrue
5\tel\txxx
false`);

// ------------------------------------------------------------------ varargs / multiple returns
add('va-101-truncation-positions', R`
local function three() return 1, 2, 3 end
local function none() end
print(three(), three())
print((three()))
print(three(), "x")
print(#{three(), three()})
local a, b, c, d = three()
print(a, b, c, d)
local e, f = (three())
print(e, f)
print(select("#", none()), select("#", (none())), select("#", none(), none()))
print(#{none(), none()})
local t = {three(), nil}
print(#t)`, R`
1\t1\t2\t3
1
1\tx
4
1\t2\t3\tnil
1\tnil
0\t1\t1
0
1`);
add('va-102-forwarding', R`
local function count(...) return select("#", ...) end
local function fwd(...) return count(...) end
local function fwd2(...) return count(..., "z") end
local function fwd3(...) return count("z", ...) end
print(fwd(), fwd(nil), fwd(nil, nil), fwd(1, nil, 3, nil))
print(fwd2(), fwd2(1, 2, 3), fwd3(), fwd3(nil, nil))
local function pack2(...) local t = table.pack(...) return t.n, t[1], t[t.n] end
print(pack2(nil, nil, "last"))
print(select(-1, "a", "b", "c"), select(-2, "a", "b", "c"))
print(select(2, "a", "b", "c"))
print((pcall(select, 0, "a")))`, R`
0\t1\t2\t4
2\t2\t1\t3
3\tnil\tlast
c\tb\tc
b\tc
false`);
add('va-103-vararg-holes', R`
local function f(...)
  local t = {...}
  local n = select("#", ...)
  local parts = {}
  for i = 1, n do parts[#parts + 1] = tostring(t[i]) end
  return table.concat(parts, ",")
end
print(f(1, nil, 3), f(), f(nil))
local function g(...) local a, b = ... return a, b end
print(g(1), g(1, 2, 3))
local function h(...) return ... end
print(h(1, nil, nil))
print(select("#", h(1, nil, nil)))`, R`
1,nil,3\t\tnil
1\t1\t2
1\tnil\tnil
3`);
add('va-104-multiple-assignment', R`
local a, b, c = 1
print(a, b, c)
local x, y = 1, 2, 3
print(x, y)
local i = 1
local t = {}
i, t[i] = i + 1, 20
print(i, t[1], t[2])
local p, q = 1, 2
p, q = q, p
print(p, q)`, R`
1\tnil\tnil
1\t2
2\t20\tnil
2\t1`);
add('va-105-method-varargs', R`
local obj = {name = "o"}
function obj:m(...) return self.name, select("#", ...), ... end
print(obj:m())
print(obj:m(nil))
print(obj.m(obj, 1, 2))
print(obj.m({name = "other"}, "x"))`, R`
o\t0
o\t1\tnil
o\t2\t1\t2
other\t1\tx`);
add('va-106-return-forms', R`
local function three() return 1, 2, 3 end
local function a() return three() end
local function b() return (three()) end
local function c() return three(), 10 end
local function d() return 10, three() end
print(a())
print(b())
print(c())
print(d())
print(select("#", b()))`, R`
1\t2\t3
1
1\t10
10\t1\t2\t3
1`);
add('va-107-multi-into-builtins', R`
local function two() return "a", "b" end
print(string.format("%s-%s", two()))
print(string.format("%s-%s", two(), "c"))
print(math.max(two and 1, 5, 3))
print(math.max(table.unpack({4, 9, 2})))`, R`
a-b
a-c
5
9`);
add('va-108-unpack-ranges', R`
print(table.unpack({1, 2, 3}, 2))
print(table.unpack({1, 2, 3}, 2, 5))
print(select("#", table.unpack({}, 1, 3)))
print(table.unpack({1, 2, 3}, 3, 1))
print(select("#", table.unpack({1, 2, 3}, 3, 1)))
print(unpack({"x", "y"}))`, R`
2\t3
2\t3\tnil\tnil
3

0
x\ty`);
add('va-109-select-edges', R`
print(select("#"))
print(select(3, "a", "b"))
print(select(-3, "a", "b", "c"))
print((pcall(select, -4, "a", "b", "c")))
print(select(2.0, "a", "b"))`, R`
0

a\tb\tc
false
b`);

// ------------------------------------------------------------------ closures
add('clos-101-fresh-locals-every-loop', R`
local fs = {}
for i = 1, 3 do fs[i] = function() return i end end
print(fs[1](), fs[2](), fs[3]())
local gs = {}
for _, v in ipairs({"a", "b", "c"}) do gs[#gs + 1] = function() return v end end
print(gs[1](), gs[2](), gs[3]())
local hs = {}
local j = 0
while j < 3 do
  j += 1
  local k = j * 10
  hs[j] = function() k += 1; return k end
end
print(hs[1](), hs[1](), hs[2](), hs[3]())
local rs = {}
local n = 0
repeat
  n += 1
  local m = n
  rs[n] = function() return m end
until m >= 3
print(rs[1](), rs[2](), rs[3]())`, R`
1\t2\t3
a\tb\tc
11\t12\t21\t31
1\t2\t3`);
add('clos-102-mutate-loop-var', R`
local inc, get = {}, {}
for i = 1, 3 do
  inc[i] = function() i = i + 100 end
  get[i] = function() return i end
end
inc[2]()
print(get[1](), get[2](), get[3]())
for i = 1, 3 do
  local before = i
  i = i * 10
  print(before, i)
end`, R`
1\t102\t3
1\t10
2\t20
3\t30`);
add('clos-103-shared-upvalues', R`
local function counterPair()
  local n = 0
  return function() n += 1 return n end, function() return n end
end
local inc1, get1 = counterPair()
local inc2, get2 = counterPair()
inc1() inc1() inc2()
print(get1(), get2())
local fns = {}
do
  local x = 1
  fns.a = function() x = x * 2 return x end
  fns.b = function() return x end
  x = 5
end
print(fns.a(), fns.b())`, R`
2\t1
10\t10`);
add('clos-104-local-function-scope', R`
local function fact(n) if n <= 1 then return 1 end return n * fact(n - 1) end
print(fact(10))
local fib
fib = function(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
print(fib(20))
local f = function(n) return n end
local f = function(n) if n == 0 then return "base" end return f(n - 1) end
print(f(3))`, R`
3628800
6765
2`);
add('clos-105-nested-loops-continue-break', R`
local out = {}
for i = 1, 3 do
  for j = 1, 3 do
    if j == 2 then continue end
    if i == 3 then break end
    table.insert(out, function() return i * 10 + j end)
  end
end
local r = {}
for _, f in ipairs(out) do table.insert(r, f()) end
print(table.concat(r, " "))`, R`
11 13 21 23`);
add('clos-106-bind-varargs', R`
local function bind(f, ...)
  local args = table.pack(...)
  return function(...)
    local more = table.pack(...)
    local all = {}
    for i = 1, args.n do all[i] = args[i] end
    for i = 1, more.n do all[args.n + i] = more[i] end
    return f(table.unpack(all, 1, args.n + more.n))
  end
end
local function show(...) return select("#", ...), ... end
print(bind(show, 1, nil)(nil, 4))
print(bind(show)())`, R`
4\t1\tnil\tnil\t4
0`);

// ------------------------------------------------------------------ numbers
add('num-101-floor-div-mod-signs', R`
print(7 // 2, -7 // 2, 7 // -2, -7 // -2)
print(7 % 3, -7 % 3, 7 % -3, -7 % -3)
print(5.5 % 2, -5.5 % 2, 7.5 // 2)
print(1 / 0, -1 / 0, 7 // 0)
print(0/0 ~= 0/0, math.huge == 1/0)
print(2^10, 10 / 4)`, R`
3\t-4\t-4\t3
1\t2\t-2\t-1
1.5\t0.5\t3
inf\t-inf\tinf
true\ttrue
1024\t2.5`);
add('num-102-tostring-shortest', R`
print(0.1 + 0.2)
print(1/3)
print(100, -100, 1.5, -0.25)
print(3.0, 2^31, 2^31 + 0.5)
print(123456.789)
print(255 // 1, 7 / 7)`, R`
0.30000000000000004
0.3333333333333333
100\t-100\t1.5\t-0.25
3\t2147483648\t2147483648.5
123456.789
255\t1`);
add('num-103-format-numeric', R`
print(string.format("[%5.2f] [%-6d] [%05d] [%+d] [% d]", 3.14159, 42, -42, 5, 5))
print(string.format("%x %X %o %c%c", 255, 255, 8, 72, 105))
print(string.format("%e|%.2e|%E", 12345.678, 0.000123, 1.5))
print(string.format("%g|%g|%g|%g|%g", 0.0001, 0.00001, 123456789, 100000, 1e6))
print(string.format("%.3g|%.10g|%g", 2.0, 1/3, 2.5))
print(string.format("%.1f|%.2f|%.3f", 0.05, 1.005, 2/3))
print(string.format("%5s|%-5s|%.2s|%%", "ab", "ab", "abcdef"))
print(string.format("%d", 3.0), string.format("%i", -0))
print(string.format("%-3s|%3s|%5.1s|", "abcd", "abcd", "xyz"))
print(string.format("%q", 'he said "hi"\\'))
print(string.format("%*", 1.5) .. string.format("%*", "s"))`, R`
[ 3.14] [42    ] [-0042] [+5] [ 5]
ff FF 10 Hi
1.234568e+04|1.23e-04|1.500000E+00
0.0001|1e-05|1.23457e+08|100000|1e+06
2|0.3333333333|2.5
0.1|1.00|0.667
   ab|ab   |ab|%
3\t0
abcd|abcd|    x|
"he said \"hi\"\\"
1.5s`);
add('num-104-tonumber-edges', R`
print(tonumber("  0x1F  "), tonumber("1e"), tonumber(""), tonumber("  "), tonumber("0x"))
print(tonumber("z", 36), tonumber("ff", 16), tonumber("8", 8), tonumber("10", 2), tonumber("FF", 16))
print(tonumber("1_000"), tonumber(".5"), tonumber("5."), tonumber("-.5"), tonumber("+3"))
print(tonumber(nil))`, R`
31\tnil\tnil\tnil\tnil
35\t255\tnil\t2\t255
nil\t0.5\t5\t-0.5\t3
nil`);
add('num-105-math-functions', R`
print(math.floor(-3.5), math.ceil(-3.5), math.floor(3), math.ceil(3.0000001))
print(math.round(2.5), math.round(-2.5), math.round(0.49999999999999994), math.round(-1.5))
print(math.abs(-0.5), math.max(1, 5, 3), math.min(4, -2, 8), math.max(-1))
print(math.clamp(5, 0, 3), math.clamp(-1, 0, 3), math.clamp(2, 0, 3))
print(math.sign(-3), math.sign(0), math.sign(7.5))
print(math.fmod(7, 3), math.fmod(-7, 3), math.fmod(7, -3))
print(math.modf(3.75))
print(math.modf(-3.75))
print(math.log(8, 2), math.log10(1000), math.exp(0), math.log(1000, 10))`, R`
-4\t-3\t3\t4
3\t-3\t0\t-2
0.5\t5\t-2\t-1
3\t0\t2
-1\t0\t1
1\t-1\t1
3\t0.75
-3\t-0.75
3\t3\t1\t3`);
add('num-106-keys-and-compare', R`
local t = {}
t[1] = "int"; t[1.0] = "float"
t[2^53] = "big"
print(t[1], #t, t[2^53])
t["1"] = "str"
print(t[1], t["1"])
print(1 == 1.0, "1" == 1, 0.1 + 0.2 == 0.3)
print(-0 == 0, 1 < 1.5, "10" < "9", "a" < "b", "Z" < "a", "" < "a")
print(math.maxinteger, math.mininteger)`, R`
float\t1\tbig
float\tstr
true\tfalse\tfalse
true\ttrue\ttrue\ttrue\ttrue\ttrue
nil\tnil`);
add('num-107-integral-floats', R`
local t = {}
t[3/3] = "one"
t[2^1] = "two"
print(t[1], t[2], #t)
print(10 // 3 .. "|" .. 10 / 4 .. "|" .. 2^2)
print(string.format("%d|%s|%s", 2^31, 2^31, 1e3))
print(7 // 0.5, -0.0 == 0.0)
print(1 .. "", 1.5 .. "", 10 / 2 .. "", -0.5 .. "|")`, R`
one\ttwo\t2
3|2.5|4
2147483648|2147483648|1000
14\ttrue
1\t1.5\t5\t-0.5|`);

// ------------------------------------------------------------------ strings and patterns
add('str-101-find-edges', R`
print(string.find("abc", ""))
print(string.find("abc", "", 4))
print(string.find("abc", "", -1))
print(string.find("a.b", ".", 1, true))
print(string.find("a.b", "%."))
print(string.find("hello world", "(o)(r)"))
print(string.find("hello", "l", -2))
print(string.find("aaa", "a-", 2))
print(("x"):find("x", 0))
print(("a+b"):find("+", 1, true), ("a+b"):find("a+", 1, true))`, R`
1\t0
4\t3
3\t2
2\t2
2\t2
8\t9\to\tr
4\t4
2\t1
1\t1
2\t1\t2`);
add('str-102-gsub-replacements', R`
print(string.gsub("hello world", "(o)", "[%1]"))
print(string.gsub("hello", "l+", "<%0>"))
print(string.gsub("abc", "%w", "%%"))
print(string.gsub("aaaa", "a", "b", 2))
print(string.gsub("hello", "^h", "H"))
print(string.gsub("aaa", "^a", "b"))
print(string.gsub("abc", "", "-"))
print(string.gsub("one two", "(%w+)", {one = "1", two = false}))
print(string.gsub("a b c", "%a", function(c) if c == "b" then return nil end return c:upper() end))
print(string.gsub("x=1, y=2", "(%w+)=(%w+)", "%2=%1"))
print((pcall(string.gsub, "abc", ".", {a = 1, b = true})))
print(string.gsub("abc", ".", {a = 1}))`, R`
hell[o] w[o]rld\t2
he<ll>o\t1
%%%\t3
bbaa\t2
Hello\t1
baa\t1
-a-b-c-\t4
1 two\t2
A b C\t3
1=x, 2=y\t2
false
1bc\t3`);
add('str-103-pattern-specials', R`
print(string.match("f(a(b)c)d", "%b()"))
print(string.gsub("THE (quick) fox", "%f[%a]%a+", "X"))
print(string.match("hello", "()ll()"))
print(string.match("<a><b>", "<(.-)>"), string.match("<a><b>", "<(.*)>"))
print(string.match("  trim me  ", "^%s*(.-)%s*$") .. "|")
print(string.find("abcabc", "(abc)%1"))
print(string.match("key = value", "(%w+)%s*=%s*(%w+)"))
print(string.match("a]b", "[]]"), string.match("a-b", "[%-]"), string.match("a^b", "[%^]"), string.match("x^", "[x^]+"))
print(string.match("2024-01-15", "(%d+)-(%d+)-(%d+)"))
print(string.match("hello", "l+", -3))
print(string.match("abc", "^(a)(b)(c)$"))
print(string.match("abc", "((a)(b))"))
print(string.rep("ab", 3), string.rep("x", 0), string.rep("x", -1) == "")
print(string.match("hello", ".-$"), string.match("aaab", "a-b"), string.match("x", "y?x"))
print(string.find("THE END", "%f[%w]%w+$"))`, R`
(a(b)c)
X (X) X\t3
3\t5
a\ta><b
trim me|
1\t6\tabc
key\tvalue
]\t-\t^\tx^
2024\t01\t15
ll
a\tb\tc
ab\ta\tb
ababab\t\ttrue
hello\taaab\tx
5\t7`);
add('str-104-classes-high-bytes', R`
local s = string.char(200, 65, 233, 48, 32, 0, 255)
print(#s)
local counts = {}
for _, c in ipairs({"%a", "%d", "%s", "%w", "%p", "%c", "%l", "%u", "%x"}) do
  counts[#counts + 1] = select(2, string.gsub(s, c, ""))
end
print(table.concat(counts, " "))
print(string.upper(s):byte(1, -1))
print(string.lower(s):byte(1, -1))
print(s:reverse():byte(1, -1))
print("\200" > "a", "\200" < "\201", "a\0b" < "a\0c", "a\0" > "a")
print(select(2, string.gsub(s, "[\128-\255]", "?")), (string.gsub(s, "[\128-\255]", "?")):byte(1, 3))
print(string.find(s, "\0", 1, true), string.find(s, "%c"))`, R`
7
1 1 1 2 0 1 0 1 2
200\t65\t233\t48\t32\t0\t255
200\t97\t233\t48\t32\t0\t255
255\t0\t32\t48\t233\t65\t200
true\ttrue\ttrue\ttrue
3\t63\t65\t63
6\t6\t6`);
add('str-105-utf8-escapes', R`
local cow = "\u{1F404}"
print(#cow, cow:byte(1, -1))
print(utf8.len("h\u{E9}llo"), #"h\u{E9}llo")
print(utf8.char(233, 0x4E2D):byte(1, -1))
print(utf8.codepoint("\u{E9}"), utf8.len("\255"))
print("\x41\66\u{43}\z
       D")
print(("\65\066\0677"):byte(1, -1))
local parts = {}
for p, c in utf8.codes("a\u{E9}b") do parts[#parts + 1] = p .. ":" .. c end
print(table.concat(parts, " "))
print(utf8.offset("a\u{E9}b", 3), utf8.codepoint("a\u{E9}b", 1, -1))`, R`
4\t240\t159\t144\t132
5\t6
195\t169\t228\t184\t173
233\tnil\t1
ABCD
65\t66\t67\t55
1:97 2:233 4:98
4\t97\t233\t98`);
add('str-106-string-building', R`
local parts = {}
for i = 0, 255 do parts[#parts + 1] = string.char(i) end
local all = table.concat(parts)
print(#all, all:byte(1), all:byte(256), all:byte(-1), all:sub(66, 68))
local s = ""
for i = 1, 1000 do s = s .. string.char(128 + i % 128) end
print(#s, s:byte(1), s:byte(1000))
local acc = {}
for i = 1, 10000 do acc[i] = i end
local big = table.concat(acc, ",")
print(#big, big:sub(1, 10), big:sub(-11))
print(string.rep("\255", 3) == "\255\255\255", #string.rep("ab", 5000))
local count = 0
for _ in string.gmatch(all, "[\128-\255]") do count += 1 end
print(count)
print(#(all .. all), (all .. "x"):byte(257))`, R`
256\t0\t255\t255\tABC
1000\t129\t232
48893\t1,2,3,4,5,\t,9999,10000
true\t10000
128
512\t120`);
add('str-107-split-sub-byte', R`
local parts = ("a,b,,c,"):split(",")
print(#parts, table.concat(parts, "|"))
print(#(""):split(","))
print(("abc"):sub(0), ("abc"):sub(-100, 2), ("abc"):sub(3, 2) == "", ("abc"):sub(2, 100), ("abc"):sub(-1))
print(("hello"):byte(-1), ("hello"):byte(10), ("hello"):byte(0))
print(#("a\0b"), ("a\0b"):byte(2), ("a\0b"):upper():byte(1, -1))`, R`
5\ta|b||c|
1
abc\tab\ttrue\tbc\tc
111\tnil
3\t0\t65\t0\t66`);
add('str-108-gmatch-forms', R`
local out = {}
for k, v in string.gmatch("a=1, b=2, c=3", "(%w+)=(%w+)") do out[#out + 1] = k .. v end
print(table.concat(out, " "))
out = {}
for w in ("one two  three"):gmatch("%S+") do out[#out + 1] = w end
print(#out, out[3])
out = {}
for pos in ("abcabc"):gmatch("()b") do out[#out + 1] = pos end
print(table.concat(out, ","))
local it = ("x1y2"):gmatch("%d")
print(it(), it(), it())`, R`
a1 b2 c3
3\tthree
2,5
1\t2\tnil`);
add('str-109-pattern-errors', R`
print((pcall(string.find, "a", "[a")))
print((pcall(string.find, "a", "%")))
print((pcall(string.match, "a", "(a")))
print((pcall(string.gsub, "a", "a", "%2")))
print((pcall(string.rep)))
print((pcall(string.match, "a", "a)")))`, R`
false
false
false
false
false
false`);
add('str-110-byte-order-sort', R`
local list = {"\200a", "b", "\128", "B", "", "a\0", "a"}
table.sort(list)
local out = {}
for i, s in ipairs(list) do out[i] = #s .. ":" .. (s:byte(1) or 0) end
print(table.concat(out, " "))`, R`
0:0 1:66 1:97 2:97 1:98 1:128 2:200`);

// ------------------------------------------------------------------ tables
add('tbl-101-sort-comparators', R`
local t = {5, 2, 8, 1, 9, 3}
table.sort(t, function(a, b) return a > b end)
print(table.concat(t, " "))
local words = {"banana", "Apple", "cherry", "apple", "Banana"}
table.sort(words)
print(table.concat(words, " "))
table.sort(words, function(a, b) return a:lower() < b:lower() or (a:lower() == b:lower() and a < b) end)
print(table.concat(words, " "))
local recs = {{n = "c", v = 2}, {n = "a", v = 2}, {n = "b", v = 1}}
table.sort(recs, function(x, y) if x.v ~= y.v then return x.v < y.v end return x.n < y.n end)
local r = {} for i, x in ipairs(recs) do r[i] = x.n end
print(table.concat(r))
print((pcall(table.sort, {3, "a", 1})))
local ok, e = pcall(table.sort, {3, 2, 1}, function(a, b) error("cmp fail", 0) end)
print(ok, e)
local one = {42}; table.sort(one, function() error("never") end); print(one[1])
local empty = {}; table.sort(empty); print(#empty)`, R`
9 8 5 3 2 1
Apple Banana apple banana cherry
Apple apple Banana banana cherry
bac
false
false\tcmp fail
42
0`);
add('tbl-102-sort-many', R`
local seed = 12345
local function rnd() seed = (seed * 1103515 + 12345) % 2147483648 return seed end
local t = {}
for i = 1, 2000 do t[i] = rnd() % 1000 end
table.sort(t)
local ok = true
for i = 2, #t do if t[i - 1] > t[i] then ok = false end end
print(ok, #t)
local objs = {}
for i = 1, 500 do objs[i] = {k = rnd() % 100, id = i} end
table.sort(objs, function(a, b) if a.k ~= b.k then return a.k < b.k end return a.id < b.id end)
ok = true
for i = 2, #objs do local a, b = objs[i-1], objs[i]; if a.k > b.k or (a.k == b.k and a.id > b.id) then ok = false end end
print(ok)
local mt = {__lt = function(a, b) return a.v < b.v end}
local vs = {}
for i = 1, 300 do vs[i] = setmetatable({v = rnd() % 977}, mt) end
table.sort(vs)
ok = true
for i = 2, #vs do if vs[i].v < vs[i - 1].v then ok = false end end
print(ok)`, R`
true\t2000
true
true`);
add('tbl-103-insert-remove', R`
local t = {}
table.insert(t, "a")
table.insert(t, 1, "b")
table.insert(t, #t + 1, "c")
print(table.concat(t, ","))
print(table.remove(t, 1), table.concat(t, ","))
print(table.remove(t), table.concat(t, ","))
print(table.remove({}), #t)
local q = {1, 2, 3, 4, 5}
for i = #q, 1, -1 do if q[i] % 2 == 0 then table.remove(q, i) end end
print(table.concat(q, ","))
local m = {1, 2, 3}
table.insert(m, 2, "x")
print(table.concat(m, ","), #m)`, R`
b,a,c
b\ta,c
c\ta
nil\t1
1,3,5
1,x,2,3\t4`);
add('tbl-104-concat-move-pack', R`
print(table.concat({1, 2.5, "x"}, "-"))
print(table.concat({"a", "b", "c", "d"}, ",", 2, 3))
print(table.concat({"a"}, ",", 2, 1) == "")
print((pcall(table.concat, {1, {}, 3})))
local t = {1, 2, 3, 4, 5}
table.move(t, 2, 4, 1)
print(table.concat(t, ","))
t = {1, 2, 3, 4, 5}
table.move(t, 1, 3, 3)
print(table.concat(t, ","))
local dst = table.move({1, 2, 3}, 1, 3, 2, {9})
print(table.concat(dst, ","))
print(table.unpack(table.pack(1, nil, 3), 1, 3))
local p = table.pack()
print(p.n, #p)`, R`
1-2.5-x
b,c
true
false
2,3,4,4,5
1,2,1,2,3
9,1,2,3
1\tnil\t3
0\t0`);
add('tbl-105-modify-during-traversal', R`
local t = {}
for i = 1, 10 do t["k" .. i] = i end
local sum = 0
for k, v in pairs(t) do
  t[k] = nil
  sum += v
end
print(sum, next(t))
local u = {10, 20, 30, x = 1}
for k, v in pairs(u) do u[k] = v * 2 end
print(u[1], u[2], u[3], u.x)
print(next({}), type(next))`, R`
55\tnil
20\t40\t60\t2
nil\tfunction`);
add('tbl-106-big-tables', R`
local t = {}
for i = 1, 100000 do t[i] = i end
print(#t, t[100000])
local s = 0
for _, v in ipairs(t) do s += v end
print(s)
local h = {}
for i = 1, 50000 do h["key" .. i] = i end
local n = 0
for _ in pairs(h) do n += 1 end
print(n, h.key25000)
for i = 1, 50000, 2 do h["key" .. i] = nil end
n = 0
for _ in pairs(h) do n += 1 end
print(n)
local c = table.create(1000, 7)
print(#c, c[1000])
table.clear(c)
print(#c, next(c))
local r = {}
for i = 1000, 1, -1 do r[i] = i end
print(#r)`, R`
100000\t100000
5000050000
50000\t25000
25000
1000\t7
0\tnil
1000`);
add('tbl-107-freeze-find-clone', R`
local f = table.freeze({1, 2, x = 3})
print(table.isfrozen(f), (pcall(function() f.y = 1 end)), (pcall(rawset, f, "y", 1)))
print(table.find({"a", "b", "c", "b"}, "b"), table.find({"a", "b", "c", "b"}, "b", 3), table.find({1}, 2))
local orig = {1, {2}, k = "v"}
local cl = table.clone(orig)
print(cl ~= orig, cl[2] == orig[2], cl.k, #cl)
print(table.maxn({1, 2, nil, 4}), table.maxn({[1.5] = true, [3] = 1}))`, R`
true\tfalse\tfalse
2\t4\tnil
true\ttrue\tv\t2
4\t3`);
add('tbl-108-border-after-removals', R`
local t = {1, 2, 3, 4, 5}
t[5] = nil
print(#t)
t[4] = nil
print(#t)
t[#t + 1] = "x"
print(#t, t[4])
local q = {}
for i = 1, 10 do q[#q + 1] = i end
for i = 10, 6, -1 do q[i] = nil end
print(#q)`, R`
4
3
4\tx
5`);

// ------------------------------------------------------------------ errors
add('err-101-nested-pcall-values', R`
local errobj = {code = 7}
local ok, e = pcall(function()
  local ok2, e2 = pcall(function() error(errobj) end)
  assert(not ok2 and e2 == errobj)
  error(e2)
end)
print(ok, e == errobj, e.code)
print(pcall(error))
print(select("#", pcall(error)))
print(pcall(error, nil))
print(pcall(error, "lvl0", 0))
print(pcall(function() return 1, nil, 3 end))
print(select("#", pcall(function() return 1, nil end)))
print(pcall(pcall, error, "x"))
print(pcall(error, "direct"))`, R`
false\ttrue\t7
false\tnil
2
false\tnil
false\tlvl0
true\t1\tnil\t3
3
true\tfalse\tx
false\tdirect`);
add('err-102-error-levels', R`
local function lvl1() error("e1") end
local function lvl2() error("e2", 2) end
local function caller() lvl2() end
local function strip(e) return (e:gsub("^.-:(%d+): ", "L%1 ")) end
print(strip(select(2, pcall(lvl1))))
print(strip(select(2, pcall(caller))))
print(strip(select(2, pcall(function() local x = {} ; return x.a.b end))))
print(strip(select(2, pcall(lvl2))))`, R`
L1 e1
L3 e2
L7 attempt to index nil with 'b'
e2`);
add('err-103-nested-handlers', R`
local trace = {}
local ok, e = xpcall(function()
  local ok2, e2 = pcall(function() error({lvl = "inner"}) end)
  table.insert(trace, "inner:" .. e2.lvl)
  error("outer", 0)
end, function(m) table.insert(trace, "handler:" .. m); return "handled:" .. m end)
print(ok, e)
print(table.concat(trace, " "))
print(xpcall(function(a, b) return a + b end, print, 2, 3))
print(xpcall(error, function(m) return type(m) end, {}))
local ok3, r3 = pcall(function()
  local ok4, r4 = pcall(function() error("deep", 0) end)
  return "caught " .. r4
end)
print(ok3, r3)`, R`
false\thandled:outer
inner:inner handler:outer
true\t5
false\ttable
true\tcaught deep`);
add('err-104-assert-forms', R`
print(select("#", assert(1, 2, 3)), assert("v", "m"))
print(pcall(assert, false))
print(pcall(assert, nil, "custom message"))
local t = {}
local ok, e = pcall(assert, false, t)
print(ok, e == t)
print(pcall(assert, 0))`, R`
3\tv\tm
false\tassertion failed!
false\tcustom message
false\ttrue
true\t0`);
add('err-105-runtime-message-wording', R`
local E = setmetatable({}, {__tostring = function() return "E!" end})
local ok, e = pcall(error, E)
print(ok, tostring(e), e == E)
local function m(f) local _, err = pcall(f) return (err:gsub("^.-:%d+: ", "")) end
print(m(function() return "a" .. {} end))
print(m(function() return #nil end))
print(m(function() return nil < 1 end))
print(m(function() local s = "x"; return s.y.z end))
print(m(function() local t = {} ; t.f.g = 1 end))
print(m(function() return -{} end))
print(m(function() return 1 < "x" end))`, R`
false\tE!\ttrue
attempt to concatenate string with table
attempt to get length of a nil value
attempt to compare nil < number
attempt to index nil with 'z'
attempt to index nil with 'g'
attempt to perform arithmetic (unm) on table
attempt to compare number < string`);
add('err-106-positions-through-pcall', R`
local function inner(t)
  return t.missing.field
end
local function middle(t)
  return inner(t)
end
local ok, e = pcall(middle, {})
print(ok, e:match(":(%d+): (.*)$"))
local ok2, e2 = pcall(function()
  local ok3, e3 = pcall(inner, {})
  error(e3, 0)
end)
print(ok2, e2:match(":(%d+): (.*)$"))
local ok4, e4 = pcall(function()
  local ok5, e5 = pcall(inner, {})
  error(e5)
end)
print(ok4, select(2, e4:gsub(":%d+: ", "")))
print(ok4, e4:match(":(%d+): "))`, R`
false\t2\tattempt to index nil with 'field'
false\t2\tattempt to index nil with 'field'
false\t2
false\t16`);
add('err-107-deep-recursion', R`
local function depth(n) if n == 0 then return 0 end return 1 + depth(n - 1) end
print(depth(10000))
local function sum(n) if n == 0 then return 0 end local r = sum(n - 1) return n + r end
print(sum(5000))
local function inf(n) return 1 + inf(n + 1) end
local ok, e = pcall(inf, 1)
print(ok, type(e) == "string" and e:find("stack overflow", 1, true) ~= nil)
local isEven, isOdd
function isEven(n) if n == 0 then return true end return isOdd(n - 1) end
function isOdd(n) if n == 0 then return false end return isEven(n - 1) end
print(isEven(7001), isOdd(7001))
print(depth(100))`, R`
10000
12502500
false\ttrue
false\ttrue
100`);
add('err-108-non-string-error-values', R`
for _, v in ipairs({true, false}) do
  local ok, e = pcall(error, v)
  print(ok, type(e), tostring(e))
end
local ok, e = pcall(error, setmetatable({}, {__index = function() return "meta" end}))
print(ok, e.anything)
local ok2, e2 = pcall(function() error(nil) end)
print(ok2, e2)`, R`
false\tboolean\ttrue
false\tboolean\tfalse
false\tmeta
false\tnil`);

// ------------------------------------------------------------------ iteration, operators, lexing, types
add('iter-101-for-protocol', R`
local function range(n)
  return function(state, ctl)
    if ctl < state then return ctl + 1, ctl * ctl end
  end, n, 0
end
for i, sq in range(4) do print(i, sq) end
local calls = 0
local function iter(s, c) calls += 1; if c == nil then return 1 end if c < 3 then return c + 1 end return nil end
for v in iter, nil, nil do end
print(calls)
for k, v in next, {10, 20} do print(k, v) end
local t = {}
for i = 1, 3 do t[i] = i end
for i, v in ipairs(t) do if i == 1 then t[3] = nil end print(i, v) end`, R`
1\t0
2\t1
3\t4
4\t9
4
1\t10
2\t20
1\t1
2\t2`);
add('iter-102-numeric-for-edges', R`
local out = {}
for i = 1, 3, 0.5 do out[#out + 1] = i end
print(table.concat(out, " "))
out = {}
for i = 10, 1, -3 do out[#out + 1] = i end
print(table.concat(out, " "))
out = {}
for i = 1, 0 do out[#out + 1] = i end
print(#out)
out = {}
for i = 0.1, 0.5, 0.1 do out[#out + 1] = i end
print(#out)
out = {}
local n = 3
for i = 1, n do n = 10 out[#out + 1] = i end
print(#out)
for i = 3, 1 do print("never") end`, R`
1 1.5 2 2.5 3
10 7 4 1
0
5
3`);
add('iter-103-generalized', R`
local t = {10, 20, 30}
local s = {}
for i, v in t do s[#s + 1] = i .. "=" .. v end
print(table.concat(s, " "))
local d = {x = 1}
for k, v in d do print(k, v) end
local ok = pcall(function() for k in 5 do end end)
print(ok)
local cnt = 0
for _ in pairs(setmetatable({}, {__index = {a = 1}})) do cnt += 1 end
print(cnt)`, R`
1=10 2=20 3=30
x\t1
false
0`);
add('op-101-precedence-corners', R`
print(2 ^ 3 ^ 2, -2 ^ 2, (-2) ^ 2)
print(not nil == true, not (nil == true))
print(1 .. 2 .. 3, "a" .. 1 + 2)
print(2 + 3 * 4 ^ 2 / 8 % 5)
print(1 < 2 == true, "abc" < "abd" == true)
print(nil and 1 or 2, false or nil, 0 and "zero", "" and "empty")
print(#"abc" + 1, -#"ab", not #"")
print(5 // 2 * 2 + 5 % 2)
print(7 - -3, - - 2)`, R`
512\t-4\t4
true\ttrue
123\ta3
3
true\ttrue
2\tnil\tzero\tempty
4\t-2\tfalse
5
10\t2`);
add('op-102-compound-eval-order', R`
local log = {}
local t = setmetatable({}, {
  __index = function(_, k) table.insert(log, "get " .. k) return 10 end,
  __newindex = function(r, k, v) table.insert(log, "set " .. k .. "=" .. v) rawset(r, k, v) end,
})
local function key() table.insert(log, "key") return "a" end
t[key()] += 5
print(table.concat(log, ", "))
print(t.a)
local s = "x"
s ..= "y" .. "z"
print(s)
local n = 10
n //= 3
n ^= 2
n %= 5
print(n)
local arr = {1, 2, 3}
local i = 1
arr[i] += i
print(arr[1])`, R`
key, get a, set a=15
15
xyz
4
2`);
add('op-103-and-or-values', R`
local function two() return 1, 2 end
print(two() and two())
print(nil or two())
print((two()) or 5)
local x = false or (nil and 1) or "d"
print(x)
local function f() return nil end
print(f() == nil, select("#", f() or nil))`, R`
1
1
1
d
true\t1`);
add('lex-101-long-brackets', R`
local s = [==[
line1 ]] still
line2]==]
print(s)
print(#[[
]])
--[==[ multi
line ]] comment ]==] print("after comment")
print(0x10, 0b101, 1_000_000, 1e2, .5)
print(0xff, 0XFF, 0b1111_0000, 1e+2, 1E-2, 3., 0x1_0)
print("\a\b" == "\7\8", "\v\f" == "\11\12", "\"\'\\" == [["'\]])
print("tab\there")`, R`
line1 ]] still
line2
0
after comment
16\t5\t1000000\t100\t0.5
255\t255\t240\t100\t0.01\t3\t16
true\ttrue\ttrue
tab\there`);
add('lex-102-interp-strings', R`
local name, n = "Bob", 3
print(§hi {name}, you have {n * 2} items§)
print(§nested {§inner {n}§}§)
print(§a {1 + 1} b {"s"} c {nil} d {true}§)
print(§{1.5}{-0.25}§)
print(§\{x}§)
local obj = setmetatable({}, {__tostring = function() return "T" end})
print(§obj: {obj}§)
print(§{n}{n}§, §§ == "")`, R`
hi Bob, you have 6 items
nested inner 3
a 2 b s c nil d true
1.5-0.25
{x}
obj: T
33\ttrue`);
add('type-101-annotations-run', R`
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
print(g(1, nil))`, R`
2\t1
true\targs
5\t1\tnil
2`);

// ------------------------------------------------------------------ coroutines (--co only)
add('co-101-yield-inside-pcall', R`
local co = coroutine.create(function(a)
  local ok, v = pcall(function()
    local x = coroutine.yield(a + 1)
    error("boom" .. x, 0)
  end)
  local y = coroutine.yield(tostring(ok) .. ":" .. v)
  return "done", y
end)
print(coroutine.resume(co, 1))
print(coroutine.resume(co, "X"))
print(coroutine.resume(co, "Y"))
print(coroutine.status(co))
print(coroutine.resume(co))`, R`
true\t2
true\tfalse:boomX
true\tdone\tY
dead
false\tcannot resume dead coroutine`);
add('co-102-yield-nested-pcall-xpcall', R`
local co = coroutine.wrap(function()
  local r = {}
  local ok1, v1 = pcall(function()
    local ok2, v2 = pcall(function()
      local ok3, v3 = xpcall(function()
        r[#r + 1] = coroutine.yield("deep")
        error({tag = "t"})
      end, function(e) return "h:" .. e.tag end)
      r[#r + 1] = tostring(ok3) .. "," .. v3
      return coroutine.yield("mid")
    end)
    return v2 .. "!"
  end)
  r[#r + 1] = tostring(ok1) .. "," .. v1
  return table.concat(r, " ")
end)
print(co())
print(co("A"))
print(co("B"))`, R`
deep
mid
A false,h:t true,B!`);
add('co-103-yield-in-iterators', R`
local function gen(n)
  return coroutine.wrap(function()
    for i = 1, n do coroutine.yield(i, i * i) end
  end)
end
for i, sq in gen(3) do print(i, sq) end
local consumer = coroutine.create(function()
  local total = 0
  local function it(_, c)
    local v = coroutine.yield("need")
    if v then return (c or 0) + 1, v end
  end
  for i, v in it do total += v end
  return total
end)
print(coroutine.resume(consumer))
print(coroutine.resume(consumer, 5))
print(coroutine.resume(consumer, 7))
print(coroutine.resume(consumer, nil))`, R`
1\t1
2\t4
3\t9
true\tneed
true\tneed
true\tneed
true\t12`);
add('co-104-yield-in-call-and-iter-metamethods', R`
local callable = setmetatable({}, {__call = function(self, x) local y = coroutine.yield(x * 2) return y + 1 end})
local iterable = setmetatable({}, {__iter = function()
  local i = 0
  return function() i += 1; if i <= 2 then return i, coroutine.yield("it" .. i) end end
end})
local co = coroutine.wrap(function()
  local r = callable(5)
  local got = {}
  for i, v in iterable do got[#got + 1] = i .. "=" .. tostring(v) end
  return r, table.concat(got, ",")
end)
print(co())
print(co(10))
print(co("a"))
print(co("b"))`, R`
10
it1
it2
11\t1=a,2=b`);
add('co-105-wrap-error-propagation', R`
local errobj = {}
local w = coroutine.wrap(function() coroutine.yield(1) error(errobj) end)
print(w())
local ok, e = pcall(w)
print(ok, e == errobj)
local ok2, e2 = pcall(w)
print(ok2, e2)
local w2 = coroutine.wrap(function() error("plain", 0) end)
print(pcall(w2))
local w3 = coroutine.wrap(function() local t = nil; return t.x end)
local ok3, e3 = pcall(w3)
print(ok3, (e3:gsub("^.-:%d+: ", "")))
local outer = coroutine.wrap(function()
  local inner = coroutine.wrap(function() error("from inner", 0) end)
  local ok4, e4 = pcall(inner)
  coroutine.yield(e4)
  inner()
end)
print(outer())
local ok5, e5 = pcall(outer)
print(ok5, e5:find("cannot resume dead coroutine", 1, true) ~= nil)`, R`
1
false\ttrue
false\tcannot resume dead coroutine
false\tplain
false\tattempt to index nil with 'x'
from inner
false\ttrue`);
add('co-106-status-normal-running', R`
local A, B
A = coroutine.create(function()
  print("A sees A", coroutine.status(A))
  coroutine.resume(B)
  print("A after B", coroutine.status(B))
end)
B = coroutine.create(function()
  print("B sees A", coroutine.status(A))
  print("B sees B", coroutine.status(B))
  local co, ismain = coroutine.running()
  print(co == B, ismain)
end)
print(coroutine.status(A))
coroutine.resume(A)
print(coroutine.status(A), coroutine.status(B))
print(coroutine.resume(A))`, R`
suspended
A sees A\trunning
B sees A\tnormal
B sees B\trunning
true\tnil
A after B\tdead
dead\tdead
false\tcannot resume dead coroutine`);
add('co-107-error-positions-after-yield', R`
local co = coroutine.create(function()
  local ok, e = pcall(function()
    coroutine.yield()
    local t = nil
    return t.field
  end)
  return ok, e
end)
coroutine.resume(co)
local _, ok, e = coroutine.resume(co)
print(ok, e:match(":(%d+): (.*)$"))
local co2 = coroutine.create(function() coroutine.yield() error("after yield") end)
coroutine.resume(co2)
local ok2, e2 = coroutine.resume(co2)
print(ok2, e2:match(":(%d+): (.*)$"))
print(coroutine.status(co2))`, R`
false\t5\tattempt to index nil with 'field'
false\t12\tafter yield
dead`);
add('co-108-deep-recursion-and-long-generators', R`
local function depth(n) if n == 0 then coroutine.yield("bottom") return 0 end return 1 + depth(n - 1) end
local co = coroutine.create(depth)
print(coroutine.resume(co, 3000))
print(coroutine.resume(co))
local gen = coroutine.wrap(function() for i = 1, 20000 do coroutine.yield(i) end return "end" end)
local s = 0
for i = 1, 20000 do s += gen() end
print(s, gen())`, R`
true\tbottom
true\t3000
200010000\tend`);
add('co-109-wrap-varargs-close', R`
local w = coroutine.wrap(function(...)
  local args = table.pack(...)
  local again = table.pack(coroutine.yield(args.n, ...))
  return again.n, table.unpack(again, 1, again.n)
end)
print(w(1, nil, 3))
print(w(nil, nil))
local co = coroutine.create(function() coroutine.yield() end)
coroutine.resume(co)
print(coroutine.close(co), coroutine.status(co))
local co2 = coroutine.create(function() error("x", 0) end)
print(coroutine.resume(co2))
print(coroutine.wrap(function() return coroutine.isyieldable() end)())`, R`
3\t1\tnil\t3
2\tnil\tnil
true\tdead
false\tx
true`);
add('co-110-error-objects-cross-resume', R`
local co = coroutine.create(function()
  local t = setmetatable({}, {__index = function(_, k) return k .. "!" end})
  coroutine.yield(t.a)
  error(setmetatable({}, {__tostring = function() return "custom" end}))
end)
print(coroutine.resume(co))
local ok, e = coroutine.resume(co)
print(ok, tostring(e), type(e))`, R`
true\ta!
false\tcustom\ttable`);
add('co-111-resume-inside-pcall', R`
local inner = coroutine.create(function(x)
  while true do x = coroutine.yield(x * 2) end
end)
local outer = coroutine.wrap(function()
  local results = {}
  for i = 1, 3 do
    local ok, a, b = pcall(coroutine.resume, inner, i)
    results[#results + 1] = tostring(ok) .. tostring(a) .. tostring(b)
    coroutine.yield(#results)
  end
  return table.concat(results, " ")
end)
print(outer(), outer(), outer(), outer())`, R`
1\t2\t3\ttruetrue2 truetrue4 truetrue6`);
add('co-112-generator-pipeline', R`
local function map(f, g) return coroutine.wrap(function() for v in g do coroutine.yield(f(v)) end end) end
local function filter(p, g) return coroutine.wrap(function() for v in g do if p(v) then coroutine.yield(v) end end end) end
local function range(n) return coroutine.wrap(function() for i = 1, n do coroutine.yield(i) end end) end
local out = {}
for v in map(function(x) return x * x end, filter(function(x) return x % 2 == 1 end, range(9))) do out[#out + 1] = v end
print(table.concat(out, ","))`, R`
1,9,25,49,81`);
add('co-113-yield-varargs-relay', R`
local function relay(...) return coroutine.yield(...) end
local co = coroutine.create(function(...)
  local a, b, c = relay(...)
  local n = select("#", relay())
  return a, b, c, n
end)
print(coroutine.resume(co, 1, 2))
print(coroutine.resume(co, "x", nil, "z"))
print(coroutine.resume(co, nil, nil, nil, nil))`, R`
true\t1\t2
true
true\tx\tnil\tz\t4`);
add('co-114-yield-in-pcall-in-loop-with-closures', R`
local fns = {}
local co = coroutine.wrap(function()
  for i = 1, 3 do
    local ok, v = pcall(function()
      local got = coroutine.yield(i)
      fns[i] = function() return i .. got end
      if got == "bad" then error("bad" .. i, 0) end
      return got
    end)
    coroutine.yield(tostring(ok) .. v)
  end
  return "fin"
end)
local trace = {}
trace[#trace + 1] = co()
trace[#trace + 1] = co("a")
trace[#trace + 1] = co()
trace[#trace + 1] = co("bad")
trace[#trace + 1] = co()
trace[#trace + 1] = co("c")
trace[#trace + 1] = co()
print(table.concat(trace, " "))
print(fns[1](), fns[2](), fns[3]())`, R`
1 truea 2 falsebad2 3 truec fin
1a\t2bad\t3c`);
add('co-115-wrap-inside-sort-free-zone', R`
local function collect(t)
  return coroutine.wrap(function()
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do coroutine.yield(k, t[k]) end
  end)
end
local parts = {}
for k, v in collect({b = 2, a = 1, c = 3}) do parts[#parts + 1] = k .. v end
print(table.concat(parts, " "))`, R`
a1 b2 c3`);

// ------------------------------------------------------------------ uncertain (never gate)
unc('u-v-find-init-past-end', R`
-- Doubt: Lua 5.1 clamps init to #s+1 (would print "4 3" twice); Lua 5.2+ returns nil when init > #s + 1.
-- Luau is believed to follow the 5.2+ rule.
print(string.find("abc", "", 5))
print(string.find("abc", "", 4))`, R`
nil
4\t3`);
unc('u-v-gsub-empty-after-match', R`
-- Doubt: Lua 5.1 gsub allows an empty match right after a non-empty one ("xx 2");
-- Lua 5.3.6+/5.4 (lastmatch) do not ("x 1"). Luau's lstrlib is believed to carry the newer loop.
print(string.gsub("abc", "%w*", "x"))
print(string.gsub("hello world", "%w*", "x"))
print(string.gsub("abc", "b*", "-"))`, R`
x\t1
x x\t2
-a-c-\t3`);
unc('u-v-arith-same-type-message', R`
-- Doubt: Luau's luaG_aritherror is believed to name the type once when both operands share it.
local _, e = pcall(function() return {} + {} end)
print((e:gsub("^.-:%d+: ", "")))`, R`
attempt to perform arithmetic (add) on table`);
unc('u-v-table-remove-out-of-range', R`
-- Doubt: Lua 5.1 tremove returns no value when pos is outside 1..#t; 5.3 returns t[#t+1] (one nil)
-- and checks bounds. Luau is believed to keep the 5.1 rule.
local t = {1}
print(select("#", table.remove(t, 2)))
print(select("#", table.remove({})))`, R`
0
0`);
unc('u-v-table-insert-out-of-bounds', R`
-- Doubt: Lua 5.1 does not check the position of table.insert; Lua 5.3+ raises
-- "position out of bounds". Luau is believed to raise.
print((pcall(table.insert, {1}, 5, "x")))
print((pcall(table.insert, {1}, 0, "x")))`, R`
false
false`);
unc('u-v-tostring-magnitudes', R`
-- Doubt: exact switch points between fixed and exponent notation in Luau's shortest-round-trip printer.
print(0.001, 1e-7, 1e15, 1e16, 2^53, 123456789012)`, R`
0.001\t1e-07\t1e+15\t1e+16\t9007199254740992\t123456789012`);
unc('u-v-pairs-next-identity', R`
-- Doubt: in Lua 5.1 pairs returns its own copy of next (rawequal false); unknown in Luau.
print(rawequal(next, (pairs({}))))`, R`
false`);

// ------------------------------------------------------------------ write
const norm = (s) => s.replace(/^\n/, '').replace(/§/g, '`');
const exp = (s) => s.replace(/^\n/, '').replace(/\\t/g, '\t') + '\n';
let n = 0;
for (const [dir, list] of [['cases', C], ['uncertain', U]]) {
  fs.mkdirSync(path.join(here, dir), { recursive: true });
  for (const c of list) {
    fs.writeFileSync(path.join(here, dir, c.name + '.luau'), norm(c.src) + '\n', 'latin1');
    fs.writeFileSync(path.join(here, dir, c.name + '.expected'), exp(c.exp), 'latin1');
    n++;
  }
}
console.log(`wrote ${C.length} cases and ${U.length} uncertain cases`);
