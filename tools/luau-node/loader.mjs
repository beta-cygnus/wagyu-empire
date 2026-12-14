// loader.mjs (E) — module system (HEADLESS_FRAME 3.5).
//   rt.require(fromFile, specifier) -> Lua value
//   rt.registerModule(name, factory)   factory(rt) -> Lua value, evaluated once on first require
// Relative specifiers ("./X", "../X", "@self/X") resolve against the requiring file's directory and try
// <p>.luau, <p>.lua, <p>/init.luau, <p>/init.lua (an exact existing file path is accepted too).
// fromFile may be undefined: the innermost Lua frame's file is used, else the runtime root.
import fs from 'node:fs';
import path from 'node:path';

const ABSENT = new Set(['@lune/roblox', '@lune/net']);

export function installLoader(rt) {
  const builtins = new Map();   // name -> { factory, done, value }
  const cache = new Map();      // abs path -> value
  const loading = [];           // abs paths currently executing (cycle detection)

  rt.registerModule = (name, factory) => { builtins.set(name, { factory, done: false, value: undefined }); };
  rt.moduleCache = cache;
  /** runs fn() with abs on the loading stack (run.mjs's main file takes part in cycle detection) */
  rt.withLoading = (abs, fn) => { loading.push(abs); try { return fn(); } finally { loading.pop(); } };

  const isFile = (p) => { try { return fs.statSync(p).isFile(); } catch { return false; } };
  function resolveFile(base, spec) {
    const p = path.resolve(base, spec);
    const cands = [p + '.luau', p + '.lua', path.join(p, 'init.luau'), path.join(p, 'init.lua')];
    if (/\.(luau|lua)$/.test(p)) cands.unshift(p);
    for (const c of cands) if (isFile(c)) return c;
    return null;
  }

  rt.require = (fromFile, spec) => {
    if (typeof spec !== 'string') throw rt.makeError(`invalid argument #1 to 'require' (string expected, got ${rt.typeof(spec)})`);
    if (spec.startsWith('@') && !spec.startsWith('@self/')) {
      if (ABSENT.has(spec)) throw rt.makeError(`module '${spec}' is not available in luau-node (deliberately absent; use the rbxmock instead)`);
      const b = builtins.get(spec);
      if (!b) throw rt.makeError(`unknown built-in module '${spec}'`);
      if (!b.done) { b.value = b.factory(rt); b.done = true; }
      return b.value;
    }
    let rel = spec;
    if (spec.startsWith('@self/')) rel = './' + spec.slice(6);
    else if (!spec.startsWith('./') && !spec.startsWith('../')) {
      throw rt.makeError(`require path must start with './', '../' or '@': '${spec}'`);
    }
    const from = fromFile || (rt.currentFile && rt.currentFile()) || null;
    const baseDir = from ? path.dirname(path.resolve(rt.root, from)) : rt.root;
    const abs = resolveFile(baseDir, rel);
    if (!abs) throw rt.makeError(`module not found: '${spec}' (required from ${from ? rt.chunkName(path.resolve(rt.root, from)) : rt.root})`);
    if (cache.has(abs)) return cache.get(abs);
    const at = loading.indexOf(abs);
    if (at >= 0) {
      const cycle = loading.slice(at).concat([abs]).map((p) => rt.chunkName(p)).join(' -> ');
      throw rt.makeError(`cyclic require detected: ${cycle}`);
    }
    const src = fs.readFileSync(abs, 'latin1');
    const fn = rt.loadChunk(src, rt.chunkName(abs), undefined, { file: abs });
    loading.push(abs);
    let res;
    try {
      res = rt.call(fn, []);
    } finally {
      loading.pop();
    }
    if (res.length !== 1) throw rt.makeError(`module must return a single value (${rt.chunkName(abs)} returned ${res.length})`);
    cache.set(abs, res[0]);
    return res[0];
  };
}
