// utf8.mjs (L) — utf8 library (Lua 5.3 semantics) over byte strings.
import { helpers } from './base.mjs';

const MAXUNICODE = 0x10ffff;
const iscont = (c) => (c & 0xc0) === 0x80;

export function encodeUtf8(cp) {
  if (cp < 0x80) return String.fromCharCode(cp);
  if (cp < 0x800) return String.fromCharCode(0xc0 | (cp >> 6), 0x80 | (cp & 0x3f));
  if (cp < 0x10000) return String.fromCharCode(0xe0 | (cp >> 12), 0x80 | ((cp >> 6) & 0x3f), 0x80 | (cp & 0x3f));
  return String.fromCharCode(0xf0 | (cp >> 18), 0x80 | ((cp >> 12) & 0x3f), 0x80 | ((cp >> 6) & 0x3f), 0x80 | (cp & 0x3f));
}

// decode at byte index i; returns [code, nextIndex] or null when invalid
export function decodeUtf8(s, i) {
  const c = s.charCodeAt(i);
  if (c !== c) return null;
  if (c < 0x80) return [c, i + 1];
  if (c < 0xc0) return null;
  let count, res;
  if (c < 0xe0) { count = 1; res = c & 0x1f; }
  else if (c < 0xf0) { count = 2; res = c & 0x0f; }
  else if (c < 0xf8) { count = 3; res = c & 0x07; }
  else return null;
  for (let k = 1; k <= count; k++) {
    const cc = s.charCodeAt(i + k);
    if (cc !== cc || !iscont(cc)) return null;
    res = (res << 6) | (cc & 0x3f);
  }
  const limits = [0, 0x80, 0x800, 0x10000];
  if (res > MAXUNICODE || res < limits[count]) return null;
  return [res, i + count + 1];
}

function posrelat(pos, len) {
  if (pos >= 0) return pos;
  if (-pos > len) return 0;
  return len + pos + 1;
}

export function install(rt) {
  const h = helpers(rt);
  const U = new h.LuaTable();

  U.set('charpattern', '[\x00-\x7F\xC2-\xF4][\x80-\xBF]*');

  U.set('char', function char(...a) {
    let out = '';
    for (let i = 1; i <= a.length; i++) {
      const c = h.checkInt(a, i, 'char');
      if (c < 0 || c > MAXUNICODE) h.argErr(i, 'char', 'value out of range');
      out += encodeUtf8(c);
    }
    return [out];
  });

  U.set('codepoint', function codepoint(...a) {
    const s = h.checkStr(a, 1, 'codepoint');
    const len = s.length;
    const i = posrelat(h.optInt(a, 2, 'codepoint', 1), len);
    const j = posrelat(a[2] === undefined ? i : h.checkInt(a, 3, 'codepoint'), len);
    if (i < 1) h.argErr(2, 'codepoint', 'out of range');
    if (j > len) h.argErr(3, 'codepoint', 'out of range');
    if (i > j) return [];
    const out = [];
    let p = i - 1;
    while (p < j) {
      const d = decodeUtf8(s, p);
      if (!d) h.err('invalid UTF-8 code');
      out.push(d[0]);
      p = d[1];
    }
    return out;
  });

  U.set('len', function len(...a) {
    const s = h.checkStr(a, 1, 'len');
    const L = s.length;
    let i = posrelat(h.optInt(a, 2, 'len', 1), L);
    let j = posrelat(h.optInt(a, 3, 'len', -1), L);
    if (!(1 <= i && i - 1 <= L)) h.argErr(2, 'len', 'initial position out of string');
    if (!(j <= L)) h.argErr(3, 'len', 'final position out of string');
    let p = i - 1, n = 0;
    while (p < j) {
      const d = decodeUtf8(s, p);
      if (!d) return [undefined, p + 1];
      p = d[1];
      n++;
    }
    return [n];
  });

  U.set('offset', function offset(...a) {
    const s = h.checkStr(a, 1, 'offset');
    const L = s.length;
    const n = h.checkInt(a, 2, 'offset');
    const defi = n >= 0 ? 1 : L + 1;
    let i = posrelat(h.optInt(a, 3, 'offset', defi), L);
    if (!(1 <= i && i - 1 <= L)) h.argErr(3, 'offset', 'position out of range');
    let posi = i - 1;
    const cont = (p) => p < L && iscont(s.charCodeAt(p));
    let nn = n;
    if (nn === 0) {
      while (posi > 0 && cont(posi)) posi--;
      return [posi + 1];
    }
    if (cont(posi)) h.err('initial position is a continuation byte');
    if (nn < 0) {
      while (nn < 0 && posi > 0) {
        do { posi--; } while (posi > 0 && cont(posi));
        nn++;
      }
    } else {
      nn--;
      while (nn > 0 && posi < L) {
        do { posi++; } while (cont(posi));
        nn--;
      }
    }
    if (nn === 0) return [posi + 1];
    return [undefined];
  });

  const iter = function codesIterator(s, ctl) {
    if (typeof s !== 'string') h.err('invalid UTF-8 code');
    const L = s.length;
    let n = Math.trunc(ctl) - 1;
    if (n < 0) n = 0;
    else if (n < L) {
      n++;
      while (n < L && iscont(s.charCodeAt(n))) n++;
    }
    if (n >= L) return [undefined];
    const d = decodeUtf8(s, n);
    if (!d || (d[1] < L && iscont(s.charCodeAt(d[1])))) h.err('invalid UTF-8 code');
    return [n + 1, d[0]];
  };
  U.set('codes', function codes(...a) {
    const s = h.checkStr(a, 1, 'codes');
    return [iter, s, 0];
  });

  rt.G.set('utf8', U);
}
