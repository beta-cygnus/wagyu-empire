// node tools/luau-node/tests/parser.test.mjs   -> prints failures, then "RESULT passed=<n> failed=<n>"
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { parse, tokenize, LuauSyntaxError } from '../parser.mjs';
import { collectFiles, isFixture } from '../check-syntax.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..', '..');
let passed = 0;
let failed = 0;
function check(name, cond, detail) {
  if (cond) passed++;
  else { failed++; console.log(`FAIL ${name}${detail !== undefined ? ` :: ${detail}` : ''}`); }
}
function eq(name, actual, expected) {
  const a = JSON.stringify(actual);
  const b = JSON.stringify(expected);
  check(name, a === b, `got ${a} expected ${b}`);
}
function tryParse(src) {
  try { return { ast: parse(src, 'test') }; } catch (e) { return { err: e }; }
}
const P = (src) => parse(src, 'test');
const E = (src) => P('return ' + src).body[0].values[0];

// compact S-expression form of an expression
function sx(e) {
  if (e === null || e === undefined) return '_';
  switch (e.type) {
    case 'Nil': return 'nil';
    case 'True': return 'true';
    case 'False': return 'false';
    case 'Vararg': return '...';
    case 'Number': return String(e.value);
    case 'String': return JSON.stringify(e.value);
    case 'Name': return e.name;
    case 'InterpString': return `(istr ${e.parts.map((p) => (typeof p === 'string' ? JSON.stringify(p) : sx(p))).join(' ')})`;
    case 'Binary': return `(${e.op} ${sx(e.left)} ${sx(e.right)})`;
    case 'Unary': return `(${e.op} ${sx(e.operand)})`;
    case 'Paren': return `(paren ${sx(e.expr)})`;
    case 'TypeAssert': return `(:: ${sx(e.expr)})`;
    case 'Index': return `(idx ${sx(e.obj)} ${sx(e.key)})`;
    case 'Call': return `(call ${[e.callee, ...e.args].map(sx).join(' ')})`;
    case 'MethodCall': return `(mcall ${sx(e.obj)} ${e.method}${e.args.map((a) => ' ' + sx(a)).join('')})`;
    case 'Function': return `(fn [${e.params.join(',')}]${e.isVararg ? '...' : ''})`;
    case 'IfExpr': return `(if ${e.clauses.map((c) => `${sx(c.cond)} ${sx(c.value)}`).join(' ')} ${sx(e.orelse)})`;
    case 'Table': return `{${e.items.map((it) => (it.kind === 'pos' ? sx(it.value) : it.kind === 'named' ? `${it.key}=${sx(it.value)}` : `[${sx(it.key)}]=${sx(it.value)}`)).join(' ')}}`;
    default: return `?${e.type}`;
  }
}
const X = (src) => { try { return sx(E(src)); } catch (e) { return 'ERR ' + e.message; } };

// ============================================================ lexer
{
  const toks = tokenize('local x = 1 -- c\n  y', 't');
  eq('lex kinds', toks.map((t) => t.k), ['kw', 'name', 'op', 'num', 'name', 'eof']);
  eq('lex positions', toks.map((t) => [t.line, t.col]), [[1, 1], [1, 7], [1, 9], [1, 11], [2, 3], [2, 4]]);
  const ops = tokenize('... ..= //= :: -> == ~= <= >= += -= *= /= %= ^= // .. + - * / % ^ # = < > ( ) { } [ ] ; : , . ? | & @', 't');
  eq('lex operators', ops.filter((t) => t.k === 'op').map((t) => t.v).join(' '),
    '... ..= //= :: -> == ~= <= >= += -= *= /= %= ^= // .. + - * / % ^ # = < > ( ) { } [ ] ; : , . ? | & @');
  eq('lex contextual keywords are names', tokenize('continue type export', 't').slice(0, 3).map((t) => t.k), ['name', 'name', 'name']);
  eq('lex long comment', tokenize('--[==[ a\n]] b ]==] x', 't')[0], { k: 'name', v: 'x', line: 2, col: 11, endLine: 2, pos: 19, end: 20 });
  eq('lex shebang', tokenize('#!/usr/bin/lune\nx', 't')[0].v, 'x');
  eq('lex multiline string endLine', (() => { const t = tokenize('x = [[a\nb]] y', 't'); return [t[2].line, t[2].endLine, t[3].line]; })(), [1, 2, 2]);
  eq('lex interp tokens', tokenize('`a{b}c{d}e`', 't').map((t) => t.k).slice(0, 5), ['istr_begin', 'name', 'istr_mid', 'name', 'istr_end']);
  eq('lex interp nested braces', tokenize('`{ {1} }`', 't').map((t) => t.k + ':' + t.v).join(' '), 'istr_begin: op:{ num:1 op:} istr_end: eof:<eof>');
  eq('lex crlf lines', tokenize('a\r\nb\r\nc', 't').map((t) => t.line), [1, 2, 3, 3]);
}

