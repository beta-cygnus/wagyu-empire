// tests/stdlib.test.mjs (L) — standard library + Lune built-in module tests.
// usage: node tools/luau-node/tests/stdlib.test.mjs [fake|real|both]   (default: both when runtime.mjs exists)
// Prints failures, then "RESULT passed=<n> failed=<n>" per runtime and a final total line.
import * as nfs from 'node:fs';
import * as npath from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { luaMod, luaIdiv } from '../stdlib/base.mjs';

const here = npath.dirname(fileURLToPath(import.meta.url));
const toolRoot = npath.resolve(here, '..');
const projectRoot = npath.resolve(toolRoot, '../..');
const realPath = npath.join(toolRoot, 'runtime.mjs');
const which = process.argv[2] || (nfs.existsSync(realPath) ? 'both' : 'fake');

let totalPass = 0, totalFail = 0;

async function suite(kind, co) {
  const mod = kind === 'fake' ? await import('./fake-rt.mjs') : await import(pathToFileURL(realPath).href);
  let out = '', errOut = '';
  const rt = mod.createRuntime({ co, root: projectRoot, args: ['a', 'é', '--x'], stdout: (s) => { out += s; }, stderr: (s) => { errOut += s; } });
  const label = `${kind}${co ? ' --co' : ''}`;
  let pass = 0, fail = 0;
  const G = rt.G;
  const LuaTable = rt.LuaTable || G.constructor;

  const report = (ok, name, detail) => {
    if (ok) pass++;
    else { fail++; console.log(`FAIL [${label}] ${name}${detail ? ': ' + detail : ''}`); }
  };
  const show = (v) => {
    if (v instanceof LuaTable) return 'table';
    if (typeof v === 'string') return JSON.stringify(v);
    if (typeof v === 'number' && Object.is(v, -0)) return '-0';
    return String(v);
  };
  const same = (a, b) => (typeof a === 'number' && typeof b === 'number' && a !== a && b !== b) || Object.is(a, b) || (a === b);
  const eq = (actual, expected, name) => report(same(actual, expected), name, `got ${show(actual)} expected ${show(expected)}`);
  const eqa = (actual, expected, name) => {
    const ok = Array.isArray(actual) && actual.length === expected.length && actual.every((v, i) => same(v, expected[i]));
    report(ok, name, `got [${Array.isArray(actual) ? actual.map(show).join(', ') : show(actual)}] expected [${expected.map(show).join(', ')}]`);
  };
  const ok = (cond, name, detail) => report(!!cond, name, detail);
  const errOf = (fn) => {
    try { fn(); } catch (e) {
      const v = e && 'value' in e ? e.value : e && e.message;
      return v === undefined ? 'nil' : v;
    }
    return null;
  };
  const throws = (fn, sub, name) => {
    const m = errOf(fn);
    report(m !== null && (sub === undefined || (typeof m === 'string' && m.includes(sub))), name, m === null ? 'did not throw' : `message ${show(m)} lacks ${show(sub)}`);
  };

  const lib = (path) => path.split('.').reduce((t, k) => t.get(k), G);
  const call = (path, ...args) => rt.call(typeof path === 'string' ? lib(path) : path, args);
  const c1 = (path, ...args) => call(path, ...args)[0];
  const T = (arr = [], obj = {}) => {
    const t = new LuaTable();
    arr.forEach((v, i) => t.set(i + 1, v));
    for (const k of Object.keys(obj)) t.set(k, obj[k]);
    return t;
  };
  const arrOf = (t) => { const r = []; for (let i = 1; i <= t.length(); i++) r.push(t.get(i)); return r; };
  const fn = (f) => (...a) => { const r = f(...a); return r === undefined ? [] : [r]; };
  const fmt = (...a) => c1('string.format', ...a);

  // ======================================================================== base
  eq(c1('type', undefined), 'nil', 'type nil');
  eq(c1('type', 1), 'number', 'type number');
  eq(c1('type', 'x'), 'string', 'type string');
  eq(c1('type', T()), 'table', 'type table');
  eq(c1('type', lib('print')), 'function', 'type function');
  eq(c1('type', true), 'boolean', 'type boolean');
  throws(() => call('type'), 'missing argument #1', 'type() errors');
  eq(c1('typeof', T()), 'table', 'typeof table');
  { const t = T(); const mt = T([], { __type: 'Vector3' }); call('setmetatable', t, mt); eq(c1('typeof', t), 'Vector3', 'typeof honours __type'); }

  // tostring of numbers
  const numCases = [
    [1, '1'], [-1, '-1'], [0, '0'], [-0, '-0'], [1.5, '1.5'], [0.1, '0.1'], [1 / 3, '0.3333333333333333'], [100, '100'], [3.0, '3'],
    [-2.5, '-2.5'], [12345.678, '12345.678'], [1e14, '100000000000000'], [123456789012345, '123456789012345'], [999999999999999, '999999999999999'],
    [1e15, '1e+15'], [2 ** 53, '9.007199254740992e+15'], [2 ** 63, '9.223372036854776e+18'], [1e100, '1e+100'], [1e308 * 10, 'inf'],
    [-Infinity, '-inf'], [NaN, 'nan'], [1e-5, '1e-05'], [0.0001, '0.0001'], [1.5e-7, '1.5e-07'], [5e-324, '5e-324'], [-1e15, '-1e+15'],
    [1e15 + 2, '1.000000000000002e+15'], [0.1 + 0.2, '0.30000000000000004'], [123.456e10, '1234560000000'], [1.7976931348623157e308, '1.7976931348623157e+308'],
  ];
  for (const [n, s] of numCases) eq(c1('tostring', n), s, `tostring(${s})`);
  eq(c1('tostring', undefined), 'nil', 'tostring nil');
  eq(c1('tostring', false), 'false', 'tostring false');
  ok(/^table: /.test(c1('tostring', T())), 'tostring table');
  {
    const t = T(); call('setmetatable', t, T([], { __tostring: fn(() => 'custom!') }));
    eq(c1('tostring', t), 'custom!', 'tostring __tostring');
    const u = T(); call('setmetatable', u, T([], { __name: 'MyType' }));
    ok(/^MyType: /.test(c1('tostring', u)), '__name used by tostring', c1('tostring', u));
  }

  // tonumber
  const tn = [
    ['10', 10], ['  10  ', 10], ['0x10', 16], ['0X1F', 31], ['1e2', 100], ['1E-2', 0.01], ['.5', 0.5], ['5.', 5], ['-7', -7], ['+7', 7],
    ['', undefined], [' ', undefined], ['abc', undefined], ['10a', undefined], ['1e', undefined], ['0x', undefined], ['- 1', undefined],
    ['1 0', undefined], ['0b101', 5], ['\t12\n', 12], ['1_000', undefined], ['0x1p4', undefined], ['inf', Infinity], ['-0x10', -16],
    ['1e400', Infinity], ['.', undefined], ['0xg', undefined], ['--1', undefined],
  ];
  for (const [s, v] of tn) eq(c1('tonumber', s), v, `tonumber(${JSON.stringify(s)})`);
  ok(Number.isNaN(c1('tonumber', 'nan')), 'tonumber nan');
  eq(c1('tonumber', 5), 5, 'tonumber number');
  eq(c1('tonumber', undefined), undefined, 'tonumber nil');
  eq(c1('tonumber', T()), undefined, 'tonumber table');
  throws(() => call('tonumber'), 'missing argument #1', 'tonumber() errors');
  const tb = [['ff', 16, 255], ['FF', 16, 255], ['zz', 36, 1295], ['777', 8, 511], ['102', 2, undefined], ['11', 2, 3], [' 11 ', 2, 3],
    ['8', 8, undefined], ['0x10', 16, 16], ['10', 10, 10], ['-10', 10, -10], ['-ff', 16, -255], ['+11', 2, 3], ['1.5', 10, 1.5], ['', 16, undefined], ['Z', 36, 35]];
  for (const [s, b, v] of tb) eq(c1('tonumber', s, b), v, `tonumber(${JSON.stringify(s)}, ${b})`);
  throws(() => call('tonumber', '10', 99), 'base out of range', 'tonumber base range');
  throws(() => call('tonumber', '10', 1), 'base out of range', 'tonumber base 1');

  // select
  eqa(call('select', '#'), [0], 'select # empty');
  eqa(call('select', '#', 1, undefined, 3), [3], 'select # with nil');
  eqa(call('select', 2, 'a', 'b', 'c'), ['b', 'c'], 'select 2');
  eqa(call('select', -1, 'a', 'b', 'c'), ['c'], 'select -1');
  eqa(call('select', -2, 'a', 'b', 'c'), ['b', 'c'], 'select -2');
  eqa(call('select', 5, 'a'), [], 'select beyond');
  eqa(call('select', '2', 'a', 'b'), ['b'], 'select string index');
  throws(() => call('select', 0, 'a'), 'index out of range', 'select 0');
  throws(() => call('select', -4, 'a', 'b', 'c'), 'index out of range', 'select -4');

  // raw*, metatables
  {
    const t = T([1, 2, 3]);
    const mt = T([], { __index: fn(() => 'dflt'), __newindex: fn(() => undefined) });
    eq(c1('setmetatable', t, mt), t, 'setmetatable returns t');
    eq(c1('rawget', t, 'zz'), undefined, 'rawget ignores __index');
    eq(rt.index(t, 'zz'), 'dflt', 'index honours __index');
    call('rawset', t, 'k', 5);
    eq(t.get('k'), 5, 'rawset bypasses __newindex');
    eq(c1('rawlen', t), 3, 'rawlen table');
    eq(c1('rawlen', 'abcd'), 4, 'rawlen string');
    eq(c1('rawequal', t, t), true, 'rawequal same');
    eq(c1('rawequal', t, T()), false, 'rawequal different');
    eq(c1('rawequal', NaN, NaN), false, 'rawequal nan');
    eq(c1('getmetatable', t), mt, 'getmetatable');
    eq(c1('getmetatable', 1), undefined, 'getmetatable number');
    const sm = c1('getmetatable', 'abc');
    ok(sm && sm.get('__index') === lib('string'), 'string metatable __index is string lib');
    eq(rt.index('abc', 'upper'), lib('string.upper'), 'string method lookup');
    const p = T(); call('setmetatable', p, T([], { __metatable: 'locked' }));
    eq(c1('getmetatable', p), 'locked', '__metatable hides metatable');
    throws(() => call('setmetatable', p, T()), 'cannot change a protected metatable', 'protected setmetatable');
    throws(() => call('setmetatable', 1, T()), "invalid argument #1 to 'setmetatable' (table expected, got number)", 'setmetatable non-table');
    throws(() => call('setmetatable', T(), 5), 'nil or table', 'setmetatable bad mt');
    throws(() => call('rawset', T(), undefined, 1), 'index is nil', 'rawset nil key');
    eq(c1('rawget', T([7]), undefined), undefined, 'rawget nil key');
  }
  // pcall / error / assert / xpcall
  {
    eqa(call('pcall', fn(() => 7)), [true, 7], 'pcall ok');
    eqa(call('pcall', (...a) => a, 1, 2), [true, 1, 2], 'pcall passes args');
    const r = call('pcall', lib('error'), 'boom', 0);
    eqa(r, [false, 'boom'], 'pcall error level 0');
    const r2 = call('pcall', lib('error'), 'boom');
    ok(r2[0] === false && typeof r2[1] === 'string' && r2[1].endsWith('boom'), 'pcall error message', show(r2[1]));
    const et = T();
    const r3 = call('pcall', lib('error'), et);
    eqa(r3, [false, et], 'error with table value');
    eqa(call('pcall', lib('error')), [false, undefined], 'error() nil value');
    ok(call('pcall', 5)[0] === false, 'pcall non-function false');
    eqa(call('assert', 1, 2, 3), [1, 2, 3], 'assert passes all');
    throws(() => call('assert', false), 'assertion failed!', 'assert default message');
    throws(() => call('assert', undefined, 'custom msg'), 'custom msg', 'assert message');
    eq(errOf(() => call('assert', false, et)), et, 'assert error value is table');
    const xr = call('xpcall', lib('error'), fn((m) => 'handled:' + m), 'x', 0);
    eqa(xr, [false, 'handled:x'], 'xpcall handler');
    eqa(call('xpcall', (a, b) => [a + b], fn(() => 0), 2, 3), [true, 5], 'xpcall args');
    const deep = () => deep();
    const so = call('pcall', deep);
    ok(so[0] === false && /stack overflow/.test(String(so[1])), 'pcall catches stack overflow', show(so[1]));
  }
  // iteration
  {
    const t = T([1, 2, undefined, 4]);
    const [it, st, init] = call('ipairs', T(['a', 'b']));
    eqa(call(it, st, init), [1, 'a'], 'ipairs first');
    eqa(call(it, st, 1), [2, 'b'], 'ipairs second');
    eqa(call(it, st, 2), [undefined], 'ipairs end');
    const t2 = T(['x', 'y', 'z'], { a: 1, b: 2 });
    const [nx, s2] = call('pairs', t2);
    let k = undefined, count = 0;
    for (;;) { const r = call(nx, s2, k); if (r[0] === undefined) break; k = r[0]; count++; }
    eq(count, 5, 'pairs visits all');
    eqa(call('next', T()), [undefined], 'next empty');
    throws(() => call('pairs', undefined), "invalid argument #1 to 'pairs' (table expected, got nil)", 'pairs nil');
    eqa(call('unpack', T([1, 2, 3])), [1, 2, 3], 'unpack');
    eqa(call('unpack', T([1, 2, 3]), 2), [2, 3], 'unpack i');
    eqa(call('unpack', T([1, 2, 3]), 2, 5), [2, 3, undefined, undefined], 'unpack i j');
    eqa(call('unpack', T([1]), 3, 2), [], 'unpack empty range');
    void t;
  }
  // print / warn
  out = '';
  call('print', 1, undefined, true, 1.5, 'x');
  eq(out, '1\tnil\ttrue\t1.5\tx\n', 'print formatting');
  out = '';
  call('print');
  eq(out, '\n', 'print no args');
  out = '';
  call('print', '\xC3\xA9');
  eq(out, '\xC3\xA9\n', 'print passes bytes');
  errOut = '';
  call('warn', 'careful', 2);
  ok(errOut.includes('careful'), 'warn to stderr');
  eq(G.get('_G'), G, '_G');
  eq(G.get('_VERSION'), 'Luau', '_VERSION');
  ok(typeof c1('collectgarbage', 'count') === 'number', 'collectgarbage count');
  ok(typeof c1('gcinfo') === 'number', 'gcinfo');
  {
    const u = c1('newproxy', true);
    eq(c1('type', u), 'userdata', 'newproxy type');
    ok(c1('getmetatable', u) instanceof LuaTable, 'newproxy metatable');
  }

  // ======================================================================== string basics
  eq(c1('string.len', '\xF0\x9F\x90\x84'), 4, 'len of cow emoji bytes');
  eq(c1('string.sub', 'hello', 2, 4), 'ell', 'sub');
  eq(c1('string.sub', 'hello', -3), 'llo', 'sub negative');
  eq(c1('string.sub', 'hello', -100, 2), 'he', 'sub clamp low');
  eq(c1('string.sub', 'hello', 4, 100), 'lo', 'sub clamp high');
  eq(c1('string.sub', 'hello', 0), 'hello', 'sub 0');
  eq(c1('string.sub', 'hello', 3, 2), '', 'sub empty');
  eq(c1('string.sub', 'hello', 2, -2), 'ell', 'sub negative j');
  eq(c1('string.sub', 'hello', 1, Infinity), 'hello', 'sub math.huge');
  eq(c1('string.upper', 'abc\xE9z'), 'ABC\xE9Z', 'upper ascii only');
  eq(c1('string.lower', 'ABC\xC9Z'), 'abc\xC9z', 'lower ascii only');
  eq(c1('string.rep', 'ab', 3), 'ababab', 'rep');
  eq(c1('string.rep', 'ab', 0), '', 'rep 0');
  eq(c1('string.rep', 'ab', -1), '', 'rep negative');
  eq(c1('string.reverse', 'abc'), 'cba', 'reverse');
  eqa(call('string.byte', 'ABC'), [65], 'byte default');
  eqa(call('string.byte', 'ABC', 1, -1), [65, 66, 67], 'byte range');
  eqa(call('string.byte', 'ABC', 10), [], 'byte out of range');
  eqa(call('string.byte', '\xFF'), [255], 'byte high');
  eq(c1('string.char', 72, 105, 0, 255), 'Hi\x00\xFF', 'char');
  eq(c1('string.char'), '', 'char none');
  throws(() => call('string.char', 256), "invalid argument #1 to 'char' (invalid value)", 'char 256');
  throws(() => call('string.rep'), "missing argument #1 to 'rep'", 'rep missing arg');
  throws(() => call('string.sub', {}), "invalid argument #1 to 'sub' (string expected, got", 'sub bad arg');
  eq(c1('string.len', 123), 3, 'number coerced to string');
  eqa(arrOf(c1('string.split', 'a,b,,c')), ['a', 'b', '', 'c'], 'split default sep');
  eqa(arrOf(c1('string.split', 'a--b--', '--')), ['a', 'b', ''], 'split multi-char');
  eqa(arrOf(c1('string.split', 'abc', '')), ['a', 'b', 'c'], 'split empty sep');
  eqa(arrOf(c1('string.split', '', ',')), [''], 'split empty string');
  eqa(arrOf(c1('string.split', 'a b', ' ')), ['a', 'b'], 'split space');

  // ======================================================================== patterns
  const find = (...a) => call('string.find', ...a);
  const match = (...a) => call('string.match', ...a);
  const gsub = (...a) => call('string.gsub', ...a);
  const gm = (s, p) => { const it = c1('string.gmatch', s, p); const res = []; for (let i = 0; i < 100; i++) { const r = call(it); if (r[0] === undefined) break; res.push(r.length > 1 ? r.join('|') : r[0]); } return res; };
  eqa(match('hello world', '%w+'), ['hello'], 'match %w+');
  eqa(match('  trim me  ', '^%s*(.-)%s*$'), ['trim me'], 'trim idiom');
  eqa(find('abc', 'b', 1, true), [2, 2], 'find plain');
  eqa(find('a.c', '.', 1, true), [2, 2], 'find plain dot');
  eqa(find('a.c', '%.'), [2, 2], 'find escaped dot');
  eqa(find('abc', '.'), [1, 1], 'find dot');
  eqa(match('key=val', '(%w+)=(%w+)'), ['key', 'val'], 'two captures');
  eqa(match('hello', '()ll()'), [3, 5], 'position captures');
  eqa(find('hello', '(l)(l)'), [3, 4, 'l', 'l'], 'find returns captures');
  eqa(gsub('hello world', 'o', '0'), ['hell0 w0rld', 2], 'gsub simple');
  eqa(gsub('abc', '%w', '%0%0'), ['aabbcc', 3], 'gsub %0');
  eqa(gsub('hello world', '(%w+)', '<%1>'), ['<hello> <world>', 2], 'gsub %1');
  eqa(gsub('abc', '', '-'), ['-a-b-c-', 4], 'gsub empty pattern');
  eqa(gsub('hello', 'l+', T([], { ll: 'LL' })), ['heLLo', 1], 'gsub table');
  eqa(gsub('$name is $age', '%$(%w+)', T([], { name: 'Bob', age: 3 })), ['Bob is 3', 2], 'gsub table captures + number value');
  eqa(gsub('a b c', '%a', fn((c) => (c === 'b' ? undefined : c.toUpperCase()))), ['A b C', 3], 'gsub function nil keeps');
  eqa(gsub('a b', '%a', fn(() => false)), ['a b', 2], 'gsub function false keeps');
  eqa(gsub('x', 'x', fn(() => 12.5)), ['12.5', 1], 'gsub function number');
  throws(() => gsub('x', 'x', fn(() => T())), 'invalid replacement value (a table)', 'gsub invalid repl value');
  throws(() => gsub('abc', 'b', '%2'), 'invalid capture index', 'gsub bad capture index');
  throws(() => gsub('abc', 'b', '%x'), "invalid use of '%' in replacement string", 'gsub bad escape');
  eqa(gsub('abc', 'b', '%%'), ['a%c', 1], 'gsub %%');
  eqa(gsub('abc', '%w', 'x', 2), ['xxc', 2], 'gsub max n');
  eqa(gsub('  trim  ', '^%s+', ''), ['trim  ', 1], 'gsub anchored');
  eqa(gsub('aaa', '^a', 'b'), ['baa', 1], 'gsub anchor once');
  eqa(gsub('hello', '()', '%1'), ['1h2e3l4l5o6', 6], 'gsub position capture in repl');
  throws(() => gsub('x', 'x', undefined), 'string/function/table', 'gsub repl type');
  eqa(match('THE (quick) fox', '%((%a+)%)'), ['quick'], 'escaped parens');
  eqa(match('f(a(b)c)d', '%b()'), ['(a(b)c)'], '%b');
  eqa(match('if x then y end end', '%bie'), ['if x the'], '%b with letters');
  eqa(match('((x)', '%b()'), ['(x)'], '%b unbalanced prefix');
  eqa(match('(x', '%b()'), [undefined], '%b no close');
  eqa(find('THE (quick) fox', '%f[%a]%a+', 5), [6, 10], '%f frontier with init');
  eqa(gsub('THE (quick) fox', '%f[%a]%a+', 'W'), ['W (W) W', 3], '%f gsub');
  eqa(gsub('hello world', '%f[%w]%w+%f[%W]', '#'), ['# #', 2], '%f both ends');
  eqa(match('hello hello', '(h%a+) %1'), ['hello'], 'back reference');
  eqa(match('abab', '^(ab)%1$'), ['ab'], 'back reference anchored');
  eqa(match('abac', '^(ab)%1$'), [undefined], 'back reference fails');
  eqa(match('2024-01-15', '(%d+)-(%d+)-(%d+)'), ['2024', '01', '15'], 'date captures');
  eqa(match('x', '()'), [1], 'empty position capture');
  eqa(match('aaa', 'a-b'), [undefined], 'lazy no match');
  eqa(match('aaab', 'a-b'), ['aaab'], 'lazy match');
  eqa(match('<a><b>', '<(.-)>'), ['a'], 'lazy minimal');
  eqa(match('<a><b>', '<(.*)>'), ['a><b'], 'greedy');
  eqa(match('color colour', 'colou?r'), ['color'], 'optional ?');
  eqa(match('[test]', '%[(.*)%]'), ['test'], 'escaped brackets');
  eqa(match('a]b', '[]]'), [']'], 'set with ]');
  eqa(match('a-b', '[a%-]+'), ['a-'], 'set with escaped -');
  eqa(match('a-b', '[%a-]+'), ['a-b'], 'set trailing -');
  eqa(match('x^y', '%^'), ['^'], 'escaped caret');
  eqa(match('abc', '[^a]+'), ['bc'], 'negated set');
  eqa(match('a1b2', '[%d]+'), ['1'], 'class in set');
  eqa(match('xyz019', '[0-9]+'), ['019'], 'range in set');
  eqa(match('xyz019', '[^0-9]+'), ['xyz'], 'negated range');
  eqa(match('ABCdef', '%u+'), ['ABC'], '%u');
  eqa(match('ABCdef', '%l+'), ['def'], '%l');
  eqa(match(' \t\n x', '%S'), ['x'], '%S');
  eqa(match('a,b;c', '%p'), [','], '%p');
  eqa(match('\x01abc', '%c'), ['\x01'], '%c');
  eqa(match('zz ff', '%x+'), ['ff'], '%x');
  eqa(match('caf\xC3\xA9!', '[\x80-\xFF]+'), ['\xC3\xA9'], 'byte range set');
  eqa(match('hello', '.-'), [''], 'empty lazy match');
  eqa(match('hello', 'l*'), [''], 'star matches empty at start');
  eqa(match('hello', 'l+'), ['ll'], 'plus');
  eqa(find('abc', 'c$'), [3, 3], 'end anchor');
  eqa(find('abc$', 'c$'), [undefined], 'end anchor no match');
  eqa(find('abc$', 'c%$'), [3, 4], 'escaped dollar');
  eqa(find('a$b', '$b'), [2, 3], 'literal $ mid-pattern');
  eqa(find('abc', '^b'), [undefined], 'start anchor');
  eqa(find('abc', 'a', 10), [undefined], 'find init beyond');
  eqa(find('abc', '', 4), [4, 3], 'find empty at end');
  eqa(find('abc', '', 5), [undefined], 'find empty beyond end');
  eqa(find('abcabc', 'a', -3), [4, 4], 'find negative init');
  eqa(find('abcabc', 'b', -100), [2, 2], 'find very negative init');
  eqa(find('a+b', '+', 1, true), [2, 2], 'find plain special char');
  eqa(find('a+b', 'a+b'), [undefined], 'find pattern a+b');
  eqa(match('hello', '(h)(e)'), ['h', 'e'], 'adjacent captures');
  eqa(match('hello', '((h)(e))'), ['he', 'h', 'e'], 'nested captures');
  eqa(match('hello', 'l', 4), ['l'], 'match init');
  eqa(match('hello', 'h', -100), ['h'], 'match negative init');
  eqa(match('a\x00b', 'a%zb'), ['a\x00b'], '%z');
  eqa(match('a\x00b', 'a.b'), ['a\x00b'], 'embedded zero');
  throws(() => match('a', '%'), "malformed pattern (ends with '%')", 'pattern ends with %');
  throws(() => match('a', '[a'), "malformed pattern (missing ']')", 'missing ]');
  throws(() => match('a', '(a'), 'unfinished capture', 'unfinished capture');
  throws(() => match('a', 'a)'), 'invalid pattern capture', 'invalid pattern capture');
  throws(() => match('a', '%f'), "missing '[' after '%f' in pattern", '%f without [');
  throws(() => match('a', '%b'), 'missing arguments', '%b without args');
  throws(() => match('aa', '(a)%2'), 'invalid capture index', 'backref to unknown capture');
  eqa(gm('one two  three', '%a+'), ['one', 'two', 'three'], 'gmatch words');
  eqa(gm('k1=v1, k2=v2', '(%w+)=(%w+)'), ['k1|v1', 'k2|v2'], 'gmatch captures');
  eqa(gm('abc', ''), ['', '', '', ''], 'gmatch empty pattern');
  eqa(gm('abc', '%a*'), ['abc', ''], 'gmatch empty after match (Lua 5.1)');
  eqa(gm('^a^a', '^a'), ['^a', '^a'], "gmatch treats '^' literally");
  eqa(gm('hello', '()l'), [3, 4], 'gmatch position capture');
  eqa(gm('', 'x'), [], 'gmatch no match');
  {
    const long = 'a'.repeat(50000) + 'b';
    eqa(find(long, 'a*b'), [1, 50001], 'long subject a*b');
    eqa(match(long, '^(a+)b$').map((s) => s.length), [50000], 'long capture');
  }

  // ======================================================================== string.format
  const fcases = [
    [['%d', 42], '42'], [['%5d', 42], '   42'], [['%-5d|', 42], '42   |'], [['%05d', -42], '-0042'], [['%+d', 5], '+5'], [['% d', 5], ' 5'],
    [['%x', 255], 'ff'], [['%X', 255], 'FF'], [['%#x', 255], '0xff'], [['%o', 8], '10'], [['%x', -1], 'ffffffffffffffff'], [['%d', 3.7], '3'],
    [['%d', -3.7], '-3'], [['%.3d', 7], '007'], [['%c', 65], 'A'], [['%5.1f', 3.14159], '  3.1'], [['%.2f', 2.675], '2.67'], [['%.0f', 0.5], '0'],
    [['%.0f', 1.5], '2'], [['%.0f', 2.5], '2'], [['%f', 1 / 3], '0.333333'], [['%e', 12345.678], '1.234568e+04'], [['%E', 0], '0.000000E+00'],
    [['%g', 100000], '100000'], [['%g', 1000000], '1e+06'], [['%g', 0.0001], '0.0001'], [['%g', 0.00001], '1e-05'], [['%g', 3.14159265], '3.14159'],
    [['%.3g', 2.0], '2'], [['%#.3g', 2.0], '2.00'], [['%G', 1e-10], '1E-10'], [['%10.4s|', 'abcdefg'], '      abcd|'], [['%-10s|', 'hi'], 'hi        |'],
    [['%s', undefined], 'nil'], [['%s', true], 'true'], [['%s %s', 1, 2.5], '1 2.5'], [['%q', 'he said "hi"\n'], '"he said \\"hi\\"\\\n"'],
    [['%q', 'a\x00b\r'], '"a\\000b\\r"'], [['%q', 'back\\slash'], '"back\\\\slash"'], [['%5.2s|', 'abc'], '   ab|'], [['%%'], '%'], [['%*', 1.5], '1.5'],
    [['%*', 'x'], 'x'], [['%f', Infinity], 'inf'], [['%f', -Infinity], '-inf'], [['%d', '10'], '10'], [['%10.3f', -3.14159], '    -3.142'],
    [['%.14g', 0.1], '0.1'], [['%.17g', 0.1], '0.10000000000000001'], [['%.20f', 0.1], '0.10000000000000000555'], [['%5s', 'ab'], '   ab'],
    [['%-+6d|', 3], '+3    |'], [['%.3f', 1e21], '1000000000000000000000.000'], [['%g', 1e21], '1e+21'], [['%a', 1], '0x1p+0'], [['%i', 12], '12'],
    [['%u', 12], '12'], [['%.0e', 15], '2e+01'], [['%#o', 8], '010'], [['%#.0f', 3], '3.'], [['%08.3f', -1.5], '-001.500'], [['%g', 0], '0'],
    [['%g', -0.0], '-0'], [['%.2e', 9.999], '1.00e+01'], [['%.1f', 0.05], '0.1'], [['%.1f', 0.25], '0.2'], [['%.1f', 0.35], '0.3'],
    [['%5.1f%%', 99.44], ' 99.4%'], [['x=%d y=%d', 1, 2], 'x=1 y=2'], [['%s', 'caf\xC3\xA9'], 'caf\xC3\xA9'], [['%-3c|', 66], 'B  |'],
    [['%.3s', 'ab'], 'ab'], [['%g', 123456789], '1.23457e+08'], [['%g', 1e-4], '0.0001'], [['%.10g', 1 / 3], '0.3333333333'], [['%d', 2 ** 53], '9007199254740992'],
    [['%x', 2 ** 32], '100000000'],
  ];
  for (const [args, expected] of fcases) eq(fmt(...args), expected, `format(${args.map((a) => JSON.stringify(a)).join(', ')})`);
  {
    const t = T(); call('setmetatable', t, T([], { __tostring: fn(() => 'T!') }));
    eq(fmt('%s|%*', t, t), 'T!|T!', 'format %s and %* honour __tostring');
    ok(/^table: /.test(fmt('%*', T())), 'format %* table');
  }
  throws(() => fmt('%d', 'x'), "invalid argument #2 to 'format' (number expected, got string)", 'format %d bad');
  throws(() => fmt('%d'), "missing argument #2 to 'format'", 'format missing arg');
  throws(() => fmt('%y', 1), 'invalid conversion', 'format invalid conversion');
  throws(() => fmt('%123d', 1), 'invalid format', 'format width too long');
  throws(() => fmt('%s'), "missing argument #2 to 'format'", 'format %s missing');
  throws(() => fmt('%'), 'invalid conversion', 'format trailing %');

  // ======================================================================== table library
  {
    const t = T([1, 2, 3]);
    call('table.insert', t, 4);
    eqa(arrOf(t), [1, 2, 3, 4], 'insert append');
    call('table.insert', t, 1, 0);
    eqa(arrOf(t), [0, 1, 2, 3, 4], 'insert front shifts');
    call('table.insert', t, 3, 'x');
    eqa(arrOf(t), [0, 1, 'x', 2, 3, 4], 'insert middle');
    call('table.insert', t, 7, 'end');
    eqa(arrOf(t), [0, 1, 'x', 2, 3, 4, 'end'], 'insert at n+1');
    const e = T();
    call('table.insert', e, 1, 'a');
    eqa(arrOf(e), ['a'], 'insert into empty at 1');
    throws(() => call('table.insert', t), "wrong number of arguments to 'insert'", 'insert 1 arg');
    throws(() => call('table.insert', t, 1, 2, 3), "wrong number of arguments to 'insert'", 'insert 4 args');
    throws(() => call('table.insert', undefined, 1), "invalid argument #1 to 'insert' (table expected, got nil)", 'insert nil table');
    throws(() => call('table.insert', t, 'x', 1), "invalid argument #2 to 'insert'", 'insert bad pos');
    eqa(call('table.remove', t), ['end'], 'remove last');
    eqa(call('table.remove', t, 1), [0], 'remove first');
    eqa(arrOf(t), [1, 'x', 2, 3, 4], 'remove shifts');
    eqa(call('table.remove', T()), [], 'remove empty returns nothing');
    eqa(call('table.remove', T([1]), 5), [], 'remove out of range');
    eqa(call('table.remove', T([1, 2]), 3), [undefined], 'remove n+1 returns nil');
    eqa(call('table.remove', T([1, 2]), 0), [], 'remove 0');
    const u = T([1, 2, 3]); call('table.remove', u, 2);
    eq(u.length(), 2, 'remove shrinks length');
    eq(c1('table.concat', T([1, 2, 3])), '123', 'concat');
    eq(c1('table.concat', T(['a', 'b', 'c']), ', '), 'a, b, c', 'concat sep');
    eq(c1('table.concat', T(['a', 'b', 'c']), ',', 2), 'b,c', 'concat i');
    eq(c1('table.concat', T(['a', 'b', 'c']), ',', 2, 2), 'b', 'concat i j');
    eq(c1('table.concat', T(['a']), ',', 3, 2), '', 'concat empty range');
    eq(c1('table.concat', T([1.5, 2, 1e15])), '1.521e+15', 'concat numbers');
    eq(c1('table.concat', T()), '', 'concat empty');
    throws(() => call('table.concat', T([1, T(), 3])), "invalid value (at index 2) in table for 'concat'", 'concat table value');
    throws(() => call('table.concat', T([1, true])), "invalid value (at index 2) in table for 'concat'", 'concat boolean');
    throws(() => call('table.concat', T(['a']), ',', 1, 3), "invalid value (at index 2) in table for 'concat'", 'concat nil inside range');
    const p = c1('table.pack', 1, undefined, 3);
    eq(p.get('n'), 3, 'pack n');
    eq(p.get(3), 3, 'pack value');
    eqa(call('table.unpack', T([1, 2, 3]), 2, 3), [2, 3], 'table.unpack');
    eq(lib('table.unpack'), lib('unpack'), 'unpack aliases');
    // move
    const m = T([1, 2, 3, 4, 5]);
    call('table.move', m, 1, 3, 3);
    eqa(arrOf(m), [1, 2, 1, 2, 3], 'move overlapping forward');
    const m2 = T([1, 2, 3, 4, 5]);
    call('table.move', m2, 3, 5, 1);
    eqa(arrOf(m2), [3, 4, 5, 4, 5], 'move overlapping backward');
    const dst = T(['x']);
    eq(c1('table.move', T([7, 8]), 1, 2, 2, dst), dst, 'move returns destination');
    eqa(arrOf(dst), ['x', 7, 8], 'move into other table');
    eqa(arrOf(c1('table.move', T([1]), 1, 0, 1, T()) || T()), [], 'move empty range');
    // create / find / clear / clone / freeze
    eqa(arrOf(c1('table.create', 3, 'v')), ['v', 'v', 'v'], 'create');
    eq(c1('table.create', 3).length(), 0, 'create without value');
    throws(() => call('table.create', -1), 'size out of range', 'create negative');
    eq(c1('table.find', T(['a', 'b', 'c']), 'b'), 2, 'find');
    eq(c1('table.find', T(['a', 'b', 'a']), 'a', 2), 3, 'find init');
    eq(c1('table.find', T(['a']), 'z'), undefined, 'find missing');
    throws(() => call('table.find', T(['a']), 'a', 0), 'index out of range', 'find init 0');
    const cl = T([1, 2], { k: 'v' });
    call('table.clear', cl);
    eq(cl.length(), 0, 'clear array');
    eq(cl.get('k'), undefined, 'clear hash');
    const orig = T([1, T([9])], { a: 1 });
    const omt = T();
    call('setmetatable', orig, omt);
    call('table.freeze', orig);
    const cp = c1('table.clone', orig);
    ok(cp !== orig && cp.get(1) === 1 && cp.get('a') === 1 && cp.get(2) === orig.get(2), 'clone shallow copy');
    eq(cp.metatable, omt, 'clone keeps metatable');
    eq(c1('table.isfrozen', cp), false, 'clone not frozen');
    eq(c1('table.isfrozen', orig), true, 'isfrozen');
    throws(() => call('rawset', orig, 'z', 1), 'attempt to modify a readonly table', 'rawset frozen');
    throws(() => call('table.insert', orig, 1), 'attempt to modify a readonly table', 'insert frozen');
    throws(() => call('table.remove', orig), 'attempt to modify a readonly table', 'remove frozen');
    throws(() => call('table.sort', orig), 'attempt to modify a readonly table', 'sort frozen');
    throws(() => call('table.clear', orig), 'attempt to modify a readonly table', 'clear frozen');
    throws(() => rt.setindex(orig, 'q', 1), 'attempt to modify a readonly table', 'assignment to frozen');
    throws(() => call('setmetatable', orig, T()), 'readonly', 'setmetatable frozen');
    const fz = T(); call('setmetatable', fz, T([], { __metatable: 1 }));
    throws(() => call('table.freeze', fz), 'protected metatable', 'freeze protected');
    { const mx = T([1, 2]); mx.set(10, 1); mx.set(3.5, 1); mx.set('20', 1); eq(c1('table.maxn', mx), 10, 'maxn'); }
    eq(c1('table.getn', T([1, 2, 3])), 3, 'getn');
    const seen = [];
    eq(c1('table.foreachi', T(['a', 'b', 'c']), fn((i, v) => { seen.push(i + v); return v === 'b' ? 'stop' : undefined; })), 'stop', 'foreachi early return');
    eqa(seen, ['1a', '2b'], 'foreachi order');
    let cnt = 0;
    c1('table.foreach', T([1, 2], { x: 1 }), fn(() => { cnt++; }));
    eq(cnt, 3, 'foreach all');
  }
  // sort
  {
    const s = T([5, 2, 8, 1, 9, 3]);
    call('table.sort', s);
    eqa(arrOf(s), [1, 2, 3, 5, 8, 9], 'sort numbers');
    const s2 = T(['pear', 'apple', 'Zed', 'banana']);
    call('table.sort', s2);
    eqa(arrOf(s2), ['Zed', 'apple', 'banana', 'pear'], 'sort strings bytewise');
    const s3 = T([5, 2, 8, 1]);
    call('table.sort', s3, fn((a, b) => a > b));
    eqa(arrOf(s3), [8, 5, 2, 1], 'sort comparator');
    throws(() => call('table.sort', T([1, 'x', 2])), 'attempt to compare', 'sort mixed types');
    throws(() => call('table.sort', T([3, 1, 2]), 5), "invalid argument #2 to 'sort' (function expected, got number)", 'sort bad comparator');
    const bad = T(Array.from({ length: 50 }, (_, i) => (i * 7) % 13));
    throws(() => call('table.sort', bad, fn(() => true)), 'invalid order function for sorting', 'sort invalid order function');
    throws(() => call('table.sort', T([3, 2, 1]), fn(() => { throw new rt.LuaError('cmp boom'); })), 'cmp boom', 'sort comparator error propagates');
    // __lt objects
    const objs = [3, 1, 2].map((v) => { const o = T([], { v }); return o; });
    const ltmt = T([], { __lt: fn((a, b) => a.get('v') < b.get('v')) });
    objs.forEach((o) => call('setmetatable', o, ltmt));
    const so = T(objs);
    call('table.sort', so);
    eqa(arrOf(so).map((o) => o.get('v')), [1, 2, 3], 'sort uses __lt');
    // big random + comparator, O(n log n)
    let seed = 12345;
    const rnd = () => { seed = (seed * 1103515245 + 12345) % 2147483648; return seed; };
    const N = 20000;
    const bigArr = Array.from({ length: N }, () => rnd() % 1000);
    const big = T(bigArr);
    let calls = 0;
    const t0 = Date.now();
    call('table.sort', big, fn((a, b) => { calls++; return a < b; }));
    const dt = Date.now() - t0;
    const sorted = arrOf(big);
    ok(sorted.every((v, i) => i === 0 || sorted[i - 1] <= v), 'big sort ordered');
    ok(calls < N * 40, 'sort comparisons O(n log n)', `calls=${calls}`);
    ok(dt < 3000, 'sort speed', `${dt}ms`);
    // adversarial: already sorted, reversed, all equal
    for (const [name, arr] of [['sorted', Array.from({ length: 5000 }, (_, i) => i)], ['reversed', Array.from({ length: 5000 }, (_, i) => 5000 - i)], ['equal', Array(5000).fill(7)]]) {
      let c = 0;
      const tt = T(arr);
      call('table.sort', tt, fn((a, b) => { c++; return a < b; }));
      const r = arrOf(tt);
      ok(r.every((v, i) => i === 0 || r[i - 1] <= v) && c < 5000 * 40, `sort ${name} input`, `calls=${c}`);
    }
    eqa(arrOf((() => { const x = T([2, 1]); call('table.sort', x); return x; })()), [1, 2], 'sort two');
    eqa(arrOf((() => { const x = T([1]); call('table.sort', x); return x; })()), [1], 'sort one');
  }

  // ======================================================================== math
  eq(c1('math.floor', 3.7), 3, 'floor');
  eq(c1('math.floor', -3.2), -4, 'floor negative');
  eq(c1('math.ceil', 3.2), 4, 'ceil');
  eq(c1('math.floor', '3.7'), 3, 'floor string coercion');
  throws(() => call('math.floor', 'x'), "invalid argument #1 to 'floor' (number expected, got string)", 'floor bad');
  throws(() => call('math.floor'), "missing argument #1 to 'floor'", 'floor missing');
  for (const [x, r] of [[2.5, 3], [-2.5, -3], [0.5, 1], [-0.5, -1], [0.49999999999999994, 0], [1.4, 1], [-1.6, -2], [1e300, 1e300], [Infinity, Infinity]]) eq(c1('math.round', x), r, `round(${x})`);
  eq(c1('math.clamp', 5, 1, 3), 3, 'clamp high');
  eq(c1('math.clamp', -5, 1, 3), 1, 'clamp low');
  eq(c1('math.clamp', 2, 1, 3), 2, 'clamp mid');
  throws(() => call('math.clamp', 1, 3, 1), 'max must be greater than or equal to min', 'clamp error');
  eq(c1('math.sign', -3), -1, 'sign -');
  eq(c1('math.sign', 0), 0, 'sign 0');
  eq(c1('math.sign', 2), 1, 'sign +');
  eq(c1('math.abs', -3), 3, 'abs');
  eq(c1('math.max', 1, 5, 3), 5, 'max');
  eq(c1('math.min', 4, -1, 3), -1, 'min');
  throws(() => call('math.max'), 'missing argument #1', 'max no args');
  eq(c1('math.fmod', -7, 3), -1, 'fmod truncates');
  eq(c1('math.fmod', 7, -3), 1, 'fmod sign of dividend');
  eqa(call('math.modf', 3.5), [3, 0.5], 'modf');
  eqa(call('math.modf', -3.5), [-3, -0.5], 'modf negative');
  eqa(call('math.modf', Infinity), [Infinity, 0], 'modf inf');
  eqa(call('math.frexp', 8), [0.5, 4], 'frexp');
  eq(c1('math.ldexp', 0.5, 4), 8, 'ldexp');
  eq(c1('math.log', 8, 2), 3, 'log base 2');
  eq(c1('math.log', 100, 10), 2, 'log base 10');
  eq(c1('math.log', 1), 0, 'log');
  eq(c1('math.sqrt', 16), 4, 'sqrt');
  eq(c1('math.pow', 2, 10), 1024, 'pow');
  eq(lib('math.huge'), Infinity, 'huge');
  eq(lib('math.pi'), Math.PI, 'pi');
  eq(c1('math.lerp', 0, 10, 0.25), 2.5, 'lerp');
  eq(c1('math.lerp', 1, 3, 1), 3, 'lerp t=1 exact');
  eq(c1('math.map', 5, 0, 10, 0, 100), 50, 'map');
  eq(c1('math.noise', 1, 2, 3), 0, 'noise zero at integer lattice');
  {
    let inRange = true;
    for (let i = 0; i < 200; i++) { const v = c1('math.noise', i * 0.37, i * 0.11, i * 0.05); if (!(v >= -1 && v <= 1)) inRange = false; }
    ok(inRange, 'noise in [-1,1]');
    ok(c1('math.noise', 0.5, 0.25) !== 0, 'noise varies');
  }
  {
    call('math.randomseed', 42);
    const a = Array.from({ length: 6 }, () => c1('math.random', 1, 100));
    call('math.randomseed', 42);
    const b = Array.from({ length: 6 }, () => c1('math.random', 1, 100));
    eqa(a, b, 'randomseed determinism');
    call('math.randomseed', 43);
    const c = Array.from({ length: 6 }, () => c1('math.random', 1, 100));
    ok(a.join() !== c.join(), 'different seeds differ');
    let okR = true, okF = true, okN = true;
    const seenVals = new Set();
    for (let i = 0; i < 2000; i++) {
      const r = c1('math.random', 3, 7); if (!(Number.isInteger(r) && r >= 3 && r <= 7)) okR = false; seenVals.add(r);
      const f = c1('math.random'); if (!(f >= 0 && f < 1)) okF = false;
      const n = c1('math.random', 10); if (!(n >= 1 && n <= 10 && Number.isInteger(n))) okN = false;
    }
    ok(okR && seenVals.size === 5, 'random(m,n) range covers all');
    ok(okF, 'random() in [0,1)');
    ok(okN, 'random(n) in [1,n]');
    throws(() => call('math.random', 0), 'interval is empty', 'random(0)');
    throws(() => call('math.random', 5, 1), 'interval is empty', 'random(5,1)');
    eq(c1('math.random', -3, -3), -3, 'random single value');
  }
  eq(luaMod(-7, 3), 2, 'luaMod floored');
  eq(luaMod(7, -3), -2, 'luaMod negative divisor');
  eq(luaMod(5.5, 2), 1.5, 'luaMod float');
  ok(Number.isNaN(luaMod(1, 0)), 'luaMod by zero nan');
  eq(luaIdiv(-7, 2), -4, 'luaIdiv floors');
  eq(luaIdiv(7, 2), 3, 'luaIdiv');

  // ======================================================================== bit32
  const bcases = [
    ['band', [0xff, 0x0f], 15], ['bor', [0xf0, 0x0f], 255], ['bxor', [0xff, 0x0f], 0xf0], ['bnot', [0], 4294967295], ['bnot', [-1], 0],
    ['lshift', [1, 31], 2147483648], ['lshift', [1, 32], 0], ['lshift', [1, -1], 0], ['rshift', [0x80000000, 31], 1], ['rshift', [-1, 28], 15],
    ['rshift', [2, -1], 4], ['arshift', [0x80000000, 1], 0xC0000000], ['arshift', [-1, 40], 0xFFFFFFFF], ['arshift', [0x40000000, 1], 0x20000000],
    ['extract', [0xF0, 4, 4], 15], ['extract', [0x80000000, 31], 1], ['replace', [0, 5, 4, 3], 80], ['replace', [0xFFFFFFFF, 0, 0, 8], 0xFFFFFF00],
    ['lrotate', [0x80000000, 1], 1], ['rrotate', [1, 1], 0x80000000], ['lrotate', [0x12345678, 36], 0x23456781], ['countlz', [1], 31],
    ['countlz', [0], 32], ['countrz', [8], 3], ['countrz', [0], 32], ['byteswap', [0x12345678], 0x78563412], ['btest', [1, 2], false],
    ['btest', [3, 2], true], ['band', [], 4294967295], ['band', [2 ** 32 + 5, 7], 5], ['bor', [-1], 4294967295], ['bxor', [1, 2, 4], 7],
  ];
  for (const [f, args, r] of bcases) eq(c1('bit32.' + f, ...args), r, `bit32.${f}(${args.join(', ')})`);
  throws(() => call('bit32.extract', 1, 30, 4), 'trying to access non-existent bits', 'extract bounds');
  throws(() => call('bit32.band', 'x'), 'number expected', 'bit32 bad arg');

  // ======================================================================== os
  {
    const now = c1('os.time');
    ok(Number.isInteger(now) && Math.abs(now - Date.now() / 1000) < 5, 'os.time now');
    const t2000 = c1('os.time', T([], { year: 2000, month: 1, day: 1, hour: 0 }));
    eq(t2000, new Date(2000, 0, 1, 0, 0, 0).getTime() / 1000, 'os.time table local');
    eq(c1('os.time', T([], { year: 2000, month: 13, day: 1, hour: 0 })), new Date(2001, 0, 1).getTime() / 1000, 'os.time normalises month');
    eq(c1('os.time', T([], { year: 2000, month: 1, day: 1 })), new Date(2000, 0, 1, 12).getTime() / 1000, 'os.time default hour 12');
    throws(() => call('os.time', T([], { year: 2000 })), "field 'day' missing in date table", 'os.time missing field');
    eq(c1('os.date', '!%Y-%m-%d %H:%M:%S', 0), '1970-01-01 00:00:00', 'os.date utc format');
    const dt = c1('os.date', '!*t', 86400 + 3661);
    eqa(['year', 'month', 'day', 'hour', 'min', 'sec', 'wday', 'yday', 'isdst'].map((k) => dt.get(k)), [1970, 1, 2, 1, 1, 1, 6, 2, false], 'os.date !*t');
    eq(c1('os.date', '!%A %B %j %a %b', 0), 'Thursday January 001 Thu Jan', 'os.date names');
    eq(c1('os.date', '!%c', 0), 'Thu Jan  1 00:00:00 1970', 'os.date %c');
    eq(c1('os.date', '!%x %X %p %I %y %%', 13 * 3600), '01/01/70 13:00:00 PM 01 70 %', 'os.date misc');
    throws(() => call('os.date', '%Q'), "invalid conversion specifier '%Q'", 'os.date invalid');
    const lt = c1('os.date', '*t', t2000);
    eq(lt.get('year') * 10000 + lt.get('month') * 100 + lt.get('day'), 20000101, 'os.date *t local');
    eq(c1('os.time', c1('os.date', '*t', 1700000000)), 1700000000, 'os.time(os.date(*t)) round trip');
    ok(typeof c1('os.date') === 'string', 'os.date default');
    const c0 = c1('os.clock');
    let spin = 0; for (let i = 0; i < 1e5; i++) spin += i;
    ok(c1('os.clock') >= c0 && spin > 0, 'os.clock monotonic');
    eq(c1('os.difftime', 5, 3), 2, 'difftime');
  }

  // ======================================================================== utf8
  {
    const s = c1('utf8.char', 72, 228, 8364, 128004);
    eq(s, 'H\xC3\xA4\xE2\x82\xAC\xF0\x9F\x90\x84', 'utf8.char');
    eq(c1('utf8.len', s), 4, 'utf8.len');
    eqa(call('utf8.len', 'ab\xFFc'), [undefined, 3], 'utf8.len invalid');
    eqa(call('utf8.codepoint', s, 1, -1), [72, 228, 8364, 128004], 'utf8.codepoint range');
    eqa(call('utf8.codepoint', '\xE2\x82\xAC'), [8364], 'utf8.codepoint');
    throws(() => call('utf8.codepoint', '\xFF'), 'invalid UTF-8 code', 'codepoint invalid');
    throws(() => call('utf8.char', 0x110000), 'value out of range', 'utf8.char range');
    eq(c1('utf8.offset', s, 3), 4, 'utf8.offset 3rd char');
    eq(c1('utf8.offset', s, -1), 7, 'utf8.offset last char');
    eq(c1('utf8.offset', s, 5), 11, 'utf8.offset one past end');
    eq(c1('utf8.offset', s, 6), undefined, 'utf8.offset beyond');
    eq(c1('utf8.offset', s, 0, 3), 2, 'utf8.offset 0 finds start');
    throws(() => call('utf8.offset', s, 1, 3), 'continuation byte', 'offset continuation');
    const [it, st, i0] = call('utf8.codes', s);
    const cps = [];
    let ctl = i0;
    for (;;) { const r = call(it, st, ctl); if (r[0] === undefined) break; cps.push(r[0] + ':' + r[1]); ctl = r[0]; }
    eqa(cps, ['1:72', '2:228', '4:8364', '7:128004'], 'utf8.codes');
    const [it2, st2] = call('utf8.codes', 'a\xFF');
    throws(() => { call(it2, st2, 0); call(it2, st2, 1); }, 'invalid UTF-8 code', 'codes invalid');
    eqa(gm(s, lib('utf8.charpattern')), ['H', '\xC3\xA4', '\xE2\x82\xAC', '\xF0\x9F\x90\x84'], 'charpattern');
    eqa(call('utf8.len', ''), [0], 'utf8.len empty');
    eq(c1('utf8.char'), '', 'utf8.char none');
    eqa(call('utf8.len', '\xC0\x80'), [undefined, 1], 'overlong rejected');
  }

  // ======================================================================== buffer
  {
    const b = c1('buffer.create', 16);
    eq(c1('type', b), 'buffer', 'buffer type');
    eq(c1('buffer.len', b), 16, 'buffer.len');
    call('buffer.writeu8', b, 0, 255);
    eq(c1('buffer.readu8', b, 0), 255, 'u8');
    eq(c1('buffer.readi8', b, 0), -1, 'i8');
    call('buffer.writei16', b, 2, -2);
    eq(c1('buffer.readi16', b, 2), -2, 'i16');
    eq(c1('buffer.readu16', b, 2), 65534, 'u16');
    call('buffer.writeu32', b, 4, 0xDEADBEEF);
    eq(c1('buffer.readu32', b, 4), 0xDEADBEEF, 'u32');
    eq(c1('buffer.readu8', b, 4), 0xEF, 'little endian');
    call('buffer.writef64', b, 8, 0.1);
    eq(c1('buffer.readf64', b, 8), 0.1, 'f64');
    call('buffer.writef32', b, 0, 0.5);
    eq(c1('buffer.readf32', b, 0), 0.5, 'f32');
    call('buffer.writeu8', b, 0, 256 + 7);
    eq(c1('buffer.readu8', b, 0), 7, 'u8 wraps');
    throws(() => call('buffer.readu32', b, 14), 'out of bounds', 'buffer bounds');
    throws(() => call('buffer.readu8', b, -1), 'out of bounds', 'buffer negative offset');
    const s = c1('buffer.fromstring', 'hi\x00\xFF');
    eq(c1('buffer.tostring', s), 'hi\x00\xFF', 'fromstring/tostring');
    eq(c1('buffer.readstring', s, 1, 2), 'i\x00', 'readstring');
    call('buffer.writestring', b, 0, 'abc');
    eq(c1('buffer.readstring', b, 0, 3), 'abc', 'writestring');
    call('buffer.fill', b, 0, 120, 2);
    eq(c1('buffer.readstring', b, 0, 3), 'xxc', 'fill');
    const b2 = c1('buffer.create', 4);
    call('buffer.copy', b2, 1, s, 0, 2);
    eq(c1('buffer.tostring', b2), '\x00hi\x00', 'copy');
    call('buffer.writebits', b2, 0, 4, 0xA);
    eq(c1('buffer.readbits', b2, 0, 4), 0xA, 'bits');
  }

  // ======================================================================== Lune modules
  const req = (name) => rt.require(npath.join(projectRoot, 'x.luau'), name);
  {
    const serde = req('@lune/serde');
    const enc = (v, p) => rt.call(serde.get('encode'), ['json', v, p])[0];
    const dec = (s) => rt.call(serde.get('decode'), ['json', s])[0];
    eq(enc(T([1, 2, 3])), '[1,2,3]', 'json array');
    eq(enc(T([], { b: T([true, false]), a: 1 })), '{"a":1,"b":[true,false]}', 'json object sorted keys');
    eq(enc(T([1, T([], { x: 'y' })])), '[1,{"x":"y"}]', 'json nested');
    eq(enc('a"b\n\\\x01'), '"a\\"b\\n\\\\\\u0001"', 'json string escapes');
    eq(enc('caf\xC3\xA9'), '"caf\xC3\xA9"', 'json utf8 bytes pass through');
    eq(enc(0.1), '0.1', 'json float');
    eq(enc(1e20), '100000000000000000000', 'json big int');
    eq(enc(-5), '-5', 'json negative');
    eq(enc(T()), '{}', 'json empty table');
    eq(enc(T([1], { k: 2 })), '{"1":1,"k":2}', 'json mixed table');
    eq(enc(T([1, 2]), true), '[\n  1,\n  2\n]', 'json pretty array');
    eq(enc(T([], { a: T([1]) }), true), '{\n  "a": [\n    1\n  ]\n}', 'json pretty nested');
    throws(() => enc(T([lib('print')])), 'cannot serialize', 'json function error');
    { const cyc = T(); cyc.set('self', cyc); throws(() => enc(cyc), 'recursive', 'json cycle error'); }
    const d = dec('{"x":[1,2,{"y":null}],"s":"\\u00e9\\ud83d\\ude00","n":1.5e3,"t":true,"e":"","neg":-0.25}');
    eq(d.get('s'), '\xC3\xA9\xF0\x9F\x98\x80', 'json \\u decode to utf8 bytes');
    eq(d.get('n'), 1500, 'json number');
    eq(d.get('t'), true, 'json true');
    eq(d.get('e'), '', 'json empty string');
    eq(d.get('neg'), -0.25, 'json negative float');
    eq(d.get('x').get(2), 2, 'json array element');
    eq(d.get('x').get(3).get('y'), undefined, 'json null -> nil');
    eq(dec('"caf\xC3\xA9"'), 'caf\xC3\xA9', 'json raw utf8 bytes');
    eq(dec(' [ ] ').length(), 0, 'json empty array');
    eq(dec('{"1":"a"}').get('1'), 'a', 'json numeric-looking keys stay strings');
    throws(() => dec('{"a":}'), 'failed to decode json', 'json syntax error');
    throws(() => dec('[1,2'), 'failed to decode json', 'json truncated');
    throws(() => dec('[1] x'), 'trailing', 'json trailing garbage');
    throws(() => rt.call(serde.get('encode'), ['toml', T()]), 'not supported', 'serde other format');
    const src = T([1, 'two', T([], { three: 3, four: T([4.5, false]) })], {});
    eq(enc(dec(enc(src))), enc(src), 'json round trip');
    eq(dec(enc('\x00\x1f\x7f\xFF')), '\x00\x1f\x7f\xFF', 'json control chars round trip');
  }
  {
    const luau = req('@lune/luau');
    const load = (s, o) => rt.call(luau.get('load'), o === undefined ? [s] : [s, o])[0];
    const compile = (s) => rt.call(luau.get('compile'), [s])[0];
    ok(typeof compile('--js: return []') === 'string', 'luau.compile ok');
    throws(() => compile('local = = 1'), undefined, 'luau.compile syntax error throws');
    const msg = errOf(() => compile('local = = 1'));
    ok(typeof msg === 'string' && msg.length > 5 && !/\bat \w+ \(/.test(msg), 'luau.compile error is readable', show(msg));
    const env = T([], { foo: 42 });
    const realLua = kind !== 'fake';
    const srcEnv = realLua ? 'return foo, print ~= nil, string ~= nil' : "--js: return [rt.index(env, 'foo'), rt.index(env, 'print') !== undefined, rt.index(env, 'string') !== undefined]";
    eqa(rt.call(load(srcEnv, T([], { environment: env })), []), [42, true, true], 'luau.load environment + injected globals');
    eqa(rt.call(load(srcEnv, T([], { environment: env, injectGlobals: false })), []), [42, false, false], 'luau.load injectGlobals=false');
    const srcSet = realLua ? 'bar = 7 return bar' : "--js: rt.setindex(env, 'bar', 7); return [rt.index(env, 'bar')]";
    eqa(rt.call(load(srcSet, T([], { environment: env })), []), [7], 'luau.load global write');
    eq(env.get('bar'), undefined, 'global writes stay in the chunk env');
    const menv = T();
    call('setmetatable', menv, T([], { __index: fn((_, k) => 'dyn:' + k) }));
    const srcDyn = realLua ? 'return zork' : "--js: return [rt.index(env, 'zork')]";
    eqa(rt.call(load(srcDyn, T([], { environment: menv })), []), ['dyn:zork'], 'luau.load honours environment metatable');
    const srcName = realLua ? 'error("x")' : "--js: throw new rt.LuaError('chunk ' + 'x')";
    const r = rt.call(lib('pcall'), [load(srcName, T([], { debugName: 'myChunk' }))]);
    ok(r[0] === false, 'luau.load debugName chunk error', show(r[1]));
    if (realLua) ok(String(r[1]).includes('myChunk'), 'debugName appears in error', show(r[1]));
  }
  {
    const pm = req('@lune/process');
    eqa(arrOf(pm.get('args')), ['a', '\xC3\xA9', '--x'], 'process.args as bytes');
    ok(['windows', 'linux', 'macos'].includes(pm.get('os')), 'process.os');
    ok(typeof pm.get('arch') === 'string', 'process.arch');
    ok(/[\\/]$/.test(pm.get('cwd')), 'process.cwd trailing separator');
    process.env.LUAU_NODE_TEST = 'vé';
    eq(rt.index(pm.get('env'), 'LUAU_NODE_TEST'), 'v\xC3\xA9', 'process.env read bytes');
    rt.setindex(pm.get('env'), 'LUAU_NODE_TEST', 'w');
    eq(process.env.LUAU_NODE_TEST, 'w', 'process.env write');
    delete process.env.LUAU_NODE_TEST;
    eq(rt.index(pm.get('env'), 'LUAU_NODE_TEST'), undefined, 'process.env missing');
  }
  {
    const st = req('@lune/stdio');
    out = '';
    rt.call(st.get('write'), ['hey\xC3\xA9']);
    eq(out, 'hey\xC3\xA9', 'stdio.write');
    errOut = '';
    rt.call(st.get('ewrite'), ['oops']);
    eq(errOut, 'oops', 'stdio.ewrite');
    eq(rt.call(st.get('color'), ['red'])[0], '\x1b[31m', 'stdio.color');
    eq(rt.call(st.get('style'), ['bold'])[0], '\x1b[1m', 'stdio.style');
    throws(() => rt.call(st.get('color'), ['mauve']), 'invalid color', 'stdio.color invalid');
    eq(rt.call(st.get('format'), [1, 'a', undefined])[0], '1 a nil', 'stdio.format');
  }
  {
    const dtm = req('@lune/datetime');
    const d0 = rt.call(dtm.get('fromUnixTimestamp'), [0])[0];
    eq(rt.call(rt.index(d0, 'toIsoDate'), [d0])[0], '1970-01-01T00:00:00Z', 'datetime toIsoDate');
    const now = rt.call(dtm.get('now'), [])[0];
    ok(Math.abs(now.get('unixTimestampMillis') - Date.now()) < 5000, 'datetime.now millis');
    eq(now.get('unixTimestamp'), Math.floor(now.get('unixTimestampMillis') / 1000), 'datetime.now seconds');
    const u = rt.call(rt.index(d0, 'toUniversalTime'), [d0])[0];
    eqa([u.get('year'), u.get('month'), u.get('day'), u.get('hour')], [1970, 1, 1, 0], 'datetime toUniversalTime');
    const iso = rt.call(dtm.get('fromIsoDate'), ['2024-03-05T06:07:08Z'])[0];
    eq(iso.get('unixTimestamp'), Date.UTC(2024, 2, 5, 6, 7, 8) / 1000, 'datetime fromIsoDate');
    eq(rt.call(rt.index(iso, 'formatUniversalTime'), [iso, '%Y/%m/%d'])[0], '2024/03/05', 'datetime format');
    eq(c1('typeof', iso), 'DateTime', 'datetime typeof');
  }
  {
    const fsm = req('@lune/fs');
    const dir = npath.join(here, '.tmp-stdlib-test');
    nfs.rmSync(dir, { recursive: true, force: true });
    const P = (p) => Buffer.from(dir, 'utf8').toString('latin1') + (p ? '/' + p : '');
    const F = (name, ...a) => rt.call(fsm.get(name), a);
    F('writeDir', P('sub/deeper'));
    ok(F('isDir', P('sub'))[0] === true, 'fs.writeDir / isDir');
    F('writeFile', P('sub/a.bin'), '\xC3\xA9\x00\xFF');
    eq(F('readFile', P('sub/a.bin'))[0], '\xC3\xA9\x00\xFF', 'fs read/write bytes');
    eq(nfs.readFileSync(npath.join(dir, 'sub/a.bin')).length, 4, 'fs wrote raw bytes');
    F('writeFile', P('sub/caf\xC3\xA9.txt'), 'x');
    ok(nfs.existsSync(npath.join(dir, 'sub', 'café.txt')), 'fs utf8 path');
    eqa(arrOf(F('readDir', P('sub'))[0]), ['a.bin', 'caf\xC3\xA9.txt', 'deeper'], 'fs.readDir');
    ok(F('isFile', P('sub/a.bin'))[0] === true && F('isFile', P('sub'))[0] === false, 'fs.isFile');
    eq(F('metadata', P('sub/a.bin'))[0].get('kind'), 'file', 'fs.metadata kind');
    eq(F('metadata', P('nope'))[0].get('exists'), false, 'fs.metadata missing');
    F('copy', P('sub/a.bin'), P('b.bin'));
    eq(F('readFile', P('b.bin'))[0], '\xC3\xA9\x00\xFF', 'fs.copy');
    throws(() => F('copy', P('sub/a.bin'), P('b.bin')), 'exists', 'fs.copy no overwrite');
    F('move', P('b.bin'), P('c.bin'));
    ok(!nfs.existsSync(npath.join(dir, 'b.bin')) && nfs.existsSync(npath.join(dir, 'c.bin')), 'fs.move');
    F('removeFile', P('c.bin'));
    ok(!nfs.existsSync(npath.join(dir, 'c.bin')), 'fs.removeFile');
    throws(() => F('readFile', P('missing.txt')), 'readFile failed', 'fs.readFile missing');
    throws(() => F('removeDir', P('sub/a.bin')), 'removeDir failed', 'fs.removeDir on file');
    F('removeDir', P(''));
    ok(!nfs.existsSync(dir), 'fs.removeDir recursive');
  }
  throws(() => req('@lune/roblox'), 'not available', '@lune/roblox absent');
  throws(() => req('@lune/net'), 'not available', '@lune/net absent');
  {
    const task = req('@lune/task');
    ok(task instanceof LuaTable && typeof task.get('spawn') === 'function', '@lune/task module');
    if (!co) throws(() => rt.call(task.get('wait'), [0]), '--co', 'task needs --co in sync mode');
  }

  // ======================================================================== Lua source tests (real runtime only)
  if (kind !== 'fake' && typeof rt.runString === 'function') {
    const lua = (src) => { out = ''; rt.runString(src, 'stdlib-test.luau'); return out; };
    const luaCases = [
      ['print(("%5.2f"):format(3.14159))', ' 3.14\n'],
      ['print(tostring(1e15), 2^53, 0.1, -0, 1/0, -1/0)', '1e+15\t9.007199254740992e+15\t0.1\t-0\tinf\t-inf\n'],
      ['local t = {} for w in ("a b c"):gmatch("%a") do t[#t+1] = w end print(table.concat(t, ","))', 'a,b,c\n'],
      ['local ok, e = pcall(error, "x", 0) print(ok, e)', 'false\tx\n'],
      ['local ok, e = pcall(function() error("boom") end) print(ok, (e:gsub("^.-:%d+: ", "")))', 'false\tboom\n'],
      ['print(select("#", nil, nil), select(-1, 1, 2, 3))', '2\t3\n'],
      ['print(math.round(-2.5), 7 // 2, -7 % 3, 7 % -3, 5.5 % 2)', '-3\t3\t2\t-2\t1.5\n'],
      ['local t = {5, 2, 8, 1} table.sort(t, function(a, b) return a > b end) print(table.concat(t, " "))', '8 5 2 1\n'],
      ['print(("hello world"):gsub("%w+", function(w) return w:upper() end))', 'HELLO WORLD\t2\n'],
      ['local t = table.freeze({1}) local ok, e = pcall(function() t[1] = 2 end) print(ok, e:find("readonly") ~= nil)', 'false\ttrue\n'],
      ['local luau = require("@lune/luau") local f = luau.load("return x + 1, type(print)", { environment = { x = 41 } }) print(f())', '42\tfunction\n'],
      ['local luau = require("@lune/luau") print(luau.load("return print", { environment = {}, injectGlobals = false })())', 'nil\n'],
      ['local luau = require("@lune/luau") print((pcall(luau.compile, "local = 1")))', 'false\n'],
      ['local serde = require("@lune/serde") print(serde.encode("json", {1, 2, {a = true}}))', '[1,2,{"a":true}]\n'],
      ['print(xpcall(function() error("e", 0) end, function(m) return "handled:" .. m end))', 'false\thandled:e\n'],
      ['print(string.format("%s", setmetatable({}, {__tostring = function() return "T!" end})))', 'T!\n'],
      ['local P = {} P.__lt = function(a, b) return a.v < b.v end local t = {} for _, v in {3, 1, 2} do t[#t+1] = setmetatable({v = v}, P) end table.sort(t) print(t[1].v, t[2].v, t[3].v)', '1\t2\t3\n'],
      ['print(tonumber("0x1F"), tonumber("  12  "), tonumber("1e"), tonumber("z", 36))', '31\t12\tnil\t35\n'],
      ['print(#"\\u{1F404}", utf8.len("h\\u{E9}"), string.byte("\\xff"))', '4\t2\t255\n'],
      ['local s = 0 for i, v in ipairs({1, 2, nil, 4}) do s += v end print(s)', '3\n'],
      ['print(string.rep("ab", 3, "-"))', 'ababab\n'],
      ['print(("x"):rep(3), ("abc"):sub(-2), ("%d"):format(3))', 'xxx\tbc\t3\n'],
      ['print(rawequal("a", "a"), rawlen({1, 2}), rawget(setmetatable({}, {__index = function() return 1 end}), "k"))', 'true\t2\tnil\n'],
      ['print(bit32.band(0xFF, 0x0F), bit32.lshift(1, 31), bit32.bnot(0))', '15\t2147483648\t4294967295\n'],
      ['print(os.date("!%Y-%m-%d", 0), type(os.time()), type(os.clock()))', '1970-01-01\tnumber\tnumber\n'],
      ['print(debug.traceback("msg"):sub(1, 3))', 'msg\n'],
      ['print(table.unpack({1, 2, 3}))', '1\t2\t3\n'],
      ['print(getmetatable("").__index == string)', 'true\n'],
      ['print(string.format("%q", "a\\nb"))', '"a\\\nb"\n'],
    ];
    if (co) luaCases.push(['local co = coroutine.wrap(function() pcall(function() coroutine.yield(1) end) return 2 end) print(co(), co())', '1\t2\n']);
    for (const [src, expected] of luaCases) {
      let got;
      try { got = lua(src); } catch (e) { got = 'THREW ' + (e && 'value' in e ? e.value : e && e.message); }
      eq(got, expected, `lua: ${src.slice(0, 70)}`);
    }
  }

  console.log(`RESULT [${label}] passed=${pass} failed=${fail}`);
  totalPass += pass;
  totalFail += fail;
}

if (which === 'fake' || which === 'both') await suite('fake', false);
if (which === 'real' || which === 'both') {
  if (!nfs.existsSync(realPath)) { console.log('real runtime missing: ' + realPath); totalFail++; }
  else {
    try { await suite('real', false); } catch (e) { console.log('FAIL [real] suite crashed: ' + (e && e.stack)); totalFail++; }
    try { await suite('real', true); } catch (e) { console.log('FAIL [real --co] suite crashed: ' + (e && e.stack)); totalFail++; }
  }
}
console.log(`RESULT passed=${totalPass} failed=${totalFail}`);
process.exitCode = totalFail ? 1 : 0;
