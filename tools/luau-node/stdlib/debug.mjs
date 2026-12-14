// debug.mjs (L) — debug.traceback and debug.info (best effort; frame data comes from the runtime when it offers it).
import { helpers } from './base.mjs';

// Fallback: Lua frames recovered from the JS stack (frames whose file ends with .luau / .lua).
function jsLuaFrames(skip) {
  const st = new Error().stack || '';
  const out = [];
  for (const line of st.split('\n').slice(1)) {
    const m = /at (?:(.*?) \()?(.*?\.(?:luau|lua)):(\d+):\d+\)?$/.exec(line.trim());
    if (!m) continue;
    let name = m[1] || '';
    name = name.replace(/^Object\./, '').replace(/^(async )?/, '');
    out.push({ source: m[2], line: +m[3], name: /^[A-Za-z_][\w.:]*$/.test(name) && !/anonymous/.test(name) ? name : '' });
  }
  return out.slice(skip);
}

export function install(rt) {
  const h = helpers(rt);
  const D = new h.LuaTable();

  const frames = (level) => {
    if (typeof rt.stackFrames === 'function') return rt.stackFrames(level);
    return jsLuaFrames(Math.max(0, level - 1));
  };

  D.set('traceback', function traceback(...a) {
    let args = a;
    let thread = null;
    if (args.length && rt.type(args[0]) === 'thread') { thread = args[0]; args = args.slice(1); }
    const msg = args[0];
    if (msg !== undefined && typeof msg !== 'string' && typeof msg !== 'number') return [msg];
    const level = args[1] === undefined ? 1 : h.checkInt(args, 2, 'traceback');
    let tb;
    if (thread !== null && thread !== rt.current) {
      // Another thread: its frames are not on the JS stack. A thread that died with an error keeps the
      // frames captured when the error was raised (like Luau, whose dead coroutine keeps its stack);
      // for a suspended thread we have no frames, so report none rather than the caller's stack.
      const e = thread.error;
      tb = '';
      if (e && typeof e === 'object') {
        if (typeof e.luaTraceback === 'string') tb = e.luaTraceback;
        else if (typeof e.stack === 'string') {
          tb = e.stack.split('\n').map((l) => /at (?:(.*?) \()?(.*?\.(?:luau|lua)):(\d+):\d+\)?$/.exec(l.trim())).filter(Boolean)
            .map((m) => `${m[2]}:${m[3]}`).join('\n');
        }
      }
      if (tb !== '' && !tb.endsWith('\n')) tb += '\n';
      return [(msg !== undefined ? h.tostr(msg) + '\n' : '') + tb];
    }
    if (typeof rt.traceback === 'function') tb = rt.traceback(level);
    else tb = frames(level).map((f) => `${f.source}:${f.line}${f.name ? ' function ' + f.name : ''}`).join('\n') + '\n';
    if (typeof tb !== 'string') tb = String(tb);
    return [(msg !== undefined ? h.tostr(msg) + '\n' : '') + tb];
  });

  D.set('info', function info(...a) {
    let args = a;
    if (args.length && rt.type(args[0]) === 'thread') args = args.slice(1);
    const target = args[0];
    const opts = h.checkStr(args, 2, 'info');
    if (/[^slnaf]/.test(opts)) h.argErr(2, 'info', 'invalid option');
    let fr;
    if (typeof target === 'function') {
      fr = {
        source: target.$source || target.luaSource || '[C]',
        line: target.$line || target.luaLine || -1,
        name: target.$name || target.luaName || target.name || undefined,
        arity: target.$arity !== undefined ? target.$arity : target.length,
        vararg: target.$vararg !== undefined ? target.$vararg : true,
        func: target,
      };
    } else {
      const level = h.checkInt(args, 1, 'info');
      if (level < 0) h.argErr(1, 'info', 'level can\'t be negative');
      let f;
      if (typeof rt.debugInfo === 'function') f = rt.debugInfo(level);
      else f = frames(level)[0];
      if (!f) return [];
      fr = { source: f.source, line: f.line, name: f.name || undefined, arity: f.arity || 0, vararg: f.vararg !== undefined ? f.vararg : true, func: f.func };
    }
    const out = [];
    for (const o of opts) {
      if (o === 's') out.push(fr.source);
      else if (o === 'l') out.push(fr.line);
      else if (o === 'n') out.push(fr.name === '' ? undefined : fr.name);
      else if (o === 'a') { out.push(fr.arity); out.push(!!fr.vararg); }
      else if (o === 'f') out.push(fr.func);
    }
    return out;
  });

  rt.G.set('debug', D);
}
