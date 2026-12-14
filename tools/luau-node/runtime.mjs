// runtime.mjs (E) — value model and runtime core for luau-node (HEADLESS_FRAME 3.3).
//
// Value model: nil = undefined, boolean, number, string (byte string: one UTF-16 unit per byte),
// LuaTable, JS function (generator function flagged fn.$gen = true in --co mode), LuaUserdata,
// LuaThread, LuaBuffer.
//
// Calling convention (Lua functions AND builtins): f(...args) -> undefined | Array of results.
// Result arrays are shared read-only packs: never mutate an array you received from a call.
//
// LuaTable invariants (code touching .arr / .hash directly must keep them, or call t.normalize()):
//   * arr holds keys 1..arr.length; it may contain undefined holes but never a trailing undefined;
//   * hash (Map | null) never holds an integer key in 1..arr.length+1; values in hash are never undefined.
//   Consequently t.length() === t.arr.length is always a valid border.
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { createRequire } from 'node:module';
import { compileAst } from './compiler.mjs';
import { installLoader } from './loader.mjs';

const nodeRequire = createRequire(import.meta.url);
if (!(Error.stackTraceLimit >= 200)) Error.stackTraceLimit = 200;

// ------------------------------------------------------------------ identities / addresses
const ids = new WeakMap();
let nextId = 0;
export function objectId(o) {
  let id = ids.get(o);
  if (id === undefined) { id = ++nextId; ids.set(o, id); }
  return id;
}
export function addressOf(o) {
  return '0x' + (0x1a2b0000 + objectId(o) * 0x30).toString(16).padStart(16, '0');
}

// ------------------------------------------------------------------ --shuffle ordering
let SHUFFLE = null; // null = insertion order; otherwise a 32-bit seed
function mix32(x) {
  x = Math.imul(x ^ (x >>> 16), 0x85ebca6b);
  x = Math.imul(x ^ (x >>> 13), 0xc2b2ae35);
  return (x ^ (x >>> 16)) >>> 0;
}
function hkey(k) {
  switch (typeof k) {
    case 'string': {
      let h = 2166136261 ^ mix32(SHUFFLE ^ 0x9e3779b9); // verifier: mix the seed (a raw xor only permuted low bits)
      for (let i = 0; i < k.length; i++) { h ^= k.charCodeAt(i); h = Math.imul(h, 16777619); }
      return mix32(h);
    }
    case 'number': return mix32(hkey(String(k)) ^ 0x5bd1e995);
    case 'boolean': return mix32((k ? 0x27d4eb2d : 0x165667b1) ^ SHUFFLE);
    default: return mix32(objectId(k) * 0x9e3779b1 ^ SHUFFLE);
  }
}
export function shuffledKeys(map) {
  const ks = [...map.keys()];
  const hs = ks.map(hkey);
  const idx = ks.map((_, i) => i);
  idx.sort((a, b) => (hs[a] - hs[b]) || (a - b));
  return idx.map((i) => ks[i]);
}

// ------------------------------------------------------------------ chunk registry and Lua frames
const CHUNKS = []; // id -> { chunkName, names: [fnName|null], file: absPath|null }
const FRAME_RE = /^\s*at (?:(.*?) \()?@@luau\/(\d+):(\d+):(\d+)\)?$/;

export function luaFrames(stack) {
  const out = [];
  if (typeof stack !== 'string') return out;
  for (const ln of stack.split('\n')) {
    if (ln.indexOf('@@luau/') < 0) continue;
    const m = FRAME_RE.exec(ln);
    if (!m) continue;
    const ch = CHUNKS[+m[2]];
    if (!ch) continue;
    const fm = m[1] ? /\$f(\d+)/.exec(m[1]) : null;
    const fidx = fm ? +fm[1] : -1;
    out.push({ chunk: ch, source: ch.chunkName, file: ch.file, line: +m[3], name: fidx >= 0 ? ch.names[fidx] || null : null, fidx });
  }
  return out;
}
function framesHere() { return luaFrames(new Error().stack); }
export function formatFrames(frames) {
  let s = '';
  for (const f of frames) s += `${f.source}:${f.line}${f.name ? ' function ' + f.name : ''}\n`;
  return s;
}
/** "chunk:line: " of the level-th Lua frame on the current stack (level 1 = innermost), or "". */
export function where(level = 1) {
  const f = framesHere()[level - 1];
  return f ? `${f.source}:${f.line}: ` : '';
}
// Verifier fix: levels as Luau counts them. Builtins ("C functions") are invisible to luaFrames(), so
// `pcall(error, "x")` or `error("x", 2)` from a function that pcall called directly got the position of an
// unrelated outer Lua frame. callerLevels() walks the JS stack of a running builtin and returns, from level 1
// (its caller) upwards, either a Lua frame or null (a C function). A run of JS frames between two Lua frames
// counts as one C level when it contains a library frame (stdlib/ or lune/); runtime.mjs plumbing alone
// (metamethod dispatch) does not, like the Luau VM calling metamethods directly. A coroutine boundary ends it.
const LIB_FRAME_RE = /[\\/](?:stdlib|lune)[\\/][^\\/:]+\.mjs:/;
const PLUMB_FRAME_RE = /\bat (?:callgRaw|callRaw|rt\.callg|rt\.call)\b/;
const THREAD_FRAME_RE = /\bat rt\.resume\b/;
export function callerLevels(stack) {
  const out = [];
  if (typeof stack !== 'string') return out;
  let first = true, plumb = false, cAbove = false, pendingC = false;
  for (const ln of stack.split('\n')) {
    if (ln.indexOf('@@luau/') >= 0) {
      const fr = luaFrames(ln)[0];
      if (!fr) continue;
      if (first) { if (cAbove) out.push(null); first = false; }
      else if (pendingC) out.push(null);
      pendingC = false;
      out.push(fr);
      continue;
    }
    if (THREAD_FRAME_RE.test(ln)) break;
    if (first) { if (PLUMB_FRAME_RE.test(ln)) plumb = true; else if (plumb && LIB_FRAME_RE.test(ln)) cAbove = true; }
    else if (LIB_FRAME_RE.test(ln)) pendingC = true;
  }
  return out;
}
/** luaL_where(L, level) as seen from a running builtin: "chunk:line: " or "" when that level is C / absent. */
export function whereC(level = 1) {
  const f = callerLevels(new Error().stack)[level - 1];
  return f ? `${f.source}:${f.line}: ` : '';
}

