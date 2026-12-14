// lune/task.mjs (L) — @lune/task on a deterministic virtual clock (--co only).
// spawn/defer/delay/wait/cancel are built on the runtime's `coroutine` library. A task.wait() on the thread
// that first required this module (normally the main chunk) drives the scheduler in place until the wait
// elapses; any other coroutine yields and is resumed by the scheduler. rt.taskDrain() runs everything left
// (the runtime may call it after the main chunk finishes).
import { helpers } from '../stdlib/base.mjs';

export default function task(rt) {
  const h = helpers(rt);
  const M = new h.LuaTable();
  const coLib = () => rt.G.get('coroutine');
  const cof = (name) => {
    const c = coLib();
    const f = c && c.get(name);
    if (!f) h.err('@lune/task needs --co (coroutine library unavailable)');
    return f;
  };
  const isCo = !!((rt.opts && rt.opts.co) || rt.co);
  if (!isCo) {
    for (const n of ['spawn', 'defer', 'delay', 'wait', 'cancel']) M.set(n, function () { h.err('coroutines need --co (@lune/task)'); });
    return M;
  }

  let now = 0;
  let seq = 0;
  const queue = []; // { at, seq, thread, args }
  const cancelled = new Set();
  let mainThread;
  try { mainThread = rt.call(cof('running'), [])[0]; } catch { mainThread = undefined; }

  const push = (at, thread, args) => { queue.push({ at, seq: seq++, thread, args }); };
  const isThread = (v) => rt.type(v) === 'thread';

  function* resume(thread, args) {
    const st = (yield* rt.callg(cof('status'), [thread]))[0];
    if (st === 'dead') return;
    const r = yield* rt.callg(cof('resume'), [thread, ...args]);
    if (r[0] === false) {
      const msg = yield* h.tostrG(r[1]);
      h.stderr(msg + '\n');
    }
  }

  function* runUntil(limit) {
    for (;;) {
      if (queue.length === 0) { if (limit !== Infinity && now < limit) now = limit; return; }
      let best = 0;
      for (let i = 1; i < queue.length; i++) {
        const a = queue[i], b = queue[best];
        if (a.at < b.at || (a.at === b.at && a.seq < b.seq)) best = i;
      }
      const item = queue[best];
      if (item.at > limit) { now = limit; return; }
      queue.splice(best, 1);
      if (item.at > now) now = item.at;
      if (cancelled.has(item.thread)) continue;
      yield* resume(item.thread, typeof item.args === 'function' ? item.args() : item.args);
    }
  }

  rt.taskDrain = () => rt.call(rt.gen(function* () { yield* runUntil(Infinity); return []; }), []);
  rt.taskNow = () => now;

  const toThread = function* (f) {
    if (isThread(f)) return f;
    if (typeof f !== 'function' && !(f instanceof h.LuaTable)) h.err('task: expected a function or thread');
    return (yield* rt.callg(cof('create'), [f]))[0];
  };

  M.set('spawn', rt.gen(function* spawn(f, ...args) {
    const th = yield* toThread(f);
    yield* resume(th, args);
    return [th];
  }));
  M.set('defer', rt.gen(function* defer(f, ...args) {
    const th = yield* toThread(f);
    push(now, th, args);
    return [th];
  }));
  M.set('delay', rt.gen(function* delay(t, f, ...args) {
    const d = typeof t === 'number' ? Math.max(0, t) : 0;
    const th = yield* toThread(f);
    push(now + d, th, args);
    return [th];
  }));
  M.set('wait', rt.gen(function* wait(t) {
    const d = typeof t === 'number' && t > 0 ? t : 0;
    const start = now;
    const target = now + d;
    const cur = (yield* rt.callg(cof('running'), []))[0];
    const onMain = rt.mainThread ? (rt.current === rt.mainThread || (rt.current && rt.current.isMain)) : (cur === undefined || cur === mainThread);
    if (onMain) {
      yield* runUntil(target);
      if (now < target) now = target;
      return [now - start];
    }
    push(target, cur, () => [now - start]);
    const r = yield* rt.callg(cof('yield'), []);
    return r && r.length ? r : [now - start];
  }));
  M.set('cancel', rt.gen(function* cancel(th) {
    if (!isThread(th)) h.err('task.cancel: expected a thread');
    cancelled.add(th);
    const close = coLib() && coLib().get('close');
    if (close) { try { yield* rt.callg(close, [th]); } catch (e) { if (h.uncatchable(e)) throw e; } }
    return [];
  }));
  return M;
}
