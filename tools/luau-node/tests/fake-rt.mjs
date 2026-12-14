// tests/fake-rt.mjs (L) — a small stand-in for the HEADLESS_FRAME 3.3 runtime API, used to develop and test the
// standard library without runtime.mjs. It cannot compile Lua: rt.loadChunk accepts a tiny test DSL instead
// ("--js:" followed by a JS function body that receives (env, rt, args) and returns an array).
import { installAll } from '../stdlib/index.mjs';
import { registerAll } from '../lune/index.mjs';
import { numberToString } from '../stdlib/lformat.mjs';

export class LuaError extends Error {
  constructor(value, traceback) {
    super(typeof value === 'string' ? value : 'non-string error value');
    this.value = value;
    this.luaTraceback = traceback;
  }
}

export class LuaTable {
  constructor() { this.arr = []; this.hash = null; this.metatable = null; this.frozen = false; }
  get(k) {
    if (typeof k === 'number' && Number.isInteger(k) && k >= 1 && k <= this.arr.length) return this.arr[k - 1];
    return this.hash ? this.hash.get(k) : undefined;
  }
  set(k, v) {
    if (k === undefined) throw new LuaError('table index is nil');
    if (k !== k) throw new LuaError('table index is NaN');
    const arr = this.arr;
    if (typeof k === 'number' && Number.isInteger(k) && k >= 1) {
      if (k <= arr.length) {
        if (v === undefined) {
          if (k === arr.length) { arr.pop(); while (arr.length && arr[arr.length - 1] === undefined) arr.pop(); }
          else {
            // keep the array dense: move the tail into the hash part
            if (!this.hash) this.hash = new Map();
            for (let i = k + 1; i <= arr.length; i++) this.hash.set(i, arr[i - 1]);
            arr.length = k - 1;
          }
        } else arr[k - 1] = v;
        return;
      }
      if (k === arr.length + 1 && v !== undefined) {
        arr.push(v);
        if (this.hash) {
          this.hash.delete(k);
          while (this.hash.has(arr.length + 1)) { const n = arr.length + 1; arr.push(this.hash.get(n)); this.hash.delete(n); }
        }
        return;
      }
    }
    if (v === undefined) { if (this.hash) this.hash.delete(k); return; }
    if (!this.hash) this.hash = new Map();
    this.hash.set(k, v);
  }
  length() {
    const n = this.arr.length;
    if (n > 0) return n;
    if (!this.hash || !this.hash.has(1)) return 0;
    let i = 1;
    while (this.hash.has(i + 1)) i++;
    return i;
  }
  next(k) {
    let i = 0;
    if (k !== undefined) {
      if (typeof k === 'number' && Number.isInteger(k) && k >= 1 && k <= this.arr.length) i = k;
      else {
        if (!this.hash || !this.hash.has(k)) throw new LuaError("invalid key to 'next'");
        let found = false;
        for (const [hk, hv] of this.hash) {
          if (found) return [hk, hv];
          if (hk === k) found = true;
        }
        return undefined;
      }
    }
    for (; i < this.arr.length; i++) if (this.arr[i] !== undefined) return [i + 1, this.arr[i]];
    if (this.hash) for (const [hk, hv] of this.hash) return [hk, hv];
    return undefined;
  }
}

export class LuaUserdata { constructor(mt) { this.metatable = mt || null; } }
export class LuaThread {}

const ids = new WeakMap();
let nextId = 0x1000;
const addr = (v) => { if (!ids.has(v)) ids.set(v, nextId += 0x20); return '0x' + ids.get(v).toString(16).padStart(8, '0'); };

