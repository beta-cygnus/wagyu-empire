// tests/compiler.test.mjs (E) — compiler + runtime core + loader + coroutine library.
//   node tools/luau-node/tests/compiler.test.mjs [filter]
// Every source case runs in sync mode and in --co mode (unless marked co-only / sync-only); each
// (case, mode) pair is one assertion. Prints "FAIL ..." lines, then "RESULT passed=<n> failed=<n>".
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createRuntime, loadPieces, LuaTable, LuaError } from '../runtime.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, '../../..');
const filter = process.argv[2] || '';
await loadPieces();

const cases = [];
const T = (name, src, expected, modes = 'both') => cases.push({ name, src, expected, modes });
const TE = (name, src, substr, modes = 'both') => cases.push({ name, src, substr, modes });
const A = (name, fn) => cases.push({ name, fn, modes: 'api' });
const L = (...lines) => lines.join('\n') + '\n';

// ------------------------------------------------------------------ falsiness, and / or
T('falsy only nil/false', 'print(not nil, not false, not 0, not "")', L('true\ttrue\tfalse\tfalse'));
T('0 and "" are truthy', 'if 0 then print("a") end if "" then print("b") end while nil do end', L('a', 'b'));
T('and/or values', 'print(nil and 1, false or "x", 1 and 2, nil or false, false and nil, 0 or 1)', L('nil\tx\t2\tfalse\tfalse\t0'));
T('and/or short circuit', 'local n=0 local function f() n+=1 return true end local _ = false and f() local _ = true or f() local _ = nil or f() print(n)', L('1'));
T('x and x.f or default', 'local x = nil local y = x ~= nil and x.foo or "dflt" print(y)', L('dflt'));
T('condition with and/or', 'local a, b = nil, 2 if a or b then print("in") end if a and b then print("no") end if not (a and b) then print("not") end', L('in', 'not'));

// ------------------------------------------------------------------ assignment
T('swap', 'local a, b = 1, 2 a, b = b, a print(a, b)', L('2\t1'));
T('multi-assign evaluates key before assigning', 'local i = 1 local t = {} i, t[i] = i+1, 20 print(i, t[1], t[2])', L('2\t20\tnil'));
T('multi-assign values before targets', 'local t = {} local i = 1 i, t[i] = 2, i print(i, t[1], t[2])', L('2\t1\tnil'));
T('local from multi call', 'local a, b, c = (function() return 1, 2, 3 end)() print(a, b, c)', L('1\t2\t3'));
T('local pads with nil', 'local a, b, c = 1 print(a, b, c)', L('1\tnil\tnil'));
T('non-final call truncated', 'local function f() return 1, 2 end local a, b, c = f(), 10 print(a, b, c)', L('1\t10\tnil'));
T('extra values still evaluated', 'local n = 0 local function f() n += 1 return n end local a = 1, f() print(a, n)', L('1\t1'));
T('assign from call pads', 'local a, b, c a, b, c = (function() return 1, 2 end)() print(a, b, c)', L('1\t2\tnil'));
T('main chunk varargs empty', 'local a, b = ... print(a, b, select("#", ...))', L('nil\tnil\t0'));
T('shadowing same scope', 'local x = 1 local x = x + 1 print(x)', L('2'));
T('do block scope', 'local x = 1 do local x = 2 print(x) end print(x)', L('2', '1'));
T('local f = function is not recursive', 'local g = function() return g end print(g())', L('nil'));
T('globals and _G', 'x_global = 5 print(x_global, _G.x_global) _G.y_global = 6 print(y_global)', L('5\t5', '6'));

// ------------------------------------------------------------------ multiple returns / varargs
const F3 = 'local function f() return 1, 2, 3 end ';
T('all results', F3 + 'print(f())', L('1\t2\t3'));
T('paren truncates', F3 + 'print((f()))', L('1'));
T('non-final arg truncates', F3 + 'print(f(), 10)', L('1\t10'));
T('table ctor expands last', F3 + 'local t = {f()} local u = {f(), f()} print(#t, #u)', L('3\t4'));
T('select # counts nils', F3 + 'local function g(...) return select("#", ...) end print(g(), g(nil), g(nil, nil), g(f()))', L('0\t1\t2\t3'));
T('vararg into locals', 'local function h(...) local a, b = ... return a, b end print(h(5))', L('5\tnil'));
T('vararg passthrough keeps nils', 'local function pass(...) return ... end print(pass(1, nil, 3))', L('1\tnil\t3'));
T('select positive and negative', 'print(select(2, "a", "b", "c")) print(select(-1, "a", "b"))', L('b\tc', 'b'));
T('tail call returns all', F3 + 'local function f2() return f() end print(f2())', L('1\t2\t3'));
T('type assertion truncates', F3 + 'print((f() :: any)) local t = {f() :: any} print(#t)', L('1', '1'));
T('interp truncates', F3 + 'print(`{f()}`)', L('1'));
T('trailing nil in ctor', F3 + 'local t = {f(), nil} print(#t)', L('1'));
T('vararg in table', 'local function cnt(...) local t = {...} return #t end print(cnt(1, 2, 3), cnt())', L('3\t0'));
T('vararg not last truncated', 'local function v(...) return ..., "end" end print(v(1, 2))', L('1\tend'));
T('paren vararg', 'local function f(...) return (...) end print(f(1, 2))', L('1'));
T('select # trailing nils from call', 'local function f() return nil, nil end print(select("#", f()))', L('2'));
T('pcall multiple returns', 'print(pcall(function() return 1, 2, 3 end))', L('true\t1\t2\t3'));
T('nested call args', 'local function add(a, b, c) return (a or 0) + (b or 0) + (c or 0) end local function two() return 1, 2 end print(add(two()), add(two(), 10), add(10, two()))', L('3\t11\t13'));

