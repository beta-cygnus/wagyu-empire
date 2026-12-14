// lune/serde.mjs (L) — @lune/serde: encode("json", v, pretty?) / decode("json", s). Strings are byte strings
// (UTF-8 bytes pass through untouched; \u escapes decode to UTF-8 bytes). Object keys are emitted sorted.
import { helpers } from '../stdlib/base.mjs';
import { numberToString } from '../stdlib/lformat.mjs';
import { encodeUtf8 } from '../stdlib/utf8.mjs';

const ESC = { 34: '\\"', 92: '\\\\', 8: '\\b', 12: '\\f', 10: '\\n', 13: '\\r', 9: '\\t' };

export function jsonQuote(s) {
  let out = '"';
  let start = 0;
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c >= 32 && c !== 34 && c !== 92) continue;
    out += s.slice(start, i) + (ESC[c] || '\\u' + c.toString(16).padStart(4, '0'));
    start = i + 1;
  }
  return out + s.slice(start) + '"';
}

function jsonNumber(n) {
  if (!isFinite(n)) return 'null';
  if (Number.isInteger(n) && Math.abs(n) < 1e21) return n === 0 ? '0' : String(n);
  return String(n);
}

export function encodeJson(h, v, pretty) {
  const seen = new Set();
  const enc = (v, ind) => {
    switch (typeof v) {
      case 'undefined': return 'null';
      case 'boolean': return v ? 'true' : 'false';
      case 'number': return jsonNumber(v);
      case 'string': return jsonQuote(v);
    }
    if (!(v instanceof h.LuaTable)) h.err(`cannot serialize value of type '${h.typeName(v)}' to json`);
    if (seen.has(v)) h.err('cannot serialize recursive table to json');
    seen.add(v);
    const keys = [];
    let r = v.next(undefined);
    while (r !== undefined) { keys.push(r[0]); r = v.next(r[0]); }
    const n = v.length();
    const nl = pretty ? '\n' + '  '.repeat(ind + 1) : '';
    const end = pretty ? '\n' + '  '.repeat(ind) : '';
    let out;
    if (keys.length > 0 && keys.length === n && keys.every((k) => typeof k === 'number' && Number.isInteger(k) && k >= 1 && k <= n)) {
      const parts = [];
      for (let i = 1; i <= n; i++) parts.push(enc(v.get(i), ind + 1));
      out = '[' + nl + parts.join(',' + nl) + end + ']';
    } else if (keys.length === 0) {
      out = '{}';
    } else {
      const entries = keys.map((k) => {
        let ks;
        if (typeof k === 'string') ks = k;
        else if (typeof k === 'number') ks = numberToString(k);
        else if (typeof k === 'boolean') ks = k ? 'true' : 'false';
        else h.err(`cannot serialize table key of type '${h.typeName(k)}' to json`);
        return [ks, k];
      });
      entries.sort((x, y) => (x[0] < y[0] ? -1 : x[0] > y[0] ? 1 : 0));
      const parts = entries.map(([ks, k]) => jsonQuote(ks) + (pretty ? ': ' : ':') + enc(v.get(k), ind + 1));
      out = '{' + nl + parts.join(',' + nl) + end + '}';
    }
    seen.delete(v);
    return out;
  };
  return enc(v, 0);
}

