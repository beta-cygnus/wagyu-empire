// math.mjs (L) — the math library, including Luau's clamp/sign/round/noise/lerp/map and a PCG32 generator.
import { helpers } from './base.mjs';

const PERM = [151, 160, 137, 91, 90, 15, 131, 13, 201, 95, 96, 53, 194, 233, 7, 225, 140, 36, 103, 30, 69, 142, 8, 99, 37, 240, 21, 10, 23,
  190, 6, 148, 247, 120, 234, 75, 0, 26, 197, 62, 94, 252, 219, 203, 117, 35, 11, 32, 57, 177, 33, 88, 237, 149, 56, 87, 174, 20, 125, 136, 171, 168,
  68, 175, 74, 165, 71, 134, 139, 48, 27, 166, 77, 146, 158, 231, 83, 111, 229, 122, 60, 211, 133, 230, 220, 105, 92, 41, 55, 46, 245, 40, 244,
  102, 143, 54, 65, 25, 63, 161, 1, 216, 80, 73, 209, 76, 132, 187, 208, 89, 18, 169, 200, 196, 135, 130, 116, 188, 159, 86, 164, 100, 109, 198,
  173, 186, 3, 64, 52, 217, 226, 250, 124, 123, 5, 202, 38, 147, 118, 126, 255, 82, 85, 212, 207, 206, 59, 227, 47, 16, 58, 17, 182, 189, 28, 42,
  223, 183, 170, 213, 119, 248, 152, 2, 44, 154, 163, 70, 221, 153, 101, 155, 167, 43, 172, 9, 129, 22, 39, 253, 19, 98, 108, 110, 79, 113, 224, 232,
  178, 185, 112, 104, 218, 246, 97, 228, 251, 34, 242, 193, 238, 210, 144, 12, 191, 179, 162, 241, 81, 51, 145, 235, 249, 14, 239, 107, 49, 192,
  214, 31, 181, 199, 106, 157, 184, 84, 204, 176, 115, 121, 50, 45, 127, 4, 150, 254, 138, 236, 205, 93, 222, 114, 67, 29, 24, 72, 243, 141, 128,
  195, 78, 66, 215, 61, 156, 180];
const P = new Uint8Array(512);
for (let i = 0; i < 512; i++) P[i] = PERM[i & 255];

function fade(t) { return t * t * t * (t * (t * 6 - 15) + 10); }
function lerp(t, a, b) { return a + t * (b - a); }
function grad(hash, x, y, z) {
  const hh = hash & 15;
  const u = hh < 8 ? x : y;
  const v = hh < 4 ? y : hh === 12 || hh === 14 ? x : z;
  return ((hh & 1) === 0 ? u : -u) + ((hh & 2) === 0 ? v : -v);
}
export function perlin(x, y, z) {
  const xf = Math.floor(x), yf = Math.floor(y), zf = Math.floor(z);
  const X = xf & 255, Y = yf & 255, Z = zf & 255;
  x -= xf; y -= yf; z -= zf;
  const u = fade(x), v = fade(y), w = fade(z);
  const A = P[X] + Y, AA = P[A] + Z, AB = P[A + 1] + Z;
  const B = P[X + 1] + Y, BA = P[B] + Z, BB = P[B + 1] + Z;
  return lerp(w,
    lerp(v, lerp(u, grad(P[AA], x, y, z), grad(P[BA], x - 1, y, z)), lerp(u, grad(P[AB], x, y - 1, z), grad(P[BB], x - 1, y - 1, z))),
    lerp(v, lerp(u, grad(P[AA + 1], x, y, z - 1), grad(P[BA + 1], x - 1, y, z - 1)), lerp(u, grad(P[AB + 1], x, y - 1, z - 1), grad(P[BB + 1], x - 1, y - 1, z - 1))));
}

// PCG32 as in Luau (lmathlib.cpp)
export class Pcg32 {
  constructor(seed = 0) { this.seed(seed); }
  next() {
    const old = this.state;
    this.state = BigInt.asUintN(64, old * 6364136223846793005n + 105n);
    const xorshifted = Number(BigInt.asUintN(32, ((old >> 18n) ^ old) >> 27n));
    const rot = Number(old >> 59n);
    return ((xorshifted >>> rot) | (xorshifted << ((-rot) & 31))) >>> 0;
  }
  seed(seed) {
    this.state = 0n;
    this.next();
    this.state = BigInt.asUintN(64, this.state + BigInt.asUintN(64, BigInt(seed)));
    this.next();
  }
}