// ============================================================ numbers
for (const [src, v] of [
  ['0', 0], ['42', 42], ['3.25', 3.25], ['.5', 0.5], ['5.', 5], ['1e3', 1000], ['1E-2', 0.01], ['2.5e+2', 250],
  ['0xff', 255], ['0XFF', 255], ['0x_ff', 255], ['0b1010', 10], ['0B11', 3], ['1_000_000', 1000000],
  ['0b1111_0000', 240], ['0xFFFF_FFFF', 4294967295], ['1e400', Infinity], ['0xFFFFFFFFFFFFFFFF', 18446744073709552000],
  ['1_0.2_5', 10.25],
]) eq(`number ${src}`, E(src).value, v);

// ============================================================ strings
for (const [src, v] of [
  ['"abc"', 'abc'], ["'a\"b'", 'a"b'], ['"a\\\'b"', "a'b"],
  ['"\\a\\b\\f\\n\\r\\t\\v\\\\"', '\x07\b\f\n\r\t\v\\'],
  ['"\\65\\066\\0067"', 'AB\x067'], ['"\\255"', '\xff'], ['"\\x41\\x7a"', 'Az'],
  ['"\\u{41}"', 'A'], ['"\\u{E9}"', '\xc3\xa9'], ['"\\u{20AC}"', '\xe2\x82\xac'], ['"\\u{1F404}"', '\xf0\x9f\x90\x84'],
  ['"a\\z   \n   b"', 'ab'], ['"a\\\nb"', 'a\nb'], ['"a\\\r\nb"', 'a\nb'],
  ['[[abc]]', 'abc'], ['[[\nabc]]', 'abc'], ['[[\r\nab\r\nc]]', 'ab\nc'], ['[==[a]]b]=]c]==]', 'a]]b]=]c'], ['[=[\n\n]=]', '\n'],
  ['"caf\xc3\xa9"', 'caf\xc3\xa9'], ['""', ''],
]) eq(`string ${JSON.stringify(src)}`, E(src).value, v);

// ============================================================ interpolated strings
eq('interp simple', X('`hello`'), '(istr "hello")');
eq('interp one', X('`a{b}c`'), '(istr "a" b "c")');
eq('interp two', X('`{x}{y}`'), '(istr "" x "" y "")');
eq('interp expr', X('`n={n + 1}!`'), '(istr "n=" (+ n 1) "!")');
eq('interp table inside', X('`{ {1,2} }`'), '(istr "" {1 2} "")');
eq('interp nested interp', X('`a{`b{c}`}d`'), '(istr "a" (istr "b" c "") "d")');
eq('interp escapes', X('`\\{x} \\` \\n`'), '(istr "{x} ` \\n")');
eq('interp call', X('`{f(x)}`'), '(istr "" (call f x) "")');
eq('interp method', X('`{s:upper()}`'), '(istr "" (mcall s upper) "")');
eq('interp cast', X('`{x :: string}`'), '(istr "" (:: x) "")');
eq('interp ifexpr', X('`{if a then "y" else "n"}`'), '(istr "" (if a "y" "n") "")');
eq('interp concat', X('`a` .. `b`'), '(.. (istr "a") (istr "b"))');

