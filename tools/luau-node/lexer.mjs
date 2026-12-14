// Luau lexer (HEADLESS_FRAME 3.2). Zero dependencies.
// tokenize(source, chunkName) -> Token[] (last token is { k: "eof" }).
// Token = { k, v, line, col, endLine, pos, end }
//   k: "name" | "kw" | "num" | "str" | "op" | "eof"
//      | "istr_simple" | "istr_begin" | "istr_mid" | "istr_end"   (interpolated string pieces)
//   v: name text / keyword / operator text / number value / decoded byte string.
// Source is a byte string (every UTF-16 unit is one byte, files decoded as latin1); string values are
// byte strings too (\u{...} escapes are encoded as UTF-8 bytes).

export class LuauSyntaxError extends Error {
  constructor(message, line, col, chunkName) {
    super(message);
    this.name = 'LuauSyntaxError';
    this.line = line;
    this.col = col;
    this.chunkName = chunkName;
  }
  toString() {
    return `${this.chunkName}:${this.line}:${this.col}: ${this.message}`;
  }
}

export const KEYWORDS = new Set([
  'and', 'break', 'do', 'else', 'elseif', 'end', 'false', 'for', 'function', 'if', 'in',
  'local', 'nil', 'not', 'or', 'repeat', 'return', 'then', 'true', 'until', 'while',
]);

const OPS3 = ['...', '..=', '//='];
const OPS2 = ['::', '->', '==', '~=', '<=', '>=', '+=', '-=', '*=', '/=', '%=', '^=', '//', '..'];
const OPS1 = '+-*/%^#=<>(){}[];:,.?|&@';

