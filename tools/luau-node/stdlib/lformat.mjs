// lformat.mjs (L) — number to string conversion and the string.format engine.
// Pure functions; no runtime dependency except through the `ctx` passed to formatG.

// ---------------------------------------------------------------- tostring(number)
// Luau prints the shortest round-trip representation. Integers below 1e15 print without
// exponent or ".0"; decimal exponents outside [-4, 15) use scientific notation "1e+15".
export function numberToString(n) {
  if (n !== n) return 'nan';
  if (n === Infinity) return 'inf';
  if (n === -Infinity) return '-inf';
  if (n === 0) return 1 / n < 0 ? '-0' : '0';
  if (Number.isInteger(n) && n < 1e15 && n > -1e15) return String(n);
  let s = n.toExponential(); // shortest digits
  let neg = false;
  if (s.charCodeAt(0) === 45) { neg = true; s = s.slice(1); }
  const ei = s.indexOf('e');
  const e = +s.slice(ei + 1);
  const digits = s.slice(0, ei).replace('.', '');
  let out;
  if (e >= -4 && e < 15) {
    if (e < 0) out = '0.' + '0'.repeat(-e - 1) + digits;
    else if (e >= digits.length - 1) out = digits + '0'.repeat(e - digits.length + 1);
    else out = digits.slice(0, e + 1) + '.' + digits.slice(e + 1);
  } else {
    out = digits[0] + (digits.length > 1 ? '.' + digits.slice(1) : '') + 'e' + (e < 0 ? '-' : '+') + (Math.abs(e) < 10 ? '0' : '') + Math.abs(e);
  }
  return neg ? '-' + out : out;
}

// ---------------------------------------------------------------- exact decimal expansion
const f64 = new Float64Array(1);
const u32 = new Uint32Array(f64.buffer);
// x finite, x >= 0. Returns { ds, q } with x == BigInt(ds) * 10^q exactly (ds without leading zeros, '0' for 0).
function exactDecimal(x) {
  if (x === 0) return { ds: '0', q: 0 };
  f64[0] = x;
  const lo = u32[0], hi = u32[1];
  const bexp = (hi >>> 20) & 0x7ff;
  let mant = (BigInt(hi & 0xfffff) << 32n) | BigInt(lo);
  let e2;
  if (bexp === 0) e2 = -1074; else { mant |= 1n << 52n; e2 = bexp - 1075; }
  if (e2 >= 0) return { ds: (mant << BigInt(e2)).toString(), q: 0 };
  const ds = (mant * 5n ** BigInt(-e2)).toString();
  return { ds, q: e2 };
}

// Keep `keep` leading digits of ds rounding half-to-even (exact ties only). Returns a string of
// length keep, or keep+1 when the rounding carried into a new leading digit.
function roundDigits(ds, keep) {
  if (keep >= ds.length) return ds + '0'.repeat(keep - ds.length);
  if (keep < 0) return '';
  const head = ds.slice(0, keep);
  const first = ds.charCodeAt(keep) - 48;
  let up;
  if (first > 5) up = true;
  else if (first < 5) up = false;
  else {
    let rest = false;
    for (let i = keep + 1; i < ds.length; i++) if (ds.charCodeAt(i) !== 48) { rest = true; break; }
    up = rest ? true : (keep > 0 ? ((head.charCodeAt(keep - 1) - 48) & 1) === 1 : false);
  }
  if (!up) return head;
  if (keep === 0) return '1';
  const a = head.split('');
  let i = keep - 1;
  while (i >= 0 && a[i] === '9') { a[i] = '0'; i--; }
  if (i < 0) return '1' + a.join('');
  a[i] = String.fromCharCode(a[i].charCodeAt(0) + 1);
  return a.join('');
}

// %f body for x >= 0 finite
export function fmtFixed(x, prec) {
  const { ds, q } = exactDecimal(x);
  const intDigits = ds === '0' ? 1 : ds.length + q;
  const keep = intDigits + prec;
  let N = ds === '0' ? '0' : (keep <= 0 ? (keep === 0 ? roundDigits(ds, 0) : '') : roundDigits(ds, keep));
  if (N === '') N = '0';
  N = N.padStart(prec + 1, '0');
  const ip = N.slice(0, N.length - prec);
  const fp = N.slice(N.length - prec);
  return prec > 0 ? ip + '.' + fp : ip;
}

// returns [mantissaDigits (length p+1), exp10]
function sciDigits(x, p) {
  if (x === 0) return ['0'.repeat(p + 1), 0];
  const { ds, q } = exactDecimal(x);
  let exp10 = ds.length + q - 1;
  let r = roundDigits(ds, p + 1);
  if (r.length === p + 2) { exp10++; r = r.slice(0, p + 1); }
  return [r, exp10];
}