// ------------------------------------------------------------------ errors
export class LuaError extends Error {
  constructor(value, traceback) {
    super(typeof value === 'string' ? value : rawTostring(value));
    this.value = value;
    if (traceback !== undefined) this._tb = traceback;
  }
  get luaTraceback() {
    if (this._tb === undefined) this._tb = formatFrames(luaFrames(this.stack));
    return this._tb;
  }
  set luaTraceback(v) { this._tb = v; }
}
/** Positioned runtime error ("chunk:line: msg") built from the innermost Lua frame. */
export function rterr(msg) {
  const e = new LuaError(msg);
  const f = luaFrames(e.stack)[0];
  if (f) { e.value = `${f.source}:${f.line}: ${msg}`; e.message = e.value; }
  return e;
}
/** Converts any caught JS exception to the Lua error value pcall should see. */
export function errorValue(e) {
  if (e instanceof LuaError) return e.value;
  if (e instanceof RangeError && /call stack/i.test(e.message)) return 'stack overflow';
  if (e && typeof e === 'object' && 'value' in e && e.constructor && e.constructor.name === 'LuaError') return e.value;
  if (e && e.message !== undefined) return 'internal error: ' + e.message;
  return String(e);
}

// ------------------------------------------------------------------ value classes
export class LuaUserdata { constructor(metatable = null) { this.metatable = metatable; } }
export class LuaBuffer { constructor(n) { this.data = new Uint8Array(n); } }
export class LuaThread {
  constructor(fn) { this.fn = fn; this.gen = null; this.status = 'suspended'; this.isMain = false; this.error = undefined; }
}

export class LuaTable {
  constructor(arr, hash) {
    this.arr = arr || [];
    this.hash = hash || null;
    this.metatable = null;
    this.frozen = false;
    this._ik = undefined; this._it = null; // next() iterator cache
    this._sk = null; this._sp = null;      // next() shuffled snapshot
  }
  get(k) {
    if (typeof k === 'number') {
      const a = this.arr;
      if (k >= 1 && k <= a.length && Number.isInteger(k)) return a[k - 1];
    }
    const h = this.hash;
    return h === null ? undefined : h.get(k);
  }
  set(k, v) {
    if (this.frozen) throw rterr('attempt to modify a readonly table');
    if (typeof k === 'number') {
      const a = this.arr, n = a.length;
      if (k >= 1 && k <= n + 1 && Number.isInteger(k)) {
        if (k <= n) {
          if (v === undefined && k === n) {
            let m = n - 1;
            while (m > 0 && a[m - 1] === undefined) m--;
            a.length = m;
          } else a[k - 1] = v;
          return;
        }
        if (v === undefined) return; // key n+1 never lives in the hash
        a.push(v);
        if (this.hash !== null && this.hash.size !== 0) this._migrate();
        return;
      }
      if (k !== k) throw rterr('table index is NaN');
    } else if (k === undefined) throw rterr('table index is nil');
    if (v === undefined) { if (this.hash !== null) this.hash.delete(k); return; }
    if (this.hash === null) this.hash = new Map();
    this.hash.set(k, v);
  }
  _migrate() {
    const a = this.arr, h = this.hash;
    let k = a.length + 1, v;
    while ((v = h.get(k)) !== undefined) { a.push(v); h.delete(k); k++; }
  }
  /** Restores the invariants after direct manipulation of arr / hash. */
  normalize() {
    const a = this.arr;
    let m = a.length;
    while (m > 0 && a[m - 1] === undefined) m--;
    a.length = m;
    if (this.hash !== null) {
      for (const [k, v] of this.hash) if (v === undefined) this.hash.delete(k);
      if (this.hash.size) this._migrate();
    }
  }
  length() { return this.arr.length; }
  /** Lua next: [k, v] | undefined. Array part 1..n first, then the hash part. */
  next(k) {
    const a = this.arr;
    let i;
    if (k === undefined) i = 0;
    else if (typeof k === 'number' && k >= 1 && k <= a.length && Number.isInteger(k)) i = k;
    else return this._nextHash(k, false);
    for (; i < a.length; i++) if (a[i] !== undefined) return [i + 1, a[i]];
    return this._nextHash(undefined, true);
  }
  _nextHash(k, fresh) {
    const h = this.hash;
    if (h === null || h.size === 0) {
      if (fresh || (typeof k === 'number' && Number.isInteger(k) && k >= 1) || (this._it !== null && this._ik === k) ||
          (this._sp !== null && this._sp.has(k))) { this._it = null; this._ik = undefined; return undefined; }
      throw rterr("invalid key to 'next'");
    }
    if (SHUFFLE !== null) {
      if (fresh || this._sk === null || !this._sp.has(k)) {
        if (!fresh && !h.has(k) && !(typeof k === 'number' && Number.isInteger(k) && k >= 1)) throw rterr("invalid key to 'next'");
        this._sk = shuffledKeys(h);
        this._sp = new Map(this._sk.map((kk, i) => [kk, i]));
      }
      let p = fresh ? 0 : (this._sp.has(k) ? this._sp.get(k) + 1 : 0);
      const ks = this._sk;
      for (; p < ks.length; p++) { const v = h.get(ks[p]); if (v !== undefined) return [ks[p], v]; }
      return undefined;
    }
    let it;
    if (fresh) it = h.entries();
    else if (this._it !== null && this._ik === k) it = this._it;
    else if (!h.has(k)) {
      // an array key that left the array part during traversal: continue with the hash part from the start
      if (typeof k === 'number' && Number.isInteger(k) && k >= 1) it = h.entries();
      else throw rterr("invalid key to 'next'");
    } else {
      it = h.entries();
      for (;;) { const r = it.next(); if (r.done) throw rterr("invalid key to 'next'"); if (r.value[0] === k) break; }
    }
    const r = it.next();
    if (r.done) { this._it = null; this._ik = undefined; return undefined; }
    this._it = it; this._ik = r.value[0];
    return [r.value[0], r.value[1]];
  }
}

