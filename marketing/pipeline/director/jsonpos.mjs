// Strict JSON parser that remembers where every value came from (line / column), so the storyboard
// validator can print line-specific messages. Produces exactly what JSON.parse would produce.

export class JsonSyntaxError extends Error {
  constructor(message, line, col) {
    super(message);
    this.name = 'JsonSyntaxError';
    this.line = line;
    this.col = col;
  }
}

/** Path helpers shared with the validator: "" is the root, "shots[2].camera.move" a nested value. */
export const childPath = (parent, key) => (parent ? `${parent}.${key}` : String(key));
export const indexPath = (parent, i) => `${parent}[${i}]`;

/**
 * @param {string} text
 * @returns {{ value: any, positions: Map<string,{line:number,col:number}>,
 *             keyPositions: Map<string,{line:number,col:number}>, duplicates: {path:string,line:number,col:number}[] }}
 */
export function parseWithPositions(text) {
  if (text.charCodeAt(0) === 0xfeff) text = text.slice(1);
  const lineStarts = [0];
  for (let i = 0; i < text.length; i++) if (text.charCodeAt(i) === 10) lineStarts.push(i + 1);

  const locate = (index) => {
    let lo = 0;
    let hi = lineStarts.length - 1;
    while (lo < hi) {
      const mid = (lo + hi + 1) >> 1;
      if (lineStarts[mid] <= index) lo = mid; else hi = mid - 1;
    }
    return { line: lo + 1, col: index - lineStarts[lo] + 1 };
  };

  const positions = new Map();
  const keyPositions = new Map();
  const duplicates = [];
  let i = 0;

  const fail = (message, index = i) => {
    const { line, col } = locate(Math.min(index, text.length));
    throw new JsonSyntaxError(message, line, col);
  };

  const skipWs = () => {
    for (;;) {
      const c = text.charCodeAt(i);
      if (c === 32 || c === 9 || c === 10 || c === 13) { i++; continue; }
      if (c === 47 /* / */ && (text[i + 1] === '/' || text[i + 1] === '*')) {
        fail('comments are not allowed in JSON (put notes in a "_note" key instead)');
      }
      break;
    }
  };

  const describeChar = () => (i >= text.length ? 'end of file' : JSON.stringify(text[i]));

  function parseString() {
    const start = i;
    i++; // opening quote
    let out = '';
    for (;;) {
      if (i >= text.length) fail('unterminated string', start);
      const ch = text[i];
      const code = text.charCodeAt(i);
      if (ch === '"') { i++; return out; }
      if (code < 0x20) fail('raw line break or control character inside a string (use \\n)', i);
      if (ch === '\\') {
        const e = text[i + 1];
        i += 2;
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
            const hex = text.slice(i, i + 4);
            if (!/^[0-9a-fA-F]{4}$/.test(hex)) fail('bad \\u escape (need 4 hex digits)', i - 2);
            out += String.fromCharCode(parseInt(hex, 16));
            i += 4;
            break;
          }
          default: fail(`bad escape sequence \\${e ?? ''}`, i - 2);
        }
        continue;
      }
      out += ch;
      i++;
    }
  }

  function parseNumber() {
    const m = /^-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?/.exec(text.slice(i, i + 64));
    if (!m) fail(`unexpected ${describeChar()} (expected a value)`);
    i += m[0].length;
    return Number(m[0]);
  }

  function parseValue(pathStr) {
    skipWs();
    if (i >= text.length) fail('unexpected end of file (expected a value)');
    positions.set(pathStr, locate(i));
    const ch = text[i];
    if (ch === '{') {
      i++;
      const obj = {};
      skipWs();
      if (text[i] === '}') { i++; return obj; }
      for (;;) {
        skipWs();
        if (text[i] === '}') fail('trailing comma before "}"');
        if (text[i] === "'") fail('single quotes are not valid JSON; use double quotes');
        if (text[i] !== '"') fail(`unexpected ${describeChar()} (expected a quoted key)`);
        const keyAt = i;
        const key = parseString();
        const kp = childPath(pathStr, key);
        if (Object.prototype.hasOwnProperty.call(obj, key)) duplicates.push({ path: kp, ...locate(keyAt) });
        keyPositions.set(kp, locate(keyAt));
        skipWs();
        if (text[i] !== ':') fail(`unexpected ${describeChar()} (expected ":" after key "${key}")`);
        i++;
        const value = parseValue(kp);
        Object.defineProperty(obj, key, { value, enumerable: true, writable: true, configurable: true });
        skipWs();
        if (text[i] === ',') { i++; continue; }
        if (text[i] === '}') { i++; return obj; }
        fail(`unexpected ${describeChar()} (expected "," or "}" — is a comma missing?)`);
      }
    }
    if (ch === '[') {
      i++;
      const arr = [];
      skipWs();
      if (text[i] === ']') { i++; return arr; }
      for (;;) {
        skipWs();
        if (text[i] === ']') fail('trailing comma before "]"');
        arr.push(parseValue(indexPath(pathStr, arr.length)));
        skipWs();
        if (text[i] === ',') { i++; continue; }
        if (text[i] === ']') { i++; return arr; }
        fail(`unexpected ${describeChar()} (expected "," or "]" — is a comma missing?)`);
      }
    }
    if (ch === '"') return parseString();
    if (ch === "'") fail('single quotes are not valid JSON; use double quotes');
    if (text.startsWith('true', i)) { i += 4; return true; }
    if (text.startsWith('false', i)) { i += 5; return false; }
    if (text.startsWith('null', i)) { i += 4; return null; }
    return parseNumber();
  }

  const value = parseValue('');
  skipWs();
  if (i < text.length) fail(`unexpected ${describeChar()} after the end of the JSON document`);
  return { value, positions, keyPositions, duplicates };
}

/** Position of a path, falling back to the closest ancestor that has one. */
export function positionOf(positions, pathStr) {
  if (!positions) return null;
  let p = pathStr;
  for (;;) {
    const hit = positions.get(p);
    if (hit) return hit;
    if (!p) return null;
    const cut = Math.max(p.lastIndexOf('.'), p.lastIndexOf('['));
    p = cut <= 0 ? '' : p.slice(0, cut);
  }
}
