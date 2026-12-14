// bit32.mjs (L) — bit32 on unsigned 32-bit values.
import { helpers } from './base.mjs';

export function toU32(n) {
  if (n !== n || n === Infinity || n === -Infinity) return 0;
  n = Math.trunc(n);
  if (n >= 0 && n <= 0xffffffff) return n >>> 0;
  n = n % 4294967296;
  if (n < 0) n += 4294967296;
  return n >>> 0;
}

export function install(rt) {
  const h = helpers(rt);
  const B = new h.LuaTable();
  const def = (name, fn) => B.set(name, fn);
  const u = (a, i, f) => toU32(h.checkNum(a, i, f));

  function shift(x, disp) {
    if (disp <= -32 || disp >= 32) return 0;
    if (disp >= 0) return (x << disp) >>> 0;
    return x >>> -disp;
  }

  def('band', function band(...a) { let r = 0xffffffff; for (let i = 1; i <= a.length; i++) r = (r & u(a, i, 'band')) >>> 0; return [r >>> 0]; });
  def('bor', function bor(...a) { let r = 0; for (let i = 1; i <= a.length; i++) r = (r | u(a, i, 'bor')) >>> 0; return [r]; });
  def('bxor', function bxor(...a) { let r = 0; for (let i = 1; i <= a.length; i++) r = (r ^ u(a, i, 'bxor')) >>> 0; return [r]; });
  def('btest', function btest(...a) { let r = 0xffffffff; for (let i = 1; i <= a.length; i++) r = (r & u(a, i, 'btest')) >>> 0; return [r !== 0]; });
  def('bnot', function bnot(...a) { return [(~u(a, 1, 'bnot')) >>> 0]; });
  def('lshift', function lshift(...a) { return [shift(u(a, 1, 'lshift'), h.checkInt(a, 2, 'lshift'))]; });
  def('rshift', function rshift(...a) { return [shift(u(a, 1, 'rshift'), -h.checkInt(a, 2, 'rshift'))]; });
  def('arshift', function arshift(...a) {
    const x = u(a, 1, 'arshift');
    const d = h.checkInt(a, 2, 'arshift');
    if (d < 0 || !(x & 0x80000000)) return [shift(x, -d)];
    if (d >= 32) return [0xffffffff];
    return [(x >> d) >>> 0];
  });
  const rot = (x, d) => { d &= 31; return d === 0 ? x : ((x << d) | (x >>> (32 - d))) >>> 0; };
  def('lrotate', function lrotate(...a) { return [rot(u(a, 1, 'lrotate'), h.checkInt(a, 2, 'lrotate'))]; });
  def('rrotate', function rrotate(...a) { return [rot(u(a, 1, 'rrotate'), -h.checkInt(a, 2, 'rrotate'))]; });
  function fieldArgs(a, fi, fname) {
    const f = h.checkInt(a, fi, fname);
    const w = h.optInt(a, fi + 1, fname, 1);
    if (f < 0) h.argErr(fi, fname, 'field cannot be negative');
    if (w <= 0) h.argErr(fi + 1, fname, 'width must be positive');
    if (f + w > 32) h.err('trying to access non-existent bits');
    return [f, w];
  }
  const mask = (w) => (w >= 32 ? 0xffffffff : ((1 << w) - 1) >>> 0);
  def('extract', function extract(...a) {
    const x = u(a, 1, 'extract');
    const [f, w] = fieldArgs(a, 2, 'extract');
    return [((x >>> f) & mask(w)) >>> 0];
  });
  def('replace', function replace(...a) {
    const x = u(a, 1, 'replace');
    const v = u(a, 2, 'replace');
    const [f, w] = fieldArgs(a, 3, 'replace');
    const m = mask(w);
    return [((x & ~((m << f) >>> 0)) | ((v & m) << f)) >>> 0];
  });
  def('countlz', function countlz(...a) { return [Math.clz32(u(a, 1, 'countlz'))]; });
  def('countrz', function countrz(...a) {
    const x = u(a, 1, 'countrz');
    if (x === 0) return [32];
    let n = 0;
    while (((x >>> n) & 1) === 0) n++;
    return [n];
  });
  def('byteswap', function byteswap(...a) {
    const x = u(a, 1, 'byteswap');
    return [(((x & 0xff) << 24) | ((x & 0xff00) << 8) | ((x >>> 8) & 0xff00) | (x >>> 24)) >>> 0];
  });
  rt.G.set('bit32', B);
}
