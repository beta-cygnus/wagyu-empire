// stdlib/coroutine.mjs (E) — the coroutine library. Real coroutines only in --co mode (Lua functions are
// generators there); in sync mode every function throws "coroutines need --co".
import { LuaThread, LuaError } from '../runtime.mjs';

const NAMES = ['create', 'resume', 'yield', 'wrap', 'status', 'running', 'isyieldable', 'close'];

export function install(rt) {
  const T = new rt.LuaTable();
  rt.G.set('coroutine', T);
  const argThread = (a, fname) => {
    const th = a[0];
    if (!(th instanceof LuaThread)) throw rt.makeError(`invalid argument #1 to '${fname}' (thread expected, got ${rt.typeof(th)})`);
    return th;
  };
  if (!rt.co) {
    // Sync mode (integrator decision): threads exist as VALUES (create / wrap / status / running /
    // isyieldable / close work, so code that merely stores or type-checks a thread runs), but anything
    // that would actually run or suspend a coroutine (resume, yield, calling a wrap()ed function)
    // throws "coroutines need --co".
    const need = () => { throw rt.makeError('coroutines need --co'); };
    for (const n of NAMES) T.set(n, need);
    T.set('create', function create(...a) {
      if (typeof a[0] !== 'function') throw rt.makeError(`invalid argument #1 to 'create' (function expected, got ${rt.typeof(a[0])})`);
      return [new LuaThread(a[0])];
    });
    T.set('wrap', function wrap(...a) {
      if (typeof a[0] !== 'function') throw rt.makeError(`invalid argument #1 to 'wrap' (function expected, got ${rt.typeof(a[0])})`);
      return [need];
    });
    T.set('status', function status(...a) { const th = argThread(a, 'status'); return [th === rt.current ? 'running' : th.status]; });
    T.set('running', function running() { return [rt.current]; });
    T.set('isyieldable', function isyieldable() { return [false]; });
    T.set('close', function close(...a) {
      const th = argThread(a, 'close');
      if (th === rt.current) throw rt.makeError('cannot close running coroutine');
      th.status = 'dead';
      return [true];
    });
    return;
  }

  T.set('create', function create(...a) {
    const f = a[0];
    if (typeof f !== 'function') throw rt.makeError(`invalid argument #1 to 'create' (function expected, got ${rt.typeof(f)})`);
    return [new LuaThread(f)];
  });

  T.set('resume', function resume(...a) {
    const th = argThread(a, 'resume');
    const r = rt.resume(th, a.slice(1));
    return r.errObj ? [false, r[1]] : r;
  });

  T.set('yield', rt.gen(function* yield_(...args) {
    if (rt.current.isMain && !rt.allowMainYield) throw rt.makeError('attempt to yield from outside a coroutine');
    const resumed = yield args;
    return resumed;
  }));

  T.set('wrap', function wrap(...a) {
    const f = a[0];
    if (typeof f !== 'function') throw rt.makeError(`invalid argument #1 to 'wrap' (function expected, got ${rt.typeof(f)})`);
    const th = new LuaThread(f);
    return [function wrapped(...args) {
      const r = rt.resume(th, args);
      if (r[0] === true) return r.slice(1);
      if (r.errObj instanceof LuaError) throw r.errObj;
      if (r.errObj !== undefined) throw new LuaError(r[1]);
      throw rt.makeError(String(r[1]));
    }];
  });

  T.set('status', function status(...a) {
    const th = argThread(a, 'status');
    return [th === rt.current ? 'running' : th.status];
  });

  T.set('running', function running() { return [rt.current]; });

  T.set('isyieldable', function isyieldable() { return [!rt.current.isMain || rt.allowMainYield === true]; });

  T.set('close', function close(...a) {
    const th = argThread(a, 'close');
    if (th.status === 'running' || th.status === 'normal') throw rt.makeError(`cannot close ${th.status} coroutine`);
    if (th.gen !== null && th.status === 'suspended') { try { th.gen.return(undefined); } catch { /* ignore */ } }
    const failed = th.status === 'dead' && th.error !== undefined;
    th.status = 'dead';
    if (failed) { const e = th.error; th.error = undefined; return [false, rt.errorValue(e)]; }
    return [true];
  });
}