// ------------------------------------------------------------------ closures
T('fresh local per numeric iteration', 'local fs = {} for i = 1, 3 do fs[i] = function() return i end end print(fs[1](), fs[2](), fs[3]())', L('1\t2\t3'));
T('fresh local per generic iteration', 'local fs = {} for _, v in ipairs({"a", "b"}) do table.insert(fs, function() return v end) end print(fs[1](), fs[2]())', L('a\tb'));
T('fresh local per while iteration', 'local fs = {} local i = 0 while i < 2 do i += 1 local j = i fs[i] = function() return j end end print(fs[1](), fs[2]())', L('1\t2'));
T('shared upvalue', 'local function counter() local c = 0 return function() c += 1 return c end end local c1 = counter() c1() print(c1(), counter()())', L('2\t1'));
T('loop var assignment does not affect loop', 'local out = {} for i = 1, 3 do table.insert(out, i) i = i * 10 end print(table.concat(out, ","))', L('1,2,3'));
T('closure sees later writes', 'local x = 1 local function g() return x end x = 2 print(g())', L('2'));
T('recursion', 'local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end print(fib(20))', L('6765'));

// ------------------------------------------------------------------ numeric for
T('float step', 'local o = {} for i = 0, 1, 0.25 do table.insert(o, i) end print(table.concat(o, " "))', L('0 0.25 0.5 0.75 1'));
T('negative step', 'local o = {} for i = 5, 1, -2 do table.insert(o, i) end print(table.concat(o, " "))', L('5 3 1'));
T('empty range', 'for i = 1, 0 do print("no") end for i = 0, 1, -1 do print("no") end print("ok")', L('ok'));
T('float accumulation', 'local n = 0 for i = 0.1, 1, 0.1 do n += 1 end print(n)', L('10'));
T('step from variable', 'local s = -1 local o = {} for i = 3, 1, s do table.insert(o, i) end print(table.concat(o, " "))', L('3 2 1'));
T('bounds evaluated once', 'local n = 0 local function lim() n += 1 return 3 end for i = 1, lim() do end print(n)', L('1'));
TE('for limit nil', 'for i = 1, nil do end', "t.luau:1: invalid 'for' limit (number expected, got nil)");
TE('for initial nil', 'local x\nfor i = x, 2 do end', "t.luau:2: invalid 'for' initial value (number expected, got nil)");

// ------------------------------------------------------------------ generic for
T('pairs order: array then insertion', 'local t = {10, 20, x = 1, y = 2} t.z = 3 local o = {} for k, v in pairs(t) do o[#o + 1] = k .. "=" .. v end print(table.concat(o, " "))', L('1=10 2=20 x=1 y=2 z=3'));
T('generalized iteration', 'local t = {10, 20, x = 1} local o = {} for k, v in t do o[#o + 1] = k .. "=" .. v end print(table.concat(o, " "))', L('1=10 2=20 x=1'));
T('ipairs stops at nil', 'local o = {} for i, v in ipairs({1, 2, nil, 4}) do o[#o + 1] = v end print(table.concat(o, " "))', L('1 2'));
T('__iter', 'local obj = setmetatable({}, {__iter = function(t) local i = 0 return function() i += 1 if i <= 3 then return i, i * i end end end}) local o = {} for k, v in obj do o[#o + 1] = k .. ":" .. v end print(table.concat(o, " "))', L('1:1 2:4 3:9'));
T('classic iterator triple', 'local function it(s, c) if c < s then return c + 1 end end local o = {} for i in it, 3, 0 do o[#o + 1] = i end print(table.concat(o, " "))', L('1 2 3'));
T('next as iterator', 'local o = {} for k, v in next, {5, 6} do o[#o + 1] = k .. "=" .. v end print(table.concat(o, " "))', L('1=5 2=6'));
T('clear during pairs', 'local t = {a = 1, b = 2, c = 3, 1, 2} for k in pairs(t) do t[k] = nil end print(next(t))', L('nil'));
T('clear during next loop', 'local t = {a = 1, b = 2, 1, 2} local k = next(t) while k ~= nil do t[k] = nil k = next(t, k) end print(next(t))', L('nil'));
TE('iterate nil', 'local t\nfor k in t do end', 't.luau:2: attempt to iterate over a nil value');
T('three loop vars', 'local function trip() local done = false return function() if not done then done = true return 1, 2, 3 end end end for a, b, c in trip() do print(a, b, c) end', L('1\t2\t3'));
T('callable table as iterator', 'local ct = setmetatable({n = 0}, {__call = function(self) self.n += 1 if self.n <= 2 then return self.n end end}) local o = {} for v in ct do o[#o + 1] = v end print(table.concat(o, " "))', L('1 2'));
T('break in generic for', 'local s = 0 for _, v in ipairs({1, 2, 3, 4}) do if v == 3 then break end s += v end print(s)', L('3'));