// ============================================================ simple expressions
eq('nil true false', [X('nil'), X('true'), X('false')], ['nil', 'true', 'false']);
eq('vararg', X('...'), '...');
eq('name', X('abc_1'), 'abc_1');
eq('paren', X('(a)'), '(paren a)');
eq('index dot', X('a.b'), '(idx a "b")');
eq('index dot flag', E('a.b').key.dot, true);
eq('index bracket', X('a[b]'), '(idx a b)');
check('index bracket no dot flag', E('a["b"]').key.dot === undefined);
eq('index chain', X('a.b[c].d'), '(idx (idx (idx a "b") c) "d")');
eq('call', X('f(1, 2)'), '(call f 1 2)');
eq('call no args', X('f()'), '(call f)');
eq('call string arg', X('f"x"'), '(call f "x")');
eq('call long string arg', X('f[[x]]'), '(call f "x")');
eq('call table arg', X('f{1}'), '(call f {1})');
eq('method call', X('o:m(1)'), '(mcall o m 1)');
eq('method string arg', X('o:m"s"'), '(mcall o m "s")');
eq('method table arg', X('o:m{}'), '(mcall o m {})');
eq('call chain', X('f(a)(b):c(d).e'), '(idx (mcall (call (call f a) b) c d) "e")');
eq('paren call', X('(f)(x)'), '(call (paren f) x)');
eq('string method via paren', X('("x"):rep(3)'), '(mcall (paren "x") rep 3)');
eq('function expr', X('function(a, b) end'), '(fn [a,b])');
eq('function expr vararg', X('function(a, ...) end'), '(fn [a]...)');
eq('function expr only vararg', X('function(...) end'), '(fn []...)');
eq('if expr', X('if a then 1 else 2'), '(if a 1 2)');
eq('if expr elseif', X('if a then 1 elseif b then 2 else 3'), '(if a 1 b 2 3)');
eq('if expr nested else', X('if a then 1 else if b then 2 else 3'), '(if a 1 (if b 2 3))');
eq('if expr in binary', X('1 + (if a then 2 else 3)'), '(+ 1 (paren (if a 2 3)))');
eq('if expr greedy else', X('if a then 1 else 2 + 3'), '(if a 1 (+ 2 3))');

// ============================================================ tables
eq('table empty', X('{}'), '{}');
eq('table positional', X('{1, 2, 3}'), '{1 2 3}');
eq('table named', X('{a = 1, b = 2}'), '{a=1 b=2}');
eq('table expr keys', X('{[1] = "x", ["k"] = 2}'), '{[1]="x" ["k"]=2}');
eq('table mixed + semicolons + trailing', X('{1; a = 2, [3] = 4;}'), '{1 a=2 [3]=4}');
eq('table nested', X('{{}, {x = {}}}'), '{{} {x={}}}');
eq('table name not followed by = is positional', X('{a, b == c}'), '{a (== b c)}');
eq('table item kinds', E('{1, a = 2, [3] = 4}').items.map((i) => i.kind), ['pos', 'named', 'expr']);
eq('table vararg', P('local function f(...) return {...} end').body[0].func.body[0].values[0].items[0].value.type, 'Vararg');

// ============================================================ precedence and associativity
for (const [src, want] of [
  ['1 + 2 * 3', '(+ 1 (* 2 3))'],
  ['1 * 2 + 3', '(+ (* 1 2) 3)'],
  ['1 - 2 - 3', '(- (- 1 2) 3)'],
  ['1 / 2 / 3', '(/ (/ 1 2) 3)'],
  ['7 // 2 * 3', '(* (// 7 2) 3)'],
  ['7 % 3 + 1', '(+ (% 7 3) 1)'],
  ['2 ^ 3 ^ 2', '(^ 2 (^ 3 2))'],
  ['a .. b .. c', '(.. a (.. b c))'],
  ['a .. b + c', '(.. a (+ b c))'],
  ['a + b .. c', '(.. (+ a b) c)'],
  ['-x ^ 2', '(- (^ x 2))'],
  ['-2 ^ -3', '(- (^ 2 (- 3)))'],
  ['2 ^ -x', '(^ 2 (- x))'],
  ['not a == b', '(== (not a) b)'],
  ['not not a', '(not (not a))'],
  ['- - a', '(- (- a))'],
  ['#t + 1', '(+ (# t) 1)'],
  ['#t.x', '(# (idx t "x"))'],
  ['-f(x)', '(- (call f x))'],
  ['a < b < c', '(< (< a b) c)'],
  ['a == b ~= c', '(~= (== a b) c)'],
  ['a <= b and c >= d', '(and (<= a b) (>= c d))'],
  ['a or b and c', '(or a (and b c))'],
  ['a and b or c', '(or (and a b) c)'],
  ['a or b or c', '(or (or a b) c)'],
  ['a and b and c', '(and (and a b) c)'],
  ['a .. b == c', '(== (.. a b) c)'],
  ['1 + 2 < 3 * 4', '(< (+ 1 2) (* 3 4))'],
  ['(1 + 2) * 3', '(* (paren (+ 1 2)) 3)'],
  ['a > b', '(> a b)'],
  ['a < b > c', '(> (< a b) c)'],
  ['f(a < b, c > d)', '(call f (< a b) (> c d))'],
  ['x :: number + 1', '(+ (:: x) 1)'],
  ['-x :: number', '(- (:: x))'],
  ['a .. b :: string', '(.. a (:: b))'],
  ['not x :: boolean', '(not (:: x))'],
  ['1 + -2', '(+ 1 (- 2))'],
  ['a.b.c ^ 2', '(^ (idx (idx a "b") "c") 2)'],
  ['2 ^ #t', '(^ 2 (# t))'],
]) eq(`prec ${src}`, X(src), want);

