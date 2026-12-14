// ffmpeg / ffprobe helpers: discovery with a clean error, filter-path escaping, low-priority child processes,
// the audio mix (ducking + effects + two-pass loudnorm) and the streaming video encoder.
import os from 'node:os';
import { spawn, spawnSync } from 'node:child_process';
import { DirectorError } from './util.mjs';

let checked = null;
export function requireFfmpeg() {
  if (checked) return checked;
  const bin = process.env.FFMPEG || 'ffmpeg';
  const probe = process.env.FFPROBE || 'ffprobe';
  const r = spawnSync(bin, ['-hide_banner', '-version'], { encoding: 'utf8', windowsHide: true });
  if (r.error || r.status !== 0) {
    throw new DirectorError(`ffmpeg was not found (tried "${bin}"). Put ffmpeg on PATH or set the FFMPEG environment variable.`, { code: 'NO_FFMPEG', exitCode: 3 });
  }
  const filters = spawnSync(bin, ['-hide_banner', '-filters'], { encoding: 'utf8', windowsHide: true }).stdout || '';
  for (const f of ['ass', 'sidechaincompress', 'loudnorm']) {
    if (!new RegExp(`\\s${f}\\s`).test(filters)) throw new DirectorError(`this ffmpeg build lacks the "${f}" filter (need a full build with libass)`, { code: 'NO_FFMPEG', exitCode: 3 });
  }
  checked = { bin, probe, version: (r.stdout.split('\n')[0] || '').trim() };
  return checked;
}

/**
 * Escape a file path for use as a filter option value inside a filtergraph (two levels):
 * level 1 (option value) escapes \ : '   then level 2 (graph) escapes \ ' [ ] , ;
 * On Windows "C:\x\y.ass" becomes "C\\:/x/y.ass" (the drive colon must not end the option).
 */