// ------------------------------------------------------------------ repeat / continue / while
T('repeat cond sees body local', 'local k = 0 repeat local z = k k += 1 until z >= 2 print(k)', L('3'));
T('continue in repeat evaluates cond', 'local i = 0 local o = {} repeat i += 1 local done = i >= 4 if i == 2 then continue end o[#o + 1] = i until done print(table.concat(o, ","))', L('1,3,4'));
T('repeat closures fresh', 'local fs = {} local i = 0 repeat i += 1 local j = i fs[i] = function() return j end until i == 3 print(fs[1](), fs[3]())', L('1\t3'));
T('repeat local function hoisted', 'local n = 0 repeat local function inc() n += 1 end inc() until n >= 2 print(n)', L('2'));
T('continue in numeric for', 'local s = 0 for i = 1, 10 do if i % 2 == 0 then continue end s += i end print(s)', L('25'));
T('continue in while', 'local i, s = 0, 0 while i < 5 do i += 1 if i == 3 then continue end s += i end print(s)', L('12'));
T('continue in generic for', 'local o = {} for _, v in ipairs({1, 2, 3}) do if v == 2 then continue end o[#o + 1] = v end print(table.concat(o, ","))', L('1,3'));
T('break in repeat', 'local i = 0 repeat i += 1 if i == 3 then break end until false print(i)', L('3'));
T('continue as identifier', 'local continue = 5 print(continue)', L('5'));

// ------------------------------------------------------------------ compound assignment
T('compound target evaluated once', 'local n = 0 local t = {5} local function idx() n += 1 return 1 end t[idx()] += 10 print(t[1], n)', L('15\t1'));
T('compound concat', 'local s = "a" s ..= "b" s ..= 1 print(s)', L('ab1'));
T('compound all ops', 'local x = 10 x -= 3 x *= 2 x /= 7 x //= 1 x %= 3 x ^= 3 print(x)', L('8'));
T('compound via metamethods', 'local p = setmetatable({}, {__index = function(_, k) return 1 end, __newindex = function(t, k, v) rawset(t, k, v * 100) end}) p.a += 1 print(p.a)', L('200'));
T('compound global', 'g = 1 g += 2 print(g)', L('3'));
T('compound obj evaluated once', 'local n = 0 local o = {v = 1} local function get() n += 1 return o end get().v += 5 print(o.v, n)', L('6\t1'));

// ------------------------------------------------------------------ interpolation, if-expressions
T('interp calls tostring', 'local v = setmetatable({}, {__tostring = function() return "V!" end}) print(`a{v}b{1.5}c{nil}{true}`)', L('aV!b1.5cniltrue'));
T('interp expressions', 'local t = {x = 2} print(`{t.x * 3}{"{"}`) print(`plain`) print(``)', L('6{', 'plain', ''));
T('if expression', 'local x = 5 print(if x > 3 then "big" elseif x > 1 then "mid" else "small") print(if x > 9 then 1 elseif x > 1 then 2 else 3)', L('big', '2'));
T('if expression lazy', 'print(if true then 1 else error("no"))', L('1'));

// ------------------------------------------------------------------ method calls
T('method def and call', 'local obj = {n = 5} function obj:get(d) return self.n + d end print(obj:get(1), obj.get(obj, 2))', L('6\t7'));
T('string methods', 'local s = "hi" print(s:rep(2), ("x"):len(), #s, ("abc"):upper())', L('hihi\t1\t2\tABC'));
TE('missing method', 'local o = {}\no:nope()', "t.luau:2: attempt to call missing method 'nope' of table");
T('method obj evaluated once', 'local n = 0 local o = {f = function(self) return self.v end, v = 9} local function get() n += 1 return o end print(get():f(), n)', L('9\t1'));
T('method chain', 'local b = {} function b:add(x) self.s = (self.s or 0) + x return self end print(b:add(1):add(2):add(3).s)', L('6'));
T('nested function statement targets', 'local a = {b = {}} function a.b.c(x) return x * 2 end function a.b:d(x) return self.c(x) + 1 end print(a.b.c(4), a.b:d(4))', L('8\t9'));
TE('index number', 'local n = 5\nn:foo()', "t.luau:2: attempt to index number with 'foo'");

