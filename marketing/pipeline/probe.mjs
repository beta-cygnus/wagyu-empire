#!/usr/bin/env node
// Probe rendered videos against the vertical short-video limits (TikTok, Reels, Shorts), one line per video.
//
//   node marketing/pipeline/probe.mjs <video.mp4 | folder> [...] [--json] [--silence-db -45]
//
// Per video: size, frame rate, duration, integrated loudness (LUFS) and true peak, longest silence (and leading
// silence), darkest and brightest frame (mean luma at 2 frames per second, with the time), then PASS or the list
// of violated limits. One ffmpeg process per video, one at a time, at below-normal priority, 2 threads.
// Limits: 1080x1920, 30 fps, under 60 s, audio present, loudness -16..-12 LUFS, no silence over 1.5 s.
// Exit code: 0 = every video passes, 1 = at least one fails, 2 = bad usage.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { requireFfmpeg, runFfmpeg } from './director/ffmpeg.mjs';

export const LIMITS = { width: 1080, height: 1920, fps: 30, maxSec: 60, lufsMin: -16, lufsMax: -12, maxSilence: 1.5 };

export function listVideos(target) {
  const st = fs.statSync(target);
  if (st.isDirectory()) return fs.readdirSync(target).filter((f) => /\.mp4$/i.test(f)).sort().map((f) => path.join(target, f));
  return [target];
}

export async function probeVideo(file, { silenceDb = -45 } = {}) {
  const { probe } = requireFfmpeg();
  const r = spawnSync(probe, ['-v', 'error', '-show_streams', '-show_format', '-of', 'json', file], { encoding: 'utf8', windowsHide: true });
  if (r.status !== 0) return { file, error: `ffprobe: ${(r.stderr || '').trim()}` };
  const info = JSON.parse(r.stdout);
  const v = info.streams.find((s) => s.codec_type === 'video');
  const a = info.streams.find((s) => s.codec_type === 'audio');
  const [fn, fd] = String(v?.avg_frame_rate || v?.r_frame_rate || '0/1').split('/').map(Number);
  const out = {
    file, name: path.basename(file), width: v?.width ?? null, height: v?.height ?? null,
    fps: fd ? fn / fd : null, duration: Number(info.format?.duration ?? v?.duration ?? 0), audio: Boolean(a),
    vcodec: v?.codec_name, acodec: a?.codec_name ?? null,
  };
  // one decode pass: luma per sampled frame + loudness + silence
  const vf = '[0:v]fps=2,scale=96:-2,signalstats,metadata=print:key=lavfi.signalstats.YAVG[vo]';
  const af = `[0:a]ebur128=peak=true,silencedetect=n=${silenceDb}dB:d=0.3[ao]`;
  const graph = a ? `${vf};${af}` : vf;
  const res = await runFfmpeg(['-hide_banner', '-nostats', '-threads', '2', '-i', file, '-filter_complex', graph, '-map', '[vo]', ...(a ? ['-map', '[ao]'] : []), '-f', 'null', '-'], { label: `probe ${out.name}` });
  const err = res.stderr;
  // luma
  const ys = [];
  const re = /pts_time:([\d.]+)[\s\S]*?lavfi\.signalstats\.YAVG=([\d.]+)/g;
  let m;
  while ((m = re.exec(err))) ys.push({ t: Number(m[1]), y: Number(m[2]) });
  if (ys.length) {
    const dark = ys.reduce((p, q) => (q.y < p.y ? q : p));
    const bright = ys.reduce((p, q) => (q.y > p.y ? q : p));
    out.darkest = { t: dark.t, y: Math.round(dark.y) };
    out.brightest = { t: bright.t, y: Math.round(bright.y) };
  }
  if (a) {
    const sum = err.slice(err.lastIndexOf('Summary:'));
    const num = (rx) => { const k = rx.exec(sum); return k ? Number(k[1]) : null; };
    out.lufs = num(/I:\s*(-?[\d.]+) LUFS/);
    out.lra = num(/LRA:\s*(-?[\d.]+) LU/);
    out.truePeak = num(/Peak:\s*(-?[\d.]+) dBFS/);
    // silences
    const sil = [];
    let open = null;
    for (const line of err.split('\n')) {
      const s1 = /silence_start:\s*(-?[\d.]+)/.exec(line);
      const s2 = /silence_end:\s*([\d.]+)/.exec(line);
      if (s1) open = Math.max(0, Number(s1[1]));
      if (s2 && open !== null) { sil.push([open, Number(s2[1])]); open = null; }
    }
    if (open !== null) sil.push([open, out.duration]);
    const longest = sil.reduce((p, q) => (q[1] - q[0] > p[1] - p[0] ? q : p), [0, 0]);
    out.longestSilence = { start: longest[0], dur: Math.round((longest[1] - longest[0]) * 100) / 100 };
    out.leadingSilence = sil.length && sil[0][0] < 0.02 ? Math.round((sil[0][1] - sil[0][0]) * 100) / 100 : 0;
  }
  out.violations = violations(out);
  out.pass = out.violations.length === 0;
  return out;
}