// ------------------------------------------------------------------ primitive helpers
export function fmtNum(n) {
  if (n !== n) return 'nan';
  if (n === Infinity) return 'inf';
  if (n === -Infinity) return '-inf';
  if (n === 0) return Object.is(n, -0) ? '-0' : '0';
  return String(n);
}
let numberToString = fmtNum; // replaced by the stdlib's formatter when present

const WS_RE = /^[ \t\n\v\f\r]+|[ \t\n\v\f\r]+$/g;
const DEC_RE = /^[-+]?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?$/;
const HEX_RE = /^([-+]?)0[xX]([0-9a-fA-F]+)$/;
export function str2num(s) {
  const t = s.replace(WS_RE, '');
  if (t === '') return undefined;
  if (DEC_RE.test(t)) return Number(t);
  const m = HEX_RE.exec(t);
  if (m) { const v = parseInt(m[2], 16); return m[1] === '-' ? -v : v; }
  return undefined;
}
function tonumBase(v, base) {
  let s = typeof v === 'number' ? fmtNum(v) : v;
  if (typeof s !== 'string') return undefined;
  s = s.replace(WS_RE, '').toLowerCase();
  let neg = false;
  if (s[0] === '-') { neg = true; s = s.slice(1); }
  if (base === 16 && s.startsWith('0x')) s = s.slice(2);
  if (s === '') return undefined;
  let n = 0;
  for (const ch of s) { const d = parseInt(ch, 36); if (!(d < base)) return undefined; n = n * base + d; }
  return neg ? -n : n;
}
function isBuffer(v) { return v instanceof LuaBuffer || (v !== null && typeof v === 'object' && v.constructor && v.constructor.name === 'LuaBuffer'); }
export function luaType(v) {
  switch (typeof v) {
    case 'undefined': return 'nil';
    case 'boolean': return 'boolean';
    case 'number': return 'number';
    case 'string': return 'string';
    case 'function': return 'function';
  }
  if (v instanceof LuaTable) return 'table';
  if (v instanceof LuaThread) return 'thread';
  if (v === null) return 'nil';
  if (isBuffer(v)) return 'buffer';
  return 'userdata';
}
export function luaTypeof(v) {
  if (v instanceof LuaTable || v instanceof LuaUserdata) {
    const mt = v.metatable;
    if (mt) { const t = mt.get('__type'); if (typeof t === 'string') return t; }
  }
  return luaType(v);
}
export function rawTostring(v) {
  switch (typeof v) {
    case 'undefined': return 'nil';
    case 'boolean': return v ? 'true' : 'false';
    case 'number': return numberToString(v);
    case 'string': return v;
    case 'function': return 'function: ' + addressOf(v);
  }
  if (v === null) return 'nil';
  return luaType(v) + ': ' + addressOf(v);
}

const EMPTY = Object.freeze([]);
const PENDING = Symbol('luau-pending');
const P_POS = Symbol('pos');
const P_MULTI = Symbol('multi');
const first = (r) => (r === undefined ? undefined : r[0]);
const truthy1 = (r) => { const v = r === undefined ? undefined : r[0]; return v !== undefined && v !== false; };
const falsy1 = (r) => { const v = r === undefined ? undefined : r[0]; return v === undefined || v === false; };
const none = () => undefined;
const ARITH = {
  add: (a, b) => a + b, sub: (a, b) => a - b, mul: (a, b) => a * b, div: (a, b) => a / b,
  mod: (a, b) => a - Math.floor(a / b) * b, pow: (a, b) => Math.pow(a, b), idiv: (a, b) => Math.floor(a / b),
};

// ------------------------------------------------------------------ optional pieces (parser, stdlib, lune)
const pieces = { parser: undefined, stdlib: undefined, coroutine: undefined, lune: undefined };
const PIECE_PATHS = { parser: './parser.mjs', stdlib: './stdlib/index.mjs', coroutine: './stdlib/coroutine.mjs', lune: './lune/index.mjs' };
function piece(name) {
  if (pieces[name] === undefined) {
    try { pieces[name] = { mod: nodeRequire(PIECE_PATHS[name]) }; } catch (e) { pieces[name] = { err: e }; }
  }
  return pieces[name];
}
/** Optional async preloading (run.mjs uses it); createRuntime falls back to require(esm). */
export async function loadPieces() {
  for (const name of Object.keys(PIECE_PATHS)) {
    if (pieces[name] !== undefined && pieces[name].mod) continue;
    try { pieces[name] = { mod: await import(new URL(PIECE_PATHS[name], import.meta.url)) }; } catch (e) { pieces[name] = { err: e }; }
  }
}
function pieceErr(e) {
  if (!e) return 'unknown error';
  if (e.code === 'MODULE_NOT_FOUND' || e.code === 'ERR_MODULE_NOT_FOUND') return 'missing';
  return String(e.message || e).split('\n')[0];
}

