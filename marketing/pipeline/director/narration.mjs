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
  const plan = lines.map((l) => {
    if (!l || !l.text || !l.text.trim()) return null;
    const spoken = speakable(l.text);
    const key = sha1(`${TTS_VERSION}|${voice.name}|${voice.rate}|${spoken}`).slice(0, 20);
    return { text: l.text, spoken, raw: path.join(TTS_CACHE, `${key}.raw.wav`), trimmed: path.join(TTS_CACHE, `${key}.wav`) };
  });
  const todo = plan.filter((p) => p && !fs.existsSync(p.trimmed));
  if (todo.length) {
    if (process.platform !== 'win32') throw new DirectorError('narration needs Windows TTS (System.Speech); use "voice": { "name": "none" } on other systems');
    ensureDir(WORK_DIR);
    const jobsFile = path.join(WORK_DIR, `tts_jobs_${process.pid}.json`);
    fs.writeFileSync(jobsFile, JSON.stringify(todo.map((p) => ({ text: p.spoken, voice: voice.name, rate: voice.rate, out: p.raw }))), 'utf8');
    log?.info(`  narration: synthesizing ${todo.length} line(s) with ${voice.name} (rate ${voice.rate})`);
    const res = spawnSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', TTS_SCRIPT, '-Jobs', jobsFile, '-SampleRate', String(SR)], { encoding: 'utf8', windowsHide: true, timeout: 300000 });
    try { fs.unlinkSync(jobsFile); } catch { /* ignore */ }
    if (res.error) throw new DirectorError(`could not run PowerShell for TTS: ${res.error.message}`);
    if (res.status !== 0) throw new DirectorError(`TTS failed: ${(res.stderr || res.stdout || '').trim()}`);
    for (const p of todo) {
      const w = readWav(p.raw);
      let mono = w.channels[0];
      if (w.sampleRate !== SR) mono = resample(mono, w.sampleRate, SR);
      const { start, end } = speechBounds(mono, SR);
      if (end <= start) throw new DirectorError(`TTS produced silence for: "${p.text}"`);
      writeWav(p.trimmed, [mono.slice(start, end)], SR);
      try { fs.unlinkSync(p.raw); } catch { /* ignore */ }
    }
  } else if (plan.some(Boolean)) {
    log?.info('  narration: all lines cached');
  }
  return plan.map((p) => {
    if (!p) return null;
    const w = readWav(p.trimmed);
    const samples = w.sampleRate === SR ? w.channels[0] : resample(w.channels[0], w.sampleRate, SR);
    return { text: p.text, samples, duration: samples.length / SR, cached: !todo.includes(p) };
  });
}