function expStr(e, upper) {
  const a = Math.abs(e);
  return (upper ? 'E' : 'e') + (e < 0 ? '-' : '+') + (a < 10 ? '0' : '') + a;
}

export function fmtExp(x, prec, upper, alt) {
  const [r, e] = sciDigits(x, prec);
  return r[0] + (prec > 0 || alt ? '.' : '') + r.slice(1) + expStr(e, upper);
}

export function fmtGeneral(x, prec, upper, alt) {
  let P = prec === undefined ? 6 : prec === 0 ? 1 : prec;
  const [, X] = sciDigits(x, P - 1);
  let s;
  if (P > X && X >= -4) {
    s = fmtFixed(x, P - 1 - X);
    if (!alt && s.indexOf('.') >= 0) s = s.replace(/0+$/, '').replace(/\.$/, '');
  } else {
    const [r, e] = sciDigits(x, P - 1);
    let m = r[0] + (P - 1 > 0 || alt ? '.' : '') + r.slice(1);
    if (!alt && m.indexOf('.') >= 0) m = m.replace(/0+$/, '').replace(/\.$/, '');
    s = m + expStr(e, upper);
  }
  return s;
}

// ---------------------------------------------------------------- string.format
function pad(body, sign, flags, width, zeroOk) {
  // body: digits/text without sign; sign: '' | '-' | '+' | ' ' ; prefix handled by caller in body
  let s = sign + body;
  if (width !== undefined && s.length < width) {
    if (flags.minus) s = s + ' '.repeat(width - s.length);
    else if (flags.zero && zeroOk) s = sign + '0'.repeat(width - s.length) + body;
    else s = ' '.repeat(width - s.length) + s;
  }
  return s;
}

function signOf(neg, flags) { return neg ? '-' : flags.plus ? '+' : flags.space ? ' ' : ''; }

function toInt64(n) {
  if (n !== n) return -9223372036854775808n;
  if (n >= 9223372036854775807) return 9223372036854775807n;
  if (n <= -9223372036854775808) return -9223372036854775808n;
  return BigInt(Math.trunc(n));
}

function fmtFloat(conv, x, flags, width, prec) {
  const neg = x < 0 || (x === 0 && 1 / x < 0);
  const ax = Math.abs(x);
  const upper = conv === 'E' || conv === 'G' || conv === 'F';
  let body;
  if (ax === Infinity) body = upper ? 'INF' : 'inf';
  else if (ax !== ax) body = upper ? 'NAN' : 'nan';
  else if (conv === 'f' || conv === 'F') { body = fmtFixed(ax, prec === undefined ? 6 : prec); if (flags.alt && body.indexOf('.') < 0) body += '.'; }
  else if (conv === 'e' || conv === 'E') body = fmtExp(ax, prec === undefined ? 6 : prec, upper, flags.alt);
  else body = fmtGeneral(ax, prec, upper, flags.alt);
  const finite = ax === ax && ax !== Infinity;
  return pad(body, signOf(neg && ax === ax, flags), flags, width, finite);
}

function fmtInteger(conv, n, flags, width, prec) {
  let big = toInt64(n);
  let neg = false;
  let digits;
  if (conv === 'd' || conv === 'i') {
    if (big < 0n) { neg = true; big = -big; }
    digits = big.toString();
  } else {
    big = BigInt.asUintN(64, big);
    digits = conv === 'o' ? big.toString(8) : conv === 'u' ? big.toString() : big.toString(16);
    if (conv === 'X') digits = digits.toUpperCase();
  }
  if (prec !== undefined) {
    if (prec === 0 && big === 0n) digits = '';
    else if (digits.length < prec) digits = '0'.repeat(prec - digits.length) + digits;
  }
  if (flags.alt) {
    if ((conv === 'x' || conv === 'X') && big !== 0n) digits = (conv === 'x' ? '0x' : '0X') + digits;
    else if (conv === 'o' && digits[0] !== '0') digits = '0' + digits;
  }
  const sign = (conv === 'd' || conv === 'i') ? signOf(neg, flags) : '';
  if (flags.zero && !flags.minus && prec === undefined && width !== undefined && digits.length + sign.length < width && flags.alt && (conv === 'x' || conv === 'X') && big !== 0n) {
    return digits.slice(0, 2) + '0'.repeat(width - digits.length) + digits.slice(2);
  }
  return pad(digits, sign, flags, width, prec === undefined);
}

export function quoteString(s) {
  let out = '"';
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c === 34) out += '\\"';
    else if (c === 92) out += '\\\\';
    else if (c === 10) out += '\\\n';
    else if (c === 13) out += '\\r';
    else if (c === 0) out += '\\000';
    else out += s[i];
  }
  return out + '"';
}