// ============================================================ statements
{
  const c = P('local a, b = 1, 2');
  eq('Chunk', [c.type, c.line, c.col], ['Chunk', 1, 1]);
  eq('Local', [c.body[0].type, c.body[0].names, c.body[0].values.map(sx)], ['Local', ['a', 'b'], ['1', '2']]);
  eq('Local no values', P('local x').body[0].values, []);
  eq('Assign', (() => { const s = P('a, b.c, d[1] = 1, 2').body[0]; return [s.type, s.targets.map(sx), s.values.map(sx)]; })(),
    ['Assign', ['a', '(idx b "c")', '(idx d 1)'], ['1', '2']]);
  for (const op of ['+', '-', '*', '/', '//', '%', '^', '..']) {
    const s = P(`x ${op}= 2`).body[0];
    eq(`CompoundAssign ${op}=`, [s.type, s.op, sx(s.target), sx(s.value)], ['CompoundAssign', op, 'x', '2']);
  }
  eq('CompoundAssign field', sx(P('t.n += 1').body[0].target), '(idx t "n")');
  const cs = P('print("hi")').body[0];
  eq('CallStmt', [cs.type, sx(cs.call)], ['CallStmt', '(call print "hi")']);
  eq('CallStmt method', sx(P('obj:Destroy()').body[0].call), '(mcall obj Destroy)');
  eq('Do', P('do local x = 1 end').body[0].body.length, 1);
  const w = P('while x < 10 do x += 1 end').body[0];
  eq('While', [w.type, sx(w.cond), w.body[0].type], ['While', '(< x 10)', 'CompoundAssign']);
  const r = P('repeat local y = f() until y').body[0];
  eq('Repeat', [r.type, r.body[0].type, sx(r.cond)], ['Repeat', 'Local', 'y']);
  const i1 = P('if a then x() elseif b then y() elseif c then z() else w() end').body[0];
  eq('If clauses', i1.clauses.map((c) => sx(c.cond)), ['a', 'b', 'c']);
  eq('If orelse', i1.orelse.length, 1);
  eq('If no else', P('if a then end').body[0].orelse, null);
  eq('If empty else', P('if a then else end').body[0].orelse, []);
  const nf = P('for i = 1, 10 do end').body[0];
  eq('NumericFor', [nf.type, nf.name, sx(nf.start), sx(nf.limit), nf.step], ['NumericFor', 'i', '1', '10', null]);
  eq('NumericFor step', sx(P('for i = 10, 1, -1 do end').body[0].step), '(- 1)');
  const gf = P('for k, v in pairs(t) do end').body[0];
  eq('GenericFor', [gf.type, gf.names, gf.exprs.map(sx)], ['GenericFor', ['k', 'v'], ['(call pairs t)']]);
  eq('GenericFor generalized', P('for _, v in t do end').body[0].exprs.map(sx), ['t']);
  eq('GenericFor three exprs', P('for k in next, t, nil do end').body[0].exprs.length, 3);
  const fs1 = P('function a.b:c(x) end').body[0];
  eq('FunctionStmt method', [fs1.type, sx(fs1.target), fs1.isMethod, fs1.func.params, fs1.func.name],
    ['FunctionStmt', '(idx (idx a "b") "c")', true, ['self', 'x'], 'c']);
  const fs2 = P('function foo(a, ...) return ... end').body[0];
  eq('FunctionStmt plain', [sx(fs2.target), fs2.isMethod, fs2.func.params, fs2.func.isVararg, fs2.func.name],
    ['foo', false, ['a'], true, 'foo']);
  eq('FunctionStmt dotted', sx(P('function M.util.f() end').body[0].target), '(idx (idx M "util") "f")');
  const lf = P('local function go(n) return n end').body[0];
  eq('LocalFunction', [lf.type, lf.name, lf.func.name, lf.func.params], ['LocalFunction', 'go', 'go', ['n']]);
  eq('Return empty', P('return').body[0].values, []);
  eq('Return semicolon', P('return;').body[0].values, []);
  eq('Return multi', P('return 1, 2, 3').body[0].values.length, 3);
  eq('Break', P('while true do break end').body[0].body[0].type, 'Break');
  eq('Continue', P('for i = 1, 3 do continue end').body[0].body[0].type, 'Continue');
  eq('continue as variable', P('local continue = 1; continue = 2').body[1].type, 'Assign');
  eq('continue as call', P('continue()').body[0].type, 'CallStmt');
  eq('type as variable', P('local type = 1').body[0].names, ['type']);
  eq('type() call statement', P('type(x)').body[0].type, 'CallStmt');
  eq('export as variable', P('export = 1').body[0].type, 'Assign');
  const ta = P('type Foo = number').body[0];
  eq('TypeAlias', [ta.type, ta.name, ta.exported], ['TypeAlias', 'Foo', false]);
  const eta = P('export type Bar<T> = { x: T }').body[0];
  eq('export TypeAlias', [eta.type, eta.name, eta.exported], ['TypeAlias', 'Bar', true]);
  const tf = P('type function Pick(t, k) return t end').body[0];
  eq('type function', [tf.type, tf.name, tf.typeFunction], ['TypeAlias', 'Pick', true]);
  eq('export type function', P('export type function F(t) return t end').body[0].exported, true);
  eq('semicolons', P('local a = 1; local b = 2; f();').body.length, 3);
  eq('statement positions', P('local a = 1\n  f()\n\tx = 2').body.map((s) => [s.line, s.col]), [[1, 1], [2, 3], [3, 2]]);
  eq('call statement position', [P('  a.b:c()').body[0].call.line, P('  a.b:c()').body[0].call.col], [1, 3]);
  eq('Binary position = left start', (() => { const b = E('(1) + 2'); return [b.line, b.col]; })(), [1, 8]);
  eq('Function endLine', P('local f = function()\n\nend').body[0].values[0].endLine, 3);
  eq('function name from local', P('local f = function() end').body[0].values[0].name, 'f');
  eq('function name from field assign', P('M.go = function() end').body[0].values[0].name, 'go');
  eq('function name from table field', E('{ run = function() end }').items[0].value.name, 'run');
  eq('anonymous function name null', E('function() end').name, null);
  eq('attributes on FunctionStmt', P('@native function f() end').body[0].func.attributes, ['native']);
  eq('attributes on LocalFunction', P('@native @checked local function f() end').body[0].func.attributes, ['native', 'checked']);
  eq('attribute list', P('@[native, deprecated] function f() end').body[0].func.attributes, ['native', 'deprecated']);
  eq('attribute on function expr', E('@native function() end').attributes, ['native']);
  eq('function attributes default', E('function() end').attributes, []);
  eq('nested function vararg scope ok', tryParse('local function f(...) return function() return 1 end, ... end').err, undefined);
  eq('chunk is vararg', P('local a, b = ...').body[0].values[0].type, 'Vararg');
  eq('empty chunk', P('').body, []);
  eq('comments only', P('-- hi\n--[[ x ]]').body, []);
  eq('ambiguous call avoided by semicolon', P('local a = f;\n(g)()').body.length, 2);
  eq('string call on next line is still a call', P('f\n"x"').body[0].type, 'CallStmt');
}

