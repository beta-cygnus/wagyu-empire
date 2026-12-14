// Wagyu Empire render engine - core helpers: deterministic RNG, noise, colour handling, tone/gamma LUTs.
// Everything here is allocation-free once loaded.

export const clamp = (v, a, b) => (v < a ? a : v > b ? b : v);
export const lerp = (a, b, t) => a + (b - a) * t;
export const smooth = (a, b, x) => { const t = clamp((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t); };
export const DEG = Math.PI / 180;

/** mulberry32: small, fast, deterministic PRNG returning [0,1). */
export function rng(seed) {
  let a = (seed >>> 0) || 1;
  return function next() {
    a = (a + 0x6D2B79F5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/** Integer hash -> [0,1). Stateless; used for per-index variation that must not depend on call order. */
export function hash(a, b = 0, c = 0) {
  let h = Math.imul(a | 0, 374761393) ^ Math.imul(b | 0, 668265263) ^ Math.imul(c | 0, 2147483647);
  h = Math.imul(h ^ (h >>> 13), 1274126177);
  h ^= h >>> 16;
  return (h >>> 0) / 4294967296;
}

/** Hash of a string (actor ids) -> 32-bit int. */
export function strHash(s) {
  let h = 2166136261;
  for (let i = 0; i < s.length; i++) h = Math.imul(h ^ s.charCodeAt(i), 16777619);
  return h >>> 0;
}

/** Smooth 2D value noise in [0,1). */
export function vnoise(x, y, seed = 0) {
  const xi = Math.floor(x), yi = Math.floor(y);
  const fx = x - xi, fy = y - yi;
  const u = fx * fx * (3 - 2 * fx), v = fy * fy * (3 - 2 * fy);
  const a = hash(xi, yi, seed), b = hash(xi + 1, yi, seed), c = hash(xi, yi + 1, seed), d = hash(xi + 1, yi + 1, seed);
  return a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v;
}

// ---- colour -------------------------------------------------------------------------------------------
export const SRGB_TO_LIN = new Float32Array(256);
for (let i = 0; i < 256; i++) {
  const c = i / 255;
  SRGB_TO_LIN[i] = c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
}

// Linear -> sRGB byte. Input range 0..2 (index = v * LUT_SCALE), with a soft highlight shoulder above 0.8 so
// bright sunlit faces and emissive glows roll off instead of clipping hard.
export const LUT_SIZE = 4096;
export const LUT_SCALE = (LUT_SIZE - 1) / 2;
export const LIN_TO_SRGB = new Uint8Array(LUT_SIZE);
for (let i = 0; i < LUT_SIZE; i++) {
  let x = i / LUT_SCALE;
  if (x > 0.8) x = 0.8 + 0.2 * (1 - Math.exp(-(x - 0.8) / 0.2));
  const s = x <= 0.0031308 ? x * 12.92 : 1.055 * Math.pow(x, 1 / 2.4) - 0.055;
  LIN_TO_SRGB[i] = clamp(Math.round(s * 255), 0, 255);
}

/** Our palette (design/GAME_FRAME.md section 11) plus world colours. */
export const PALETTE = {
  washi: '#F5EEDC', sumi: '#1F1B18', vermilion: '#C8372D', gold: '#D4A537', indigo: '#2B4162', pasture: '#6A994E',
  grade1: '#8E8E8E', grade2: '#4CAF50', grade3: '#3A7BD5', grade4: '#8E44AD', grade5: '#D4A537',
  white: '#F4F1EA', black: '#26211E', red: '#C8372D', blue: '#3A6EA5', green: '#5E9C4A', yellow: '#E8C547',
  orange: '#E07B39', purple: '#7B4F9E', pink: '#E88FA8', brown: '#7A5235', grey: '#8D8A85', gray: '#8D8A85',
  teal: '#2F8F83', navy: '#22324F', cream: '#EFE3C2', sakura: '#F2B8C6', wood: '#8A5A3B', darkwood: '#4E3426',
  straw: '#E2C47E', skin: '#F2C9A0', stone: '#A8A39A', roof: '#46505E', plaster: '#EDE6D6',
};

const _hexCache = new Map();
/** Parse a colour (palette name, '#RRGGBB', '#RGB', [r,g,b] 0..255 or 0..1) into LINEAR [r,g,b]. */
export function lin(c, fallback = '#888888') {
  if (Array.isArray(c)) {
    const s = c[0] > 1 || c[1] > 1 || c[2] > 1 ? 1 / 255 : 1;
    return [SRGB_TO_LIN[clamp(Math.round(c[0] * s * 255), 0, 255)], SRGB_TO_LIN[clamp(Math.round(c[1] * s * 255), 0, 255)], SRGB_TO_LIN[clamp(Math.round(c[2] * s * 255), 0, 255)]];
  }
  if (typeof c !== 'string') return lin(fallback);
  const cached = _hexCache.get(c);
  if (cached) return cached;
  let hex = PALETTE[c.toLowerCase()] ?? c;
  if (!/^#?[0-9a-fA-F]{3}([0-9a-fA-F]{3})?$/.test(hex)) { const r = lin(fallback); _hexCache.set(c, r); return r; }
  hex = hex.replace('#', '');
  if (hex.length === 3) hex = hex[0] + hex[0] + hex[1] + hex[1] + hex[2] + hex[2];
  const n = parseInt(hex, 16);
  const out = [SRGB_TO_LIN[(n >> 16) & 255], SRGB_TO_LIN[(n >> 8) & 255], SRGB_TO_LIN[n & 255]];
  _hexCache.set(c, out);
  return out;
}
/** sRGB bytes [r,g,b] for UI drawing (HUD). */
export function srgb(c, fallback = '#ffffff') {
  if (Array.isArray(c)) {
    const s = c[0] > 1 || c[1] > 1 || c[2] > 1 ? 1 : 255;
    return [clamp(Math.round(c[0] * s), 0, 255), clamp(Math.round(c[1] * s), 0, 255), clamp(Math.round(c[2] * s), 0, 255)];
  }
  if (typeof c !== 'string') return srgb(fallback);
  let hex = PALETTE[c.toLowerCase()] ?? c;
  if (!/^#?[0-9a-fA-F]{3}([0-9a-fA-F]{3})?$/.test(hex)) return srgb(fallback);
  hex = hex.replace('#', '');
  if (hex.length === 3) hex = hex[0] + hex[0] + hex[1] + hex[1] + hex[2] + hex[2];
  const n = parseInt(hex, 16);
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
}
export const mix3 = (a, b, t) => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t];
export const mul3 = (a, k) => [a[0] * k, a[1] * k, a[2] * k];
export const norm3 = (v) => { const l = Math.hypot(v[0], v[1], v[2]) || 1; return [v[0] / l, v[1] / l, v[2] / l]; };