// ctx: { checkNum(args, n, fname), checkStr(args, n, fname), err(msg), argErr(n, fname, msg), tostrG(v) (generator) }
export function* formatG(ctx, args) {
  const fmt = ctx.checkStr(args, 1, 'format');
  let out = '';
  let argi = 1;
  const L = fmt.length;
  let i = 0;
  while (i < L) {
    const c = fmt.charCodeAt(i);
    if (c !== 37) {
      let j = fmt.indexOf('%', i);
      if (j < 0) j = L;
      out += fmt.slice(i, j);
      i = j;
      continue;
    }
    i++;
    if (i >= L) ctx.err("invalid conversion '%' to 'format'");
    if (fmt.charCodeAt(i) === 37) { out += '%'; i++; continue; }
    const start = i;
    const flags = { minus: false, plus: false, space: false, alt: false, zero: false };
    while (i < L && '-+ #0'.indexOf(fmt[i]) >= 0) {
      const f = fmt[i];
      if (f === '-') flags.minus = true; else if (f === '+') flags.plus = true; else if (f === ' ') flags.space = true; else if (f === '#') flags.alt = true; else flags.zero = true;
      i++;
      if (i - start > 5) ctx.err('invalid format (repeated flags)');
    }
    let width, prec;
    let ws = i;
    while (i < L && fmt.charCodeAt(i) >= 48 && fmt.charCodeAt(i) <= 57) i++;
    if (i - ws > 2) ctx.err('invalid format (width or precision too long)');
    if (i > ws) width = +fmt.slice(ws, i);
    if (fmt[i] === '.') {
      i++;
      const ps = i;
      while (i < L && fmt.charCodeAt(i) >= 48 && fmt.charCodeAt(i) <= 57) i++;
      if (i - ps > 2) ctx.err('invalid format (width or precision too long)');
      prec = i > ps ? +fmt.slice(ps, i) : 0;
    }
    if (i >= L) ctx.err("invalid conversion '%" + fmt.slice(start) + "' to 'format'");
    const conv = fmt[i++];
    argi++;
    switch (conv) {
      case 'd': case 'i': case 'u': case 'x': case 'X': case 'o': {
        const n = ctx.checkNum(args, argi, 'format');
        out += fmtInteger(conv, n, flags, width, prec);
        break;
      }
      case 'c': {
        const n = ctx.checkNum(args, argi, 'format');
        const ch = String.fromCharCode(((Math.trunc(n) % 256) + 256) % 256);
        out += pad(ch, '', flags, width, false);
        break;
      }
      case 'e': case 'E': case 'f': case 'F': case 'g': case 'G': {
        const n = ctx.checkNum(args, argi, 'format');
        out += fmtFloat(conv, n, flags, width, prec);
        break;
      }
      case 'a': case 'A': {
        const n = ctx.checkNum(args, argi, 'format');
        let s = hexFloat(Math.abs(n), prec);
        if (conv === 'A') s = s.toUpperCase();
        out += pad(s, signOf(n < 0 || (n === 0 && 1 / n < 0), flags), flags, width, true);
        break;
      }
      case 'q': {
        const s = ctx.checkStr(args, argi, 'format');
        out += quoteString(s);
        break;
      }
      case 's': {
        if (argi > args.length) ctx.typeErr(args, argi, 'format', 'string');
        let s = yield* ctx.tostrG(args[argi - 1]);
        if (prec !== undefined) s = s.slice(0, prec);
        out += pad(s, '', flags, width, false);
        break;
      }
      case '*': {
        if (argi > args.length) ctx.typeErr(args, argi, 'format', 'value');
        out += yield* ctx.tostrG(args[argi - 1]);
        break;
      }
      default:
        ctx.err("invalid conversion '%" + fmt.slice(start, i) + "' to 'format'");
    }
  }
  return out;
}

function hexFloat(x, prec) {
  if (x === Infinity) return 'inf';
  if (x !== x) return 'nan';
  if (x === 0) return '0x0p+0';
  f64[0] = x;
  const lo = u32[0], hi = u32[1];
  const bexp = (hi >>> 20) & 0x7ff;
  let mant = (BigInt(hi & 0xfffff) << 32n) | BigInt(lo);
  let e, lead;
  if (bexp === 0) { e = -1022; lead = '0'; } else { e = bexp - 1023; lead = '1'; }
  let h = mant.toString(16).padStart(13, '0').replace(/0+$/, '');
  if (prec !== undefined) h = h.slice(0, prec).padEnd(prec, '0');
  return '0x' + lead + (h.length ? '.' + h : '') + 'p' + (e < 0 ? '-' : '+') + Math.abs(e);
}
