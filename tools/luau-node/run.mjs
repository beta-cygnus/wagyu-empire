#!/usr/bin/env node
// run.mjs — CLI, mirrors `lune run`:
//   node tools/luau-node/run.mjs [--co] [--shuffle=<int>] [--dump-js] <script.luau> [--] [args...]
// --dump-js prints the compiled JavaScript of the script (in the selected mode) and exits without running.
// Uncaught Lua errors print "<message>\nstack traceback:\n<frames>" on stderr and exit with code 1.
// The script runs on a worker thread with a 64 MB stack (see bigstack.mjs) so deep Lua recursion works;
// LUAU_NODE_NO_WORKER=1 runs it on the main thread.
import fs from 'node:fs';
import path from 'node:path';
import { relaunchOnBigStack } from './bigstack.mjs';

const err = (s) => fs.writeSync(2, Buffer.from(s, 'latin1'));

function usage(msg) {
  if (msg) err(msg + '\n');
  err('usage: node tools/luau-node/run.mjs [--co] [--shuffle=<int>] [--dump-js] <script.luau> [--] [args...]\n');
  process.exit(2);
}

async function main() {
  const { createRuntime, loadPieces, LuaError, errorValue, rawTostring } = await import('./runtime.mjs');
  const argv = process.argv.slice(2);
  let co = false, shuffle = null, dump = false, script = null;
  let i = 0;
  for (; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--co') co = true;
    else if (a === '--dump-js') dump = true;
    else if (a.startsWith('--shuffle=')) {
      shuffle = Number(a.slice(10));
      if (!Number.isInteger(shuffle)) usage(`bad --shuffle value: ${a}`);
    } else if (a === '--help' || a === '-h') usage();
    else if (a.startsWith('--') && script === null) usage(`unknown option ${a}`);
    else { script = a; i++; break; }
  }
  if (script === null) usage('missing script path');
  let rest = argv.slice(i);
  if (rest[0] === '--') rest = rest.slice(1);
  // process.args are byte strings (latin1 view of the UTF-8 bytes)
  const args = rest.map((s) => Buffer.from(s, 'utf8').toString('latin1'));

  await loadPieces();
  const rt = createRuntime({ co, shuffle: shuffle === null ? undefined : shuffle, root: process.cwd(), args });
  process.on('exit', () => { try { rt.flush(); } catch { /* ignore */ } });
  if (rt.missing.length && process.env.LUAU_NODE_QUIET !== '1') {
    err(`luau-node: unavailable pieces: ${rt.missing.join('; ')}\n`);
  }

  const abs = path.resolve(script);
  if (!fs.existsSync(abs)) { err(`luau-node: no such file: ${script}\n`); process.exit(1); }

  if (dump) {
    try {
      const src = fs.readFileSync(abs, 'latin1');
      fs.writeSync(1, rt.compile(src, rt.chunkName(abs)) + '\n');
      process.exit(0);
    } catch (e) {
      err(String(e instanceof LuaError ? e.value : e.stack || e) + '\n');
      process.exit(1);
    }
  }

  try {
    rt.runFile(abs);
    rt.flush();
    process.exitCode = 0;
  } catch (e) {
    try { rt.flush(); } catch { /* ignore */ }
    const v = errorValue(e);
    const msg = typeof v === 'string' ? v : rawTostring(v);
    let tb = e instanceof LuaError ? (e.luaTraceback || '') : '';
    if (!(e instanceof LuaError) && !(e instanceof RangeError) && e && e.stack) tb = String(e.stack) + '\n';
    err(`${msg}\nstack traceback:\n${tb}`);
    process.exitCode = 1;
  }
}

if (!relaunchOnBigStack(import.meta.url)) await main();
