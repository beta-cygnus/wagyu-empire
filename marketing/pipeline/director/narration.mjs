// Narration: Windows TTS through tts.ps1, cached by text hash, trimmed to the spoken part and measured.
// Word timings are estimated from character counts inside each line's measured speech span.
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { CACHE_DIR, PIPELINE_DIR, WORK_DIR, DirectorError, ensureDir, sha1 } from './util.mjs';
import { readWav, writeWav, speechBounds, resample } from './wav.mjs';
import { SR } from './synth.mjs';

export const TTS_SCRIPT = path.join(PIPELINE_DIR, 'tts.ps1');
const TTS_CACHE = path.join(CACHE_DIR, 'tts');
const TTS_VERSION = 2;

/** Make text speakable: currency, multipliers, symbols. Captions keep the original text. */
export function speakable(text) {
  const mult = { k: 'thousand', K: 'thousand', M: 'million', m: 'million', B: 'billion', b: 'billion' };
  return String(text)
    .replace(/¥\s?([\d][\d,]*(?:\.\d+)?)\s?([kKmMbB])\b/g, (_, n, s) => `${n} ${mult[s]} yen`)
    .replace(/¥\s?([\d][\d,]*(?:\.\d+)?)/g, '$1 yen')
    .replace(/(\d)\s?[x×]\b/g, '$1 times')
    .replace(/×/g, ' times ')
    .replace(/\bBMS\b/g, 'B M S')
    .replace(/&/g, ' and ')
    .replace(/[{}\\#*_~^<>|]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

/** Split a narration line into caption words with weights (character counts + punctuation pauses). */
export function wordWeights(text) {
  const words = String(text).replace(/[{}\\]/g, '').trim().split(/\s+/).filter(Boolean);
  return words.map((w) => {
    const core = w.replace(/[^\p{L}\p{N}¥$%]/gu, '');
    let weight = Math.max(1, core.length) + 1.2;
    if (/\d/.test(core)) weight += core.replace(/\D/g, '').length * 1.6; // numbers are read out long
    if (/[.!?]$/.test(w)) weight += 2.5;
    else if (/[,;:]$/.test(w)) weight += 1.5;
    return { word: w, weight };
  });
}

/** Distribute words over [t0, t1] proportionally to their weights. Pause weight sits after the word. */
export function wordTimings(text, t0, t1) {
  const ww = wordWeights(text);
  const total = ww.reduce((s, w) => s + w.weight, 0) || 1;
  const span = Math.max(0.05, t1 - t0);
  let acc = t0;
  return ww.map(({ word, weight }) => {
    const start = acc;
    acc += (weight / total) * span;
    return { word, start, end: acc };
  });
}

/**
 * Synthesize every narration line (cached) and return per-line PCM + measured duration.
 * @param {{text:string}[]} lines
 * @param {{name:'david'|'zira'|'none', rate:number}} voice
 * @returns {Promise<({ text, samples: Float32Array, duration: number, cached: boolean }|null)[]>}
 */
export async function synthesizeLines(lines, voice, log) {
  if (voice.name === 'none') return lines.map(() => null);
  ensureDir(TTS_CACHE);
  const item = (text, rate) => {
    const spoken = speakable(text);
    const key = sha1(`${TTS_VERSION}|${voice.name}|${rate}|${spoken}`).slice(0, 20);
    return { text, spoken, rate, raw: path.join(TTS_CACHE, `${key}.raw.wav`), trimmed: path.join(TTS_CACHE, `${key}.wav`) };
  };
  let plan = lines.map((l) => (!l || !l.text || !l.text.trim() ? null : item(l.text, voice.rate)));
  const fresh = new Set();
  runTts(plan.filter((p) => p && !fs.existsSync(p.trimmed)), voice, log, fresh);
  // PF: captions must stay up >= 0.06 s per character. A line the voice reads faster than ~0.068 s per caption
  // character is synthesized again at a slower rate (SAPI steps are ~12 % apart; cached like any other line).
  const measure = (p) => { const w = readWav(p.trimmed); return (w.channels[0].length / w.sampleRate) / Math.max(1, p.text.length); };
  const slow = [];
  plan = plan.map((p) => {
    if (!p) return null;
    const spc = measure(p);
    if (spc >= 0.068) return p;
    const rate = Math.max(0.6, Math.round(p.rate * (spc / 0.072) * 100) / 100);
    const q = item(p.text, rate);
    slow.push(q);
    return q;
  });
  if (slow.length) {
    log?.info(`  narration: ${slow.length} line(s) read faster than the caption limit; re-voicing them slower`);
    runTts(slow.filter((p) => !fs.existsSync(p.trimmed)), voice, log, fresh);
  }
  if (!fresh.size && plan.some(Boolean)) log?.info('  narration: all lines cached');
  return plan.map((p) => {
    if (!p) return null;
    const w = readWav(p.trimmed);
    const samples = w.sampleRate === SR ? w.channels[0] : resample(w.channels[0], w.sampleRate, SR);
    return { text: p.text, samples, duration: samples.length / SR, cached: !fresh.has(p.trimmed), rate: p.rate };
  });
}

/** Run tts.ps1 for these items: time-scaled timeout, one retry, then trim and cache each WAV. */
function runTts(todo, voice, log, fresh) {
  if (!todo.length) return;
  if (process.platform !== 'win32') throw new DirectorError('narration needs Windows TTS (System.Speech); use "voice": { "name": "none" } on other systems');
  ensureDir(WORK_DIR);
  const jobsFile = path.join(WORK_DIR, `tts_jobs_${process.pid}.json`);
  fs.writeFileSync(jobsFile, JSON.stringify(todo.map((p) => ({ text: p.spoken, voice: voice.name, rate: p.rate, out: p.raw }))), 'utf8');
  // PF: the timeout scales with the text (PowerShell + System.Speech start-up is slow when memory is short), and a
  // failed or timed-out attempt is retried once with twice the time before the video is reported as failed.
  const chars = todo.reduce((n, p) => n + p.spoken.length, 0);
  const base = Math.round(45000 + chars * 120 + todo.length * 3000);
  log?.info(`  narration: synthesizing ${todo.length} line(s) with ${voice.name}, timeout ${(base / 1000).toFixed(0)}s`);
  let res = null;
  const errors = [];
  for (let attempt = 1; attempt <= 2; attempt++) {
    const timeout = base * attempt;
    const t0 = Date.now();
    res = spawnSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', TTS_SCRIPT, '-Jobs', jobsFile, '-SampleRate', String(SR)], { encoding: 'utf8', windowsHide: true, timeout, killSignal: 'SIGKILL' });
    const secs = ((Date.now() - t0) / 1000).toFixed(1);
    const missing = todo.filter((p) => !fs.existsSync(p.raw));
    if (!res.error && res.status === 0 && !missing.length) { if (attempt > 1) log?.warn(`  narration: attempt ${attempt} succeeded in ${secs}s`); break; }
    const why = res.error ? (res.error.code === 'ETIMEDOUT' ? `timed out after ${(timeout / 1000).toFixed(0)}s` : res.error.message)
      : res.status !== 0 ? `exit ${res.status}: ${(res.stderr || res.stdout || '').trim().split('\n').slice(-3).join(' ')}` : `${missing.length} WAV file(s) missing`;
    errors.push(`attempt ${attempt}: ${why}`);
    log?.warn(`  narration: TTS attempt ${attempt} failed (${why})${attempt < 2 ? '; retrying once' : ''}`);
    res = null;
  }
  try { fs.unlinkSync(jobsFile); } catch { /* ignore */ }
  if (!res) throw new DirectorError(`TTS failed for ${todo.length} line(s) (${chars} characters): ${errors.join('; ')}`, { code: 'TTS' });
  for (const p of todo) {
    const w = readWav(p.raw);
    let mono = w.channels[0];
    if (w.sampleRate !== SR) mono = resample(mono, w.sampleRate, SR);
    const { start, end } = speechBounds(mono, SR);
    if (end <= start) throw new DirectorError(`TTS produced silence for: "${p.text}"`);
    writeWav(p.trimmed, [mono.slice(start, end)], SR);
    fresh.add(p.trimmed);
    try { fs.unlinkSync(p.raw); } catch { /* ignore */ }
  }
}

/** Group timed words into caption chunks: <= maxWords, <= maxChars, break after sentence punctuation. */
export function chunkWords(words, maxWords = 3, maxChars = 20) {
  const chunks = [];
  let cur = [];
  const flush = () => { if (cur.length) chunks.push({ words: cur, start: cur[0].start, end: cur[cur.length - 1].end }); cur = []; };
  for (const w of words) {
    const len = cur.map((x) => x.word).join(' ').length + w.word.length + 1;
    if (cur.length && (cur.length >= maxWords || len > maxChars)) flush();
    cur.push(w);
    if (/[.!?;:]$/.test(w.word) || (/,$/.test(w.word) && cur.length >= 2)) flush();
  }
  flush();
  return chunks;
}