export function createRuntime(opts = {}) {
  const rt = {};
  rt.opts = opts;
  rt.co = !!opts.co;
  rt.args = opts.args || [];
  rt.LuaTable = LuaTable;
  rt.LuaError = LuaError;
  rt.LuaUserdata = LuaUserdata;
  rt.G = new LuaTable();
  rt.stringMeta = new LuaTable();
  if (opts.stdout) rt.stdout = opts.stdout;
  if (opts.stderr) rt.stderr = opts.stderr;

  const norm = (r) => (r === undefined ? [] : Array.isArray(r) ? r : [r]);
  const mtOf = (v) => (v instanceof LuaTable || v instanceof LuaUserdata ? v.metatable : typeof v === 'string' ? rt.stringMeta : null);
  const meta = (v, name) => { const mt = mtOf(v); return mt ? mt.get(name) : undefined; };

  rt.type = (v) => {
    if (v === undefined || v === null) return 'nil';
    switch (typeof v) {
      case 'boolean': return 'boolean';
      case 'number': return 'number';
      case 'string': return 'string';
      case 'function': return 'function';
    }
    if (v instanceof LuaTable) return 'table';
    if (v instanceof LuaUserdata) return 'userdata';
    if (v instanceof LuaThread) return 'thread';
    if (v && v.data instanceof Uint8Array) return 'buffer';
    return 'userdata';
  };
  rt.typeof = (v) => {
    const t = meta(v, '__type');
    if (typeof t === 'string' && (v instanceof LuaTable || v instanceof LuaUserdata)) return t;
    return rt.type(v);
  };
  rt.error = (message, level) => { throw new LuaError(message); };

  function drive(it) {
    const r = it.next();
    if (!r.done) throw new LuaError('coroutines need --co');
    return norm(r.value);
  }
  rt.gen = (fn) => { fn.$gen = true; return fn; };
  rt.call = (f, args) => {
    if (typeof f === 'function') return f.$gen ? drive(f(...args)) : norm(f(...args));
    const h = meta(f, '__call');
    if (h !== undefined) return rt.call(h, [f, ...args]);
    throw new LuaError(`attempt to call a ${rt.type(f)} value`);
  };
  rt.callg = function* (f, args) {
    if (typeof f === 'function') return f.$gen ? norm(yield* f(...args)) : norm(f(...args));
    const h = meta(f, '__call');
    if (h !== undefined) return yield* rt.callg(h, [f, ...args]);
    throw new LuaError(`attempt to call a ${rt.type(f)} value`);
  };

  rt.tostring = (v) => {
    switch (rt.type(v)) {
      case 'nil': return 'nil';
      case 'boolean': return v ? 'true' : 'false';
      case 'number': return numberToString(v);
      case 'string': return v;
      default: return `${rt.type(v)}: ${addr(v)}`;
    }
  };
  rt.tostringg = function* (v) {
    const ts = meta(v, '__tostring');
    if (ts !== undefined) {
      const r = (yield* rt.callg(ts, [v]))[0];
      if (typeof r !== 'string') throw new LuaError("'__tostring' must return a string");
      return r;
    }
    const nm = meta(v, '__name');
    if (typeof nm === 'string') return `${nm}: ${addr(v)}`;
    return rt.tostring(v);
  };
  rt.tonumber = (v) => (typeof v === 'number' ? v : typeof v === 'string' && v.trim() !== '' && !isNaN(+v) ? +v : undefined);

  rt.indexg = function* (o, k) {
    for (let loop = 0; loop < 100; loop++) {
      let h;
      if (o instanceof LuaTable) {
        const v = o.get(k);
        if (v !== undefined) return v;
        h = meta(o, '__index');
        if (h === undefined) return undefined;
      } else {
        h = meta(o, '__index');
        if (h === undefined) throw new LuaError(`attempt to index ${rt.type(o)} with '${k}'`);
      }
      if (typeof h === 'function') return (yield* rt.callg(h, [o, k]))[0];
      o = h;
    }
    throw new LuaError("'__index' chain too long; possible loop");
  };
  rt.index = (o, k) => drive((function* () { return [yield* rt.indexg(o, k)]; })())[0];
  rt.setindexg = function* (o, k, v) {
    for (let loop = 0; loop < 100; loop++) {
      let h;
      if (o instanceof LuaTable) {
        if (o.get(k) !== undefined || (h = meta(o, '__newindex')) === undefined) {
          if (o.frozen) throw new LuaError('attempt to modify a readonly table');
          o.set(k, v);
          return;
        }
      } else {
        h = meta(o, '__newindex');
        if (h === undefined) throw new LuaError(`attempt to index ${rt.type(o)} with '${k}'`);
      }
      if (typeof h === 'function') { yield* rt.callg(h, [o, k, v]); return; }
      o = h;
    }
  };
  rt.setindex = (o, k, v) => { drive((function* () { yield* rt.setindexg(o, k, v); return []; })()); };
  rt.eqg = function* (a, b) {
    if (a === b) return true;
    if ((a instanceof LuaTable && b instanceof LuaTable) || (a instanceof LuaUserdata && b instanceof LuaUserdata)) {
      const h = meta(a, '__eq') ?? meta(b, '__eq');
      if (h !== undefined) { const r = (yield* rt.callg(h, [a, b]))[0]; return r !== undefined && r !== false; }
    }
    return false;
  };
  rt.ltg = function* (a, b) {
    const ta = typeof a, tb = typeof b;
    if (ta === tb && (ta === 'number' || ta === 'string')) return a < b;
    const h = meta(a, '__lt') ?? meta(b, '__lt');
    if (h !== undefined) { const r = (yield* rt.callg(h, [a, b]))[0]; return r !== undefined && r !== false; }
    throw new LuaError(`attempt to compare ${rt.type(a)} < ${rt.type(b)}`);
  };

  const modules = new Map();
  const cache = new Map();
  rt.registerModule = (name, factory) => { modules.set(name, factory); };
  rt.require = (from, spec) => {
    if (cache.has(spec)) return cache.get(spec);
    const f = modules.get(spec);
    if (!f) throw new LuaError(`module '${spec}' not found`);
    const v = f(rt);
    cache.set(spec, v);
    return v;
  };
  rt.loadChunk = (source, chunkName, envTable) => {
    const env = envTable || rt.G;
    if (!source.startsWith('--js:')) {
      const e = new Error('fake runtime cannot compile Lua');
      Object.assign(e, { name: 'LuauSyntaxError', line: 1, col: 1, chunkName, message: 'fake runtime cannot compile Lua (use --js:)' });
      throw e;
    }
    const body = new Function('env', 'rt', 'args', source.slice(5));
    const fn = (...args) => body(env, rt, args);
    fn.$chunkName = chunkName;
    return fn;
  };

  installAll(rt);
  registerAll(rt);
  return rt;
}