export function filterPath(p) {
  const l1 = p.replace(/\\/g, '/').replace(/[\\:']/g, (c) => `\\${c}`);
  return l1.replace(/[\\'[\],;]/g, (c) => `\\${c}`);
}

export function lowerPriority(pid) {
  try { os.setPriority(pid, os.constants.priority.PRIORITY_BELOW_NORMAL); return true; } catch { return false; }
}

/** Run ffmpeg to completion (low priority). Resolves stdout+stderr; rejects with the tail of stderr. */
export function runFfmpeg(args, { cwd, label = 'ffmpeg' } = {}) {
  const { bin } = requireFfmpeg();
  return new Promise((resolve, reject) => {
    const child = spawn(bin, args, { cwd, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
    lowerPriority(child.pid);
    let out = '';
    let err = '';
    child.stdout.on('data', (d) => { out += d; });
    child.stderr.on('data', (d) => { err += d; if (err.length > 200000) err = err.slice(-100000); });
    child.on('error', (e) => reject(new DirectorError(`${label}: ${e.message}`)));
    child.on('close', (code) => {
      if (code === 0) resolve({ stdout: out, stderr: err });
      else reject(new DirectorError(`${label} failed (exit ${code}):\n${err.trim().split('\n').slice(-12).join('\n')}`));
    });
  });
}

/**
 * Mix narration (mono), music (stereo) and effects (mono) into the final 48 kHz stereo track:
 * music is ducked under speech with sidechaincompress, then everything is loudness-normalized to -14 LUFS
 * (two-pass loudnorm, linear mode, true peak -1.5 dBTP).
 */
export async function mixAudio({ voice, music, effects, out, duration, hasVoice, cwd }) {
  const musicGain = hasVoice ? 0.55 : 0.85;
  const graph = (tail) => [
    '[0:a]aformat=sample_rates=48000:channel_layouts=stereo,asplit=2[vo][key]',
    `[1:a]aformat=sample_rates=48000:channel_layouts=stereo,volume=${musicGain}[mu]`,
    '[mu][key]sidechaincompress=threshold=0.015:ratio=8:attack=20:release=450:knee=4[duck]',
    // effects bus at 0.6 (was 0.9): measured in integration, effects sat level with the narration
    '[2:a]aformat=sample_rates=48000:channel_layouts=stereo,volume=0.6[fx]',
    `[vo][duck][fx]amix=inputs=3:normalize=0:duration=longest,atrim=0:${duration.toFixed(3)},${tail}`,
  ].join(';');
  const inputs = ['-i', voice, '-i', music, '-i', effects];
  // pass 1: measure
  const p1 = await runFfmpeg(['-hide_banner', '-nostats', '-y', ...inputs, '-filter_complex', graph('loudnorm=I=-14:TP=-2.5:LRA=11:print_format=json[out]'), '-map', '[out]', '-f', 'null', '-'], { cwd, label: 'audio mix (measure)' });
  const m = /\{[\s\S]*?"input_i"[\s\S]*?\}/.exec(p1.stderr);
  let ln = 'loudnorm=I=-14:TP=-2.5:LRA=11';
  if (m) {
    const j = JSON.parse(m[0]);
    if (Number.isFinite(Number(j.input_i)) && Number(j.input_i) > -70) {
      ln += `:measured_I=${j.input_i}:measured_TP=${j.input_tp}:measured_LRA=${j.input_lra}:measured_thresh=${j.input_thresh}:offset=${j.target_offset}:linear=true`;
    }
  }
  // pass 2: apply
  await runFfmpeg(['-hide_banner', '-nostats', '-y', ...inputs, '-filter_complex', graph(`${ln},aresample=48000[out]`), '-map', '[out]', '-ac', '2', '-ar', '48000', '-c:a', 'pcm_s16le', out], { cwd, label: 'audio mix' });
  // PF: linear loudnorm cannot raise the gain past the true-peak ceiling, so a peaky mix landed at -15.4 LUFS.
  // Check the result; when it misses -14 by more than 0.5 LU, apply again in dynamic mode (which hits the target).
  let m2 = await measureAudio(out);
  let mode = 'linear';
  if (m2.I !== null && Math.abs(m2.I + 14) > 0.5) {
    await runFfmpeg(['-hide_banner', '-nostats', '-y', ...inputs, '-filter_complex', graph('loudnorm=I=-14:TP=-2.5:LRA=11,aresample=48000[out]'), '-map', '[out]', '-ac', '2', '-ar', '48000', '-c:a', 'pcm_s16le', out], { cwd, label: 'audio mix (dynamic)' });
    m2 = await measureAudio(out);
    mode = 'dynamic';
  }
  return { file: out, ...m2, mode };
}

/** Integrated loudness, true peak and loudness range of a file's audio (ebur128 with true-peak metering). */
export async function measureAudio(file) {
  const r = await runFfmpeg(['-hide_banner', '-nostats', '-threads', '2', '-i', file, '-vn', '-af', 'ebur128=peak=true', '-f', 'null', '-'], { label: 'loudness check' });
  const tail = r.stderr.slice(r.stderr.lastIndexOf('Summary:'));
  const num = (re) => { const m = re.exec(tail); return m ? Number(m[1]) : null; };
  return { I: num(/I:\s*(-?[\d.]+) LUFS/), LRA: num(/LRA:\s*(-?[\d.]+) LU/), TP: num(/Peak:\s*(-?[\d.]+|-inf) dBFS/) };
}

/** Integrated loudness (LUFS) of a media file, via the ebur128 filter. */
export async function measureLufs(file) {
  const r = await runFfmpeg(['-hide_banner', '-nostats', '-i', file, '-vn', '-af', 'ebur128', '-f', 'null', '-'], { label: 'loudness check' });
  const m = /Integrated loudness:\s*I:\s*(-?[\d.]+) LUFS/.exec(r.stderr);
  return m ? Number(m[1]) : null;
}

/**
 * Start the streaming encoder: raw RGBA frames on stdin + the mixed audio, ASS burned in, H.264 + AAC.
 * Returns { write(frame), end() } where write respects back-pressure.
 */
export function startEncoder({ width, height, fps, audio, assFile, fontsDir, out, preset, crf, duration, threads = 2, cwd }) {
  const { bin } = requireFfmpeg();
  const vf = [`ass=filename=${filterPath(assFile)}${fontsDir ? `:fontsdir=${filterPath(fontsDir)}` : ''}`, 'format=yuv420p'].join(',');
  const args = [
    '-hide_banner', '-loglevel', 'error', '-nostats', '-y',
    '-f', 'rawvideo', '-pix_fmt', 'rgba', '-s', `${width}x${height}`, '-framerate', String(fps), '-i', 'pipe:0',
    '-i', audio,
    '-filter_complex', `[0:v]${vf}[v]`, '-map', '[v]', '-map', '1:a',
    '-c:v', 'libx264', '-preset', preset, '-crf', String(crf), '-profile:v', 'high', '-pix_fmt', 'yuv420p',
    '-threads', String(threads), '-filter_threads', '1', '-r', String(fps), '-g', String(fps * 2),
    '-color_primaries', 'bt709', '-color_trc', 'bt709', '-colorspace', 'bt709',
    '-c:a', 'aac', '-b:a', '192k', '-ar', '48000', '-ac', '2',
    '-t', duration.toFixed(3), '-movflags', '+faststart', '-max_muxing_queue_size', '4096',
    out,
  ];
  const child = spawn(bin, args, { cwd, windowsHide: true, stdio: ['pipe', 'ignore', 'pipe'] });
  lowerPriority(child.pid);
  let err = '';
  child.stderr.on('data', (d) => { err += d; if (err.length > 100000) err = err.slice(-50000); });
  let failed = null;
  const done = new Promise((resolve, reject) => {
    child.on('error', (e) => { failed = e; reject(new DirectorError(`encoder: ${e.message}`)); });
    child.on('close', (code) => {
      if (code === 0) resolve();
      else { failed = new Error(err); reject(new DirectorError(`encoder failed (exit ${code}):\n${err.trim().split('\n').slice(-12).join('\n')}`)); }
    });
  });
  child.stdin.on('error', () => { /* surfaced through `done` */ });
  return {
    async write(frame) {
      if (failed) throw new DirectorError(`encoder stopped: ${err.trim().split('\n').slice(-6).join('\n')}`);
      // Buffer.from(typedArray) copies, so an engine that reuses its frame buffer cannot corrupt queued frames
      const ok = child.stdin.write(Buffer.from(frame));
      if (!ok) await new Promise((r) => child.stdin.once('drain', r));
    },
    async end() { child.stdin.end(); await done; },
    kill() { try { child.kill(); } catch { /* ignore */ } },
    done,
  };
}

/** Extract one frame as PNG. */
export function extractFrame(video, time, png) {
  return runFfmpeg(['-hide_banner', '-nostats', '-y', '-ss', time.toFixed(3), '-i', video, '-frames:v', '1', '-update', '1', png], { label: 'cover frame' });
}

export function ffprobeJson(file) {
  const { probe } = requireFfmpeg();
  const r = spawnSync(probe, ['-v', 'error', '-show_streams', '-show_format', '-of', 'json', file], { encoding: 'utf8', windowsHide: true });
  if (r.status !== 0) throw new DirectorError(`ffprobe failed: ${r.stderr}`);
  return JSON.parse(r.stdout);
}
