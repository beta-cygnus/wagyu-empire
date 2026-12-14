import { Worker, isMainThread, workerData } from 'node:worker_threads';
import fs from 'node:fs';
if (isMainThread) {
  for (const mb of [4, 64, 256, 1024]) {
    await new Promise((res) => {
      const w = new Worker(new URL(import.meta.url), { workerData: mb, resourceLimits: { stackSizeMb: mb } });
      w.on('exit', (c) => { console.log('mb', mb, 'exit', c); res(); });
      w.on('error', (e) => console.log('err', e.message));
    });
  }
} else {
  function* g(n) { if (n === 0) return 0; return 1 + (yield* g(n - 1)); }
  let lo = 0;
  for (const d of [1000, 5000, 20000, 100000, 400000]) { try { g(d).next(); lo = d; } catch { break; } }
  fs.writeSync(1, `max ok depth ${lo}\n`);
  process.exitCode = 3;
}