// ------------------------------------------------------------------ table keys and length
T('float keys normalised', 'local t = {} t[1.0] = "a" t[2] = "b" print(t[1], #t, t[2.0])', L('a\t2\tb'));
T('non-integer keys hashed', 'local t = {} t[1.5] = "x" print(t[1.5], #t)', L('x\t0'));
T('explicit integer keys', 'local t = {[1] = "a", [2] = "b", [3] = "c"} print(#t, t[2])', L('3\tb'));
T('negative zero key', 'local t = {} t[0] = "z" print(t[-0])', L('z'));
T('string vs number keys', 'local t = {} t["1"] = "s" t[1] = "n" print(t["1"], t[1])', L('s\tn'));
T('boolean and table keys', 'local k = {} local t = {[true] = "y", [k] = "tbl"} print(t[true], t[false], t[k])', L('y\tnil\ttbl'));
T('read nil and NaN keys', 'local t = {} print(t[nil], t[0/0])', L('nil\tnil'));
TE('nil key write', 'local t = {}\nt[nil] = 1', 't.luau:2: table index is nil');
TE('NaN key write', 'local t = {}\nt[0/0] = 1', 't.luau:2: table index is NaN');
T('length after hole', 'local t = {1, 2, 3} t[2] = nil print(#t)', L('3'));
T('length after removing last', 'local t = {1, 2, 3} t[3] = nil print(#t)', L('2'));
T('length after shrinking', 'local t = {} for i = 1, 10 do t[i] = i end for i = 10, 6, -1 do t[i] = nil end print(#t)', L('5'));
T('length of dict and strings', 'print(#{n = 1}, #{n = 1, 1, 2}, #"abc", #"")', L('0\t2\t3\t0'));
T('length when filled out of order', 'local t = {} t[3] = 3 t[2] = 2 print(#t) t[1] = 1 print(#t)', L('0', '3'));
T('constructor with nil holes', 'local t = {1, nil, 3} print(#t, t[3])', L('3\t3'));
T('mixed constructor positional wins', 'local t = {[1] = "k", "p", x = 1} print(t[1], t.x)', L('p\t1'));

// ------------------------------------------------------------------ metamethods
T('__index chain', 'local A = {foo = "A"} local B = setmetatable({}, {__index = A}) local C = setmetatable({}, {__index = B}) print(C.foo, C.bar)', L('A\tnil'));
T('__index function gets key', 'local o = setmetatable({}, {__index = function(t, k) return k .. "!" end}) print(o.foo, o[1])', L('foo!\t1!'));
T('__index truncates', 'local o = setmetatable({}, {__index = function() return 1, 2 end}) print(o.x)', L('1'));
T('__newindex table', 'local store = {} local p = setmetatable({}, {__newindex = store}) p.x = 1 print(rawget(p, "x"), store.x)', L('nil\t1'));
T('__newindex only for absent keys', 'local calls = 0 local p = setmetatable({x = 1}, {__newindex = function() calls += 1 end}) p.x = 2 p.y = 3 print(p.x, p.y, calls)', L('2\tnil\t1'));
T('__call', 'local c = setmetatable({}, {__call = function(self, a, b) return a + b, self end}) local r, s = c(2, 3) print(r, s == c)', L('5\ttrue'));
T('__eq', 'local mt = {__eq = function() return true end} local a, b = setmetatable({}, mt), setmetatable({}, mt) print(a == b, a ~= b, a == 1, rawequal(a, b))', L('true\tfalse\tfalse\tfalse'));
T('__eq needs same metamethod', 'local mt = {__eq = function() return true end} local x = setmetatable({}, mt) print(x == {}, {} == x, x == setmetatable({}, {__eq = mt.__eq}))', L('false\tfalse\ttrue'));
T('__lt / __le', 'local V = {} V.__lt = function(a, b) return a.v < b.v end V.__le = function(a, b) return a.v <= b.v end local x, y = setmetatable({v = 1}, V), setmetatable({v = 2}, V) print(x < y, x > y, x <= y, x >= y)', L('true\tfalse\ttrue\tfalse'));
T('__le falls back to not __lt', 'local W = {__lt = function(a, b) return a.v < b.v end} local p, q = setmetatable({v = 1}, W), setmetatable({v = 1}, W) print(p <= q)', L('true'));
T('__concat', 'local C = setmetatable({}, {__concat = function(a, b) return "C" end}) print(C .. "x", "x" .. C, 1 .. C)', L('C\tC\tC'));
T('__len', 'local Q = setmetatable({1, 2}, {__len = function() return 99 end}) print(#Q, rawlen(Q))', L('99\t2'));
T('arithmetic metamethods', 'local N = setmetatable({}, {__unm = function() return "neg" end, __add = function() return "add" end, __sub = function() return "sub" end, __mul = function() return "mul" end, __div = function() return "div" end, __mod = function() return "mod" end, __pow = function() return "pow" end, __idiv = function() return "idiv" end}) print(-N, 1 + N, N - 1, 2 * N, N / 1, N % 2, N ^ 2, N // 2)', L('neg\tadd\tsub\tmul\tdiv\tmod\tpow\tidiv'));
T('__tostring and __name', 'print(tostring(setmetatable({}, {__tostring = function() return "T" end}))) print(tostring(setmetatable({}, {__name = "Thing"})):sub(1, 7))', L('T', 'Thing: '));
T('__type for typeof', 'local v = setmetatable({}, {__type = "Vector3"}) print(typeof(v), type(v), typeof(1))', L('Vector3\ttable\tnumber'));
T('__metatable', 'local p = setmetatable({}, {__metatable = "locked"}) print(getmetatable(p), (pcall(setmetatable, p, {})))', L('locked\tfalse'));
T('class pattern', 'local C = {} C.__index = C function C.new(x) return setmetatable({x = x}, C) end function C:get() return self.x end local o = C.new(7) print(o:get(), getmetatable(o) == C)', L('7\ttrue'));
T('rawget/rawset bypass', 'local p = setmetatable({}, {__index = function() return "m" end, __newindex = function() error("no") end}) rawset(p, "a", 1) print(rawget(p, "b"), p.b, p.a)', L('nil\tm\t1'));
T('strict _G via __index', 'setmetatable(_G, {__index = function(_, k) error("undefined global " .. k, 2) end}) print(pcall(function() return undefined_thing end))', L('false\tt.luau:1: undefined global undefined_thing'));

