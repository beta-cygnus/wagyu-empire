#!/usr/bin/env node
// Contact sheet for review: two frames per second with a time code on each, ten per row, one JPEG per video.
//
//   node marketing/pipeline/sheet.mjs <video.mp4 | folder> [...] [--out <dir>] [--cols 10] [--width 216] [--fps 2]
//
// Default output: marketing/out/review/<video name>_sheet.jpg. One ffmpeg process at a time, below-normal
// priority, 2 threads. A 25 s video gives 50 tiles in 5 rows (2160 px wide at the default tile width).
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { requireFfmpeg, runFfmpeg, filterPath } from './director/ffmpeg.mjs';
import { MARKETING_DIR, ensureDir } from './director/util.mjs';
import { listVideos } from './probe.mjs';

const FONT = 'C:/Windows/Fonts/arialbd.ttf';

export async function contactSheet(file, { outDir, cols = 10, width = 216, fps = 2 } = {}) {
  const { probe } = requireFfmpeg();
  const r = spawnSync(probe, ['-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', file], { encoding: 'utf8', windowsHide: true });
  const dur = Number((r.stdout || '').trim()) || 1;
  const n = Math.max(1, Math.ceil(dur * fps));
  cols = Math.min(cols, n);
  const rows = Math.ceil(n / cols);
  const out = path.join(ensureDir(outDir), `${path.basename(file).replace(/\.mp4$/i, '')}_sheet.jpg`);
  const font = fs.existsSync(FONT) ? `fontfile=${filterPath(FONT)}:` : '';
  const label = `drawtext=${font}text='%{pts\\:hms}':x=4:y=4:fontsize=${Math.round(width / 9)}:fontcolor=yellow:box=1:boxcolor=black@0.7:boxborderw=3`;
  const vf = `fps=${fps},scale=${width}:-2,${label},tile=${cols}x${rows}:padding=4:margin=4:color=0x202020`;
  await runFfmpeg(['-hide_banner', '-loglevel', 'error', '-nostats', '-y', '-threads', '2', '-i', file, '-vf', vf, '-frames:v', '1', '-q:v', '3', '-update', '1', out], { label: `sheet ${path.basename(file)}` });
  return { file, out, tiles: n, rows };
}

async function main(argv) {
  const args = argv.slice(2);
  const o = { outDir: path.join(MARKETING_DIR, 'out', 'review'), cols: 10, width: 216, fps: 2 };
  const targets = [];
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if (a === '--out') o.outDir = args[++i];
    else if (a === '--cols') o.cols = Number(args[++i]);
    else if (a === '--width') o.width = Number(args[++i]);
    else if (a === '--fps') o.fps = Number(args[++i]);
    else if (a === '-h' || a === '--help') { process.stdout.write('usage: node sheet.mjs <video.mp4 | folder> [...] [--out <dir>] [--cols 10] [--width 216] [--fps 2]\n'); return 0; }
    else if (a.startsWith('--')) { process.stderr.write(`unknown flag ${a}\n`); return 2; }
    else targets.push(a);
  }
  if (!targets.length) { process.stderr.write('usage: node sheet.mjs <video.mp4 | folder> [--out <dir>]\n'); return 2; }
  try { os.setPriority(os.constants.priority.PRIORITY_BELOW_NORMAL); } catch { /* fine */ }
  requireFfmpeg();
  let bad = 0;
  for (const t of targets) {
    if (!fs.existsSync(t)) { process.stderr.write(`not found: ${t}\n`); return 2; }
    for (const f of listVideos(t)) {
      try { const s = await contactSheet(f, o); process.stdout.write(`${path.basename(f)}: ${s.tiles} frames, ${s.rows} row(s) -> ${s.out}\n`); } catch (e) { bad++; process.stderr.write(`${path.basename(f)}: ${e.message.split('\n')[0]}\n`); }
    }
  }
  return bad ? 1 : 0;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main(process.argv).then((c) => { process.exitCode = c; }, (e) => { process.stderr.write(`sheet: ${e.stack || e}\n`); process.exitCode = 1; });
}
