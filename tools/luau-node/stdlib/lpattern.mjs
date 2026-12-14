// lpattern.mjs (L) — Lua 5.1 / Luau pattern matching engine, ported from lstrlib.c.
// Works on byte strings (one char code = one byte). Errors are reported through `err(msg)`.

const L_ESC = 37; // '%'
const CAP_UNFINISHED = -1;
const CAP_POSITION = -2;
const MAXCAPTURES = 32;
const MAXCCALLS = 200;
const SPECIALS = '^$*+?.([%-';

export class MatchState {
  constructor(src, pat, err) {
    this.src = src;
    this.pat = pat;
    this.err = err;
    this.level = 0;
    this.depth = 0;
    this.cinit = new Array(MAXCAPTURES).fill(0);
    this.clen = new Array(MAXCAPTURES).fill(0);
  }
  reset() { this.level = 0; this.depth = 0; }
}

export function hasSpecials(p) {
  for (let i = 0; i < p.length; i++) if (SPECIALS.indexOf(p[i]) >= 0) return true;
  return false;
}

function isalpha(c) { return (c >= 65 && c <= 90) || (c >= 97 && c <= 122); }
function isdigit(c) { return c >= 48 && c <= 57; }
function islower(c) { return c >= 97 && c <= 122; }
function isupper(c) { return c >= 65 && c <= 90; }
function isspace(c) { return c === 32 || (c >= 9 && c <= 13); }
function iscntrl(c) { return c < 32 || c === 127; }
function isgraph(c) { return c > 32 && c < 127; }
function isalnum(c) { return isalpha(c) || isdigit(c); }
function ispunct(c) { return isgraph(c) && !isalnum(c); }
function isxdigit(c) { return isdigit(c) || (c >= 97 && c <= 102) || (c >= 65 && c <= 70); }

function matchClass(c, cl) {
  let res;
  switch (cl | 0x20) {
    case 97: res = isalpha(c); break;   // a
    case 99: res = iscntrl(c); break;   // c
    case 100: res = isdigit(c); break;  // d
    case 103: res = isgraph(c); break;  // g
    case 108: res = islower(c); break;  // l
    case 112: res = ispunct(c); break;  // p
    case 115: res = isspace(c); break;  // s
    case 117: res = isupper(c); break;  // u
    case 119: res = isalnum(c); break;  // w
    case 120: res = isxdigit(c); break; // x
    case 122: res = c === 0; break;     // z (deprecated)
    default: return cl === c;
  }
  if (isupper(cl)) res = !res;
  return res;
}

function classEnd(ms, p) {
  const pat = ms.pat, plen = pat.length;
  const c = pat.charCodeAt(p++);
  if (c === L_ESC) {
    if (p >= plen) ms.err("malformed pattern (ends with '%')");
    return p + 1;
  }
  if (c === 91) { // '['
    if (pat.charCodeAt(p) === 94) p++;
    do {
      if (p >= plen) ms.err("malformed pattern (missing ']')");
      const cc = pat.charCodeAt(p++);
      if (cc === L_ESC && p < plen) p++;
    } while (pat.charCodeAt(p) !== 93);
    return p + 1;
  }
  return p;
}

// p at '[', ec at the closing ']'
function matchBracketClass(ms, c, p, ec) {
  const pat = ms.pat;
  let sig = true;
  if (pat.charCodeAt(p + 1) === 94) { sig = false; p++; }
  while (++p < ec) {
    const pc = pat.charCodeAt(p);
    if (pc === L_ESC) {
      p++;
      if (matchClass(c, pat.charCodeAt(p))) return sig;
    } else if (pat.charCodeAt(p + 1) === 45 && p + 2 < ec) {
      p += 2;
      if (pc <= c && c <= pat.charCodeAt(p)) return sig;
    } else if (pc === c) return sig;
  }
  return !sig;
}

function singleMatch(ms, c, p, ep) {
  const pc = ms.pat.charCodeAt(p);
  switch (pc) {
    case 46: return true; // '.'
    case L_ESC: return matchClass(c, ms.pat.charCodeAt(p + 1));
    case 91: return matchBracketClass(ms, c, p, ep - 1);
    default: return pc === c;
  }
}

function matchBalance(ms, s, p) {
  const pat = ms.pat;
  if (p + 1 >= pat.length) ms.err("malformed pattern (missing arguments to '%b')");
  const src = ms.src, slen = src.length;
  if (s >= slen || src.charCodeAt(s) !== pat.charCodeAt(p)) return -1;
  const b = pat.charCodeAt(p), e = pat.charCodeAt(p + 1);
  let cont = 1;
  for (let i = s + 1; i < slen; i++) {
    const c = src.charCodeAt(i);
    if (c === e) { if (--cont === 0) return i + 1; }
    else if (c === b) cont++;
  }
  return -1;
}

function maxExpand(ms, s, p, ep) {
  const src = ms.src, slen = src.length;
  let i = 0;
  while (s + i < slen && singleMatch(ms, src.charCodeAt(s + i), p, ep)) i++;
  while (i >= 0) {
    const res = doMatch(ms, s + i, ep + 1);
    if (res !== -1) return res;
    i--;
  }
  return -1;
}

function minExpand(ms, s, p, ep) {
  const src = ms.src, slen = src.length;
  for (;;) {
    const res = doMatch(ms, s, ep + 1);
    if (res !== -1) return res;
    if (s < slen && singleMatch(ms, src.charCodeAt(s), p, ep)) s++;
    else return -1;
  }
}

