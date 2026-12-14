// buffer.mjs (L) — Luau buffer library (best effort). Uses rt.LuaBuffer when the runtime provides one.
import { helpers } from './base.mjs';

export class LuaBuffer {
  constructor(n) { this.data = new Uint8Array(n); }
}

export function install(rt) {
  const h = helpers(rt);
  const BUF = rt.LuaBuffer || LuaBuffer;
  const X = new h.LuaTable();
  const def = (name, fn) => X.set(name, fn);

  // returns the Uint8Array behind a buffer value
  const bytesOf = (b) => {
    if (b instanceof Uint8Array) return b;
    if (b && b.data instanceof Uint8Array) return b.data;
    if (b && b.bytes instanceof Uint8Array) return b.bytes;
    if (b && b.u8 instanceof Uint8Array) return b.u8;
    if (b && b.buf instanceof Uint8Array) return b.buf;
    return null;
  };
  const make = (n) => {
    const b = new BUF(n);
    if (!bytesOf(b)) b.data = new Uint8Array(n);
    return b;
  };
  const isBuf = (v) => v instanceof BUF || v instanceof LuaBuffer;
  const checkBuf = (a, n, f) => {
    const v = a[n - 1];
    if (isBuf(v)) return bytesOf(v);
    h.typeErr(a, n, f, 'buffer');
  };
  const oob = () => h.err('buffer access out of bounds');
  const view = (u8) => new DataView(u8.buffer, u8.byteOffset, u8.byteLength);

  def('create', function create(...a) {
    const n = h.checkInt(a, 1, 'create');
    if (n < 0) h.argErr(1, 'create', 'size cannot be negative');
    return [make(n)];
  });
  def('fromstring', function fromstring(...a) {
    const s = h.checkStr(a, 1, 'fromstring');
    const b = make(s.length);
    const u = bytesOf(b);
    for (let i = 0; i < s.length; i++) u[i] = s.charCodeAt(i);
    return [b];
  });
  const bytesToStr = (u, off, n) => {
    let out = '';
    for (let i = 0; i < n; i += 8192) out += String.fromCharCode.apply(null, u.subarray(off + i, off + Math.min(n, i + 8192)));
    return out;
  };
  def('tostring', function tostring(...a) {
    const u = checkBuf(a, 1, 'tostring');
    return [bytesToStr(u, 0, u.length)];
  });
  def('len', function len(...a) { return [checkBuf(a, 1, 'len').length]; });

  const rw = [
    ['i8', 1, (v, o) => v.getInt8(o), (v, o, x) => v.setInt8(o, x)],
    ['u8', 1, (v, o) => v.getUint8(o), (v, o, x) => v.setUint8(o, x)],
    ['i16', 2, (v, o) => v.getInt16(o, true), (v, o, x) => v.setInt16(o, x, true)],
    ['u16', 2, (v, o) => v.getUint16(o, true), (v, o, x) => v.setUint16(o, x, true)],
    ['i32', 4, (v, o) => v.getInt32(o, true), (v, o, x) => v.setInt32(o, x, true)],
    ['u32', 4, (v, o) => v.getUint32(o, true), (v, o, x) => v.setUint32(o, x, true)],
    ['f32', 4, (v, o) => v.getFloat32(o, true), (v, o, x) => v.setFloat32(o, x, true)],
    ['f64', 8, (v, o) => v.getFloat64(o, true), (v, o, x) => v.setFloat64(o, x, true)],
  ];
  for (const [name, size, get, set] of rw) {
    const isInt = name[0] !== 'f';
    def('read' + name, function (...a) {
      const u = checkBuf(a, 1, 'read' + name);
      const off = h.checkInt(a, 2, 'read' + name);
      if (off < 0 || off + size > u.length) oob();
      return [get(view(u), off)];
    });
    def('write' + name, function (...a) {
      const u = checkBuf(a, 1, 'write' + name);
      const off = h.checkInt(a, 2, 'write' + name);
      let x = h.checkNum(a, 3, 'write' + name);
      if (off < 0 || off + size > u.length) oob();
      if (isInt) {
        x = isFinite(x) ? Math.trunc(x) : 0;
        const lim = 2 ** (size * 8);
        x = ((x % lim) + lim) % lim;
        if (name[0] === 'i' && x >= lim / 2) x -= lim;
      }
      set(view(u), off, x);
    });
  }

  def('readstring', function readstring(...a) {
    const u = checkBuf(a, 1, 'readstring');
    const off = h.checkInt(a, 2, 'readstring');
    const n = h.checkInt(a, 3, 'readstring');
    if (n < 0) h.argErr(3, 'readstring', 'count cannot be negative');
    if (off < 0 || off + n > u.length) oob();
    return [bytesToStr(u, off, n)];
  });
  def('writestring', function writestring(...a) {
    const u = checkBuf(a, 1, 'writestring');
    const off = h.checkInt(a, 2, 'writestring');
    const s = h.checkStr(a, 3, 'writestring');
    const n = h.optInt(a, 4, 'writestring', s.length);
    if (n < 0) h.argErr(4, 'writestring', 'count cannot be negative');
    if (n > s.length) h.argErr(4, 'writestring', 'string length overflow');
    if (off < 0 || off + n > u.length) oob();
    for (let i = 0; i < n; i++) u[off + i] = s.charCodeAt(i);
  });
  def('copy', function copy(...a) {
    const t = checkBuf(a, 1, 'copy');
    const toff = h.checkInt(a, 2, 'copy');
    const src = checkBuf(a, 3, 'copy');
    const soff = h.optInt(a, 4, 'copy', 0);
    const n = h.optInt(a, 5, 'copy', src.length - soff);
    if (n < 0 || soff < 0 || toff < 0 || soff + n > src.length || toff + n > t.length) oob();
    t.set(src.slice(soff, soff + n), toff);
  });
  def('fill', function fill(...a) {
    const u = checkBuf(a, 1, 'fill');
    const off = h.checkInt(a, 2, 'fill');
    const v = h.checkInt(a, 3, 'fill');
    const n = h.optInt(a, 4, 'fill', u.length - off);
    if (n < 0 || off < 0 || off + n > u.length) oob();
    u.fill(v & 255, off, off + n);
  });
  def('readbits', function readbits(...a) {
    const u = checkBuf(a, 1, 'readbits');
    const bit = h.checkInt(a, 2, 'readbits');
    const cnt = h.checkInt(a, 3, 'readbits');
    if (cnt < 0 || cnt > 32) h.argErr(3, 'readbits', 'bit count is out of range of [0; 32]');
    if (bit < 0 || bit + cnt > u.length * 8) oob();
    let r = 0;
    for (let i = 0; i < cnt; i++) {
      const b = bit + i;
      if ((u[b >> 3] >> (b & 7)) & 1) r += 2 ** i;
    }
    return [r];
  });
  def('writebits', function writebits(...a) {
    const u = checkBuf(a, 1, 'writebits');
    const bit = h.checkInt(a, 2, 'writebits');
    const cnt = h.checkInt(a, 3, 'writebits');
    const v = h.checkNum(a, 4, 'writebits');
    if (cnt < 0 || cnt > 32) h.argErr(3, 'writebits', 'bit count is out of range of [0; 32]');
    if (bit < 0 || bit + cnt > u.length * 8) oob();
    let x = BigInt.asUintN(32, BigInt(Math.trunc(isFinite(v) ? v : 0)));
    for (let i = 0; i < cnt; i++) {
      const b = bit + i;
      if ((x >> BigInt(i)) & 1n) u[b >> 3] |= 1 << (b & 7); else u[b >> 3] &= ~(1 << (b & 7));
    }
  });

  rt.G.set('buffer', X);
}