const isDigit = (c) => c >= '0' && c <= '9';
const isAlpha = (c) => (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c === '_';
const isAlnum = (c) => isAlpha(c) || isDigit(c);
const isHex = (c) => isDigit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
const isSpace = (c) => c === ' ' || c === '\t' || c === '\n' || c === '\r' || c === '\v' || c === '\f';

function utf8(cp) {
  if (cp < 0x80) return String.fromCharCode(cp);
  if (cp < 0x800) return String.fromCharCode(0xc0 | (cp >> 6), 0x80 | (cp & 63));
  if (cp < 0x10000) return String.fromCharCode(0xe0 | (cp >> 12), 0x80 | ((cp >> 6) & 63), 0x80 | (cp & 63));
  return String.fromCharCode(0xf0 | (cp >> 18), 0x80 | ((cp >> 12) & 63), 0x80 | ((cp >> 6) & 63), 0x80 | (cp & 63));
}

// Converts the text of a number literal to its value, or returns undefined when malformed.
export function parseNumberText(text) {
  const s = text.replace(/_/g, '');
  if (/^0[xX][0-9a-fA-F]+$/.test(s)) return Number(BigInt(s));
  if (/^0[bB][01]+$/.test(s)) return Number(BigInt(s));
  if (/^(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?$/.test(s)) return Number(s);
  return undefined;
}

export function tokenize(source, chunkName = '?') {
  const src = String(source);
  const n = src.length;
  const toks = [];
  const braces = []; // 'brace' | 'interp'
  let i = 0;
  let line = 1;
  let lineStart = 0;

  const fail = (msg, l = line, c = i - lineStart + 1) => {
    throw new LuauSyntaxError(msg, l, c, chunkName);
  };
  const newline = () => {
    // i points at \n or \r; consumes one line ending (\n, \r, \r\n, \n\r)
    const c = src[i];
    i++;
    if ((src[i] === '\n' || src[i] === '\r') && src[i] !== c) i++;
    line++;
    lineStart = i;
  };

  // Reads [==[ ... ]==] starting at i (which is '['). Returns raw content or null when not a long bracket.
  const longBracket = (what, sl, sc) => {
    let j = i + 1;
    let level = 0;
    while (src[j] === '=') { level++; j++; }
    if (src[j] !== '[') {
      if (level > 0 && what === 'string') fail('Malformed long string delimiter', sl, sc);
      return null;
    }
    const close = ']' + '='.repeat(level) + ']';
    const startContent = j + 1;
    const endIdx = src.indexOf(close, startContent);
    if (endIdx < 0) fail(what === 'string' ? 'Unfinished long string' : 'Unfinished long comment', sl, sc);
    let raw = src.slice(startContent, endIdx);
    // advance, counting lines
    for (let k = i; k < endIdx + close.length; k++) {
      const c = src[k];
      if (c === '\n' || (c === '\r' && src[k + 1] !== '\n')) { line++; lineStart = k + 1; }
    }
    i = endIdx + close.length;
    if (raw[0] === '\r' && raw[1] === '\n') raw = raw.slice(2);
    else if (raw[0] === '\n' || raw[0] === '\r') raw = raw.slice(1);
    raw = raw.replace(/\r\n/g, '\n');
    return raw;
  };

  // i at backslash. Returns decoded text.
  const escape = (interp, sl, sc) => {
    const bad = () => fail('String literal contains malformed escape sequence', sl, sc);
    i++;
    if (i >= n) fail(interp ? 'Unfinished interpolated string' : 'Unfinished string', sl, sc);
    const c = src[i];
    switch (c) {
      case '\n': case '\r': newline(); return '\n';
      case 'a': i++; return '\x07';
      case 'b': i++; return '\b';
      case 'f': i++; return '\f';
      case 'n': i++; return '\n';
      case 'r': i++; return '\r';
      case 't': i++; return '\t';
      case 'v': i++; return '\v';
      case '\\': case '"': case '\'': i++; return c;
      case '`': case '{':
        if (!interp) bad();
        i++; return c;
      case 'z':
        i++;
        while (i < n && isSpace(src[i])) {
          if (src[i] === '\n' || src[i] === '\r') newline(); else i++;
        }
        return '';
      case 'x': {
        if (!isHex(src[i + 1] || '') || !isHex(src[i + 2] || '')) bad();
        const v = parseInt(src.slice(i + 1, i + 3), 16);
        i += 3;
        return String.fromCharCode(v);
      }
      case 'u': {
        if (src[i + 1] !== '{') bad();
        let j = i + 2;
        while (isHex(src[j] || '')) j++;
        if (j === i + 2 || src[j] !== '}') bad();
        const hex = src.slice(i + 2, j);
        if (hex.length > 8) bad();
        const cp = parseInt(hex, 16);
        if (cp > 0x10ffff) bad();
        i = j + 1;
        return utf8(cp);
      }
      default:
        if (isDigit(c)) {
          let j = i;
          while (j < i + 3 && isDigit(src[j] || '')) j++;
          const v = parseInt(src.slice(i, j), 10);
          if (v > 255) bad();
          i = j;
          return String.fromCharCode(v);
        }
        bad();
    }
    return '';
  };

  // Reads an interpolated string section starting at i (just after '`' or '}').
  const interpSection = (endKind, midKind, sl, sc) => {
    let out = '';
    for (;;) {
      if (i >= n) fail('Unfinished interpolated string', sl, sc);
      const c = src[i];
      if (c === '`') { i++; return [endKind, out]; }
      if (c === '{') {
        if (src[i + 1] === '{') fail("Double braces are not permitted within interpolated strings; did you mean '\\{'?");
        i++;
        braces.push('interp');
        return [midKind, out];
      }
      if (c === '\n' || c === '\r') fail("Malformed interpolated string; did you forget to add a '`'?", sl, sc);
      if (c === '\\') { out += escape(true, sl, sc); continue; }
      out += c;
      i++;
    }
  };

  if (src.startsWith('#!')) {
    while (i < n && src[i] !== '\n' && src[i] !== '\r') i++;
  }

  for (;;) {
    // whitespace and comments
    for (;;) {
      const c = src[i];
      if (c === '\n' || c === '\r') { newline(); continue; }
      if (c === ' ' || c === '\t' || c === '\v' || c === '\f') { i++; continue; }
      if (c === '-' && src[i + 1] === '-') {
        const sl = line, sc = i - lineStart + 1;
        i += 2;
        if (src[i] === '[') {
          if (longBracket('comment', sl, sc) !== null) continue;
        }
        while (i < n && src[i] !== '\n' && src[i] !== '\r') i++;
        continue;
      }
      break;
    }
    const start = i;
    const tl = line;
    const tc = i - lineStart + 1;
    const push = (k, v) => {
      toks.push({ k, v, line: tl, col: tc, endLine: line, pos: start, end: i });
    };
    if (i >= n) {
      push('eof', '<eof>');
      break;
    }
    const c = src[i];
    if (isAlpha(c)) {
      let j = i + 1;
      while (j < n && isAlnum(src[j])) j++;
      const w = src.slice(i, j);
      i = j;
      push(KEYWORDS.has(w) ? 'kw' : 'name', w);
      continue;
    }
    if (isDigit(c) || (c === '.' && isDigit(src[i + 1] || ''))) {
      let j = i;
      do { j++; } while (j < n && (isDigit(src[j]) || src[j] === '.' || src[j] === '_'));
      if (src[j] === 'e' || src[j] === 'E') {
        j++;
        if (src[j] === '+' || src[j] === '-') j++;
      }
      while (j < n && isAlnum(src[j])) j++;
      const text = src.slice(i, j);
      const v = parseNumberText(text);
      if (v === undefined) fail('Malformed number');
      i = j;
      push('num', v);
      continue;
    }
    if (c === '"' || c === '\'') {
      i++;
      let out = '';
      for (;;) {
        if (i >= n) fail('Unfinished string', tl, tc);
        const d = src[i];
        if (d === c) { i++; break; }
        if (d === '\n' || d === '\r') fail('Malformed string; did you forget to finish it?', tl, tc);
        if (d === '\\') { out += escape(false, tl, tc); continue; }
        out += d;
        i++;
      }
      push('str', out);
      continue;
    }
    if (c === '[' && (src[i + 1] === '[' || src[i + 1] === '=')) {
      const raw = longBracket('string', tl, tc);
      if (raw !== null) { push('str', raw); continue; }
    }
    if (c === '`') {
      i++;
      const [k, v] = interpSection('istr_simple', 'istr_begin', tl, tc);
      push(k, v);
      continue;
    }
    if (c === '{') { braces.push('brace'); i++; push('op', '{'); continue; }
    if (c === '}') {
      const top = braces.pop();
      i++;
      if (top === 'interp') {
        const [k, v] = interpSection('istr_end', 'istr_mid', tl, tc);
        push(k, v);
      } else {
        push('op', '}');
      }
      continue;
    }
    let op = null;
    const s3 = src.substr(i, 3);
    if (OPS3.includes(s3)) op = s3;
    else {
      const s2 = src.substr(i, 2);
      if (OPS2.includes(s2)) op = s2;
      else if (OPS1.includes(c)) op = c;
    }
    if (op === null) {
      const code = c.charCodeAt(0);
      fail(code < 32 || code > 126
        ? `Unexpected character (code ${code})`
        : `Unexpected character '${c}'`);
    }
    i += op.length;
    push('op', op);
  }
  return toks;
}
