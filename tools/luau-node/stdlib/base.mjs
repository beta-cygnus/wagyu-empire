// base.mjs (L) — shared helpers for the standard library plus the base globals
// (print warn error assert pcall xpcall select type typeof tostring tonumber next pairs ipairs
//  rawget rawset rawequal rawlen setmetatable getmetatable unpack newproxy gcinfo collectgarbage _G _VERSION).
import { numberToString } from './lformat.mjs';

const KEY = Symbol.for('luau-node.stdlib.helpers');

// ------------------------------------------------------------------ arithmetic helpers for the runtime
// Luau: luai_nummod(a, b) = a - floor(a / b) * b ; luai_numidiv(a, b) = floor(a / b)
export const luaMod = (a, b) => a - Math.floor(a / b) * b;
export const luaIdiv = (a, b) => Math.floor(a / b);

// ------------------------------------------------------------------ tonumber core
function isWs(c) { return c === 32 || (c >= 9 && c <= 13); }

// Luau luaO_str2d: optional surrounding whitespace, decimal (strtod incl. inf/nan), 0x hex, 0b binary.
export function str2number(s) {
  let i = 0, j = s.length;
  while (i < j && isWs(s.charCodeAt(i))) i++;
  while (j > i && isWs(s.charCodeAt(j - 1))) j--;
  if (i >= j) return undefined;
  let t = s.slice(i, j);
  // hex / binary without sign (strtoull path); hex with sign goes through strtod (C99 hex) — same result for integers
  let neg = false, body = t;
  if (body[0] === '-' || body[0] === '+') { neg = body[0] === '-'; body = body.slice(1); }
  if (body.length > 2 && body[0] === '0' && (body[1] === 'x' || body[1] === 'X')) {
    const h = body.slice(2);
    if (/^[0-9a-fA-F]+$/.test(h)) {
      let v = h.length <= 13 ? parseInt(h, 16) : Number(BigInt('0x' + h));
      if (t[0] === '0' && v > 18446744073709551615) v = 18446744073709551615; // strtoull saturates
      return neg ? -v : v;
    }
    // unsigned form goes through strtoull (stops at '.'/'p' -> garbage); signed form is a C99 strtod hex float
    if (t[0] === '0') return undefined;
    const m = /^([0-9a-fA-F]*)(?:\.([0-9a-fA-F]*))?(?:[pP]([+-]?\d+))?$/.exec(h);
    if (!m || (m[1] === '' && !m[2])) return undefined;
    let v = 0;
    for (const ch of m[1]) v = v * 16 + parseInt(ch, 16);
    let scale = 1 / 16;
    for (const ch of m[2] || '') { v += parseInt(ch, 16) * scale; scale /= 16; }
    if (m[3] !== undefined) v *= Math.pow(2, +m[3]);
    return neg ? -v : v;
  }
  if (t.length > 2 && t[0] === '0' && (t[1] === 'b' || t[1] === 'B')) {
    const b = t.slice(2);
    if (!/^[01]+$/.test(b)) return undefined;
    return b.length <= 52 ? parseInt(b, 2) : Number(BigInt('0b' + b));
  }
  if (/^[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?$/.test(t)) return Number(t);
  const low = body.toLowerCase();
  if (low === 'inf' || low === 'infinity') return neg ? -Infinity : Infinity;
  if (low === 'nan') return NaN;
  return undefined;
}

// strtoull(s, base) semantics used by tonumber(s, base) for base ~= 10
export function strtoull(s, base) {
  let i = 0;
  const n = s.length;
  while (i < n && isWs(s.charCodeAt(i))) i++;
  let neg = false;
  if (s[i] === '+' || s[i] === '-') { neg = s[i] === '-'; i++; }
  if (base === 16 && s[i] === '0' && (s[i + 1] === 'x' || s[i + 1] === 'X') && /[0-9a-fA-F]/.test(s[i + 2] || '')) i += 2;
  let v = 0n, any = false;
  const B = BigInt(base);
  for (; i < n; i++) {
    const c = s.charCodeAt(i);
    let d;
    if (c >= 48 && c <= 57) d = c - 48;
    else if (c >= 97 && c <= 122) d = c - 87;
    else if (c >= 65 && c <= 90) d = c - 55;
    else break;
    if (d >= base) break;
    v = v * B + BigInt(d);
    any = true;
  }
  if (!any) return undefined;
  while (i < n && isWs(s.charCodeAt(i))) i++;
  if (i !== n) return undefined;
  if (v > 0xFFFFFFFFFFFFFFFFn) v = 0xFFFFFFFFFFFFFFFFn;
  // Lua 5.4 / Luau-style: a leading '-' negates (raw strtoull would wrap to 2^64 - n)
  return neg ? -Number(v) : Number(v);
}

// ------------------------------------------------------------------ helpers
export function helpers(rt) {
  if (rt[KEY]) return rt[KEY];
  const LuaTable = rt.LuaTable || rt.G.constructor;
  let LuaError = rt.LuaError;
  if (!LuaError) {
    try { rt.error('probe', 0); } catch (e) { LuaError = e.constructor; }
  }
  const h = {};
  h.LuaTable = LuaTable;
  h.LuaError = LuaError;
  h.numberToString = numberToString;
  // True when the builtin raising an error was called directly by pcall/xpcall (a C function in real Luau),
  // in which case luaL_error adds no "chunk:line:" position. Only consulted on the error path.
  h.calledFromBuiltin = () => {
    const st = (new Error().stack || '').split('\n');
    for (let i = 2; i < st.length; i++) {
      const l = st[i];
      if (l.includes('@@luau') || /\.luau?:\d+/.test(l)) return false;
      if (/\bx?pcall\b/.test(l) && /base\.mjs/.test(l)) return true;
    }
    return false;
  };
  h.err = (msg) => {
    if (h.calledFromBuiltin()) throw makeErr(msg);
    rt.error(msg);
    throw makeErr(msg);
  };
  function makeErr(value) {
    let e;
    try { e = new LuaError(value); } catch { e = new Error(String(value)); }
    e.value = value;
    return e;
  }
  h.makeErr = makeErr;
  h.throwValue = (value) => { throw makeErr(value); };
  h.typeName = (v) => {
    const t = rt.type(v);
    if (t === 'userdata') { const n = rt.typeof(v); if (typeof n === 'string') return n; }
    return t;
  };
  h.argErr = (n, fname, msg) => h.err(`invalid argument #${n} to '${fname}' (${msg})`);
  h.typeErr = (args, n, fname, expected) => {
    if (n > args.length) h.err(`missing argument #${n} to '${fname}' (${expected} expected)`);
    h.err(`invalid argument #${n} to '${fname}' (${expected} expected, got ${h.typeName(args[n - 1])})`);
  };
  h.isTable = (v) => v instanceof LuaTable;
  h.checkTable = (args, n, fname) => {
    const v = args[n - 1];
    if (v instanceof LuaTable) return v;
    h.typeErr(args, n, fname, 'table');
  };
  h.checkNum = (args, n, fname) => {
    const v = args[n - 1];
    if (typeof v === 'number') return v;
    if (typeof v === 'string') { const x = str2number(v); if (x !== undefined) return x; }
    h.typeErr(args, n, fname, 'number');
  };
  h.optNum = (args, n, fname, def) => (args[n - 1] === undefined ? def : h.checkNum(args, n, fname));
  h.toInt = (x) => {
    if (x !== x) return 0;
    if (x >= 2147483647) return 2147483647;
    if (x <= -2147483648) return -2147483648;
    return Math.trunc(x);
  };
  h.checkInt = (args, n, fname) => h.toInt(h.checkNum(args, n, fname));
  h.optInt = (args, n, fname, def) => (args[n - 1] === undefined ? def : h.checkInt(args, n, fname));
  h.checkStr = (args, n, fname) => {
    const v = args[n - 1];
    if (typeof v === 'string') return v;
    if (typeof v === 'number') return numberToString(v);
    h.typeErr(args, n, fname, 'string');
  };
  h.optStr = (args, n, fname, def) => (args[n - 1] === undefined ? def : h.checkStr(args, n, fname));
  h.checkFunc = (args, n, fname) => {
    const v = args[n - 1];
    if (typeof v === 'function') return v;
    h.typeErr(args, n, fname, 'function');
  };
  h.truthy = (v) => v !== undefined && v !== false;
  h.newTable = () => new LuaTable();
  h.tbl = (arr) => {
    const t = new LuaTable();
    for (let i = 0; i < arr.length; i++) t.set(i + 1, arr[i]);
    return t;
  };
  h.dict = (obj) => {
    const t = new LuaTable();
    for (const k of Object.keys(obj)) if (obj[k] !== undefined) t.set(k, obj[k]);
    return t;
  };
  h.checkWritable = (t) => { if (t.frozen) h.err('attempt to modify a readonly table'); };
  h.tostr = (v) => (typeof v === 'number' ? numberToString(v) : typeof v === 'string' ? v : rt.tostring(v));
  h.tostrG = function* (v) {
    if (typeof v === 'string') return v;
    if (typeof v === 'number') return numberToString(v);
    if (v === undefined) return 'nil';
    if (typeof v === 'boolean') return v ? 'true' : 'false';
    const s = yield* rt.tostringg(v);
    return s;
  };
  // output streams: bytes (latin1 JS string) to the runtime hook or the process stream
  h.stdout = (bytes) => {
    const f = typeof rt.stdout === 'function' ? rt.stdout : rt.opts && typeof rt.opts.stdout === 'function' ? rt.opts.stdout : null;
    if (f) f(bytes); else process.stdout.write(Buffer.from(bytes, 'latin1'));
  };
  h.stderr = (bytes) => {
    const f = typeof rt.stderr === 'function' ? rt.stderr : rt.opts && typeof rt.opts.stderr === 'function' ? rt.opts.stderr : null;
    if (f) f(bytes); else process.stderr.write(Buffer.from(bytes, 'latin1'));
  };
  // converting a caught JS exception into a Lua error value
  h.errorValue = (e) => {
    if (e instanceof LuaError || (e && typeof e === 'object' && 'value' in e && e.constructor && e.constructor.name === 'LuaError')) return e.value;
    if (e instanceof RangeError && /call stack/i.test(e.message)) return 'stack overflow';
    if (e && e.message !== undefined) return 'internal error: ' + e.message;
    return String(e);
  };
  h.uncatchable = (e) => !!(e && typeof e === 'object' && (e.$uncatchable || e.luaUncatchable || e.$noCatch));
  // call a Lua value synchronously or as generator
  h.callg = (f, args) => rt.callg(f, args);
  rt[KEY] = h;
  return h;
}

// ------------------------------------------------------------------ base library
class FallbackUserdata { constructor(mt) { this.metatable = mt || null; } }

export function install(rt) {
  const h = helpers(rt);
  const G = rt.G;
  const { LuaTable } = h;
  const def = (name, fn) => G.set(name, fn);

  def('print', rt.gen(function* print(...args) {
    const parts = new Array(args.length);
    for (let i = 0; i < args.length; i++) parts[i] = yield* h.tostrG(args[i]);
    h.stdout(parts.join('\t') + '\n');
  }));

  def('warn', rt.gen(function* warn(...args) {
    const parts = new Array(args.length);
    for (let i = 0; i < args.length; i++) parts[i] = yield* h.tostrG(args[i]);
    h.stderr(parts.join(' ') + '\n');
  }));

  def('error', function error(...args) {
    const v = args[0];
    const level = args.length >= 2 ? h.checkInt(args, 2, 'error') : 1;
    if (typeof v === 'string' && level > 0 && !(level === 1 && h.calledFromBuiltin())) {
      rt.error(v, level);
    }
    throw h.makeErr(v);
  });

  def('assert', function assert(...args) {
    if (args.length === 0) h.typeErr(args, 1, 'assert', 'value');
    const v = args[0];
    if (v !== undefined && v !== false) return args;
    if (args.length < 2) h.err('assertion failed!');
    throw h.makeErr(args[1]);
  });

  def('pcall', rt.gen(function* pcall(...args) {
    if (args.length === 0) h.typeErr(args, 1, 'pcall', 'value');
    const f = args[0];
    try {
      const r = yield* rt.callg(f, args.slice(1));
      return [true, ...(r || [])];
    } catch (e) {
      if (h.uncatchable(e)) throw e;
      return [false, h.errorValue(e)];
    }
  }));

  def('xpcall', rt.gen(function* xpcall(...args) {
    if (args.length < 2) h.typeErr(args, 2, 'xpcall', 'function');
    const f = args[0], handler = args[1];
    try {
      const r = yield* rt.callg(f, args.slice(2));
      return [true, ...(r || [])];
    } catch (e) {
      if (h.uncatchable(e)) throw e;
      const ev = h.errorValue(e);
      try {
        const hr = yield* rt.callg(handler, [ev]);
        return [false, ...(hr || [])];
      } catch (e2) {
        if (h.uncatchable(e2)) throw e2;
        return [false, h.errorValue(e2)];
      }
    }
  }));

  def('select', function select(...args) {
    const n = args[0];
    const count = args.length - 1;
    if (n === '#') return [count];
    let i = h.checkInt(args, 1, 'select');
    if (i < 0) i = count + i + 1;
    else if (i === 0) h.argErr(1, 'select', 'index out of range');
    if (i < 1) h.argErr(1, 'select', 'index out of range');
    return args.slice(i);
  });

  def('type', function type(...args) {
    if (args.length === 0) h.typeErr(args, 1, 'type', 'value');
    return [rt.type(args[0])];
  });
  def('typeof', function typeof_(...args) {
    if (args.length === 0) h.typeErr(args, 1, 'typeof', 'value');
    return [rt.typeof(args[0])];
  });

  def('tostring', rt.gen(function* tostring(...args) {
    if (args.length === 0) h.typeErr(args, 1, 'tostring', 'value');
    return [yield* h.tostrG(args[0])];
  }));

  def('tonumber', function tonumber(...args) {
    const v = args[0];
    if (args.length === 0) h.typeErr(args, 1, 'tonumber', 'value');
    const base = args[1] === undefined ? 10 : h.checkInt(args, 2, 'tonumber');
    if (base === 10) {
      if (typeof v === 'number') return [v];
      if (typeof v === 'string') return [str2number(v)];
      return [undefined];
    }
    if (!(base >= 2 && base <= 36)) h.argErr(2, 'tonumber', 'base out of range');
    const s = h.checkStr(args, 1, 'tonumber');
    return [strtoull(s, base)];
  });

  const next = function next(...args) {
    const t = h.checkTable(args, 1, 'next');
    const r = t.next(args[1]);
    return r === undefined ? [undefined] : r;
  };
  def('next', next);

  def('pairs', function pairs(...args) {
    const t = args[0];
    if (!(t instanceof LuaTable)) h.typeErr(args, 1, 'pairs', 'table');
    return [next, t, undefined];
  });

  const inext = function ipairsIterator(t, i) {
    i = i + 1;
    const v = t.get(i);
    return v === undefined ? [undefined] : [i, v];
  };
  def('ipairs', function ipairs(...args) {
    const t = args[0];
    if (!(t instanceof LuaTable)) h.typeErr(args, 1, 'ipairs', 'table');
    return [inext, t, 0];
  });

  def('rawget', function rawget(...args) {
    const t = h.checkTable(args, 1, 'rawget');
    const k = args[1];
    if (k === undefined || k !== k) return [undefined];
    return [t.get(k)];
  });
  def('rawset', function rawset(...args) {
    const t = h.checkTable(args, 1, 'rawset');
    if (args.length < 2) h.typeErr(args, 2, 'rawset', 'value');
    if (args.length < 3) h.typeErr(args, 3, 'rawset', 'value');
    h.checkWritable(t);
    const k = args[1];
    if (k === undefined) h.err('table index is nil');
    if (k !== k) h.err('table index is NaN');
    t.set(k, args[2]);
    return [t];
  });
  def('rawequal', function rawequal(...args) {
    if (args.length < 2) h.typeErr(args, args.length + 1, 'rawequal', 'value');
    return [args[0] === args[1]];
  });
  def('rawlen', function rawlen(...args) {
    const v = args[0];
    if (v instanceof LuaTable) return [v.length()];
    if (typeof v === 'string') return [v.length];
    h.typeErr(args, 1, 'rawlen', 'table or string');
  });

  def('setmetatable', function setmetatable(...args) {
    const t = h.checkTable(args, 1, 'setmetatable');
    const mt = args[1];
    if (mt !== undefined && !(mt instanceof LuaTable)) h.typeErr(args, 2, 'setmetatable', 'nil or table');
    if (args.length < 2) h.typeErr(args, 2, 'setmetatable', 'nil or table');
    if (t.metatable && t.metatable.get('__metatable') !== undefined) h.err('cannot change a protected metatable');
    h.checkWritable(t);
    t.metatable = mt === undefined ? null : mt;
    return [t];
  });
  def('getmetatable', function getmetatable(...args) {
    if (args.length === 0) h.typeErr(args, 1, 'getmetatable', 'value');
    const v = args[0];
    let mt = null;
    if (v instanceof LuaTable) mt = v.metatable;
    else if (typeof v === 'string') mt = rt.stringMeta || null;
    else if (v && typeof v === 'object' && 'metatable' in v) mt = v.metatable;
    if (!mt) return [undefined];
    const protectedMt = mt.get('__metatable');
    return [protectedMt !== undefined ? protectedMt : mt];
  });

  const unpack = function unpack(...args) {
    const t = h.checkTable(args, 1, 'unpack');
    const i = h.optInt(args, 2, 'unpack', 1);
    const j = args[2] === undefined ? t.length() : h.checkInt(args, 3, 'unpack');
    if (i > j) return [];
    const n = j - i + 1;
    if (n >= 8000 || n <= 0) h.err('too many results to unpack');
    const out = new Array(n);
    if (i === 1 && t.arr && t.arr.length >= j) {
      for (let k = 0; k < n; k++) out[k] = t.arr[k];
    } else {
      for (let k = 0; k < n; k++) out[k] = t.get(i + k);
    }
    return out;
  };
  def('unpack', unpack);
  h.unpack = unpack;

  def('newproxy', function newproxy(...args) {
    const withMeta = args[0];
    if (withMeta !== undefined && typeof withMeta !== 'boolean') h.typeErr(args, 1, 'newproxy', 'nil or boolean');
    const mt = withMeta ? new LuaTable() : null;
    if (typeof rt.newproxy === 'function') return [rt.newproxy(mt)];
    const UD = rt.LuaUserdata || FallbackUserdata;
    const u = new UD(mt);
    u.metatable = mt;
    return [u];
  });

  def('gcinfo', function gcinfo() { return [Math.floor(process.memoryUsage().heapUsed / 1024)]; });
  def('collectgarbage', function collectgarbage(...args) {
    const opt = args[0] === undefined ? 'collect' : h.checkStr(args, 1, 'collectgarbage');
    if (opt === 'count') return [process.memoryUsage().heapUsed / 1024];
    if (opt === 'collect') return [0];
    h.err("collectgarbage must be called with 'count' or 'collect'");
  });

  def('_G', G);
  def('_VERSION', 'Luau');

  if (G.get('require') === undefined && typeof rt.require === 'function') {
    def('require', function require(...args) {
      const spec = args[0];
      if (typeof spec !== 'string') h.typeErr(args, 1, 'require', 'string');
      return [rt.require(rt.currentFile ? rt.currentFile() : undefined, spec)];
    });
  }
}
