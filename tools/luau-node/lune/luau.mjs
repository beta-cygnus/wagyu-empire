// lune/luau.mjs (L) — @lune/luau: compile(source, opts?) -> string, load(source, opts?) -> function.
// load options: { debugName?, environment?, injectGlobals? }. The chunk's globals table is a fresh table whose
// reads fall back to `environment` (honouring its metatable) and then, unless injectGlobals == false, to the
// standard globals. Writes to globals land in the fresh table (as in Lune).
import { helpers } from '../stdlib/base.mjs';

export const COMPILED_PREFIX = '\x1bLuauNode\x00';

export default function luau(rt) {
  const h = helpers(rt);
  const M = new h.LuaTable();

  const syntaxMessage = (e, chunkName) => {
    if (e && typeof e === 'object') {
      if (e.value !== undefined && typeof e.value === 'string') return e.value;
      if (e.line !== undefined && typeof e.message === 'string') {
        const m = e.message;
        if (/^[^\n]*:\d+:/.test(m)) return m;
        return `${e.chunkName || chunkName}:${e.line}: ${m}`;
      }
      if (typeof e.message === 'string') return e.message;
    }
    return String(e);
  };

  const strip = (src) => (src.startsWith(COMPILED_PREFIX) ? src.slice(COMPILED_PREFIX.length) : src);

  M.set('compile', function compile(...a) {
    const src = strip(h.checkStr(a, 1, 'compile'));
    const name = 'luau.compile';
    try {
      rt.loadChunk(src, name, new h.LuaTable());
    } catch (e) {
      if (h.uncatchable(e)) throw e;
      throw h.makeErr(syntaxMessage(e, name));
    }
    return [COMPILED_PREFIX + src];
  });

  M.set('load', function load(...a) {
    const src = strip(h.checkStr(a, 1, 'load'));
    const opts = a[1];
    if (opts !== undefined && !(opts instanceof h.LuaTable)) h.typeErr(a, 2, 'load', 'table');
    let debugName = 'luau.load(...)';
    let environment, inject = true;
    if (opts) {
      const dn = opts.get('debugName');
      if (dn !== undefined) debugName = typeof dn === 'string' ? dn : h.tostr(dn);
      environment = opts.get('environment');
      if (environment !== undefined && !(environment instanceof h.LuaTable)) h.err("invalid 'environment' option to luau.load (table expected)");
      inject = opts.get('injectGlobals') !== false;
    }
    let env;
    if (environment === undefined) {
      env = inject ? rt.G : new h.LuaTable();
      if (inject) environment = null;
    } else {
      env = new h.LuaTable();
      const mt = new h.LuaTable();
      const G = rt.G;
      if (environment.metatable) {
        mt.set('__index', rt.gen(function* envIndex(_t, k) {
          let v = yield* rt.indexg(environment, k);
          if (v === undefined && inject) v = G.get(k);
          return [v];
        }));
      } else {
        mt.set('__index', function envIndex(_t, k) {
          let v = environment.get(k);
          if (v === undefined && inject) v = G.get(k);
          return [v];
        });
      }
      env.metatable = mt;
    }
    let fn;
    try {
      // the env table already implements the fallback; tell the runtime not to add its own
      fn = environment === null ? rt.loadChunk(src, debugName) : rt.loadChunk(src, debugName, env, { injectGlobals: false });
    } catch (e) {
      if (h.uncatchable(e)) throw e;
      throw h.makeErr(syntaxMessage(e, debugName));
    }
    return [fn];
  });
  return M;
}