// ------------------------------------------------------------------ the runtime
export function createRuntime(opts = {}) {
  const co = !!opts.co;
  SHUFFLE = opts.shuffle === undefined || opts.shuffle === null || opts.shuffle === false ? null : (Number(opts.shuffle) | 0);
  const root = path.resolve(opts.root || process.cwd());
  const G = new LuaTable();
  const stringMeta = new LuaTable();
  const rt = {
    co, opts, root, G, stringMeta, missing: [], args: Array.isArray(opts.args) ? opts.args : [],
    LuaTable, LuaError, LuaUserdata, LuaThread, LuaBuffer, PENDING,
    luaType, luaTypeof, fmtNum: (n) => numberToString(n), str2num, where, errorValue,
  };

  // ---------------- output streams (bytes = latin1 strings)
  let outBuf = '';
  const flushOut = () => {
    if (!outBuf) return;
    const b = Buffer.from(outBuf, 'latin1'); outBuf = '';
    writeAll(1, b);
  };
  rt.stdout = typeof opts.stdout === 'function' ? opts.stdout : (bytes) => { outBuf += bytes; if (outBuf.length > 65536) flushOut(); };
  rt.stderr = typeof opts.stderr === 'function' ? opts.stderr : (bytes) => { flushOut(); writeAll(2, Buffer.from(bytes, 'latin1')); };
  rt.flush = flushOut;

  // ---------------- pending metamethod calls (--co): an op returns PENDING, compiled code runs `yield* $run()`
  let pend = null;
  function* run() { const p = pend; pend = null; return yield* p(); }
  const yieldAcross = () => rterr('attempt to yield across metamethod/C-call boundary');
  function drive(v) {
    if (v !== PENDING) return v;
    const g = run();
    const r = g.next();
    if (!r.done) throw yieldAcross();
    return r.value;
  }

  // ---------------- metatables and calls
  function getmm(v, ev) {
    let mt;
    if (v instanceof LuaTable || v instanceof LuaUserdata) mt = v.metatable;
    else if (typeof v === 'string') mt = stringMeta;
    else return undefined;
    return mt === null || mt === undefined ? undefined : mt.get(ev);
  }
  function callableOf(f) {
    if (typeof f !== 'object' || f === null) return undefined;
    const mm = getmm(f, '__call');
    if (mm === undefined) return undefined;
    if (co) {
      const g = function* (...a) { return yield* callgRaw(mm, [f, ...a]); };
      g.$gen = true;
      return g;
    }
    return (...a) => callRaw(mm, [f, ...a]);
  }
  function callErr(f, mname, obj) {
    if (mname !== undefined && f === undefined) return rterr(`attempt to call missing method '${mname}' of ${luaTypeof(obj)}`);
    return rterr(`attempt to call a ${luaTypeof(f)} value`);
  }
  function wrapg(f) {
    const g = function* (...a) { return f(...a); };
    g.$gen = true;
    try { Object.defineProperty(f, '$g', { value: g, configurable: true }); } catch { /* frozen */ }
    return g;
  }
  // compiled-code call resolution: sync mode -> plain function; --co -> generator function
  const $fs = (f, m, o) => (typeof f === 'function' ? f : (callableOf(f) || throwIt(callErr(f, m, o))));
  const $fn = (f, m, o) => {
    if (typeof f === 'function') return f.$gen === true ? f : (f.$g || wrapg(f));
    return callableOf(f) || throwIt(callErr(f, m, o));
  };
  function throwIt(e) { throw e; }
  /** sync call, raw results (undefined | array) */
  function callRaw(f, args) {
    if (typeof f !== 'function') { const c = callableOf(f); if (c === undefined) throw callErr(f); f = c; }
    if (f.$gen === true) {
      const g = f(...args);
      const r = g.next();
      if (!r.done) throw yieldAcross();
      return r.value;
    }
    return f(...args);
  }
  function* callgRaw(f, args) {
    if (typeof f !== 'function') { const c = callableOf(f); if (c === undefined) throw callErr(f); f = c; }
    if (f.$gen === true) return yield* f(...args);
    return f(...args);
  }
  function callmm(f, args, post) {
    if (typeof f !== 'function') { const c = callableOf(f); if (c === undefined) throw callErr(f); f = c; }
    if (f.$gen === true) { pend = function* () { return post(yield* f(...args)); }; return PENDING; }
    return post(f(...args));
  }

  // ---------------- indexing
  const keyDesc = (k) => (typeof k === 'string' ? `'${k}'` : luaTypeof(k));
  function index(o, k) {
    if (o instanceof LuaTable) {
      const v = o.get(k);
      if (v !== undefined || o.metatable === null) return v;
      return indexMeta(o, k);
    }
    if (typeof o === 'string' || (o instanceof LuaUserdata && o.metatable !== null)) return indexMeta(o, k);
    throw rterr(`attempt to index ${luaTypeof(o)} with ${keyDesc(k)}`);
  }
  function indexMeta(o, k) {
    for (let depth = 0; depth < 100; depth++) {
      const h = getmm(o, '__index');
      if (h === undefined) {
        if (o instanceof LuaTable) return undefined;
        throw rterr(`attempt to index ${luaTypeof(o)} with ${keyDesc(k)}`);
      }
      if (typeof h === 'function') return callmm(h, [o, k], first);
      if (h instanceof LuaTable) {
        const v = h.get(k);
        if (v !== undefined || h.metatable === null) return v;
        o = h;
        continue;
      }
      return index(h, k);
    }
    throw rterr("'__index' chain too long; possible loop");
  }
  function setindex(o, k, v) {
    for (let depth = 0; depth < 100; depth++) {
      if (o instanceof LuaTable) {
        const mt = o.metatable;
        if (mt === null) { o.set(k, v); return; }
        const h = mt.get('__newindex');
        if (h === undefined || o.get(k) !== undefined) { o.set(k, v); return; }
        if (h instanceof LuaTable) { o = h; continue; }
        return callmm(h, [o, k, v], none);
      }
      if (o instanceof LuaUserdata && o.metatable !== null) {
        const h = o.metatable.get('__newindex');
        if (h === undefined) break;
        if (h instanceof LuaTable || h instanceof LuaUserdata) { o = h; continue; }
        return callmm(h, [o, k, v], none);
      }
      break;
    }
    if (o instanceof LuaTable || o instanceof LuaUserdata) {
      if (o instanceof LuaTable) throw rterr("'__newindex' chain too long; possible loop");
    }
    throw rterr(`attempt to index ${luaTypeof(o)} with ${keyDesc(k)}`);
  }

  // ---------------- arithmetic / comparison / concat / length
  function tonum(v) { return typeof v === 'number' ? v : typeof v === 'string' ? str2num(v) : undefined; }
  function arithErr(op, a, b) {
    const t1 = luaTypeof(a), t2 = luaTypeof(b);
    if (op === 'unm' || t1 === t2) return rterr(`attempt to perform arithmetic (${op}) on ${t1}`);
    return rterr(`attempt to perform arithmetic (${op}) on ${t1} and ${t2}`);
  }
  function arith(op, a, b) {
    const x = tonum(a), y = tonum(b);
    if (x !== undefined && y !== undefined) return ARITH[op](x, y);
    const ev = '__' + op;
    let mm = getmm(a, ev);
    if (mm === undefined) mm = getmm(b, ev);
    if (mm !== undefined) return callmm(mm, [a, b], first);
    throw arithErr(op, a, b);
  }
  const $add = (a, b) => (typeof a === 'number' && typeof b === 'number' ? a + b : arith('add', a, b));
  const $sub = (a, b) => (typeof a === 'number' && typeof b === 'number' ? a - b : arith('sub', a, b));
  const $mul = (a, b) => (typeof a === 'number' && typeof b === 'number' ? a * b : arith('mul', a, b));
  const $div = (a, b) => (typeof a === 'number' && typeof b === 'number' ? a / b : arith('div', a, b));
  const $mod = (a, b) => (typeof a === 'number' && typeof b === 'number' ? a - Math.floor(a / b) * b : arith('mod', a, b));
  const $pow = (a, b) => (typeof a === 'number' && typeof b === 'number' ? Math.pow(a, b) : arith('pow', a, b));
  const $idiv = (a, b) => (typeof a === 'number' && typeof b === 'number' ? Math.floor(a / b) : arith('idiv', a, b));
  function $unm(a) {
    if (typeof a === 'number') return -a;
    const x = tonum(a);
    if (x !== undefined) return -x;
    const mm = getmm(a, '__unm');
    if (mm !== undefined) return callmm(mm, [a, a], first);
    throw arithErr('unm', a, a);
  }
  function $cc(a, b) {
    const ta = typeof a, tb = typeof b;
    if (ta === 'string' && tb === 'string') return a + b;
    if ((ta === 'string' || ta === 'number') && (tb === 'string' || tb === 'number'))
      return (ta === 'string' ? a : numberToString(a)) + (tb === 'string' ? b : numberToString(b));
    let mm = getmm(a, '__concat');
    if (mm === undefined) mm = getmm(b, '__concat');
    if (mm !== undefined) return callmm(mm, [a, b], first);
    throw rterr(`attempt to concatenate ${luaTypeof(a)} with ${luaTypeof(b)}`);
  }
  function $eq(a, b) {
    if (a === b) return true;
    if (typeof a !== 'object' || typeof b !== 'object' || a === null || b === null) return false;
    if ((a instanceof LuaTable && b instanceof LuaTable) || (a instanceof LuaUserdata && b instanceof LuaUserdata)) {
      // Luau get_compTM: a's __eq, and b must have the same metatable or the same __eq
      const m1 = a.metatable, m2 = b.metatable;
      if (m1 === null) return false;
      const tm1 = m1.get('__eq');
      if (tm1 === undefined) return false;
      if (m1 !== m2 && (m2 === null || m2.get('__eq') !== tm1)) return false;
      return callmm(tm1, [a, b], truthy1);
    }
    return false;
  }
  function orderErr(a, b, op) {
    const t1 = luaTypeof(a), t2 = luaTypeof(b);
    if (t1 === t2) return rterr(`attempt to compare two ${t1} values`);
    return rterr(`attempt to compare ${t1} ${op} ${t2}`);
  }
  // Luau call_orderTM: both operands of one type, both carrying the same metamethod
  function orderTM(a, b, ev) {
    const tm1 = getmm(a, ev);
    if (tm1 === undefined || getmm(b, ev) !== tm1) return undefined;
    return tm1;
  }
  function $lt(a, b) {
    const ta = typeof a;
    if (ta === typeof b && (ta === 'number' || ta === 'string')) return a < b;
    if (luaType(a) === luaType(b)) {
      const mm = orderTM(a, b, '__lt');
      if (mm !== undefined) return callmm(mm, [a, b], truthy1);
    }
    throw orderErr(a, b, '<');
  }
  function $le(a, b) {
    const ta = typeof a;
    if (ta === typeof b && (ta === 'number' || ta === 'string')) return a <= b;
    if (luaType(a) === luaType(b)) {
      let mm = orderTM(a, b, '__le');
      if (mm !== undefined) return callmm(mm, [a, b], truthy1);
      mm = orderTM(b, a, '__lt');
      if (mm !== undefined) return callmm(mm, [b, a], falsy1);
    }
    throw orderErr(a, b, '<=');
  }
  const $gt = (a, b) => $lt(b, a);
  const $ge = (a, b) => $le(b, a);
  function $len(v) {
    if (typeof v === 'string') return v.length;
    if (v instanceof LuaTable) {
      if (v.metatable !== null) { const mm = v.metatable.get('__len'); if (mm !== undefined) return callmm(mm, [v], first); }
      return v.arr.length;
    }
    const mm = getmm(v, '__len');
    if (mm !== undefined) return callmm(mm, [v], first);
    throw rterr(`attempt to get length of a ${luaTypeof(v)} value`);
  }
  const checkStr = (r) => {
    const s = r === undefined ? undefined : r[0];
    if (typeof s !== 'string') throw rterr("'__tostring' must return a string");
    return s;
  };
  /** tostring honouring __tostring / __name (may return PENDING in --co). */
  function tos(v) {
    if (typeof v === 'string') return v;
    if (typeof v === 'number') return numberToString(v);
    if (v instanceof LuaTable || v instanceof LuaUserdata) {
      const mt = v.metatable;
      if (mt) {
        const mm = mt.get('__tostring');
        if (mm !== undefined) return callmm(mm, [v], checkStr);
        const nm = mt.get('__name');
        if (typeof nm === 'string') return nm + ': ' + addressOf(v);
      }
    }
    return rawTostring(v);
  }

  // ---------------- table constructors
  function $ta(a) {
    let n = a.length;
    while (n > 0 && a[n - 1] === undefined) n--;
    a.length = n;
    return new LuaTable(a);
  }
  function $th(kv) {
    const t = new LuaTable();
    for (let i = 0; i < kv.length; i += 2) t.set(kv[i], kv[i + 1]);
    return t;
  }
  function $tm(e) {
    const pos = [];
    for (let i = 0; i < e.length; i += 2) {
      if (e[i] === P_POS) pos.push(e[i + 1]);
      else if (e[i] === P_MULTI) { const r = e[i + 1]; for (let j = 0; j < r.length; j++) pos.push(r[j]); }
    }
    const t = $ta(pos);
    const n = pos.length;
    for (let i = 0; i < e.length; i += 2) {
      const k = e[i];
      if (k === P_POS || k === P_MULTI) continue;
      if (typeof k === 'number' && k >= 1 && k <= n && Number.isInteger(k)) continue; // positional items win
      t.set(k, e[i + 1]);
    }
    return t;
  }

  // ---------------- loops
  const FOR_WHAT = ['', 'initial value', 'limit', 'step'];
  function $fornum(v, which) {
    if (typeof v === 'number') return v;
    const x = typeof v === 'string' ? str2num(v) : undefined;
    if (x !== undefined) return x;
    throw rterr(`invalid 'for' ${FOR_WHAT[which]} (number expected, got ${luaTypeof(v)})`);
  }
  class TableIter {
    constructor(t) { this.t = t; this.i = 0; this.ph = 0; this.mi = null; this.ks = null; this.ki = 0; this.k = undefined; this.v = undefined; this.r = EMPTY; this.g = false; }
    next() {
      const t = this.t;
      if (this.ph === 0) {
        const a = t.arr;
        while (this.i < a.length) { const v = a[this.i++]; if (v !== undefined) { this.k = this.i; this.v = v; return true; } }
        const h = t.hash;
        if (h === null || h.size === 0) { this.ph = 3; return false; }
        if (SHUFFLE === null) { this.mi = h.entries(); this.ph = 1; } else { this.ks = shuffledKeys(h); this.ph = 2; }
      }
      if (this.ph === 1) {
        const r = this.mi.next();
        if (r.done) { this.ph = 3; return false; }
        this.k = r.value[0]; this.v = r.value[1];
        return true;
      }
      if (this.ph === 2) {
        const h = t.hash, ks = this.ks;
        while (this.ki < ks.length) {
          const k = ks[this.ki++];
          const v = h === null ? undefined : h.get(k);
          if (v !== undefined) { this.k = k; this.v = v; return true; }
        }
        this.ph = 3;
      }
      return false;
    }
  }
  class FuncIter {
    constructor(f, s, c) { this.f = f; this.s = s; this.c = c; this.k = undefined; this.v = undefined; this.r = EMPTY; this.g = f.$gen === true; }
    next() { return this.set(this.f(this.s, this.c)); }
    *nextg() { return this.set(yield* this.f(this.s, this.c)); }
    set(r) {
      if (r === undefined) return false;
      const k = r[0];
      if (k === undefined) return false;
      this.c = k; this.k = k; this.v = r[1]; this.r = r;
      return true;
    }
  }
  function $iter(f, s, c) {
    if (typeof f === 'function') {
      if (c === undefined && s instanceof LuaTable && f === G.get('next')) return new TableIter(s);
      return new FuncIter(f, s, c);
    }
    if (f instanceof LuaTable || f instanceof LuaUserdata) {
      const mt = f.metatable;
      if (mt !== null) {
        const it = mt.get('__iter');
        if (it !== undefined) {
          const r = callRaw(it, [f]) || EMPTY;
          if (typeof r[0] === 'function') return $iter(r[0], r[1], r[2]);
          if (r[0] instanceof LuaTable) return new TableIter(r[0]);
          throw rterr(`attempt to iterate over a ${luaTypeof(r[0])} value`);
        }
        if (mt.get('__call') !== undefined) return new FuncIter(callableOf(f), s, c);
      }
      if (f instanceof LuaTable) return new TableIter(f);
    }
    throw rterr(`attempt to iterate over a ${luaTypeof(f)} value`);
  }

  // ---------------- globals (per environment)
  function envAccess(env, inject) {
    if (env === G) {
      return {
        $gg: (k) => { const v = G.get(k); return v !== undefined || G.metatable === null ? v : drive(index(G, k)); },
        $gs: (k, v) => { if (G.metatable === null) G.set(k, v); else drive(setindex(G, k, v)); },
      };
    }
    return {
      $gg: (k) => {
        let v = env.get(k);
        if (v === undefined && env.metatable !== null) v = drive(index(env, k));
        if (v === undefined && inject) v = G.get(k);
        return v;
      },
      $gs: (k, v) => { if (env.metatable === null) env.set(k, v); else drive(setindex(env, k, v)); },
    };
  }
  const $G = (f) => { f.$gen = true; return f; };
  const base = {
    $ix: index, $si: setindex, $fs, $fn, $add, $sub, $mul, $div, $mod, $pow, $idiv, $unm, $cc, $eq, $lt, $le, $gt, $ge, $len,
    $not: (v) => v === undefined || v === false, $tr: (v) => v !== undefined && v !== false,
    $1: first, $r: (r) => (r === undefined ? EMPTY : r), $ta, $th, $tm, $P: P_POS, $PM: P_MULTI, $tos: tos,
    $iter, $fornum, $S: PENDING, $run: run, $G, $E: EMPTY,
  };
  const helpersG = Object.assign({}, base, envAccess(G, false));

  // ---------------- compile / load
  function parseSource(source, chunkName) {
    const p = piece('parser');
    if (!p.mod) throw new LuaError(`luau-node: parser.mjs unavailable (${pieceErr(p.err)})`);
    try {
      return p.mod.parse(source, chunkName);
    } catch (e) {
      if (e && e.name !== 'LuauSyntaxError' && e.constructor && e.constructor.name !== 'LuauSyntaxError') throw e;
      const msg = String(e.message || e);
      throw new LuaError(msg.startsWith(chunkName + ':') ? msg : `${chunkName}:${e.line}: ${msg}`);
    }
  }
  rt.compile = (source, chunkName = '?') => compileAst(parseSource(source, chunkName), { co, chunkName }).code;
  rt.parse = parseSource;
  function instantiate(ast, chunkName, env, o = {}) {
    const { code, names } = compileAst(ast, { co, chunkName });
    const id = CHUNKS.length;
    CHUNKS.push({ chunkName, names, file: o.file || null });
    let factory;
    try {
      factory = new vm.Script(code, { filename: `@@luau/${id}` }).runInThisContext();
    } catch (e) {
      throw new LuaError(`${chunkName}: internal compiler error: ${e.message}`);
    }
    const h = env === undefined || env === G ? helpersG : Object.assign({}, base, envAccess(env, o.injectGlobals !== false));
    return factory(h);
  }
  rt.loadAst = (ast, chunkName, env, o) => instantiate(ast, chunkName, env, o);
  rt.loadChunk = (source, chunkName = '?', env, o = {}) => instantiate(parseSource(source, chunkName), chunkName, env, o);

  // ---------------- public API
  rt.call = (f, args = []) => callRaw(f, args) || [];
  rt.callg = function* (f, args = []) { return (yield* callgRaw(f, args)) || []; };
  rt.gen = (fn) => {
    if (co) { fn.$gen = true; return fn; }
    const w = function (...a) {
      const g = fn(...a);
      const r = g.next();
      if (!r.done) throw rterr('coroutines need --co');
      return r.value;
    };
    try { Object.defineProperty(w, 'name', { value: fn.name }); } catch { /* ignore */ }
    return w;
  };
  rt.tostring = rawTostring;
  rt.tostringMeta = (v) => drive(tos(v));
  rt.tostringg = function* (v) { const s = tos(v); return s === PENDING ? yield* run() : s; };
  rt.tonumber = (v, base) => (base === undefined || base === 10 ? (typeof v === 'number' ? v : typeof v === 'string' ? str2num(v) : undefined) : tonumBase(v, base));
  rt.type = luaType;
  rt.typeof = luaTypeof;
  rt.index = (o, k) => drive(index(o, k));
  rt.indexg = function* (o, k) { const v = index(o, k); return v === PENDING ? yield* run() : v; };
  rt.setindex = (o, k, v) => { drive(setindex(o, k, v)); };
  rt.setindexg = function* (o, k, v) { if (setindex(o, k, v) === PENDING) yield* run(); };
  rt.eq = (a, b) => drive($eq(a, b));
  rt.eqg = function* (a, b) { const v = $eq(a, b); return v === PENDING ? yield* run() : v; };
  rt.lt = (a, b) => drive($lt(a, b));
  rt.ltg = function* (a, b) { const v = $lt(a, b); return v === PENDING ? yield* run() : v; };
  rt.le = (a, b) => drive($le(a, b));
  rt.leg = function* (a, b) { const v = $le(a, b); return v === PENDING ? yield* run() : v; };
  rt.len = (v) => drive($len(v));
  rt.leng = function* (v) { const r = $len(v); return r === PENDING ? yield* run() : r; };
  rt.concat = (a, b) => drive($cc(a, b));
  rt.arith = (op, a, b) => drive(op === 'unm' ? $unm(a) : arith(op, a, b));
  rt.getmetamethod = getmm;
  rt.error = (message, level = 1) => {
    if (typeof message === 'string' && level > 0) message = whereC(level) + message;
    throw new LuaError(message);
  };
  // luaL_error from a builtin: position of the builtin's caller (none when that caller is a C function)
  rt.makeError = (msg) => { const e = new LuaError(msg); const w = whereC(1); if (w) { e.value = w + msg; e.message = e.value; } return e; };
  rt.newproxy = (mt) => new LuaUserdata(mt || null);
  rt.stackFrames = (level = 1) => framesHere().slice(Math.max(0, level - 1));
  rt.debugInfo = (level = 1) => {
    const f = framesHere()[level - 1];
    return f ? { source: f.source, line: f.line, name: f.name || undefined } : undefined;
  };
  rt.traceback = (a, b) => {
    let msg, level = 1;
    if (typeof a === 'number') level = a; else { msg = a; if (typeof b === 'number') level = b; }
    const tb = formatFrames(framesHere().slice(Math.max(0, level - 1)));
    return msg !== undefined ? msg + '\n' + tb : tb;
  };
  rt.currentFile = () => { for (const f of framesHere()) if (f.file) return f.file; return undefined; };
  rt.chunkName = (abs) => {
    const rel = path.relative(root, abs);
    return (rel && !rel.startsWith('..') && !path.isAbsolute(rel) ? rel : abs).split(path.sep).join('/');
  };

  // ---------------- threads
  rt.mainThread = new LuaThread(null);
  rt.mainThread.isMain = true;
  rt.mainThread.status = 'running';
  rt.current = rt.mainThread;
  rt.allowMainYield = false;   // lune/task may set this and rt.onMainYield(values) -> resume args
  rt.onMainYield = null;
  rt.afterMain = [];           // hooks run after the main chunk returns (e.g. a task scheduler draining)
  rt.newThread = (fn) => new LuaThread(fn);
  rt.resume = (th, args = []) => {
    if (th.status === 'dead') return [false, 'cannot resume dead coroutine'];
    if (th.status !== 'suspended') return [false, `cannot resume non-suspended coroutine`];
    const prev = rt.current;
    prev.status = 'normal'; th.status = 'running'; rt.current = th;
    let r;
    try {
      if (th.gen === null) {
        const f = th.fn;
        th.gen = f.$gen === true ? f(...args) : (function* () { return f(...args); })();
        r = th.gen.next();
      } else r = th.gen.next(args);
    } catch (e) {
      th.status = 'dead'; th.error = e; rt.current = prev; prev.status = 'running';
      const res = [false, errorValue(e)];
      res.errObj = e;
      return res;
    }
    rt.current = prev; prev.status = 'running';
    if (r.done) { th.status = 'dead'; return r.value === undefined ? [true] : [true, ...r.value]; }
    th.status = 'suspended';
    return [true, ...(r.value || EMPTY)];
  };

  rt.runMain = (fn, args = []) => {
    let res;
    if (!co) res = fn(...args);
    else {
      const g = fn(...args);
      let r = g.next();
      while (!r.done) {
        if (typeof rt.onMainYield !== 'function') throw new LuaError('attempt to yield from outside a coroutine');
        r = g.next(rt.onMainYield(r.value) || EMPTY);
      }
      res = r.value;
    }
    for (const hook of rt.afterMain) hook();
    if (co && typeof rt.taskDrain === 'function') rt.taskDrain(); // lune/task: run what is still scheduled
    flushOut();
    return res || [];
  };
  rt.exit = (code = 0) => { flushOut(); process.exit(code); };
  rt.runString = (source, chunkName = 'main') => rt.runMain(rt.loadChunk(source, chunkName), []);
  rt.runFile = (p) => {
    const abs = path.resolve(root, p);
    const src = fs.readFileSync(abs, 'latin1');
    const fn = rt.loadChunk(src, rt.chunkName(abs), undefined, { file: abs });
    return rt.withLoading(abs, () => rt.runMain(fn, []));
  };

  // ---------------- module system + library wiring (amendment 2)
  installLoader(rt);
  const stdlib = piece('stdlib');
  if (stdlib.mod && typeof stdlib.mod.installAll === 'function') {
    if (typeof stdlib.mod.numberToString === 'function') numberToString = stdlib.mod.numberToString;
    try { stdlib.mod.installAll(rt); } catch (e) { rt.missing.push(`stdlib/index.mjs (installAll threw: ${pieceErr(e)})`); }
  } else rt.missing.push(`stdlib/index.mjs (${pieceErr(stdlib.err)})`);
  const cor = piece('coroutine');
  if (cor.mod && typeof cor.mod.install === 'function') cor.mod.install(rt);
  else rt.missing.push(`stdlib/coroutine.mjs (${pieceErr(cor.err)})`);
  const lune = piece('lune');
  if (lune.mod && typeof lune.mod.registerAll === 'function') {
    try { lune.mod.registerAll(rt); } catch (e) { rt.missing.push(`lune/index.mjs (registerAll threw: ${pieceErr(e)})`); }
  } else rt.missing.push(`lune/index.mjs (${pieceErr(lune.err)})`);
  if (G.get('_G') === undefined) G.set('_G', G);
  if (G.get('_VERSION') === undefined) G.set('_VERSION', 'Luau');
  if (G.get('require') === undefined) G.set('require', (spec) => [rt.require(undefined, spec)]);
  if (stringMeta.get('__index') === undefined && G.get('string') instanceof LuaTable) stringMeta.set('__index', G.get('string'));
  return rt;
}

function writeAll(fd, b) {
  let off = 0;
  while (off < b.length) {
    try { off += fs.writeSync(fd, b, off, b.length - off); } catch (e) { if (e.code !== 'EAGAIN') throw e; }
  }
}
