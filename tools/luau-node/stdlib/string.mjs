// string.mjs (L) — the string library over byte strings.
import { helpers } from './base.mjs';
import { formatG, numberToString } from './lformat.mjs';
import { MatchState, doMatch, getCapture, getCaptures, hasSpecials, patternFind } from './lpattern.mjs';

function posrelat(pos, len) {
  if (pos >= 0) return pos;
  if (-pos > len) return 0;
  return len + pos + 1;
}

export function install(rt) {
  const h = helpers(rt);
  const { LuaTable } = h;
  const S = new LuaTable();
  const def = (name, fn) => S.set(name, fn);
  const err = (msg) => h.err(msg);

  def('len', function len(...a) { return [h.checkStr(a, 1, 'len').length]; });

  def('sub', function sub(...a) {
    const s = h.checkStr(a, 1, 'sub');
    const l = s.length;
    let i = posrelat(h.optInt(a, 2, 'sub', 1), l);
    let j = posrelat(h.optInt(a, 3, 'sub', -1), l);
    if (i < 1) i = 1;
    if (j > l) j = l;
    return [i <= j ? s.slice(i - 1, j) : ''];
  });

  def('upper', function upper(...a) {
    return [h.checkStr(a, 1, 'upper').replace(/[a-z]+/g, (m) => m.toUpperCase())];
  });
  def('lower', function lower(...a) {
    return [h.checkStr(a, 1, 'lower').replace(/[A-Z]+/g, (m) => m.toLowerCase())];
  });

  def('rep', function rep(...a) {
    const s = h.checkStr(a, 1, 'rep');
    const n = h.checkInt(a, 2, 'rep');
    if (n <= 0 || s.length === 0) return [''];
    if (s.length * n > 0x7fffffff) err('string length overflow');
    return [s.repeat(n)];
  });

  def('reverse', function reverse(...a) {
    const s = h.checkStr(a, 1, 'reverse');
    let out = '';
    for (let i = s.length - 1; i >= 0; i--) out += s[i];
    return [out];
  });

  def('byte', function byte(...a) {
    const s = h.checkStr(a, 1, 'byte');
    const l = s.length;
    let i = posrelat(h.optInt(a, 2, 'byte', 1), l);
    let j = posrelat(a[2] === undefined ? i : h.checkInt(a, 3, 'byte'), l);
    if (i <= 0) i = 1;
    if (j > l) j = l;
    if (i > j) return [];
    const out = new Array(j - i + 1);
    for (let k = i; k <= j; k++) out[k - i] = s.charCodeAt(k - 1);
    return out;
  });

  def('char', function char(...a) {
    let out = '';
    for (let i = 1; i <= a.length; i++) {
      const c = h.checkInt(a, i, 'char');
      if (c < 0 || c > 255) h.argErr(i, 'char', 'invalid value');
      out += String.fromCharCode(c);
    }
    return [out];
  });

  // ---------------------------------------------------------------- patterns
  def('find', function find(...a) {
    const s = h.checkStr(a, 1, 'find');
    const p = h.checkStr(a, 2, 'find');
    const ls = s.length;
    let init = posrelat(h.optInt(a, 3, 'find', 1), ls);
    if (init < 1) init = 1;
    if (init > ls + 1) return [undefined];
    if (h.truthy(a[3]) || !hasSpecials(p)) {
      const idx = s.indexOf(p, init - 1);
      return idx >= 0 ? [idx + 1, idx + p.length] : [undefined];
    }
    const r = patternFind(s, p, init - 1, err, false);
    return r ? [r.s + 1, r.e, ...r.caps] : [undefined];
  });

  def('match', function match(...a) {
    const s = h.checkStr(a, 1, 'match');
    const p = h.checkStr(a, 2, 'match');
    const ls = s.length;
    let init = posrelat(h.optInt(a, 3, 'match', 1), ls);
    if (init < 1) init = 1;
    if (init > ls + 1) return [undefined];
    const r = patternFind(s, p, init - 1, err, true);
    return r ? r.caps : [undefined];
  });

  def('gmatch', function gmatch(...a) {
    const s = h.checkStr(a, 1, 'gmatch');
    const p = h.checkStr(a, 2, 'gmatch');
    const ms = new MatchState(s, p, err);
    let pos = 0;
    return [function gmatchIterator() {
      for (let src = pos; src <= s.length; src++) {
        ms.reset();
        const e = doMatch(ms, src, 0);
        if (e !== -1) {
          pos = e === src ? e + 1 : e;
          return getCaptures(ms, src, e, true);
        }
      }
      pos = s.length + 1;
      return [undefined];
    }];
  });

  def('gsub', rt.gen(function* gsub(...a) {
    const s = h.checkStr(a, 1, 'gsub');
    const p = h.checkStr(a, 2, 'gsub');
    const repl = a[2];
    const tr = typeof repl;
    let kind;
    if (tr === 'string' || tr === 'number') kind = 0;
    else if (repl instanceof LuaTable) kind = 1;
    else if (tr === 'function') kind = 2;
    else h.typeErr(a, 3, 'gsub', 'string/function/table');
    const replStr = kind === 0 ? (tr === 'number' ? numberToString(repl) : repl) : '';
    const plainRepl = kind === 0 && replStr.indexOf('%') < 0;
    const ls = s.length;
    const maxN = a[3] === undefined ? ls + 1 : h.checkInt(a, 4, 'gsub');
    const anchor = p.charCodeAt(0) === 94;
    const p0 = anchor ? 1 : 0;
    const ms = new MatchState(s, p, err);
    const out = [];
    let src = 0, n = 0;
    while (n < maxN) {
      ms.reset();
      const e = doMatch(ms, src, p0);
      if (e !== -1) {
        n++;
        // add_value
        const whole = s.slice(src, e);
        if (kind === 0) {
          if (plainRepl) out.push(replStr);
          else {
            let r = '';
            for (let i = 0; i < replStr.length; i++) {
              const c = replStr.charCodeAt(i);
              if (c !== 37) { r += replStr[i]; continue; }
              i++;
              const d = replStr.charCodeAt(i);
              if (d === 37) r += '%';
              else if (d >= 48 && d <= 57) {
                if (d === 48) r += whole;
                else {
                  const cap = getCapture(ms, d - 49, src, e);
                  r += typeof cap === 'number' ? numberToString(cap) : cap;
                }
              } else err("invalid use of '%' in replacement string");
            }
            out.push(r);
          }
        } else {
          let v;
          if (kind === 1) {
            const key = getCapture(ms, 0, src, e);
            v = yield* rt.indexg(repl, key);
          } else {
            const caps = getCaptures(ms, src, e, true);
            const res = yield* rt.callg(repl, caps);
            v = res ? res[0] : undefined;
          }
          if (v === undefined || v === false) out.push(whole);
          else if (typeof v === 'string') out.push(v);
          else if (typeof v === 'number') out.push(numberToString(v));
          else err(`invalid replacement value (a ${h.typeName(v)})`);
        }
      }
      if (e !== -1 && e > src) src = e;
      else if (src < ls) out.push(s[src++]);
      else break;
      if (anchor) break;
    }
    out.push(s.slice(src));
    return [out.join(''), n];
  }));

  // ---------------------------------------------------------------- format
  const fmtCtx = {
    checkNum: h.checkNum, checkStr: h.checkStr, err, argErr: h.argErr, typeErr: h.typeErr, tostrG: h.tostrG,
  };
  def('format', rt.gen(function* format(...a) {
    return [yield* formatG(fmtCtx, a)];
  }));

  // ---------------------------------------------------------------- split
  def('split', function split(...a) {
    const s = h.checkStr(a, 1, 'split');
    const sep = h.optStr(a, 2, 'split', ',');
    const t = new LuaTable();
    let k = 1;
    if (sep.length === 0) {
      for (let i = 0; i < s.length; i++) t.set(k++, s[i]);
      return [t];
    }
    let start = 0;
    for (;;) {
      const idx = s.indexOf(sep, start);
      if (idx < 0) break;
      t.set(k++, s.slice(start, idx));
      start = idx + sep.length;
    }
    t.set(k, s.slice(start));
    return [t];
  });

  // ---------------------------------------------------------------- pack / unpack / packsize
  installPack(rt, h, S);

  G_set(rt, 'string', S);
  if (rt.stringMeta && typeof rt.stringMeta.set === 'function') rt.stringMeta.set('__index', S);
}

