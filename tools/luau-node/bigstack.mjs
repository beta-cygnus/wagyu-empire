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
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const STACK_MB = 64;
const HEAP_MB = Math.max(256, Number(process.env.LUAU_NODE_MAX_HEAP_MB) || 1536);

// Machine-wide gate: at most SLOTS luau-node runs at a time (memory is the scarce resource on this machine:
// each run holds 0.3 to 1.5 GB). Extra runs wait for a free slot instead of exhausting memory for everyone.
// A slot is a lock file holding the owner's process id; a slot whose owner is dead is reclaimed.
const SLOTS = Math.max(1, Number(process.env.LUAU_NODE_SLOTS) || 8);
const MIN_FREE_MB = Math.max(0, Number(process.env.LUAU_NODE_MIN_FREE_MB) || 3000);
const SLOT_DIR = fileURLToPath(new URL('../../build/run/luau-slots/', import.meta.url));

function pidAlive(pid) {
  try { process.kill(pid, 0); return true; } catch (e) { return e.code === 'EPERM'; }
}

function trySlot(file) {
  try {
    const fd = fs.openSync(file, 'wx');
    fs.writeSync(fd, String(process.pid));
    fs.closeSync(fd);
    return true;
  } catch (e) {
    if (e.code !== 'EEXIST') throw e;
    return false;
  }
}

function acquireSlot() {
  if (process.env.LUAU_NODE_NO_GATE === '1') return null;
  try {
    fs.mkdirSync(SLOT_DIR, { recursive: true });
    const sleeper = new Int32Array(new SharedArrayBuffer(4));
    const deadline = Date.now() + 20 * 60 * 1000;
    let announced = false;
    for (;;) {
      // Never start a run while the machine is short of memory (other programs share it).
      const starved = os.freemem() < MIN_FREE_MB * 1024 * 1024;
      for (let i = 0; !starved && i < SLOTS; i++) {
        const file = path.join(SLOT_DIR, `slot-${i}.lock`);
        if (trySlot(file)) return file;
        let stale = false;
        try {
          const holder = Number(fs.readFileSync(file, 'utf8'));
          const ageMs = Date.now() - fs.statSync(file).mtimeMs;
          stale = (Number.isFinite(holder) && holder > 0 && !pidAlive(holder)) || ageMs > 45 * 60 * 1000;
        } catch { /* just released or still being written */ }
        if (stale) {
          try { fs.unlinkSync(file); } catch { /* another run reclaimed it first */ }
          if (trySlot(file)) return file;
        }
      }
      if (Date.now() > deadline) return null; // run ungated rather than never
      if (!announced) {
        announced = true;
        try { fs.writeSync(2, `luau-node: waiting for a free slot (at most ${SLOTS} runs at a time, and none while less than ${MIN_FREE_MB} MB of memory is free). This is normal: do not start more runs in parallel.\n`); } catch { /* ignore */ }
      }
      Atomics.wait(sleeper, 0, 0, 750);
    }
  } catch {
    return null; // the gate must never be the reason a run fails
  }
}

export function relaunchOnBigStack(entryUrl, stackMb = STACK_MB) {
  if (!isMainThread || process.env.LUAU_NODE_NO_WORKER === '1') return false;
  const slot = acquireSlot();
  if (slot) {
    process.env.LUAU_NODE_NO_GATE = '1'; // a run that starts another run must not wait on itself
    process.on('exit', () => { try { fs.unlinkSync(slot); } catch { /* ignore */ } });
  }
  const w = new Worker(new URL(entryUrl), {
    argv: process.argv.slice(2),
    // Memory cap: at 21:23 on 2026-12-13 twenty-two test processes held 15 GB and left the machine 2 GB free
    // (one end-to-end run alone held 2.9 GB). A run that needs more than the cap is a finding, not a default.
    resourceLimits: { stackSizeMb: stackMb, maxOldGenerationSizeMb: HEAP_MB },
    env: process.env,
  });
  w.on('error', (e) => {
    if (e && e.code === 'ERR_WORKER_OUT_OF_MEMORY') {
      try { fs.writeSync(2, `luau-node: memory cap of ${HEAP_MB} MB exceeded; the run was stopped. A test that needs this much memory is a finding (shrink the scenario or split the file); LUAU_NODE_MAX_HEAP_MB raises the cap for one run.\n`); } catch { /* ignore */ }
      process.exitCode = 1;
      return;
    }
    try { fs.writeSync(2, `luau-node: internal error: ${e && (e.stack || e.message) || e}\n`); } catch { /* ignore */ }
    process.exitCode = 1;
  });
  w.on('exit', (code) => {
    if (code !== 0 || process.exitCode === undefined) process.exitCode = code;
  });
  return true;
}