// ============================================================ type annotations (parsed and discarded)
const TYPE_OK = [
  'local x: number = 1',
  'local x: number?, y: string? = nil, nil',
  'local t: { [string]: number } = {}',
  'local t: {number} = {}',
  'local t: { x: number, y: number? } = { x = 1 }',
  'local t: { x: number; y: string; } = nil',
  'local t: {read x: number, write y: string, read [string]: any} = nil',
  'local t: { read: number, write: string } = nil',
  'local t: { ["key with space"]: number } = nil',
  'local u: number | string | nil = 1',
  'local u: | "a" | "b" = "a"',
  'local i: & A & B = nil',
  'local o: { x: number }? = nil',
  'local o: { x: number } | nil = nil',
  'local o: ({ x: number })? = nil',
  'local s: "on" | "off" = "on"',
  "local s: 'single' = 'single'",
  'local b: true | false = true',
  'local f: (number, string) -> boolean = nil',
  'local f: () -> () = nil',
  'local f: (number) -> (string, number) = nil',
  'local f: (x: number, y: number) -> number = nil',
  'local f: (...number) -> ...string = nil',
  'local f: <T>(T) -> T = nil',
  'local f: <T, U...>(T, U...) -> U... = nil',
  'local f: ((number) -> number)? = nil',
  'local f: (number) -> number? = nil',
  'local f: (number) -> number | string = nil',
  'local f: () -> (() -> ()) = nil',
  'local f: (a: (number) -> string, b: number) -> () = nil',
  'local p: (number) = 1',
  'local p: (number | string)? = 1',
  'local g: Map<string, number> = nil',
  'local g: Array<Array<number>> = nil',
  'local g: Array<Array<number>>= nil',
  'local g: Array<number>= {}',
  'local g: Fn<(number, string), ...boolean> = nil',
  'local g: Fn<(), U...> = nil',
  'local g: Fn<(number) -> ()> = nil',
  'local q: Types.State = nil',
  'local q: Types.Map<string, number> = nil',
  'local tt: typeof(x) = x',
  'local tt: typeof(setmetatable({}, mt)) = nil',
  'local tt: typeof(a.b:c(1 + 2)) = nil',
  'type A = number',
  'type A<T> = { value: T }',
  'type A<T = number> = { value: T }',
  'type A<T, U = string> = (T) -> U',
  'type A<T...> = (T...) -> ()',
  'type A<T... = ...number> = (T...) -> ()',
  'type A<T... = (string, number)> = (T...) -> ()',
  'export type Shape = { kind: "circle", r: number } | { kind: "square", side: number }',
  'type Callback = (player: Player, ...any) -> ()',
  'type Nested = { inner: { deeper: { number } } }',
  'type M = { __index: M, new: (x: number) -> M, get: (self: M) -> number }',
  'type F = typeof(function() end)',
  'type T = {\n  -- comment\n  a: number,\n}',
  'function f(a: number, b: string?): boolean return true end',
  'function f(...: number): ...string return end',
  'function f<T>(x: T): T return x end',
  'function f<T, U...>(x: T, ...: U...): (T, U...) return x, ... end',
  'function f(): () end',
  'function f(): (number, string) return 1, "" end',
  'function f(): (number) -> number return nil end',
  'function f(): ...number end',
  'function M.new(x: number): M return nil end',
  'function M:get(): number return 1 end',
  'local function f<T>(x: T, cb: (T) -> ()): () cb(x) end',
  'local f = function(x: number): number return x end',
  'for i: number = 1, 3 do end',
  'for k: string, v: number in pairs(t) do end',
  'local x = y :: number',
  'local x = (y :: any) :: number',
  'local x = y :: { x: number }',
  'local x = y :: (number) -> ()',
  'local x = y :: typeof(z)',
  'local x = y :: "lit"',
  'local x = y :: Types.State?',
  'f(x :: any, y :: number)',
  't[k :: string] = v',
  'return x :: number, y :: string',
  'local t = { a = x :: number, b = y :: string, [k :: string] = 1 }',
  'if x :: boolean then end',
  'local z = { x :: any }',
  'local s = `{x :: number}`',
  'local v = f<<number>>(1)',
  'local v = obj:m<<string, number>>("x")',
  'local v = f<<Array<number>>>(1)',
  'local v = f<<(number) -> ()>>(g)',
  'local a, b = x < y, y > z',
  'local c = a < b and b > c',
  'local d = f(a < b, b > (c))',
]
for (const src of TYPE_OK) {
  const r = tryParse(src);
  check(`types ok: ${src}`, !r.err, r.err && `${r.err.line}:${r.err.col} ${r.err.message}`);
}
// types must not leak into the runtime AST
eq('typed local values', P('local x: { [string]: number }? = { a = 1 }').body[0].values.map(sx), ['{a=1}']);
eq('typed params', P('function f(a: number, b: (x: number) -> (), ...: any) end').body[0].func.params, ['a', 'b']);
eq('typed vararg', P('function f(...: any) end').body[0].func.isVararg, true);
eq('cast node', X('(y :: any) :: number'), '(:: (paren (:: y)))');
eq('generic instantiation ignored', X('f<<number>>(1)'), '(call f 1)');
eq('generic method instantiation ignored', X('o:m<<T>>(1)'), '(mcall o m 1)');
eq('comparison not generic', X('a < b > (c)'), '(> (< a b) (paren c))');
eq('type alias is a statement', P('type A = number\nlocal x = 1').body.map((s) => s.type), ['TypeAlias', 'Local']);
eq('typed for name', P('for i: number = 1, 2 do end').body[0].name, 'i');