function startCapture(ms, s, p, what) {
  if (ms.level >= MAXCAPTURES) ms.err('too many captures');
  ms.cinit[ms.level] = s;
  ms.clen[ms.level] = what;
  ms.level++;
  const res = doMatch(ms, s, p);
  if (res === -1) ms.level--;
  return res;
}

function captureToClose(ms) {
  let level = ms.level;
  for (level--; level >= 0; level--) if (ms.clen[level] === CAP_UNFINISHED) return level;
  ms.err('invalid pattern capture');
}

function endCapture(ms, s, p) {
  const l = captureToClose(ms);
  ms.clen[l] = s - ms.cinit[l];
  const res = doMatch(ms, s, p);
  if (res === -1) ms.clen[l] = CAP_UNFINISHED;
  return res;
}

function checkCapture(ms, l) {
  l -= 49;
  if (l < 0 || l >= ms.level || ms.clen[l] === CAP_UNFINISHED) ms.err('invalid capture index %' + (l + 1));
  return l;
}

function matchCapture(ms, s, lc) {
  const l = checkCapture(ms, lc);
  const len = ms.clen[l];
  const src = ms.src;
  if (src.length - s >= len && src.substr(ms.cinit[l], len) === src.substr(s, len)) return s + len;
  return -1;
}

export function doMatch(ms, s, p) {
  if (++ms.depth > MAXCCALLS) ms.err('pattern too complex');
  const pat = ms.pat, plen = pat.length, src = ms.src, slen = src.length;
  let r;
  outer: for (;;) {
    if (p >= plen) { r = s; break; }
    const pc = pat.charCodeAt(p);
    switch (pc) {
      case 40: // '('
        r = pat.charCodeAt(p + 1) === 41 ? startCapture(ms, s, p + 2, CAP_POSITION) : startCapture(ms, s, p + 1, CAP_UNFINISHED);
        break outer;
      case 41: // ')'
        r = endCapture(ms, s, p + 1);
        break outer;
      case 36: // '$'
        if (p + 1 === plen) { r = s === slen ? s : -1; break outer; }
        break;
      case L_ESC: {
        const nc = pat.charCodeAt(p + 1);
        if (nc === 98) { // %b
          s = matchBalance(ms, s, p + 2);
          if (s !== -1) { p += 4; continue outer; }
          r = -1; break outer;
        }
        if (nc === 102) { // %f
          p += 2;
          if (pat.charCodeAt(p) !== 91) ms.err("missing '[' after '%f' in pattern");
          const ep = classEnd(ms, p);
          const prev = s === 0 ? 0 : src.charCodeAt(s - 1);
          const cur = s < slen ? src.charCodeAt(s) : 0;
          if (!matchBracketClass(ms, prev, p, ep - 1) && matchBracketClass(ms, cur, p, ep - 1)) { p = ep; continue outer; }
          r = -1; break outer;
        }
        if (nc >= 48 && nc <= 57) { // %0-9 back reference
          s = matchCapture(ms, s, nc);
          if (s !== -1) { p += 2; continue outer; }
          r = -1; break outer;
        }
        break;
      }
    }
    // default
    const ep = classEnd(ms, p);
    const m = s < slen && singleMatch(ms, src.charCodeAt(s), p, ep);
    const epc = ep < plen ? pat.charCodeAt(ep) : -1;
    if (epc === 63) { // '?'
      if (m) {
        const res = doMatch(ms, s + 1, ep + 1);
        if (res !== -1) { r = res; break outer; }
      }
      p = ep + 1; continue outer;
    }
    if (epc === 42) { r = maxExpand(ms, s, p, ep); break outer; }       // '*'
    if (epc === 43) { r = m ? maxExpand(ms, s + 1, p, ep) : -1; break outer; } // '+'
    if (epc === 45) { r = minExpand(ms, s, p, ep); break outer; }       // '-'
    if (!m) { r = -1; break outer; }
    s++; p = ep;
  }
  ms.depth--;
  return r;
}

// capture i of a match spanning [s, e). Position captures return numbers (1-based).
export function getCapture(ms, i, s, e) {
  if (i >= ms.level) {
    if (i === 0) return ms.src.slice(s, e);
    ms.err('invalid capture index %' + (i + 1));
  }
  const l = ms.clen[i];
  if (l === CAP_UNFINISHED) ms.err('unfinished capture');
  if (l === CAP_POSITION) return ms.cinit[i] + 1;
  return ms.src.substr(ms.cinit[i], l);
}

export function getCaptures(ms, s, e, wholeIfNone) {
  const n = ms.level === 0 && wholeIfNone ? 1 : ms.level;
  const out = new Array(n);
  for (let i = 0; i < n; i++) out[i] = getCapture(ms, i, s, e);
  return out;
}

// find/match core. Returns undefined when no match, else { s, e, caps }.
// init is a 0-based start offset already clamped to [0, len].
export function patternFind(src, pat, init, err, wantWhole) {
  const ms = new MatchState(src, pat, err);
  const anchor = pat.charCodeAt(0) === 94;
  const p0 = anchor ? 1 : 0;
  let s1 = init;
  do {
    ms.reset();
    const e = doMatch(ms, s1, p0);
    if (e !== -1) return { s: s1, e, caps: getCaptures(ms, s1, e, wantWhole) };
    s1++;
  } while (s1 <= src.length && !anchor);
  return undefined;
}