// ------------------------------------------------------------------ arithmetic / comparison
T('floored // and %', 'print(7 // 2, -7 // 2, 7 % -3, -7 % 3, 5.5 % 2)', L('3\t-4\t-2\t2\t1.5'));
T('number printing', 'print(10 / 2, 3, 0.1, 1e100, -0.5, 1/0, -1/0)', L('5\t3\t0.1\t1e+100\t-0.5\tinf\t-inf'));
T('concat formats numbers', 'print(1.5 .. "|" .. 10 .. "|" .. -0.25)', L('1.5|10|-0.25'));
T('string coercion in arithmetic', 'print("10" + 5, "3" * "4", 10 .. "", 1 .. 2)', L('15\t12\t10\t12'));
T('string comparison by bytes', 'print("a" < "b", "Z" < "a", "abc" < "abd", "" < "a", "a" <= "a")', L('true\ttrue\ttrue\ttrue\ttrue'));
T('byte strings', 'print(#"\\u{1F404}", #"\\u{E9}", ("\\xff"):byte())', L('4\t2\t255'));
T('equality of mixed types', 'print(1 == "1", nil == false, 0 == -0, 0/0 == 0/0)', L('false\tfalse\ttrue\tfalse'));

// ------------------------------------------------------------------ errors
T('error with level 0', 'print(pcall(error, "msg", 0))', L('false\tmsg'));
T('error without value', 'print(pcall(error)) print(select("#", pcall(error)))', L('false\tnil', '2'));
T('error table identity', 'local e = {} local ok, v = pcall(function() error(e) end) print(ok, v == e)', L('false\ttrue'));
T('error number value', 'print(pcall(error, 42))', L('false\t42'));
T('error position level 1', 'local ok, m = pcall(function()\n error("boom")\nend)\nprint(m)', L('t.luau:2: boom'));
T('error position level 2', 'local function lib() error("bad arg", 2) end\nlocal ok, m = pcall(function()\n lib()\nend)\nprint(m)', L('t.luau:3: bad arg'));
T('xpcall handler', 'print(xpcall(function() error("E", 0) end, function(m) return "handled " .. m end))', L('false\thandled E'));
T('nested pcall', 'local e = {} local a, b, c = pcall(pcall, error, e) print(a, b, c == e)', L('true\tfalse\ttrue'));
const ERRS = [
  ['arith nil', 'local a\nlocal b = a + 1', 't.luau:2: attempt to perform arithmetic (add) on nil and number'],
  ['arith tables', 'local x = {} + {}', 't.luau:1: attempt to perform arithmetic (add) on table'],
  ['unm', 'local x = -{}', 't.luau:1: attempt to perform arithmetic (unm) on table'],
  ['concat', 'local x = {} .. "x"', 't.luau:1: attempt to concatenate table with string'],
  ['compare', 'local x = nil < 1', 't.luau:1: attempt to compare nil < number'],
  ['compare swapped', 'local x = 1 > nil', 't.luau:1: attempt to compare nil < number'],
  ['compare two tables', 'local x = {} < {}', 't.luau:1: attempt to compare two table values'],
  ['compare <=', 'local x = 1 <= "2"', 't.luau:1: attempt to compare number <= string'],
  ['call nil', 'local f\nf()', 't.luau:2: attempt to call a nil value'],
  ['call number', 'local f = 1\nf()', 't.luau:2: attempt to call a number value'],
  ['length nil', 'local x = #nil', 't.luau:1: attempt to get length of a nil value'],
  ['index nil with number', 'local t\nlocal x = t[1]', 't.luau:2: attempt to index nil with number'],
  ['index nil with name', 'local t\nlocal x = t.foo.bar', "t.luau:2: attempt to index nil with 'foo'"],
  ['newindex nil', 'local t\nt.x = 1', "t.luau:2: attempt to index nil with 'x'"],
  ['readonly table', 'local t = table.freeze({1})\nt[1] = 2', 't.luau:2: attempt to modify a readonly table'],
  ['uncaught error()', '\n\nerror("top")', 't.luau:3: top'],
];
for (const [n, src, msg] of ERRS) { TE('message: ' + n, src, msg); T('pcall message: ' + n, `print(select(2, pcall(function() ${src.replace(/\n/g, ' ')} end)))`, L(msg.replace(/t\.luau:\d+/, 't.luau:1'))); }
T('stack overflow caught', 'local function r() return 1 + r() end local ok, m = pcall(r) print(ok, string.find(m, "stack overflow") ~= nil)', L('false\ttrue'));