export function violations(o) {
  const v = [];
  if (o.width !== LIMITS.width || o.height !== LIMITS.height) v.push(`size ${o.width}x${o.height} (want ${LIMITS.width}x${LIMITS.height})`);
  if (!o.fps || Math.abs(o.fps - LIMITS.fps) > 0.05) v.push(`fps ${o.fps?.toFixed(2)} (want ${LIMITS.fps})`);
  if (!(o.duration < LIMITS.maxSec)) v.push(`duration ${o.duration.toFixed(1)}s (want < ${LIMITS.maxSec}s)`);
  if (!o.audio) v.push('no audio');
  else {
    if (o.lufs === null || o.lufs < LIMITS.lufsMin || o.lufs > LIMITS.lufsMax) v.push(`loudness ${o.lufs} LUFS (want ${LIMITS.lufsMin}..${LIMITS.lufsMax})`);
    if (o.longestSilence && o.longestSilence.dur > LIMITS.maxSilence) v.push(`silence ${o.longestSilence.dur}s at ${o.longestSilence.start.toFixed(1)}s (max ${LIMITS.maxSilence}s)`);
  }
  return v;
}

export function formatLine(o) {
  if (o.error) return `${o.file}: ERROR ${o.error}`;
  const f = (x, d = 1) => (x === null || x === undefined ? '-' : Number(x).toFixed(d));
  return [
    o.name.padEnd(34),
    `${o.width}x${o.height}`,
    `${f(o.fps, 2)}fps`,
    `${f(o.duration, 1)}s`.padStart(6),
    o.audio ? `${f(o.lufs)} LUFS`.padStart(10) : '  no audio',
    o.audio ? `TP ${f(o.truePeak)}`.padStart(8) : '',
    o.audio ? `sil ${f(o.longestSilence?.dur, 2)}s${o.leadingSilence ? ` (lead ${o.leadingSilence}s)` : ''}`.padEnd(12) : '',
    o.darkest ? `dark ${o.darkest.y}@${f(o.darkest.t)}s` : '',
    o.brightest ? `bright ${o.brightest.y}@${f(o.brightest.t)}s` : '',
    o.pass ? 'PASS' : `FAIL: ${o.violations.join('; ')}`,
  ].join('  ');
}

async function main(argv) {
  const args = argv.slice(2);
  const targets = [];
  let json = false;
  let silenceDb = -45;
  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--json') json = true;
    else if (args[i] === '--silence-db') silenceDb = Number(args[++i]);
    else if (args[i] === '-h' || args[i] === '--help') { process.stdout.write('usage: node probe.mjs <video.mp4 | folder> [...] [--json] [--silence-db -45]\n'); return 0; }
    else if (args[i].startsWith('--')) { process.stderr.write(`unknown flag ${args[i]}\n`); return 2; }
    else targets.push(args[i]);
  }
  if (!targets.length) { process.stderr.write('usage: node probe.mjs <video.mp4 | folder> [...] [--json]\n'); return 2; }
  try { os.setPriority(os.constants.priority.PRIORITY_BELOW_NORMAL); } catch { /* fine */ }
  requireFfmpeg();
  const files = [];
  for (const t of targets) { if (!fs.existsSync(t)) { process.stderr.write(`not found: ${t}\n`); return 2; } files.push(...listVideos(t)); }
  const results = [];
  for (const f of files) {
    let o;
    try { o = await probeVideo(f, { silenceDb }); } catch (e) { o = { file: f, name: path.basename(f), error: e.message.split('\n')[0], pass: false, violations: ['probe failed'] }; }
    results.push(o);
    if (!json) process.stdout.write(`${formatLine(o)}\n`);
  }
  if (json) process.stdout.write(`${JSON.stringify(results, null, 2)}\n`);
  else if (files.length > 1) process.stdout.write(`\n${results.filter((r) => r.pass).length}/${files.length} PASS (limits: ${LIMITS.width}x${LIMITS.height}, ${LIMITS.fps} fps, < ${LIMITS.maxSec}s, audio, ${LIMITS.lufsMin}..${LIMITS.lufsMax} LUFS, silence <= ${LIMITS.maxSilence}s at ${silenceDb} dB)\n`);
  return results.every((r) => r.pass) ? 0 : 1;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main(process.argv).then((c) => { process.exitCode = c; }, (e) => { process.stderr.write(`probe: ${e.stack || e}\n`); process.exitCode = 1; });
}
