// Small shared helpers for the director. Zero dependencies (Node built-ins only).
import { createHash } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const DIRECTOR_VERSION = '2.0.0';

/** Error whose message is meant to be shown to the user as-is (no stack trace). */
export class DirectorError extends Error {
  constructor(message, { code = 'DIRECTOR', exitCode = 1, details = null } = {}) {
    super(message);
    this.name = 'DirectorError';
    this.code = code;
    this.exitCode = exitCode;
    this.details = details;
  }
}

// ---------------------------------------------------------------- paths
export const DIRECTOR_DIR = path.dirname(fileURLToPath(import.meta.url));
export const PIPELINE_DIR = path.resolve(DIRECTOR_DIR, '..');
export const MARKETING_DIR = path.resolve(PIPELINE_DIR, '..');
export const CACHE_DIR = path.join(DIRECTOR_DIR, '.cache');
export const WORK_DIR = path.join(DIRECTOR_DIR, '.work');
export const DEFAULT_OUT_DIR = path.join(MARKETING_DIR, 'out');

export function ensureDir(dir) {
  fs.mkdirSync(dir, { recursive: true });
  return dir;
}

export function rmrf(target) {
  try { fs.rmSync(target, { recursive: true, force: true }); } catch { /* best effort */ }
}

// ---------------------------------------------------------------- math
export const clamp = (v, lo, hi) => (v < lo ? lo : v > hi ? hi : v);
export const clamp01 = (v) => (v < 0 ? 0 : v > 1 ? 1 : v);
export const lerp = (a, b, t) => a + (b - a) * t;
export const round = (v, digits = 3) => {
  const m = 10 ** digits;
  return Math.round(v * m) / m;
};

export const EASE = {
  linear: (t) => t,
  in: (t) => t * t,
  out: (t) => 1 - (1 - t) * (1 - t),
  inOut: (t) => (t < 0.5 ? 2 * t * t : 1 - ((-2 * t + 2) ** 2) / 2),
  inCubic: (t) => t * t * t,
  outCubic: (t) => 1 - (1 - t) ** 3,
  inOutCubic: (t) => (t < 0.5 ? 4 * t * t * t : 1 - ((-2 * t + 2) ** 3) / 2),
  inOutSine: (t) => -(Math.cos(Math.PI * t) - 1) / 2,
  outQuart: (t) => 1 - (1 - t) ** 4,
  outExpo: (t) => (t >= 1 ? 1 : 1 - 2 ** (-10 * t)),
  outBack: (t) => {
    const c1 = 1.70158;
    const c3 = c1 + 1;
    return 1 + c3 * (t - 1) ** 3 + c1 * (t - 1) ** 2;
  },
};

// ---------------------------------------------------------------- determinism
/** 32-bit FNV-1a hash of a string. */
export function hash32(str) {
  let h = 0x811c9dc5;
  for (let i = 0; i < str.length; i++) {
    h ^= str.charCodeAt(i);
    h = Math.imul(h, 0x01000193);
  }
  return h >>> 0;
}

/** Small fast seeded PRNG (mulberry32). Returns a function yielding floats in [0, 1). */
export function rng(seed) {
  let a = (seed >>> 0) || 0x9e3779b9;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

export function sha1(text) {
  return createHash('sha1').update(text, 'utf8').digest('hex');
}

// ---------------------------------------------------------------- text
export function countWords(text) {
  const m = String(text).trim().match(/\S+/g);
  return m ? m.length : 0;
}

/** Levenshtein distance, used for "did you mean" suggestions. */
export function editDistance(a, b) {
  const m = a.length;
  const n = b.length;
  if (!m) return n;
  if (!n) return m;
  let prev = new Array(n + 1);
  let cur = new Array(n + 1);
  for (let j = 0; j <= n; j++) prev[j] = j;
  for (let i = 1; i <= m; i++) {
    cur[0] = i;
    for (let j = 1; j <= n; j++) {
      const cost = a.charCodeAt(i - 1) === b.charCodeAt(j - 1) ? 0 : 1;
      cur[j] = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost);
    }
    [prev, cur] = [cur, prev];
  }
  return prev[n];
}

export function suggest(word, candidates) {
  let best = null;
  let bestD = Infinity;
  const w = String(word).toLowerCase();
  for (const c of candidates) {
    const d = editDistance(w, String(c).toLowerCase());
    if (d < bestD) { bestD = d; best = c; }
  }
  const limit = Math.max(2, Math.floor(w.length / 3));
  return best !== null && bestD <= limit ? best : null;
}

/** "¥1.25M"-style compact number, mirroring the game's Format.yen convention. */
export function formatCompact(value) {
  const sign = value < 0 ? '-' : '';
  const v = Math.abs(value);
  const units = [[1e12, 'T'], [1e9, 'B'], [1e6, 'M'], [1e3, 'K']];
  for (const [size, suffix] of units) {
    if (v >= size) {
      const scaled = v / size;
      const digits = scaled >= 100 ? 0 : scaled >= 10 ? 1 : 2;
      let s = scaled.toFixed(digits);
      if (s.includes('.')) s = s.replace(/\.?0+$/, '');
      return `${sign}${s}${suffix}`;
    }
  }
  return `${sign}${Math.round(v)}`;
}

export function formatFull(value, decimals = 0) {
  const sign = value < 0 ? '-' : '';
  const v = Math.abs(value);
  const fixed = v.toFixed(decimals);
  const [int, frac] = fixed.split('.');
  const grouped = int.replace(/\B(?=(\d{3})+(?!\d))/g, ',');
  return sign + grouped + (frac ? `.${frac}` : '');
}

export function fmtSeconds(s) {
  return `${s.toFixed(2)}s`;
}

// ---------------------------------------------------------------- logging
export function makeLogger({ quiet = false, prefix = '' } = {}) {
  const out = (stream, msg) => stream.write(`${prefix}${msg}\n`);
  return {
    info: (msg) => { if (!quiet) out(process.stdout, msg); },
    warn: (msg) => out(process.stderr, `warning: ${msg}`),
    error: (msg) => out(process.stderr, `error: ${msg}`),
    quiet,
  };
}