// ------------------------------------------------------------------ coroutines (--co)
T('resume/yield values both ways', 'local co = coroutine.create(function(a, b) local c = coroutine.yield(a + b) local d, e = coroutine.yield(c * 2) return d + e end) print(coroutine.resume(co, 1, 2)) print(coroutine.resume(co, 10)) print(coroutine.resume(co, 3, 4)) print(coroutine.resume(co)) print(coroutine.status(co))', L('true\t3', 'true\t20', 'true\t7', 'false\tcannot resume dead coroutine', 'dead'), 'co');
T('status running/suspended', 'local co co = coroutine.create(function() print(coroutine.status(co)) coroutine.yield() end) print(coroutine.status(co)) coroutine.resume(co) print(coroutine.status(co))', L('suspended', 'running', 'suspended'), 'co');
T('status normal', 'local outer local inner = coroutine.create(function() print(coroutine.status(outer)) end) outer = coroutine.create(function() coroutine.resume(inner) end) coroutine.resume(outer)', L('normal'), 'co');
T('running / isyieldable', 'print(coroutine.isyieldable(), type(coroutine.running())) coroutine.wrap(function() print(coroutine.isyieldable(), coroutine.running() ~= nil) end)()', L('false\tthread', 'true\ttrue'), 'co');
T('yield across pcall', 'local co = coroutine.wrap(function() local ok, v = pcall(function() local x = coroutine.yield("in pcall") error("after " .. x, 0) end) return ok, v end) print(co()) print(co("resume"))', L('in pcall', 'false\tafter resume'), 'co');
T('yield across __add', 'local mt = {__add = function(a, b) return coroutine.yield("add") end} local w = coroutine.wrap(function() return setmetatable({}, mt) + 1 end) print(w()) print(w(99))', L('add', '99'), 'co');
T('yield across __index', 'local mt = {__index = function(t, k) return coroutine.yield(k) end} local w = coroutine.wrap(function() local o = setmetatable({}, mt) return "got " .. o.foo end) print(w(), w("bar"))', L('foo\tgot bar'), 'co');
T('yield across __newindex', 'local o = setmetatable({}, {__newindex = function(t, k, v) coroutine.yield("ni") rawset(t, k, v) end}) local w = coroutine.wrap(function() o.x = 5 return o.x end) print(w(), w())', L('ni\t5'), 'co');
T('yield across __call', 'local c = setmetatable({}, {__call = function() return coroutine.yield("call") end}) local w = coroutine.wrap(function() return c() end) print(w(), w(5))', L('call\t5'), 'co');
T('yield across __lt', 'local M = {__lt = function() coroutine.yield("lt") return true end} local a, b = setmetatable({}, M), setmetatable({}, M) local w = coroutine.wrap(function() return a < b end) print(w(), w())', L('lt\ttrue'), 'co');
T('yield across __tostring in interp', 'local o = setmetatable({}, {__tostring = function() coroutine.yield("ts") return "S" end}) local w = coroutine.wrap(function() return `<{o}>` end) print(w(), w())', L('ts\t<S>'), 'co');
T('yield across __concat / __eq / __len', 'local M = {} M.__concat = function() return coroutine.yield("cc") end M.__eq = function() return coroutine.yield("eq") end M.__len = function() return coroutine.yield("len") end local a, b = setmetatable({}, M), setmetatable({}, M) local w = coroutine.wrap(function() return a .. "x", a == b, #a end) print(w(), w("C"), w(true)) print(w(7))', L('cc\teq\tlen', 'C\ttrue\t7'), 'co');
T('yield across function iterator', 'local w = coroutine.wrap(function() for v in function(_, c) c = (c or 0) + 1 if c <= 2 then coroutine.yield("it" .. c) return c end end do end return "fin" end) print(w(), w(), w())', L('it1\tit2\tfin'), 'co');
T('yield inside pairs body', 'local w = coroutine.wrap(function() for k, v in pairs({a = 1, b = 2}) do coroutine.yield(k) end return "done" end) print(w(), w(), w())', L('a\tb\tdone'), 'co');
T('yield across table.sort callback', 'local w = coroutine.wrap(function() local t = {3, 1, 2} table.sort(t, function(a, b) coroutine.yield("cmp") return a < b end) return table.concat(t, ",") end) local r repeat r = w() until r ~= "cmp" print(r)', L('1,2,3'), 'co');
T('yield across gsub callback', 'local w = coroutine.wrap(function() return (string.gsub("ab", ".", function(c) coroutine.yield(c) return c:upper() end)) end) print(w(), w(), w())', L('a\tb\tAB'), 'co');
T('wrap propagates errors', 'local w = coroutine.wrap(function() error("oops", 0) end) print(pcall(w))', L('false\toops'), 'co');
T('resume returns errors', 'local co = coroutine.create(function() error({}) end) local ok, e = coroutine.resume(co) print(ok, type(e), coroutine.status(co))', L('false\ttable\tdead'), 'co');
T('yield outside coroutine', 'local ok, m = pcall(coroutine.yield, 1) print(ok, string.find(m, "attempt to yield from outside a coroutine", 1, true) ~= nil)', L('false\ttrue'), 'co');
T('close suspended', 'local co = coroutine.create(function() coroutine.yield() end) coroutine.resume(co) print(coroutine.close(co), coroutine.status(co))', L('true\tdead'), 'co');
T('resume running coroutine', 'local co co = coroutine.create(function() return coroutine.resume(co) end) print(coroutine.resume(co))', L('true\tfalse\tcannot resume non-suspended coroutine'), 'co');
T('generator via wrap', 'local function range(n) return coroutine.wrap(function() for i = 1, n do coroutine.yield(i) end end) end local s = 0 for i in range(4) do s += i end print(s)', L('10'), 'co');
T('nested coroutines yield to right level', 'local inner = coroutine.wrap(function() coroutine.yield("i1") return "i2" end) local outer = coroutine.wrap(function() local a = inner() coroutine.yield("o:" .. a) local b = inner() return "o:" .. b end) print(outer(), outer())', L('o:i1\to:i2'), 'co');
T('resume dead wrap errors', 'local w = coroutine.wrap(function() end) w() local ok, m = pcall(w) print(ok, string.find(m, "cannot resume dead coroutine", 1, true) ~= nil)', L('false\ttrue'), 'co');
// integrator: in sync mode threads exist as values; only running one (resume / yield / wrapped call) needs --co
T('coroutines need --co', 'local th = coroutine.create(print) print(type(th), coroutine.status(th)) local ok, m = pcall(coroutine.resume, th) print(ok, string.find(m, "coroutines need --co", 1, true) ~= nil) local w = coroutine.wrap(print) print(pcall(w)) print(pcall(coroutine.yield))', L('thread\tsuspended', 'false\ttrue', 'false\tcoroutines need --co', 'false\tcoroutines need --co'), 'sync'); // verifier: called directly by pcall -> caller is C, no position (luaL_where(L, 1))