export function decodeJson(h, s) {
  let i = 0;
  const n = s.length;
  const fail = (what) => {
    const before = s.slice(0, i);
    const line = before.split('\n').length;
    const col = i - before.lastIndexOf('\n');
    h.err(`failed to decode json: ${what} at line ${line} column ${col}`);
  };
  const ws = () => { while (i < n) { const c = s.charCodeAt(i); if (c === 32 || c === 9 || c === 10 || c === 13) i++; else break; } };
  const value = (depth) => {
    if (depth > 512) fail('recursion limit exceeded');
    ws();
    if (i >= n) fail('EOF while parsing a value');
    const c = s[i];
    if (c === '{') {
      i++;
      const t = new h.LuaTable();
      ws();
      if (s[i] === '}') { i++; return t; }
      for (;;) {
        ws();
        if (s[i] !== '"') fail('key must be a string');
        const k = str();
        ws();
        if (s[i] !== ':') fail("expected ':'");
        i++;
        const v = value(depth + 1);
        if (v !== undefined) t.set(k, v);
        ws();
        if (s[i] === ',') { i++; continue; }
        if (s[i] === '}') { i++; return t; }
        fail("expected ',' or '}'");
      }
    }
    if (c === '[') {
      i++;
      const t = new h.LuaTable();
      ws();
      if (s[i] === ']') { i++; return t; }
      let k = 1;
      for (;;) {
        const v = value(depth + 1);
        if (v !== undefined) t.set(k, v);
        k++;
        ws();
        if (s[i] === ',') { i++; continue; }
        if (s[i] === ']') { i++; return t; }
        fail("expected ',' or ']'");
      }
    }
    if (c === '"') return str();
    if (s.startsWith('true', i)) { i += 4; return true; }
    if (s.startsWith('false', i)) { i += 5; return false; }
    if (s.startsWith('null', i)) { i += 4; return undefined; }
    const m = /^-?(0|[1-9]\d*)(\.\d+)?([eE][+-]?\d+)?/.exec(s.slice(i, i + 400));
    if (m && m[0].length) { i += m[0].length; return Number(m[0]); }
    fail(`unexpected character '${c}'`);
  };
  const str = () => {
    i++; // opening quote
    let out = '';
    let start = i;
    for (;;) {
      if (i >= n) fail('EOF while parsing a string');
      const c = s.charCodeAt(i);
      if (c === 34) { out += s.slice(start, i); i++; return out; }
      if (c < 32) fail('control character in string');
      if (c !== 92) { i++; continue; }
      out += s.slice(start, i);
      i++;
      const e = s[i++];
      switch (e) {
        case '"': out += '"'; break;
        case '\\': out += '\\'; break;
        case '/': out += '/'; break;
        case 'b': out += '\b'; break;
        case 'f': out += '\f'; break;
        case 'n': out += '\n'; break;
        case 'r': out += '\r'; break;
        case 't': out += '\t'; break;
        case 'u': {
          const hex = s.slice(i, i + 4);
          if (!/^[0-9a-fA-F]{4}$/.test(hex)) fail('invalid unicode escape');
          i += 4;
          let cp = parseInt(hex, 16);
          if (cp >= 0xd800 && cp <= 0xdbff && s[i] === '\\' && s[i + 1] === 'u') {
            const lo = parseInt(s.slice(i + 2, i + 6), 16);
            if (lo >= 0xdc00 && lo <= 0xdfff) { cp = 0x10000 + ((cp - 0xd800) << 10) + (lo - 0xdc00); i += 6; }
          }
          out += encodeUtf8(cp);
          break;
        }
        default: fail('invalid escape');
      }
      start = i;
    }
  };
  const v = value(0);
  ws();
  if (i < n) fail('trailing characters');
  return v;
}

export default function serde(rt) {
  const h = helpers(rt);
  const M = new h.LuaTable();
  const checkFormat = (a, f) => {
    const fmt = h.checkStr(a, 1, f);
    if (fmt !== 'json') h.err(`serde.${f}: format '${fmt}' is not supported in luau-node (only 'json')`);
    return fmt;
  };
  M.set('encode', function encode(...a) {
    checkFormat(a, 'encode');
    return [encodeJson(h, a[1], h.truthy(a[2]))];
  });
  M.set('decode', function decode(...a) {
    checkFormat(a, 'decode');
    return [decodeJson(h, h.checkStr(a, 2, 'decode'))];
  });
  const unsupported = (name) => function () { h.err(`serde.${name} is not available in luau-node`); };
  M.set('compress', unsupported('compress'));
  M.set('decompress', unsupported('decompress'));
  M.set('hash', unsupported('hash'));
  return M;
}