// ============================================================ syntax errors: [source, line, col, message fragment]
const ERRORS = [
  ['local = 1', 1, 7, 'Expected identifier'],
  ['x = ', 1, 5, 'Expected identifier when parsing expression, got <eof>'],
  ['if x then', 1, 10, "Expected 'end' (to close 'if' at column 1)"],
  ['if x\nthen\nprint(1)', 3, 9, "Expected 'end' (to close 'if' at line 1)"],
  ['function f()\n  return 1\n', 3, 1, "to close 'function' at line 1"],
  ['while true do', 1, 14, "to close 'while'"],
  ['for i = 1 do end', 1, 11, "Expected ','"],
  ['for i in do end', 1, 10, 'Expected identifier when parsing expression'],
  ['repeat x = 1', 1, 13, "Expected 'until'"],
  ['x', 1, 1, 'Incomplete statement'],
  ['f() = 1', 1, 1, 'Assigned expression must be a variable or a field'],
  ['(a) = 1', 1, 1, 'Assigned expression must be a variable or a field'],
  ['local t = {1, 2', 1, 16, "Expected '}'"],
  ['f(1, 2', 1, 7, "Expected ')'"],
  ['x = "abc', 1, 5, 'Unfinished string'],
  ['x = "ab\ncd"', 1, 5, 'Malformed string'],
  ['x = [[abc', 1, 5, 'Unfinished long string'],
  ['--[[ never closed', 1, 1, 'Unfinished long comment'],
  ['x = 1..2', 1, 5, 'Malformed number'],
  ['x = 0xZZ', 1, 5, 'Malformed number'],
  ['x = 0b102', 1, 5, 'Malformed number'],
  ['x = 3e', 1, 5, 'Malformed number'],
  ['x = "\\q"', 1, 5, 'malformed escape'],
  ['x = "\\x4"', 1, 5, 'malformed escape'],
  ['x = "\\256"', 1, 5, 'malformed escape'],
  ['x = "\\u{110000}"', 1, 5, 'malformed escape'],
  ['x = "\\u41"', 1, 5, 'malformed escape'],
  ['x = `abc', 1, 5, 'Unfinished interpolated string'],
  ['x = `a{b`', 1, 9, 'interpolated string'],
  ['x = `a{}`', 1, 8, "expected expression inside '{}'"],
  ['x = `{{a}}`', 1, 6, 'Double braces'],
  ['x = `a\nb`', 1, 5, 'Malformed interpolated string'],
  ['return 1\nx = 2', 2, 1, 'Expected <eof>'],
  ['while true do break x = 1 end', 1, 21, "Expected 'end'"],
  ['local function f() return ... end', 1, 27, "Cannot use '...' outside of a vararg function"],
  ['local a = f\n(g)()', 2, 1, 'Ambiguous syntax'],
  ['x = if a then 1', 1, 16, "Expected 'else'"],
  ['x = 1 +', 1, 8, 'Expected identifier when parsing expression'],
  ['local x: = 1', 1, 10, 'Expected type'],
  ['local x: (number, string) = 1', 1, 27, "Expected '->'"],
  ['local x: {number, string} = 1', 1, 17, "Expected '}' after array type"],
  ['type = 1 +', 1, 11, 'Expected identifier when parsing expression'],
  ['type A<T = number', 1, 18, "Expected '>'"],
  ['function f<T = number>() end', 1, 14, 'Default type parameters'],
  ['@foo function f() end', 1, 1, "Invalid attribute '@foo'"],
  ['@native local x = 1', 1, 9, "Expected 'function'"],
  ['x = 1 ~ 2', 1, 7, "Unexpected character '~'"],
  ['x = a ! b', 1, 7, "Unexpected character '!'"],
  ['goto label', 1, 1, 'Incomplete statement'],
  ['a, b += 1', 1, 6, "Expected '='"],
  ['x += 1, 2', 1, 7, "got ','"],
  ['local t = {[1] 2}', 1, 16, "Expected '='"],
  ['o:m', 1, 4, 'Expected function call arguments'],
  ['a.1 = 2', 1, 1, 'Incomplete statement'],
  ['print`x`', 1, 1, 'Incomplete statement'],
  ['if a then else elseif b then end', 1, 16, "Expected 'end'"],
  ['local x = y :: ', 1, 16, 'Expected type'],
  ['f(', 1, 3, 'Expected identifier when parsing expression'],
  ['x = [=[abc]]', 1, 5, 'Unfinished long string'],
  ['x = [==abc', 1, 5, 'Malformed long string delimiter'],
]
for (const [src, line, col, frag] of ERRORS) {
  const r = tryParse(src);
  const e = r.err;
  const ok = e instanceof LuauSyntaxError && e.line === line && e.col === col && e.message.includes(frag) && e.chunkName === 'test';
  check(`error ${JSON.stringify(src)}`, ok, e ? `${e.line}:${e.col} ${e.message}` : 'parsed without error');
}

