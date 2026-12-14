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
//     --still T[,T...]     render single frames at these seconds (text burned in) as <name>_tT.png; no video
//     --strict             fail a video whose layout QA reports an error (text over text, text outside the safe area)
//     --changed            batch: render only storyboards whose JSON is newer than their video, whose video is
//                          missing, or whose video was made by an older director version; idle priority
//     --dry-run            with --changed: list what would render, render nothing
//
// Folders render sequentially (one ffmpeg process at a time) and end with a summary table. Exit code 0 = all
// rendered, 1 = any failure, 2 = bad usage, 3 = ffmpeg missing.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { renderStoryboard } from './director/director.mjs';
import { listStoryboards } from './validate.mjs';
import { requireFfmpeg } from './director/ffmpeg.mjs';
import { DirectorError, makeLogger, DEFAULT_OUT_DIR, DIRECTOR_VERSION } from './director/util.mjs';

const USAGE = 'usage: node render.mjs <storyboard.json | folder> [--draft] [--wide] [--out <file|dir>] [--from-shot N] [--to-shot M] [--engine auto|real|stub] [--captions word|line|none] [--seconds N] [--still T[,T...]] [--strict] [--changed] [--threads N] [--keep] [--quiet]';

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
      case '--still': case '--stills': {
        const v = val();
        o.stills = v.split(',').map((x) => Number(x.trim()));
        if (!o.stills.length || o.stills.some((x) => !Number.isFinite(x) || x < 0)) throw new DirectorError(`--still needs seconds like 1.0,4.5; got ${v}`, { exitCode: 2 });
        break;
      }
      case '--strict': o.strict = true; break;
      case '--changed': o.changed = true; break;
      case '--dry-run': o.dryRun = true; break;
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
  try { os.setPriority(o.changed ? os.constants.priority.PRIORITY_LOW : os.constants.priority.PRIORITY_BELOW_NORMAL); } catch { /* not permitted: fine */ }
  try { requireFfmpeg(); } catch (e) { log.error(e.message); return e.exitCode ?? 3; }

  const files = [];
  for (const t of o.targets) {
    if (!fs.existsSync(t)) { log.error(`not found: ${t}`); return 2; }
    files.push(...listStoryboards(t));
  }
  if (files.length > 1 && o.out && /\.mp4$/i.test(o.out)) { log.error('--out must be a folder when rendering several storyboards'); return 2; }
  if (files.length > 1 && (o.fromShot || o.toShot)) log.warn('--from-shot / --to-shot apply to every storyboard in the folder');

  let failed = 0;
  const rows = [];
  let todo = files;
  if (o.changed) {
    todo = [];
    for (const f of files) {
      const why = staleReason(f, o);
      if (why) todo.push(f); else rows.push({ file: f, status: 'SKIPPED', note: 'up to date' });
    }
    log.info(`--changed: ${todo.length} of ${files.length} storyboard(s) need a render`);
  }
  if (o.dryRun) {
    for (const f of todo) process.stdout.write(`would render ${path.basename(f)}${o.changed ? ` (${staleReason(f, o)})` : ''}\n`);
    return 0;
  }
  for (const [i, f] of todo.entries()) {
    if (todo.length > 1) log.info(`[${i + 1}/${todo.length}] ${path.basename(f)}${o.changed ? ` (${staleReason(f, o)})` : ''}`);
    const t0 = Date.now();
    try {
      const r = await renderStoryboard(f, { ...o, log });
      const issues = (r.qa ?? []).filter((q) => q.level !== 'info').length;
      rows.push({ file: f, status: 'OK', id: r.id, dur: r.duration, issues, lufs: r.audio?.I, tp: r.audio?.TP, gates: r.blockers?.length ?? 0, secs: (Date.now() - t0) / 1000, note: r.stills ? `${r.stills.length} still(s)` : path.basename(r.out ?? '') });
      log.info(`RESULT ${path.basename(f)}: OK${r.duration ? ` ${r.duration.toFixed(1)}s` : ''}${issues ? `, ${issues} layout issue(s)` : ''}`);
    } catch (e) {
      failed++;
      const msg = e instanceof DirectorError ? e.message : (e.stack || String(e));
      log.error(`${path.basename(f)}: ${msg}`);
      log.error(`RESULT ${path.basename(f)}: FAILED (${msg.split('\n')[0]})`);
      rows.push({ file: f, status: 'FAILED', secs: (Date.now() - t0) / 1000, note: msg.split('\n')[0].slice(0, 110) });
      if (e.code === 'NO_FFMPEG') break;
    }
  }
  if (files.length > 1 || o.changed) {
    process.stdout.write(`\n${summaryTable(rows)}\n`);
    const ok = rows.filter((r) => r.status === 'OK').length;
    const sk = rows.filter((r) => r.status === 'SKIPPED').length;
    process.stdout.write(`${ok} rendered, ${failed} failed, ${sk} skipped (of ${files.length})\n`);
  }
  return failed ? 1 : 0;
}

/** Why a storyboard needs a render for --changed (null = up to date). */
export function staleReason(file, o) {
  let id;
  try { id = JSON.parse(fs.readFileSync(file, 'utf8')).id; } catch { return 'unreadable JSON (will report the error)'; }
  const suffix = o.wide ? (o.draft ? '_wide_draft' : '_wide') : (o.draft ? '_draft' : '');
  const outDir = o.out && !/\.mp4$/i.test(o.out) ? path.resolve(o.out) : DEFAULT_OUT_DIR;
  const mp4 = path.join(outDir, `${id}${suffix}.mp4`);
  if (!fs.existsSync(mp4)) return 'video missing';
  if (fs.statSync(file).mtimeMs > fs.statSync(mp4).mtimeMs) return 'storyboard changed';
  try {
    const post = JSON.parse(fs.readFileSync(mp4.replace(/\.mp4$/i, '.post.json'), 'utf8'));
    if (post.render?.director !== DIRECTOR_VERSION) return `rendered by director ${post.render?.director ?? '?'}, now ${DIRECTOR_VERSION}`;
  } catch { return 'post.json missing'; }
  return null;
}

function summaryTable(rows) {
  const head = ['#', 'storyboard', 'result', 'length', 'layout', 'LUFS', 'TP', 'gates', 'time', 'note'];
  const body = rows.map((r, i) => [String(i + 1), path.basename(r.file), r.status, r.dur ? `${r.dur.toFixed(1)}s` : '-', r.issues === undefined ? '-' : r.issues ? `${r.issues} issue(s)` : 'clean',
    r.lufs ?? '-', r.tp ?? '-', r.gates === undefined ? '-' : String(r.gates), r.secs ? `${r.secs.toFixed(0)}s` : '-', r.note ?? '']);
  const w = head.map((h, c) => Math.max(h.length, ...body.map((b) => String(b[c]).length)));
  const line = (cells) => cells.map((x, c) => String(x).padEnd(w[c])).join('  ').trimEnd();
  return [line(head), line(w.map((n) => '-'.repeat(n))), ...body.map(line)].join('\n');
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().then((code) => { process.exitCode = code; }, (e) => { process.stderr.write(`render: ${e.stack || e}\n`); process.exitCode = 1; });
}