function G_set(rt, name, v) { rt.G.set(name, v); }

// Lua 5.3 string.pack formats (best effort)
function installPack(rt, h, S) {
  const err = (m) => h.err(m);
  const NATIVE_LITTLE = true;

  function* options(fmt, fname) {
    let little = NATIVE_LITTLE, maxalign = 1;
    let i = 0;
    const readNum = (def) => {
      let s = i;
      while (i < fmt.length && fmt.charCodeAt(i) >= 48 && fmt.charCodeAt(i) <= 57) i++;
      return i > s ? +fmt.slice(s, i) : def;
    };
    while (i < fmt.length) {
      const c = fmt[i++];
      switch (c) {
        case ' ': break;
        case '<': little = true; break;
        case '>': little = false; break;
        case '=': little = NATIVE_LITTLE; break;
        case '!': maxalign = readNum(8); break;
        case 'b': yield { k: 'int', size: 1, signed: true, little, maxalign }; break;
        case 'B': yield { k: 'int', size: 1, signed: false, little, maxalign }; break;
        case 'h': yield { k: 'int', size: 2, signed: true, little, maxalign }; break;
        case 'H': yield { k: 'int', size: 2, signed: false, little, maxalign }; break;
        case 'l': case 'j': yield { k: 'int', size: 8, signed: true, little, maxalign }; break;
        case 'L': case 'J': case 'T': yield { k: 'int', size: 8, signed: false, little, maxalign }; break;
        case 'i': case 'I': {
          const size = readNum(4);
          if (size < 1 || size > 16) err(`integral size (${size}) out of limits [1,16]`);
          yield { k: 'int', size, signed: c === 'i', little, maxalign };
          break;
        }
        case 'f': yield { k: 'float', size: 4, little, maxalign }; break;
        case 'd': case 'n': yield { k: 'float', size: 8, little, maxalign }; break;
        case 's': {
          const size = readNum(8);
          yield { k: 'str', size, little, maxalign };
          break;
        }
        case 'z': yield { k: 'zstr', size: 0, little, maxalign }; break;
        case 'x': yield { k: 'pad', size: 1, little, maxalign }; break;
        case 'c': {
          const s0 = i;
          const size = readNum(-1);
          if (size === -1 || i === s0) err("missing size for format option 'c'");
          yield { k: 'char', size, little, maxalign };
          break;
        }
        case 'X': {
          // align to next option's size
          const save = i;
          const nc = fmt[i];
          let size = 1;
          if (nc === 'i' || nc === 'I') { i++; size = readNum(4); }
          else if ('bB'.includes(nc)) { i++; size = 1; }
          else if ('hH'.includes(nc)) { i++; size = 2; }
          else if ('lLjJTdn'.includes(nc)) { i++; size = 8; }
          else if (nc === 'f') { i++; size = 4; }
          else { i = save; err("invalid next option for option 'X'"); }
          yield { k: 'align', size: Math.min(size, maxalign), little, maxalign };
          break;
        }
        default: err(`invalid format option '${c}'`);
      }
    }
  }

  function alignPad(pos, opt) {
    if (opt.k !== 'int' && opt.k !== 'float' && opt.k !== 'align') return 0;
    let a = Math.min(opt.size, opt.maxalign);
    if (a <= 1) return 0;
    if ((a & (a - 1)) !== 0) err('format asks for alignment not power of 2');
    return (a - (pos % a)) % a;
  }

  function intBytes(v, size, little) {
    let b = BigInt.asUintN(size * 8, BigInt(Math.trunc(v)));
    const bytes = [];
    for (let k = 0; k < size; k++) { bytes.push(Number(b & 0xffn)); b >>= 8n; }
    if (!little) bytes.reverse();
    return String.fromCharCode(...bytes);
  }

  S.set('pack', function pack(...a) {
    const fmt = h.checkStr(a, 1, 'pack');
    let out = '';
    let argi = 1;
    for (const o of options(fmt, 'pack')) {
      const padn = alignPad(out.length, o);
      out += '\0'.repeat(padn);
      switch (o.k) {
        case 'int': {
          argi++;
          const v = h.checkNum(a, argi, 'pack');
          if (o.size < 8) {
            const lim = 2 ** (o.size * 8);
            if (o.signed ? (v < -lim / 2 || v >= lim / 2) : (v < -lim / 2 || v >= lim)) h.argErr(argi, 'pack', 'integer overflow');
          }
          out += intBytes(v, o.size, o.little);
          break;
        }
        case 'float': {
          argi++;
          const v = h.checkNum(a, argi, 'pack');
          const buf = Buffer.alloc(o.size);
          if (o.size === 4) (o.little ? buf.writeFloatLE(v) : buf.writeFloatBE(v));
          else (o.little ? buf.writeDoubleLE(v) : buf.writeDoubleBE(v));
          out += buf.toString('latin1');
          break;
        }
        case 'str': {
          argi++;
          const s = h.checkStr(a, argi, 'pack');
          if (o.size < 8 && s.length >= 2 ** (o.size * 8)) h.argErr(argi, 'pack', 'string length does not fit in given size');
          out += intBytes(s.length, o.size, o.little) + s;
          break;
        }
        case 'zstr': {
          argi++;
          const s = h.checkStr(a, argi, 'pack');
          if (s.indexOf('\0') >= 0) h.argErr(argi, 'pack', 'string contains zeros');
          out += s + '\0';
          break;
        }
        case 'char': {
          argi++;
          const s = h.checkStr(a, argi, 'pack');
          if (s.length > o.size) h.argErr(argi, 'pack', 'string longer than given size');
          out += s + '\0'.repeat(o.size - s.length);
          break;
        }
        case 'pad': out += '\0'; break;
        case 'align': break;
      }
    }
    return [out];
  });

  S.set('packsize', function packsize(...a) {
    const fmt = h.checkStr(a, 1, 'packsize');
    let n = 0;
    for (const o of options(fmt, 'packsize')) {
      n += alignPad(n, o);
      if (o.k === 'str' || o.k === 'zstr') h.argErr(1, 'packsize', 'variable-length format');
      if (o.k === 'int' || o.k === 'float' || o.k === 'char') n += o.size;
      else if (o.k === 'pad') n += 1;
    }
    return [n];
  });

  S.set('unpack', function unpack(...a) {
    const fmt = h.checkStr(a, 1, 'unpack');
    const data = h.checkStr(a, 2, 'unpack');
    let pos = posrelat(h.optInt(a, 3, 'unpack', 1), data.length) - 1;
    if (pos < 0 || pos > data.length) h.argErr(3, 'unpack', 'initial position out of string');
    const out = [];
    const need = (n) => { if (pos + n > data.length || pos + n < pos) h.argErr(2, 'unpack', 'data string too short'); };
    for (const o of options(fmt, 'unpack')) {
      pos += alignPad(pos, o);
      switch (o.k) {
        case 'int': {
          need(o.size);
          let b = 0n;
          for (let k = 0; k < o.size; k++) {
            const idx = o.little ? pos + o.size - 1 - k : pos + k;
            b = (b << 8n) | BigInt(data.charCodeAt(idx));
          }
          if (o.signed) b = BigInt.asIntN(o.size * 8, b);
          out.push(Number(b));
          pos += o.size;
          break;
        }
        case 'float': {
          need(o.size);
          const buf = Buffer.from(data.slice(pos, pos + o.size), 'latin1');
          out.push(o.size === 4 ? (o.little ? buf.readFloatLE() : buf.readFloatBE()) : (o.little ? buf.readDoubleLE() : buf.readDoubleBE()));
          pos += o.size;
          break;
        }
        case 'str': {
          need(o.size);
          let len = 0n;
          for (let k = 0; k < o.size; k++) {
            const idx = o.little ? pos + o.size - 1 - k : pos + k;
            len = (len << 8n) | BigInt(data.charCodeAt(idx));
          }
          pos += o.size;
          const L = Number(len);
          need(L);
          out.push(data.slice(pos, pos + L));
          pos += L;
          break;
        }
        case 'zstr': {
          const e = data.indexOf('\0', pos);
          if (e < 0) h.argErr(2, 'unpack', 'unfinished string for format \'z\'');
          out.push(data.slice(pos, e));
          pos = e + 1;
          break;
        }
        case 'char': need(o.size); out.push(data.slice(pos, pos + o.size)); pos += o.size; break;
        case 'pad': need(1); pos += 1; break;
        case 'align': break;
      }
    }
    out.push(pos + 1);
    return out;
  });
}