// ============================================================ a realistic module
{
  const src = `--!strict
local Types = require(script.Parent.Types)
export type State = Types.State
local M = {}
M.__index = M

function M.new(seed: number?): typeof(setmetatable({} :: { n: number }, M))
\tlocal self = setmetatable({ n = seed or 0 }, M)
\treturn self
end

function M:step(dt: number): ()
\tself.n += dt * 2 ^ 2
\tfor i, v in ipairs(self.list or {}) do
\t\tif v == nil then continue end
\t\tlocal msg = \`item {i}: {v.name :: string}\`
\tend
end

return M
`;
  const r = tryParse(src);
  check('realistic module parses', !r.err, r.err && `${r.err.line}:${r.err.col} ${r.err.message}`);
  if (r.ast) {
    eq('realistic module statements', r.ast.body.map((s) => s.type),
      ['Local', 'TypeAlias', 'Local', 'Assign', 'FunctionStmt', 'FunctionStmt', 'Return']);
    eq('realistic method self', r.ast.body[5].func.params, ['self', 'dt']);
  }
}

// ============================================================ round-up: every .luau under src, tests, tools
{
  const files = [];
  for (const d of ['src', 'tests', 'tools']) collectFiles(path.join(ROOT, d), files);
  let n = 0;
  for (const f of files) {
    const src = fs.readFileSync(f, 'latin1');
    const r = tryParse(src);
    n++;
    if (r.err && isFixture(f)) {
      // tools/*/fixtures hold deliberately invalid inputs for other tools' tests
      console.log(`NOTE fixture ${path.relative(ROOT, f)} does not parse (not counted): ${r.err.line}:${r.err.col} ${r.err.message}`);
      continue;
    }
    check(`repo file ${path.relative(ROOT, f)}`, !r.err, r.err && `${r.err.line}:${r.err.col} ${r.err.message}`);
  }
  console.log(`repo files parsed: ${n}`);
}

console.log(`RESULT passed=${passed} failed=${failed}`);
if (failed > 0) process.exitCode = 1;