// ------------------------------------------------------------------ API-level tests
A('LuaTable invariants', () => {
  const t = new LuaTable();
  t.set(3, 'c'); t.set(2, 'b');
  if (t.length() !== 0 || t.arr.length !== 0) throw new Error('holes in hash expected');
  t.set(1, 'a');
  if (t.length() !== 3 || t.hash.size !== 0) throw new Error(`migration failed: ${t.arr} ${t.hash && t.hash.size}`);
  t.set(3, undefined);
  if (t.length() !== 2) throw new Error('trim failed');
  t.set('k', 1); t.set('k', undefined);
  if (t.hash.has('k')) throw new Error('delete failed');
  const seen = []; let k; let r;
  t.set('x', 1); t.set('y', 2);
  while ((r = t.next(k)) !== undefined) { seen.push(r[0]); k = r[0]; }
  if (seen.join() !== '1,2,x,y') throw new Error('next order ' + seen.join());
});
A('rt.call / rt.callg / rt.gen in both modes', () => {
  for (const co of [false, true]) {
    const rt = createRuntime({ co, root: ROOT, stdout: () => {} });
    const f = rt.loadChunk('return function(a, b) return a + b, "x" end', 'api.luau');
    const add = rt.call(f, [])[0];
    const r = rt.call(add, [2, 3]);
    if (r[0] !== 5 || r[1] !== 'x') throw new Error('rt.call ' + r);
    const g = rt.gen(function* (fn, x) { const res = yield* rt.callg(fn, [x, 1]); return [res[0] * 10]; });
    if (rt.call(g, [add, 4])[0] !== 50) throw new Error('rt.gen/callg');
    if (rt.index(rt.G, 'math') === undefined) throw new Error('rt.index');
    if (rt.tostring(1.5) !== '1.5' || rt.type(new LuaTable()) !== 'table') throw new Error('tostring/type');
    if (!Array.isArray(rt.missing)) throw new Error('rt.missing');
  }
});
A('LuaError traceback names Lua frames', () => {
  const rt = createRuntime({ co: false, root: ROOT, stdout: () => {} });
  try {
    rt.runString('local function inner(t)\n  return t.x.y\nend\nlocal function outer() return inner({}) end\nouter()\n', 'tb.luau');
    throw new Error('expected an error');
  } catch (e) {
    if (!(e instanceof LuaError)) throw e;
    if (e.value !== "tb.luau:2: attempt to index nil with 'y'") throw new Error('message ' + e.value);
    if (e.luaTraceback !== 'tb.luau:2 function inner\ntb.luau:4 function outer\ntb.luau:5\n') throw new Error('traceback ' + JSON.stringify(e.luaTraceback));
  }
});
A('--shuffle: array first, deterministic, seed-dependent', () => {
  const src = 'local t = {1, 2, 3} for _, k in ipairs({"a","b","c","d","e","f","g","h"}) do t[k] = true end local o = {} for k in pairs(t) do o[#o + 1] = tostring(k) end print(table.concat(o, ","))';
  const runWith = (shuffle) => { let out = ''; const rt = createRuntime({ co: false, shuffle, root: ROOT, stdout: (s) => { out += s; } }); rt.runString(src, 's.luau'); return out.trim(); };
  const plain = runWith(undefined);
  if (plain !== '1,2,3,a,b,c,d,e,f,g,h') throw new Error('insertion order ' + plain);
  const orders = new Set();
  for (let seed = 1; seed <= 4; seed++) {
    const a = runWith(seed), b = runWith(seed);
    if (a !== b) throw new Error('not deterministic');
    if (!a.startsWith('1,2,3,')) throw new Error('array part not first: ' + a);
    orders.add(a);
  }
  if (orders.size < 2 || [...orders].every((o) => o === plain)) throw new Error('shuffle had no effect');
  // next() follows the same visiting rule
  let out = ''; const rt = createRuntime({ co: false, shuffle: 3, root: ROOT, stdout: (s) => { out += s; } });
  rt.runString(src.replace('for k in pairs(t)', 'for k in next, t'), 's.luau');
  if (out.trim() !== runWith(3)) throw new Error('next/pairs disagree');
});
A('require: relative paths, caching, init.luau, cycles (both modes)', () => {
  for (const co of [false, true]) {
    let out = '';
    const rt = createRuntime({ co, root: ROOT, args: ['a', 'b'], stdout: (s) => { out += s; } });
    rt.runFile(path.join(HERE, 'compiler-fixtures', 'main.luau'));
    if (out !== 'same module:\ttrue\nhello cow!\t12\nargs:\t2\ta\ndone\n') throw new Error('main.luau output ' + JSON.stringify(out));
    try { rt.runFile(path.join(HERE, 'compiler-fixtures', 'cycle_a.luau')); throw new Error('no cycle error'); } catch (e) {
      if (!(e instanceof LuaError) || !/cyclic require detected: .*cycle_a\.luau -> .*cycle_b\.luau -> .*cycle_a\.luau/.test(e.value)) throw e;
    }
  }
});
A('loadChunk with custom environment', () => {
  const rt = createRuntime({ co: false, root: ROOT, stdout: () => {} });
  const env = new LuaTable(); env.set('answer', 42);
  const f = rt.loadChunk('newglobal = answer + 1 return answer, type(print)', 'env.luau', env);
  const r = rt.call(f, []);
  if (r[0] !== 42 || r[1] !== 'function' || env.get('newglobal') !== 43 || rt.G.get('newglobal') !== undefined) throw new Error('env ' + r);
  const f2 = rt.loadChunk('return print', 'env2.luau', new LuaTable(), { injectGlobals: false });
  if (rt.call(f2, [])[0] !== undefined) throw new Error('injectGlobals false');
});
A('sync-mode speed target (10M iterations < 2 s)', () => {
  const rt = createRuntime({ co: false, root: ROOT, stdout: () => {} });
  const t0 = process.hrtime.bigint();
  rt.runString('local t = {x = 0, y = 1} for i = 1, 10000000 do t.x = t.x + i % 7 * t.y end', 'perf.luau');
  const ms = Number(process.hrtime.bigint() - t0) / 1e6;
  console.log(`perf: 10M iterations in ${ms.toFixed(0)} ms (sync)`);
  if (ms > 2000) throw new Error(`too slow: ${ms} ms`);
});