export function install(rt) {
  const h = helpers(rt);
  const M = new h.LuaTable();
  const def = (name, fn) => M.set(name, fn);
  const n1 = (name, f) => def(name, function (...a) { return [f(h.checkNum(a, 1, name))]; });

  n1('abs', Math.abs);
  n1('ceil', Math.ceil);
  n1('floor', Math.floor);
  n1('sqrt', Math.sqrt);
  n1('exp', Math.exp);
  n1('log10', Math.log10);
  n1('sin', Math.sin); n1('cos', Math.cos); n1('tan', Math.tan);
  n1('asin', Math.asin); n1('acos', Math.acos);
  n1('sinh', Math.sinh); n1('cosh', Math.cosh); n1('tanh', Math.tanh);
  n1('deg', (x) => x * (180 / Math.PI));
  n1('rad', (x) => x * (Math.PI / 180));
  n1('sign', (x) => (x > 0 ? 1 : x < 0 ? -1 : 0));
  n1('round', (x) => {
    if (!isFinite(x)) return x;
    const t = Math.trunc(x);
    const f = x - t;
    if (f >= 0.5) return t + 1;
    if (f <= -0.5) return t - 1;
    return t;
  });
  n1('isnan', (x) => x !== x);
  n1('isinf', (x) => x === Infinity || x === -Infinity);
  n1('isfinite', (x) => isFinite(x));

  def('atan', function atan(...a) {
    const y = h.checkNum(a, 1, 'atan');
    if (a[1] === undefined) return [Math.atan(y)];
    return [Math.atan2(y, h.checkNum(a, 2, 'atan'))];
  });
  def('atan2', function atan2(...a) { return [Math.atan2(h.checkNum(a, 1, 'atan2'), h.checkNum(a, 2, 'atan2'))]; });
  def('pow', function pow(...a) { return [Math.pow(h.checkNum(a, 1, 'pow'), h.checkNum(a, 2, 'pow'))]; });
  def('fmod', function fmod(...a) { return [h.checkNum(a, 1, 'fmod') % h.checkNum(a, 2, 'fmod')]; });
  def('log', function log(...a) {
    const x = h.checkNum(a, 1, 'log');
    if (a[1] === undefined) return [Math.log(x)];
    const b = h.checkNum(a, 2, 'log');
    if (b === 2) return [Math.log2(x)];
    if (b === 10) return [Math.log10(x)];
    return [Math.log(x) / Math.log(b)];
  });
  def('modf', function modf(...a) {
    const x = h.checkNum(a, 1, 'modf');
    if (x === Infinity || x === -Infinity) return [x, 0];
    const ip = x >= 0 ? Math.floor(x) : Math.ceil(x);
    return [ip, x === x ? x - ip : x];
  });
  def('frexp', function frexp(...a) {
    let x = h.checkNum(a, 1, 'frexp');
    if (x === 0 || !isFinite(x)) return [x, 0];
    let e = Math.max(-1073, Math.floor(Math.log2(Math.abs(x))) + 1);
    let m = x * Math.pow(2, -e);
    while (Math.abs(m) < 0.5) { m *= 2; e--; }
    while (Math.abs(m) >= 1) { m /= 2; e++; }
    return [m, e];
  });
  def('ldexp', function ldexp(...a) {
    const m = h.checkNum(a, 1, 'ldexp');
    const e = h.checkInt(a, 2, 'ldexp');
    if (e > 1023) return [m * Math.pow(2, 1023) * Math.pow(2, e - 1023)];
    if (e < -1022) return [m * Math.pow(2, -1022) * Math.pow(2, e + 1022)];
    return [m * Math.pow(2, e)];
  });
  def('min', function min(...a) {
    let m = h.checkNum(a, 1, 'min');
    for (let i = 2; i <= a.length; i++) { const d = h.checkNum(a, i, 'min'); if (d < m) m = d; }
    return [m];
  });
  def('max', function max(...a) {
    let m = h.checkNum(a, 1, 'max');
    for (let i = 2; i <= a.length; i++) { const d = h.checkNum(a, i, 'max'); if (d > m) m = d; }
    return [m];
  });
  def('clamp', function clamp(...a) {
    const x = h.checkNum(a, 1, 'clamp');
    const lo = h.checkNum(a, 2, 'clamp');
    const hi = h.checkNum(a, 3, 'clamp');
    if (!(lo <= hi)) h.argErr(3, 'clamp', 'max must be greater than or equal to min');
    return [x < lo ? lo : x > hi ? hi : x];
  });
  def('lerp', function lerp_(...a) {
    const x = h.checkNum(a, 1, 'lerp'), y = h.checkNum(a, 2, 'lerp'), t = h.checkNum(a, 3, 'lerp');
    return [t === 1 ? y : x + (y - x) * t];
  });
  def('map', function map(...a) {
    const x = h.checkNum(a, 1, 'map'), i0 = h.checkNum(a, 2, 'map'), i1 = h.checkNum(a, 3, 'map');
    const o0 = h.checkNum(a, 4, 'map'), o1 = h.checkNum(a, 5, 'map');
    return [o0 + (x - i0) * (o1 - o0) / (i1 - i0)];
  });
  def('noise', function noise(...a) {
    const x = h.checkNum(a, 1, 'noise');
    const y = h.optNum(a, 2, 'noise', 0);
    const z = h.optNum(a, 3, 'noise', 0);
    return [perlin(x, y, z)];
  });

  const rng = new Pcg32(0);
  rt.rng = rt.rng || rng;
  def('random', function random(...a) {
    if (a.length === 0) {
      const rl = rng.next(), rh = rng.next();
      return [(rl + rh * 4294967296) / 18446744073709551616];
    }
    let l, u;
    if (a.length === 1) { l = 1; u = h.checkInt(a, 1, 'random'); }
    else if (a.length === 2) { l = h.checkInt(a, 1, 'random'); u = h.checkInt(a, 2, 'random'); }
    else h.err('wrong number of arguments');
    if (!(l <= u)) h.argErr(a.length, 'random', 'interval is empty');
    const x = u - l + 1;
    const r = rng.next();
    return [l + Math.floor((r * x) / 4294967296)];
  });
  def('randomseed', function randomseed(...a) {
    rng.seed(h.checkInt(a, 1, 'randomseed'));
  });

  M.set('pi', Math.PI);
  M.set('huge', Infinity);
  rt.G.set('math', M);
}
