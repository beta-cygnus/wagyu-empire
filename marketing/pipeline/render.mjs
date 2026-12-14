#!/usr/bin/env node
// Render storyboards to vertical short-form video (MARKETING_FRAME section 4).
//
//   node marketing/pipeline/render.mjs <storyboard.json | folder> [options]
//     --draft              540x960 @ 15 fps, fast encode (use for every test)
//     --wide               1920x1080 (with --draft: 960x540) for long-form platforms
//     --out <file|dir>     output .mp4 file (single storyboard) or folder (default marketing/out/)
//     --from-shot N        first shot to render (1-based), for quick iteration
//     --to-shot M          last shot to render (1-based)
//     --engine real|stub|auto   real (default) = PV1 engine; stub = flat-colour test engine; auto = real, else stub
//     --captions word|line|none override the storyboard caption mode
//     --threads N          x264 threads (default 2)
//     --seconds N          render only the first N seconds (quick final-preset checks)
//     --keep               keep work files (and write <name>.ass next to the video)
//     --quiet              only warnings and errors
//
// Folders render sequentially (one ffmpeg process at a time). Exit code 0 = all rendered, 1 = any failure,
// 2 = bad usage, 3 = ffmpeg missing.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { renderStoryboard } from './director/director.mjs';
import { listStoryboards } from './validate.mjs';
import { requireFfmpeg } from './director/ffmpeg.mjs';
import { DirectorError, makeLogger } from './director/util.mjs';

const USAGE = 'usage: node render.mjs <storyboard.json | folder> [--draft] [--wide] [--out <file|dir>] [--from-shot N] [--to-shot M] [--engine auto|real|stub] [--captions word|line|none] [--seconds N] [--threads N] [--keep] [--quiet]';

export function parseArgs(argv) {
  // Integration: the real engine (engine/index.mjs) is the default and a load failure is an error.
  // `--engine stub` keeps the flat-colour stand-in for fast tests; `--engine auto` falls back to it.
  const o = { targets: [], draft: false, wide: false, keep: false, quiet: false, engine: 'real' };
  const num = (v, flag) => {
    const n = Number(v);
    if (!Number.isInteger(n) || n < 1) throw new DirectorError(`${flag} needs a positive whole number; got ${v}`, { exitCode: 2 });
    return n;
  };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const val = () => { if (i + 1 >= argv.length) throw new DirectorError(`${a} needs a value`, { exitCode: 2 }); return argv[++i]; };
    switch (a) {
      case '--draft': o.draft = true; break;
      case '--wide': o.wide = true; break;
      case '--keep': o.keep = true; break;
      case '--quiet': case '-q': o.quiet = true; break;
      case '--out': case '-o': o.out = val(); break;
      case '--from-shot': o.fromShot = num(val(), a); break;
      case '--to-shot': o.toShot = num(val(), a); break;
      case '--engine': o.engine = val(); if (!['auto', 'real', 'stub'].includes(o.engine)) throw new DirectorError('--engine must be auto, real or stub', { exitCode: 2 }); break;
      case '--captions': o.captions = val(); if (!['word', 'line', 'none'].includes(o.captions)) throw new DirectorError('--captions must be word, line or none', { exitCode: 2 }); break;
      case '--threads': o.threads = num(val(), a); break;
      case '--seconds': o.seconds = num(val(), a); break;
      case '-h': case '--help': o.help = true; break;
      default:
        if (a.startsWith('-')) throw new DirectorError(`unknown flag ${a}\n${USAGE}`, { exitCode: 2 });
        o.targets.push(a);
    }
  }
  if (o.fromShot && o.toShot && o.toShot < o.fromShot) throw new DirectorError('--to-shot must be >= --from-shot', { exitCode: 2 });
  return o;
}

async function main() {
  let o;
  try { o = parseArgs(process.argv.slice(2)); } catch (e) { process.stderr.write(`${e.message}\n`); return e.exitCode ?? 2; }
  if (o.help || !o.targets.length) { process.stdout.write(`${USAGE}\n`); return o.help ? 0 : 2; }
  const log = makeLogger({ quiet: o.quiet });
  try { os.setPriority(os.constants.priority.PRIORITY_BELOW_NORMAL); } catch { /* not permitted: fine */ }
  try { requireFfmpeg(); } catch (e) { log.error(e.message); return e.exitCode ?? 3; }

  const files = [];
  for (const t of o.targets) {
    if (!fs.existsSync(t)) { log.error(`not found: ${t}`); return 2; }
    files.push(...listStoryboards(t));
  }
  if (files.length > 1 && o.out && /\.mp4$/i.test(o.out)) { log.error('--out must be a folder when rendering several storyboards'); return 2; }
  if (files.length > 1 && (o.fromShot || o.toShot)) log.warn('--from-shot / --to-shot apply to every storyboard in the folder');

  let failed = 0;
  const results = [];
  for (const [i, f] of files.entries()) {
    if (files.length > 1) log.info(`[${i + 1}/${files.length}] ${path.basename(f)}`);
    try {
      results.push(await renderStoryboard(f, { ...o, log }));
    } catch (e) {
      failed++;
      if (e instanceof DirectorError) log.error(`${path.basename(f)}: ${e.message}`);
      else log.error(`${path.basename(f)}: ${e.stack || e}`);
      if (e.code === 'NO_FFMPEG') break;
    }
  }
  if (files.length > 1) log.info(`\n${results.length}/${files.length} rendered${failed ? `, ${failed} failed` : ''}`);
  return failed ? 1 : 0;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().then((code) => { process.exitCode = code; }, (e) => { process.stderr.write(`render: ${e.stack || e}\n`); process.exitCode = 1; });
}