// ------------------------------------------------------------------ runner
let passed = 0, failed = 0;
const fail = (name, mode, msg) => { failed++; console.log(`FAIL ${name} [${mode}]: ${msg}`); };
for (const c of cases) {
  if (filter && !c.name.includes(filter)) continue;
  if (c.modes === 'none') continue;
  if (c.modes === 'api') {
    try { c.fn(); passed++; } catch (e) { fail(c.name, 'api', e && e.stack ? e.stack.split('\n').slice(0, 3).join(' | ') : String(e)); }
    continue;
  }
  for (const co of [false, true]) {
    if (c.modes === 'co' && !co) continue;
    if (c.modes === 'sync' && co) continue;
    const mode = co ? 'co' : 'sync';
    let out = '';
    try {
      const rt = createRuntime({ co, root: ROOT, stdout: (s) => { out += s; }, stderr: () => {} });
      let err = null;
      try { rt.runString(c.src, 't.luau'); } catch (e) { err = e; }
      if (c.substr !== undefined) {
        if (!err) fail(c.name, mode, 'expected an error, got output ' + JSON.stringify(out));
        else if (!(err instanceof LuaError)) fail(c.name, mode, 'non-Lua error: ' + (err.stack || err));
        else if (!String(err.value).includes(c.substr)) fail(c.name, mode, `error ${JSON.stringify(err.value)} lacks ${JSON.stringify(c.substr)}`);
        else passed++;
      } else if (err) fail(c.name, mode, 'error: ' + (err instanceof LuaError ? err.value : err.stack));
      else if (out !== c.expected) fail(c.name, mode, `expected ${JSON.stringify(c.expected)} got ${JSON.stringify(out)}`);
      else passed++;
    } catch (e) { fail(c.name, mode, 'harness: ' + (e.stack || e)); }
  }
}
console.log(`RESULT passed=${passed} failed=${failed}`);
process.exitCode = failed ? 1 : 0;
