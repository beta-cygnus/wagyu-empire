// bigstack.mjs — run a CLI entry point on a worker thread with a large stack.
//
// The Windows main thread has a 1 MB stack, which in --co mode (every Lua frame is a JS generator frame plus
// its resume frames) limits Lua recursion to ~3000 levels. Real Luau allows far deeper recursion (its limit is
// the 1M-slot Lua stack). A worker thread created with resourceLimits.stackSizeMb gets a real OS stack of that
// size and a matching V8 limit, so deep recursion works in both modes and runaway recursion still ends in a
// catchable "stack overflow".
//
// Usage at the top of an entry module:
//   import { relaunchOnBigStack } from './bigstack.mjs';
//   if (!relaunchOnBigStack(import.meta.url)) await main();
// The parent only waits for the worker and copies its exit code. Entry modules must write output with
// fs.writeSync (fd 1 / 2) — synchronous writes on a worker go straight to the process's file descriptors.
// Set LUAU_NODE_NO_WORKER=1 to run on the main thread instead.
import { Worker, isMainThread } from 'node:worker_threads';
import fs from 'node:fs';

export const STACK_MB = 64;

export function relaunchOnBigStack(entryUrl, stackMb = STACK_MB) {
  if (!isMainThread || process.env.LUAU_NODE_NO_WORKER === '1') return false;
  const w = new Worker(new URL(entryUrl), {
    argv: process.argv.slice(2),
    resourceLimits: { stackSizeMb: stackMb },
    env: process.env,
  });
  w.on('error', (e) => {
    try { fs.writeSync(2, `luau-node: internal error: ${e && (e.stack || e.message) || e}\n`); } catch { /* ignore */ }
    process.exitCode = 1;
  });
  w.on('exit', (code) => {
    if (code !== 0 || process.exitCode === undefined) process.exitCode = code;
  });
  return true;
}
