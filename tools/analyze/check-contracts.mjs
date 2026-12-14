#!/usr/bin/env node
// tools/analyze/check-contracts.mjs — S2 (HEADLESS_FRAME §5): cross-references the string contracts of the
// Wagyu Empire codebase by walking ASTs from tools/luau-node/parser.mjs (no regex over source).
//
//   node tools/analyze/check-contracts.mjs [--root <dir>] [--json] [--only <contract[,contract]>] [--notes=false]
//                                          [--selftest] [paths...]          default paths: src tests
//
// Contracts (each has a supply side and a demand side):
//   commands  defined (commands / serverCommands of systems, GameService.registerCommand)  vs used (Net.command,
//             app.Net.command, game:cmd, sim:command, GameService.runServerCommand and thin wrappers)
//   events    emitted (ctx.emit, emit, GameService.notify)  vs consumed (onEvent handlers comparing the name,
//             Net.onEvent("X"), handler tables indexed by the name, event-keyed forwarding/toast tables)
//   mods      contributed (add(...) in contribute, config entries { key, kind = flat|pct|mult })  vs read (Mods.get)
//   stats     bumped (Stats.inc / Stats.max)  vs referenced (run = {}, life = {}, stats = {}, stat =, Stats.get)
//   unlocks   granted (Unlocks.grant, reward / effect `unlock = "x"`, grant tables)  vs checked (Unlocks.has,
//             requirement `unlocks = {...}`, `unlock` fields of client screens / buttons, *_FLAGS lists)
//   screens   present (modules directly under src/client/UI/Screens and their id)  vs opened (Screens.open /
//             toggle / isOpen / close / enqueue, hint.screen in config, OpenScreen fields)
//   config    aggregated (fields of Config/Config.luau)  vs used (ctx.config.X, app.Config.X, sim.config.X)
//   hints     set (SetAttribute("HintId"), HintId = fields, Hints.register, WorldHints.set, Kit.hint, synthesized
//             Hud.<id> / <id>.Close per screen)  vs referenced (hintId / world fields in config / tutorial, Hints.find,
//             hint fallback maps, end-to-end tests g:tap / g:click / g:findHint)
//   payloads  fields every emit site of an event sends  vs  payload.<f> read by subscribers (Net.onEvent("X", fn),
//             "if name == X then … payload.f" branches of sim / server onEvent handlers)   PAYLOAD-FIELD-UNSENT
//   cmdargs   args fields the client sends (Net.command("X", { … }))  vs  args.<f> read by the handler (system
//             commands / serverCommands, GameService.registerCommand; through same-file helpers)   CMDARG-UNREAD
//   catalog   entries of Config tables of records / texts  vs  literal-key lookups into them   CONFIG-KEY-MISSING
//
// Round D modelling (no name lists): event names compared with module constants or another module's export;
// Net.onEvent("*") as the all-events subscription, its string.sub(name, 1, k) prefix guard and a dispatcher called
// with the stripped name (HudData.globalLine(string.sub(name, 8)) -> "Global.<kind>"); server-to-client forwarding
// detected from the code (drainEvents -> appender -> queue field -> RemoteEvent:FireClient), forwarded events are
// listed once per forwarder instead of as EVENT-UNHANDLED; unlocks[<constant>] / stats[<key>] index reads and their
// helpers; screens opened by autoOpen; loops over constant tables bind their keys / values; specs asserting
// UnknownCommand are deliberate. Inventory notes (HINT-/STAT-UNREFERENCED) print once per file when >= 3.
//
// Keys built by concatenation / interpolation are prefix wildcards ("facility." .. id  ->  facility.*). Values that
// come from locals, module constants, other modules (string and instance requires), ctx.config.<X> and small local
// helper functions are resolved by a bounded abstract interpreter. Output: one line per finding
// "KIND confidence file:line message", grouped by contract, then "RESULT files=<n> problems=<n>".
// Only demand-side gaps (and both sides for mods) count as problems; the other side prints as "note".
// Exit code: 0 when problems = 0, 1 otherwise, 2 on usage error.

import { readFileSync, readdirSync, statSync, existsSync } from 'node:fs';
import { join, resolve, dirname, basename } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parse } from '../luau-node/parser.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));

// ------------------------------------------------------------------------------------------------ values
const U = Object.freeze({ k: 'unknown' });
const NIL = Object.freeze({ k: 'nil' });
const CFGROOT = Object.freeze({ k: 'cfgroot' });
const S = (v) => ({ k: 'str', v });
const P = (v) => (v === '' ? U : { k: 'prefix', v });
const B = (v) => ({ k: 'bool', v });
const N = (v) => ({ k: 'num', v });

class Tbl {
  constructor(file, line) { this.k = 'tbl'; this.fields = new Map(); this.arr = []; this.lines = new Map(); this.file = file; this.line = line; this.closed = false; }
  get(key) {
    if (typeof key === 'number') {
      if (Number.isInteger(key) && key >= 1 && key <= this.arr.length) return this.arr[key - 1];
      return this.fields.get(String(key));
    }
    return this.fields.get(key);
  }
  set(key, v, line) {
    if (typeof key === 'number' && Number.isInteger(key) && key >= 1 && key <= this.arr.length + 1) {
      if (key === this.arr.length + 1) this.arr.push(v); else this.arr[key - 1] = v;
      return;
    }
    const k = String(key);
    this.fields.set(k, v);
    if (line) this.lines.set(k, line);
  }
}

function vid(x) {
  switch (x.k) {
    case 'str': case 'prefix': case 'num': case 'bool': return x.k + ':' + x.v;
    case 'nil': return 'nil';
    case 'unknown': return 'U';
    case 'cfgroot': return 'C';
    default: return null;
  }
}
function union(list) {
  const out = []; const seen = new Set();
  for (const v of list) {
    for (const x of (v.k === 'union' ? v.vals : [v])) {
      const id = vid(x);
      if (id !== null) { if (seen.has(id)) continue; seen.add(id); } else if (out.includes(x)) continue;
      out.push(x);
    }
  }
  if (out.length === 0) return NIL;
  if (out.length === 1) return out[0];
  if (out.length > 48) return U;
  return { k: 'union', vals: out };
}
function members(v) { return v.k === 'union' ? v.vals : [v]; }
function truthy(v) {
  switch (v.k) {
    case 'nil': return false;
    case 'bool': return v.v;
    case 'unknown': return null;
    case 'union': { const t = v.vals.map(truthy); if (t.every((x) => x === true)) return true; if (t.every((x) => x === false)) return false; return null; }
    default: return true;
  }
}
function concat(l, r) {
  if (l.k === 'union' || r.k === 'union') {
    const out = [];
    for (const a of members(l)) for (const b of members(r)) out.push(concat(a, b));
    return union(out);
  }
  const ls = l.k === 'str' ? l.v : l.k === 'num' ? String(l.v) : null;
  const rs = r.k === 'str' ? r.v : r.k === 'num' ? String(r.v) : null;
  if (ls !== null && rs !== null) return S(ls + rs);
  if (ls !== null) return P(ls);
  if (l.k === 'prefix') return l;
  return U;
}
function strOf(v) { return v && v.k === 'str' ? v.v : null; }

// ------------------------------------------------------------------------------------------------ helpers
const EVENT_RE = /^[A-Z][A-Za-z0-9_]*\.[A-Z][A-Za-z0-9_]*$/;
const HINT_RE = /^[A-Z][A-Za-z0-9_]*\.[A-Za-z0-9_.]+$/;
const CONTRACTS = ['commands', 'events', 'mods', 'stats', 'unlocks', 'screens', 'config', 'hints', 'payloads', 'cmdargs', 'catalog'];
// field-level contracts (round D): matched by their own passes, not by key equality across two sides
//   payloads  event payload fields sent by every emit site  vs  fields a subscriber reads from the payload
//   cmdargs   argument fields the client sends to a command  vs  fields the command's handler reads from args
//   catalog   entries of config catalogs (tables of records / of texts)  vs  literal-key lookups into them
const CUSTOM = new Set(['payloads', 'cmdargs', 'catalog']);
const SIDE_NAMES = {
  commands: ['defined', 'used'], events: ['emitted', 'consumed'], mods: ['contributed', 'read'],
  stats: ['bumped', 'referenced'], unlocks: ['granted', 'checked'], screens: ['present', 'opened'],
  config: ['aggregated', 'used'], hints: ['set', 'referenced'],
  payloads: ['sent', 'read'], cmdargs: ['sent', 'read'], catalog: ['entries', 'looked up'],
};
// [kind, counts as problem?, message] for an unmatched item on each side
const GAP = {
  commands: { demand: ['COMMAND-UNDEFINED', true, 'is used but no system defines it'], supply: ['COMMAND-UNUSED', false, 'is defined but never used by client, server or tests'] },
  events: { demand: ['EVENT-UNEMITTED', true, 'is handled but nothing emits it'], supply: ['EVENT-UNHANDLED', false, 'is emitted but no handler (sim, server or client) subscribes to it and no forwarder carries it to the client'] },
  mods: { demand: ['MOD-UNCONTRIBUTED', true, 'is read with Mods.get but nothing contributes it'], supply: ['MOD-UNREAD', true, 'is contributed but never read with Mods.get (the bonus has no effect)'] },
  stats: { demand: ['STAT-UNBUMPED', true, 'is required / tracked but never bumped with Stats.inc / Stats.max'], supply: ['STAT-UNREFERENCED', false, 'is bumped but no requirement, quest, achievement, screen or service reads it'] },
  unlocks: { demand: ['UNLOCK-UNGRANTED', true, 'is checked but never granted'], supply: ['UNLOCK-UNCHECKED', false, 'is granted but never checked'] },
  screens: { demand: ['SCREEN-MISSING', true, 'is opened but no screen module has that id'], supply: ['SCREEN-UNREACHABLE', false, 'has order <= 0 (no HUD button) and is never opened'] },
  config: { demand: ['CONFIG-UNKNOWN', true, 'is read from the config aggregator but the aggregator has no such module'], supply: ['CONFIG-UNUSED', false, 'is aggregated but never read through ctx.config / app.Config / sim.config'] },
  hints: { demand: ['HINT-UNSET', true, 'is referenced but no element sets that HintId'], supply: ['HINT-UNREFERENCED', false, 'is set but no quest / tutorial references it'] },
};
const CONF_RANK = { high: 0, medium: 1, low: 2 };
// kernel modules that implement the contract APIs themselves (Unlocks.grant calls Unlocks.has(flag), …)
const KERNEL_FILES = new Set(['Mods', 'Stats', 'Unlocks', 'Requirements']);
const lower = (c) => (c === 'high' ? 'medium' : 'low');

function lastName(n) {
  if (!n) return null;
  if (n.type === 'Name') return n.name;
  if (n.type === 'Index' && n.key.type === 'String') return n.key.value;
  if (n.type === 'Paren' || n.type === 'TypeAssert') return lastName(n.expr);
  return null;
}
function strip(n) { while (n && (n.type === 'Paren' || n.type === 'TypeAssert')) n = n.expr; return n; }
function exprText(n, d = 0) {
  if (!n || d > 4) return '…';
  switch (n.type) {
    case 'Name': return n.name;
    case 'String': return JSON.stringify(n.value);
    case 'Number': return String(n.value);
    case 'Index': return n.key.type === 'String' && n.key.dot ? `${exprText(n.obj, d + 1)}.${n.key.value}` : `${exprText(n.obj, d + 1)}[${exprText(n.key, d + 1)}]`;
    case 'Call': return `${exprText(n.callee, d + 1)}(…)`;
    case 'MethodCall': return `${exprText(n.obj, d + 1)}:${n.method}(…)`;
    case 'Binary': return `${exprText(n.left, d + 1)} ${n.op} ${exprText(n.right, d + 1)}`;
    case 'Paren': case 'TypeAssert': return exprText(n.expr, d + 1);
    case 'InterpString': return '`' + n.parts.map((p) => (typeof p === 'string' ? p : '{' + exprText(p, d + 1) + '}')).join('') + '`';
    default: return '<' + n.type + '>';
  }
}
function lev(a, b) {
  if (Math.abs(a.length - b.length) > 4 || a.length > 80 || b.length > 80) return 99;
  const m = a.length, n = b.length; let prev = Array.from({ length: n + 1 }, (_, i) => i);
  for (let i = 1; i <= m; i++) {
    const cur = [i];
    for (let j = 1; j <= n; j++) cur[j] = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
    prev = cur;
  }
  return prev[n];
}
function calleeInfo(e) {
  if (e.type === 'MethodCall') return { fname: e.method, objName: lastName(e.obj), method: true, bare: false, args: e.args };
  const c = strip(e.callee);
  if (c.type === 'Name') return { fname: c.name, objName: null, method: false, bare: true, args: e.args };
  if (c.type === 'Index' && c.key.type === 'String') return { fname: c.key.value, objName: lastName(c.obj), method: false, bare: false, args: e.args };
  return null;
}
// Built-in sink rules (syntactic). Returns [{contract, side, arg, weak?}]
function builtinSinks(ci) {
  const { fname, objName, method, args } = ci;
  const out = [];
  const add = (contract, side, arg, extra) => { if (arg < args.length) out.push({ contract, side, arg, ...extra }); };
  if (fname === 'command' && !method && objName === 'Net') add('commands', 'demand', 0);
  else if (fname === 'command' && method) add('commands', 'demand', args.length >= 2 ? 1 : 0);
  else if (fname === 'cmd' && method) add('commands', 'demand', 0);
  else if (fname === 'runServerCommand') add('commands', 'demand', 1);
  else if (fname === 'registerCommand') add('commands', 'supply', 0);
  else if (fname === 'emit' && !method) add('events', 'supply', 0);
  else if (fname === 'notify' && objName === 'GameService') add('events', 'supply', 1);
  // verifier: GameService.broadcast(kind) fires the Global remote; the client dispatches it as "Global." .. kind
  else if (fname === 'broadcast' && objName === 'GameService') add('events', 'supply', 0, { keyPrefix: 'Global.' });
  else if (fname === 'onEvent' && !method && args.length === 2 && args[0].type !== 'Function') add('events', 'demand', 0);
  else if (objName === 'Mods' && fname === 'get') add('mods', 'demand', 1);
  else if (objName === 'Stats' && (fname === 'inc' || fname === 'max')) add('stats', 'supply', 1);
  else if (objName === 'Stats' && (fname === 'get' || fname === 'getRun')) add('stats', 'demand', 1);
  else if (objName === 'Unlocks' && fname === 'grant') add('unlocks', 'supply', 1);
  else if (objName === 'Unlocks' && fname === 'has') add('unlocks', 'demand', 1);
  else if (objName === 'Screens' && ['open', 'toggle', 'isOpen', 'close', 'enqueue'].includes(fname)) add('screens', 'demand', 0);
  else if (method && fname === 'SetAttribute' && args.length >= 2 && strip(args[0]).type === 'String' && strip(args[0]).value === 'HintId') add('hints', 'supply', 1);
  else if ((objName === 'Hints' || objName === 'WorldHints') && (fname === 'register' || fname === 'set')) add('hints', 'supply', 0);
  else if (objName === 'Kit' && (fname === 'hint' || fname === 'setHint')) add('hints', 'supply', args.length >= 2 ? 1 : 0);
  else if ((objName === 'Hints' || objName === 'WorldHints') && ['find', 'rect', 'get', 'beacon'].includes(fname)) add('hints', 'demand', 0);
  else if (['focusHint', 'getHintTarget', 'showBeacon', 'pointAt'].includes(fname)) add('hints', 'demand', 0);
  return out;
}

// ------------------------------------------------------------------------------------------------ scope
class Scope {
  constructor(parent) { this.parent = parent; this.vars = new Map(); this.info = null; }
  lookup(n) { for (let s = this; s; s = s.parent) if (s.vars.has(n)) return s.vars.get(n); return undefined; }
  declare(n, v) { this.vars.set(n, v); }
  assign(n, v) { let s = this; for (; s; s = s.parent) if (s.vars.has(n)) { s.vars.set(n, v); return; } let r = this; while (r.parent) r = r.parent; r.vars.set(n, v); }
  findInfo() { for (let s = this; s; s = s.parent) if (s.info) return s.info; return null; }
}
class ReturnSig { constructor() { } }
const RET = new ReturnSig();
const BRK = { sig: 'break' };
const CNT = { sig: 'continue' };

// ------------------------------------------------------------------------------------------------ analyzer
class Analyzer {
  constructor(root, rels) {
    this.root = root;
    this.files = new Map();
    this.parseErrors = [];
    for (const rel of rels) {
      const abs = join(root, rel);
      const src = readFileSync(abs, 'latin1');
      const f = { rel, abs, src, ast: null, dir: dirname(rel).replace(/\\/g, '/'), isTest: /^tests\//.test(rel), isClient: /(^|\/)client\//.test(rel), base: basename(rel).replace(/\.(server|client)?\.?luau?$/, '').replace(/\.luau?$/, '') };
      f.base = basename(rel).replace(/\.luau$|\.lua$/, '').replace(/\.(server|client)$/, '');
      try { f.ast = parse(src, rel); } catch (e) { this.parseErrors.push({ file: rel, line: e.line || 0, col: e.col || 0, message: e.message || String(e) }); }
      this.files.set(rel, f);
    }
    this.byBase = new Map();
    for (const f of this.files.values()) { if (!this.byBase.has(f.base)) this.byBase.set(f.base, []); this.byBase.get(f.base).push(f); }
    this.exports = new Map();
    this.steps = 0; this.limit = 400000;
    this.items = [];
    this.wrappers = new Map(); // fname -> [{file, paramIdx, contract, side, fn}]
    this.wrapperFns = new Map(); // fn node -> Set("contract:side:paramIdx")
    this.roleOf = new Map();
    this.inlineStack = [];
    this.mode = 'A';
    this.truncated = new Set();
    this.payloadSites = new Map(); this.payloadPrefixes = []; this.payloadReads = [];
    this.cmdHandlers = new Map(); this.cmdSends = []; this.fileFnCache = new Map();
    this.aggregatorRel = [...this.files.keys()].find((r) => /(^|\/)Config\/Config\.luau$/.test(r)) || null;
    this.configFiles = [...this.files.values()].filter((f) => /(^|\/)shared\/Config\/[^/]+\.luau$/.test(f.rel) && f.rel !== this.aggregatorRel);
    this.screenFiles = [...this.files.values()].filter((f) => /(^|\/)client\/UI\/Screens\/[^/]+\.luau$/.test(f.rel));
    this.systemFiles = [...this.files.values()].filter((f) => /(^|\/)Systems\/[^/]+\.luau$/.test(f.rel) && !f.isTest);
  }

  // ---------------------------------------------------------------- module resolution
  fileAt(pathNoExt) {
    for (const c of [pathNoExt + '.luau', pathNoExt + '.lua', pathNoExt + '/init.luau']) if (this.files.has(c)) return this.files.get(c);
    const abs = join(this.root, pathNoExt);
    for (const c of ['.luau', '.lua']) if (existsSync(abs + c)) return this.loadExtra(pathNoExt + c);
    return null;
  }
  loadExtra(rel) {
    if (this.files.has(rel)) return this.files.get(rel);
    const abs = join(this.root, rel);
    const f = { rel, abs, src: readFileSync(abs, 'latin1'), ast: null, dir: dirname(rel), isTest: /^tests\//.test(rel), isClient: /(^|\/)client\//.test(rel), base: basename(rel).replace(/\.luau$|\.lua$/, ''), extra: true };
    try { f.ast = parse(f.src, rel); } catch { /* reported only for scanned files */ }
    this.files.set(rel, f);
    return f;
  }
  normPath(p) {
    const out = [];
    for (const seg of p.split('/')) { if (seg === '' || seg === '.') continue; if (seg === '..') out.pop(); else out.push(seg); }
    return out.join('/');
  }
  resolveRequire(v, fc) {
    if (v.k === 'str') {
      const s = v.v;
      if (!s.startsWith('.')) return null;
      return this.fileAt(this.normPath(fc.dir + '/' + s));
    }
    if (v.k === 'ipath') {
      if (v.base === 'script') return this.fileAt(v.at);
      const names = v.names;
      if (!names.length) return null;
      const cands = this.byBase.get(names[names.length - 1]) || [];
      if (cands.length <= 1) return cands[0] || null;
      let best = null, bestScore = -1;
      for (const c of cands) {
        const segs = c.rel.toLowerCase().split('/');
        let score = 0;
        for (const n of names.slice(0, -1)) if (segs.includes(n.toLowerCase())) score++;
        if (score > bestScore) { best = c; bestScore = score; }
      }
      return best;
    }
    return null;
  }
  exportOf(f) {
    if (!f || !f.ast) return U;
    if (this.exports.has(f.rel)) return this.exports.get(f.rel);
    this.exports.set(f.rel, U);
    const saved = [this.steps, this.mode, this.inlineStack];
    this.steps = 0; this.mode = 'A'; this.inlineStack = [];
    const sc = new Scope(null);
    const rc = { vals: [], uncertain: 0, loopBase: -1 };
    try { this.execBlock(f.ast.body, sc, f, rc, 0); } catch (e) { if (e !== RET && e !== BRK && e !== CNT) throw e; }
    if (this.steps > this.limit) this.truncated.add(f.rel); // partially evaluated: its tables may lack entries
    [this.steps, this.mode, this.inlineStack] = saved;
    let v = rc.vals.length ? rc.vals[0] : U;
    if (v.k === 'tbl') v.closed = true;
    this.exports.set(f.rel, v);
    return v;
  }
  configExport(name) {
    const agg = this.aggregatorRel ? this.exportOf(this.files.get(this.aggregatorRel)) : null;
    if (agg && agg.k === 'tbl') { const v = agg.get(name); if (v) return v; }
    const f = this.configFiles.find((c) => c.base === name);
    return f ? this.exportOf(f) : U;
  }

  // ---------------------------------------------------------------- expression evaluation
  ev(n, sc, fc, depth = 0) {
    if (!n) return NIL;
    if (++this.steps > this.limit) return U;
    switch (n.type) {
      case 'Nil': return NIL;
      case 'True': return B(true);
      case 'False': return B(false);
      case 'Number': return N(n.value);
      case 'String': return S(n.value);
      case 'Vararg': return U;
      case 'InterpString': {
        let acc = '';
        for (const p of n.parts) {
          if (typeof p === 'string') { acc += p; continue; }
          const v = this.ev(p, sc, fc, depth);
          if (v.k === 'str') acc += v.v; else if (v.k === 'num') acc += String(v.v); else return P(acc);
        }
        return S(acc);
      }
      case 'Function': return { k: 'fn', node: n, sc, fc };
      case 'Name': {
        const v = sc.lookup(n.name);
        if (v !== undefined) return (v === U && n.name === 'config') ? CFGROOT : v;
        if (n.name === 'script') return { k: 'ipath', base: 'script', at: fc.rel.replace(/\.luau$|\.lua$/, '').replace(/\.(server|client)$/, '') };
        if (n.name === 'game') return { k: 'ipath', base: 'game', names: [] };
        if (n.name === 'config') return CFGROOT;
        return U;
      }
      case 'Index': {
        const o = this.ev(n.obj, sc, fc, depth);
        const key = n.key.type === 'String' ? S(n.key.value) : this.ev(n.key, sc, fc, depth);
        return this.index(o, key);
      }
      case 'Call': return this.call(n, sc, fc, depth);
      case 'MethodCall': return this.methodCall(n, sc, fc, depth);
      case 'Binary': {
        if (n.op === 'and' || n.op === 'or') {
          const l = this.ev(n.left, sc, fc, depth);
          const t = truthy(l);
          if (n.op === 'and') { if (t === false) return l; const r = this.ev(n.right, sc, fc, depth); return t === true ? r : union([r, NIL]); }
          if (t === true) return l;
          const r = this.ev(n.right, sc, fc, depth);
          if (t === false) return r;
          return union([...members(l).filter((x) => truthy(x) !== false), r]);
        }
        const l = this.ev(n.left, sc, fc, depth), r = this.ev(n.right, sc, fc, depth);
        if (n.op === '..') return concat(l, r);
        if (n.op === '==' || n.op === '~=') {
          const a = vid(l), b = vid(r);
          if (a && b && a !== 'U' && b !== 'U' && a !== 'C' && b !== 'C' && l.k !== 'prefix' && r.k !== 'prefix') return B((a === b) === (n.op === '=='));
          return U;
        }
        if (l.k === 'num' && r.k === 'num') {
          switch (n.op) {
            case '+': return N(l.v + r.v); case '-': return N(l.v - r.v); case '*': return N(l.v * r.v);
            case '/': return N(l.v / r.v); case '//': return N(Math.floor(l.v / r.v)); case '%': return N(l.v - Math.floor(l.v / r.v) * r.v);
            case '^': return N(l.v ** r.v); case '<': return B(l.v < r.v); case '<=': return B(l.v <= r.v); case '>': return B(l.v > r.v); case '>=': return B(l.v >= r.v);
          }
        }
        return U;
      }
      case 'Unary': {
        const v = this.ev(n.operand, sc, fc, depth);
        if (n.op === 'not') { const t = truthy(v); return t === null ? U : B(!t); }
        if (n.op === '-' && v.k === 'num') return N(-v.v);
        if (n.op === '#' && v.k === 'tbl') return N(v.arr.length);
        if (n.op === '#' && v.k === 'str') return N(v.v.length);
        return U;
      }
      case 'Table': {
        const t = new Tbl(fc.rel, n.line);
        if (this.tableLog && this.mode === 'B') this.tableLog.push(t);
        for (const it of n.items) {
          if (it.kind === 'pos') t.arr.push(this.ev(it.value, sc, fc, depth));
          else if (it.kind === 'named') t.set(it.key, this.ev(it.value, sc, fc, depth), it.value.line);
          else {
            const k = this.ev(it.key, sc, fc, depth);
            if (k.k === 'str' || k.k === 'num') t.set(k.v, this.ev(it.value, sc, fc, depth), it.key.line);
            else t.open = true; // an entry under a key we cannot name
          }
        }
        return t;
      }
      case 'IfExpr': {
        const acc = [];
        for (const c of n.clauses) {
          const t = truthy(this.ev(c.cond, sc, fc, depth));
          if (t === true) { acc.push(this.ev(c.value, sc, fc, depth)); return union(acc); }
          if (t === null) acc.push(this.ev(c.value, sc, fc, depth));
        }
        acc.push(this.ev(n.orelse, sc, fc, depth));
        return union(acc);
      }
      case 'Paren': case 'TypeAssert': return this.ev(n.expr, sc, fc, depth);
      default: return U;
    }
  }
  index(o, key) {
    if (o.k === 'ipath') {
      if (key.k !== 'str') return U;
      if (o.base === 'script') return { k: 'ipath', base: 'script', at: key.v === 'Parent' ? dirname(o.at).replace(/\\/g, '/') : o.at + '/' + key.v };
      return { k: 'ipath', base: 'game', names: [...o.names, key.v] };
    }
    if (o.k === 'tbl') {
      if (key.k === 'str' || key.k === 'num') {
        const v = o.get(key.v);
        if (v !== undefined) return v;
        if (key.k === 'str' && (key.v === 'config' || key.v === 'Config')) return CFGROOT;
        return o.closed ? NIL : U;
      }
      return U;
    }
    if (o.k === 'cfgroot') return key.k === 'str' ? this.configExport(key.v) : U;
    if (o.k === 'union') return union(o.vals.map((x) => this.index(x, key)));
    if (o.k === 'unknown' && key.k === 'str' && (key.v === 'config' || key.v === 'Config')) return CFGROOT;
    return U;
  }
  builtinName(callee, sc) {
    callee = strip(callee);
    if (callee.type === 'Name' && sc.lookup(callee.name) === undefined) return callee.name;
    if (callee.type === 'Index' && callee.key.type === 'String' && strip(callee.obj).type === 'Name' && sc.lookup(strip(callee.obj).name) === undefined) return strip(callee.obj).name + '.' + callee.key.value;
    return null;
  }
  call(n, sc, fc, depth) {
    const bn = this.builtinName(n.callee, sc);
    const args = n.args;
    if (bn) {
      switch (bn) {
        case 'require': { if (!args.length) return U; const tf = this.resolveRequire(this.ev(args[0], sc, fc, depth), fc); return tf ? this.exportOf(tf) : U; }
        case 'table.insert': {
          if (args.length < 2) return NIL;
          const t = this.ev(args[0], sc, fc, depth);
          const v = this.ev(args[args.length - 1], sc, fc, depth);
          if (t.k === 'tbl') { if (args.length >= 3) t.arr.push(v); else t.arr.push(v); }
          return NIL;
        }
        case 'table.clone': { const t = this.ev(args[0], sc, fc, depth); if (t.k !== 'tbl') return t; const c = new Tbl(t.file, t.line); c.arr = [...t.arr]; c.fields = new Map(t.fields); c.lines = new Map(t.lines); return c; }
        case 'table.freeze': case 'setmetatable': return args.length ? this.ev(args[0], sc, fc, depth) : U;
        case 'tostring': { const v = this.ev(args[0], sc, fc, depth); return v.k === 'str' ? v : v.k === 'num' ? S(String(v.v)) : U; }
        case 'string.lower': case 'string.upper': { const v = this.ev(args[0], sc, fc, depth); return v.k === 'str' ? S(bn === 'string.lower' ? v.v.toLowerCase() : v.v.toUpperCase()) : U; }
        case 'ipairs': case 'pairs': return { k: 'iter', t: args.length ? this.ev(args[0], sc, fc, depth) : U, arrOnly: bn === 'ipairs' };
        case 'typeof': case 'type': return U;
      }
    }
    const f = this.ev(n.callee, sc, fc, depth);
    if (f.k === 'fn') return this.inline(f, args.map((a) => this.ev(a, sc, fc, depth + 1)), fc, depth);
    return U;
  }
  methodCall(n, sc, fc, depth) {
    const o = this.ev(n.obj, sc, fc, depth);
    if (o.k === 'ipath') {
      if (['GetService', 'WaitForChild', 'FindFirstChild', 'FindService'].includes(n.method) && n.args.length) {
        const k = this.ev(n.args[0], sc, fc, depth);
        if (k.k !== 'str') return U;
        if (n.method === 'GetService' || n.method === 'FindService') return { k: 'ipath', base: 'game', names: [k.v] };
        return this.index(o, k);
      }
      return U;
    }
    if (o.k === 'tbl') {
      const f = o.get(n.method);
      if (f && f.k === 'fn') return this.inline(f, [o, ...n.args.map((a) => this.ev(a, sc, fc, depth + 1))], fc, depth);
    }
    if (o.k === 'str' && (n.method === 'lower' || n.method === 'upper')) return S(n.method === 'lower' ? o.v.toLowerCase() : o.v.toUpperCase());
    return U;
  }
  inline(f, argVals, fc, depth) {
    if (depth >= 6 || this.inlineStack.includes(f.node) || this.steps > this.limit) return U;
    if (this.mode === 'B') {
      if (f.fc.rel !== fc.rel || depth >= 3 || countStmts(f.node.body) > 40) return U;
    }
    const sc = new Scope(f.sc);
    f.node.params.forEach((p, i) => sc.declare(p, i < argVals.length ? argVals[i] : NIL));
    const rc = { vals: [], uncertain: 0, loopBase: -1 };
    this.inlineStack.push(f.node);
    try { this.execBlock(f.node.body, sc, f.fc, rc, depth + 1); } catch (e) { if (e !== RET && e !== BRK && e !== CNT) { this.inlineStack.pop(); throw e; } }
    this.inlineStack.pop();
    return rc.vals.length ? union(rc.vals) : NIL;
  }

  // ---------------------------------------------------------------- statement execution (abstract)
  bindTarget(t, v, sc, fc, depth) {
    t = strip(t);
    if (t.type === 'Name') { sc.assign(t.name, v); return; }
    if (t.type === 'Index') {
      const o = this.ev(t.obj, sc, fc, depth);
      const k = t.key.type === 'String' ? S(t.key.value) : this.ev(t.key, sc, fc, depth);
      if (o.k === 'tbl' && (k.k === 'str' || k.k === 'num')) o.set(k.v, v, t.line);
      else if (o.k === 'tbl') o.open = true;
    }
  }
  evList(values, count, sc, fc, depth) {
    const out = values.map((x) => this.ev(x, sc, fc, depth));
    while (out.length < count) out.push(values.length && /Call/.test(values[values.length - 1].type) ? U : NIL);
    return out;
  }
  execBlock(body, sc, fc, rc, depth) {
    for (const s of body) {
      if (this.steps > this.limit) return;
      this.execStmt(s, sc, fc, rc, depth);
    }
  }
  execStmt(s, sc, fc, rc, depth) {
    this.steps++;
    switch (s.type) {
      case 'Local': { const vals = this.evList(s.values, s.names.length, sc, fc, depth); s.names.forEach((nm, i) => sc.declare(nm, vals[i])); return; }
      case 'LocalFunction': sc.declare(s.name, { k: 'fn', node: s.func, sc, fc }); return;
      case 'FunctionStmt': this.bindTarget(s.target, { k: 'fn', node: s.func, sc, fc }, sc, fc, depth); return;
      case 'Assign': { const vals = this.evList(s.values, s.targets.length, sc, fc, depth); s.targets.forEach((t, i) => this.bindTarget(t, vals[i], sc, fc, depth)); return; }
      case 'CompoundAssign': {
        const cur = this.ev(s.target, sc, fc, depth);
        const v = s.op === '..' ? concat(cur, this.ev(s.value, sc, fc, depth)) : this.ev({ type: 'Binary', op: s.op, left: s.target, right: s.value }, sc, fc, depth);
        this.bindTarget(s.target, v, sc, fc, depth); return;
      }
      case 'CallStmt': this.ev(s.call, sc, fc, depth); return;
      case 'Do': this.execBlock(s.body, new Scope(sc), fc, rc, depth); return;
      case 'If': {
        let uncertain = false;
        for (const c of s.clauses) {
          const t = truthy(this.ev(c.cond, sc, fc, depth));
          if (t === false) continue;
          if (t === true && !uncertain) { this.execBlock(c.body, new Scope(sc), fc, rc, depth); return; }
          uncertain = true;
          rc.uncertain++; try { this.execBlock(c.body, new Scope(sc), fc, rc, depth); } finally { rc.uncertain--; }
          if (t === true) return;
        }
        if (s.orelse) {
          if (!uncertain) this.execBlock(s.orelse, new Scope(sc), fc, rc, depth);
          else { rc.uncertain++; try { this.execBlock(s.orelse, new Scope(sc), fc, rc, depth); } finally { rc.uncertain--; } }
        }
        return;
      }
      case 'While': case 'Repeat': {
        if (s.type === 'While' && truthy(this.ev(s.cond, sc, fc, depth)) === false) return;
        rc.uncertain++; try { this.execBlock(s.body, new Scope(sc), fc, rc, depth); } finally { rc.uncertain--; }
        return;
      }
      case 'NumericFor': {
        const a = this.ev(s.start, sc, fc, depth), b = this.ev(s.limit, sc, fc, depth), st = s.step ? this.ev(s.step, sc, fc, depth) : N(1);
        if (a.k === 'num' && b.k === 'num' && st.k === 'num' && st.v !== 0 && Math.abs((b.v - a.v) / st.v) <= 256) {
          const vals = [];
          for (let i = a.v; st.v > 0 ? i <= b.v : i >= b.v; i += st.v) vals.push([N(i)]);
          this.iterate(vals, [s.name], s.body, sc, fc, rc, depth);
        } else {
          const inner = new Scope(sc); inner.declare(s.name, U);
          rc.uncertain++; try { this.execBlock(s.body, inner, fc, rc, depth); } finally { rc.uncertain--; }
        }
        return;
      }
      case 'GenericFor': {
        const e0 = s.exprs.length ? this.ev(s.exprs[0], sc, fc, depth) : U;
        const it = e0.k === 'iter' ? e0 : { t: e0, arrOnly: false };
        if (it.t.k === 'tbl') {
          const vals = it.t.arr.map((v, i) => [N(i + 1), v]);
          if (!it.arrOnly) for (const [k, v] of it.t.fields) vals.push([S(k), v]);
          if (vals.length <= 1024) { this.iterate(vals, s.names, s.body, sc, fc, rc, depth); return; }
        }
        const inner = new Scope(sc); for (const nm of s.names) inner.declare(nm, U);
        rc.uncertain++; try { this.execBlock(s.body, inner, fc, rc, depth); } finally { rc.uncertain--; }
        return;
      }
      case 'Return': {
        rc.vals.push(s.values.length ? this.ev(s.values[0], sc, fc, depth) : NIL);
        if (rc.uncertain === 0) throw RET;
        return;
      }
      case 'Break': if (rc.uncertain === rc.loopBase) throw BRK; return;
      case 'Continue': if (rc.uncertain === rc.loopBase) throw CNT; return;
      default: return;
    }
  }
  iterate(vals, names, body, sc, fc, rc, depth) {
    const savedBase = rc.loopBase; rc.loopBase = rc.uncertain;
    try {
      for (const row of vals) {
        if (this.steps > this.limit) break;
        const inner = new Scope(sc);
        names.forEach((nm, i) => inner.declare(nm, i < row.length ? row[i] : NIL));
        try { this.execBlock(body, inner, fc, rc, depth); } catch (e) { if (e === BRK) break; if (e === CNT) continue; throw e; }
      }
    } finally { rc.loopBase = savedBase; }
  }

  // ---------------------------------------------------------------- recording
  record(contract, side, v, fc, line, via, opts = {}) {
    if (fc.isTest && contract !== 'commands' && !opts.allowTest) return;
    if (!this.seenItems) this.seenItems = new Set();
    const sig = `${contract}|${side}|${fc.rel}|${line}|${vid(v) || members(v).map((m) => vid(m) || m.k).join(',')}`;
    if (this.seenItems.has(sig)) return;
    this.seenItems.add(sig);
    // verifier: onEvent("*", fn) is a catch-all subscription, not a demand for an event called "*"
    if (contract === 'events' && side === 'demand') v = union(members(v).filter((x) => !(x.k === 'str' && x.v === '*')));
    const ms = members(v);
    const hasUnknown = ms.some((x) => !['str', 'prefix', 'nil', 'num', 'bool'].includes(x.k));
    for (const x of ms) {
      if (x.k === 'str') this.items.push({ contract, side, key: x.v, mode: 'exact', guess: hasUnknown || !!opts.guess, weak: !!opts.weak, file: fc.rel, line, via, server: !!opts.server, client: fc.isClient, test: fc.isTest, forwardEntry: opts.forwardEntry || null, negativeTest: !!opts.negativeTest });
      else if (x.k === 'prefix') this.items.push({ contract, side, key: x.v, mode: 'prefix', guess: hasUnknown || !!opts.guess, weak: !!opts.weak, file: fc.rel, line, via, client: fc.isClient, test: fc.isTest, forwardEntry: opts.forwardEntry || null });
    }
    if (hasUnknown && !opts.noDynamic) this.items.push({ contract, side, key: via || '?', mode: 'dynamic', file: fc.rel, line, via, client: fc.isClient, test: fc.isTest });
  }
  // config-style table scanning (fields with contract meaning)
  scanTbl(t, fc, line, deep, visited) {
    if (!t || t.k !== 'tbl' || visited.has(t)) return;
    visited.add(t);
    const L = (k) => t.lines.get(k) || line || t.line;
    const strs = (v) => { const out = []; if (!v) return out; for (const m of members(v)) { if (m.k === 'str' || m.k === 'prefix') out.push(m); else if (m.k === 'tbl') for (const a of m.arr) for (const x of members(a)) if (x.k === 'str' || x.k === 'prefix') out.push(x); } return out; };
    const f = t.fields;
    for (const key of ['run', 'life']) {
      const r = f.get(key);
      if (r && r.k === 'tbl' && r.fields.size && [...r.fields.values()].every((x) => x.k === 'num' || x.k === 'unknown')) for (const k of r.fields.keys()) this.record('stats', 'demand', S(k), fc, r.lines.get(k) || L(key), `${key} = {…}`, { noDynamic: true });
    }
    const unl = f.get('unlocks');
    if (unl && unl.k === 'tbl') {
      for (const a of unl.arr) {
        for (const m of members(a)) {
          if (m.k === 'str' || m.k === 'prefix') this.record('unlocks', 'demand', m, fc, L('unlocks'), 'unlocks = {…}', { noDynamic: true });
          else if (m.k === 'tbl') for (const s of strs(m)) this.record('unlocks', 'supply', s, fc, L('unlocks'), 'unlocks[level] = {…}', { noDynamic: true });
        }
      }
      for (const [, m] of unl.fields) if (m.k === 'tbl') for (const s of strs(m)) this.record('unlocks', 'supply', s, fc, L('unlocks'), 'unlocks[level] = {…}', { noDynamic: true });
    }
    const one = f.get('unlock');
    if (one) for (const m of members(one)) if (m.k === 'str' || m.k === 'prefix') this.record('unlocks', fc.isClient ? 'demand' : 'supply', m, fc, L('unlock'), 'unlock =', { noDynamic: true });
    for (const key of ['grant', 'grants', 'grantFlags']) for (const s of strs(f.get(key))) this.record('unlocks', 'supply', s, fc, L(key), key + ' =', { noDynamic: true });
    // verifier: perk / product defs grant their flags = { ... } when bought (PrestigePerks: flags = { "perm.start.butchery" })
    if (f.get('mods') || f.get('cost') || f.get('price')) for (const s of strs(f.get('flags'))) this.record('unlocks', 'supply', s, fc, L('flags'), 'flags =', { noDynamic: true });
    for (const s of strs(f.get('stats'))) this.record('stats', 'demand', s, fc, L('stats'), 'stats = {…}', { noDynamic: true });
    const st = f.get('stat'); if (st) for (const m of members(st)) if (m.k === 'str' || m.k === 'prefix') this.record('stats', 'demand', m, fc, L('stat'), 'stat =', { noDynamic: true });
    const kind = strOf(f.get('kind'));
    if (kind && ['flat', 'pct', 'mult'].includes(kind) && f.get('key')) this.record('mods', 'supply', f.get('key'), fc, L('key'), '{ key, kind }', { noDynamic: true });
    if (f.get('hintId')) this.record('hints', 'demand', f.get('hintId'), fc, L('hintId'), 'hintId =', { noDynamic: true });
    // a quest / tutorial hint { screen, hintId, world = "World.Cow" } also points at a 3-D anchor
    if (f.get('hintId') && f.get('world')) for (const m of members(f.get('world'))) if (m.k === 'str' && /^World\./.test(m.v)) this.record('hints', 'demand', m, fc, L('world'), 'hint.world =', { noDynamic: true });
    // a fallback map in a module that looks hints up ({ ["Processing.Sell"] = { "Processing.TabStorage" } }): every id
    // in it is a lookup target
    if (fc.isClient && f.size >= 1 && this.looksUpHints(fc) && [...f].every(([k, v]) => HINT_RE.test(k) && v.k === 'tbl' && v.fields.size === 0 && v.arr.length > 0 && v.arr.every((x) => x.k === 'str' && HINT_RE.test(x.v)))) {
      for (const [k, v] of f) for (const x of v.arr) this.record('hints', 'demand', x, fc, L(k), 'hint fallback map', { noDynamic: true });
    }
    if (f.get('HintId')) this.record('hints', 'supply', f.get('HintId'), fc, L('HintId'), 'HintId =', { noDynamic: true });
    if (fc.isClient) {
      // Kit component props: { hint = "Herd.BuyButton" } and { hintPrefix = "CowDetail.Trait" } (-> "CowDetail.Trait.*")
      for (const m of members(f.get('hint') || NIL)) if ((m.k === 'str' && /^[A-Za-z]\w*\.[\w.]+$/.test(m.v)) || (m.k === 'prefix' && /^[A-Za-z]\w*\./.test(m.v))) this.record('hints', 'supply', m, fc, L('hint'), 'hint =', { noDynamic: true }); // verifier: "Facilities." .. f.id is a prefix set
      for (const m of members(f.get('hintPrefix') || NIL)) if (m.k === 'str') this.record('hints', 'supply', P(m.v + '.'), fc, L('hintPrefix'), 'hintPrefix =', { noDynamic: true });
    }
    const scr = f.get('screen');
    if (scr && f.get('hintId')) for (const m of members(scr)) if (m.k === 'str' && m.v !== 'Hud' && m.v !== 'World') this.record('screens', 'demand', m, fc, L('screen'), 'hint.screen', { noDynamic: true });
    for (const key of ['OpenScreen', 'openScreen', 'screenId']) { const v = f.get(key); if (v) for (const m of members(v)) if (m.k === 'str') this.record('screens', 'demand', m, fc, L(key), key + ' =', { noDynamic: true }); }
    for (const [k, v] of f) if (/FLAGS$/.test(k) && v.k === 'tbl') for (const s of strs(v)) this.record('unlocks', 'demand', s, fc, L(k), k, { noDynamic: true, weak: true });
    if (!/(^|\/)shared\//.test(fc.rel) && f.size >= 2 && [...f.keys()].every((k) => EVENT_RE.test(k)) && ![...f.values()].every((v) => v.k === 'tbl' && v.fields.size === 0 && v.arr.length > 0)) for (const k of f.keys()) this.record('events', 'demand', S(k), fc, L(k), 'event-keyed table', { noDynamic: true, weak: true });
    if (deep) {
      for (const v of f.values()) for (const m of members(v)) if (m.k === 'tbl') this.scanTbl(m, fc, line, true, visited);
      for (const v of t.arr) for (const m of members(v)) if (m.k === 'tbl') this.scanTbl(m, fc, line, true, visited);
    }
  }

  // ---------------------------------------------------------------- wrapper discovery (syntactic)
  discoverWrappers() {
    // owner table of each function defined as `function M.f()` / `M.f = function` (for same-file M.f(...) calls)
    this.ownerOf = new Map();
    for (const f of this.files.values()) {
      if (!f.ast) continue;
      const go = (n) => {
        if (n.type === 'FunctionStmt' && strip(n.target).type === 'Index') this.ownerOf.set(n.func, lastName(strip(n.target).obj));
        if (n.type === 'Assign') n.targets.forEach((t, i) => { const v = n.values[i]; if (v && v.type === 'Function' && strip(t).type === 'Index') this.ownerOf.set(v, lastName(strip(t).obj)); });
        forEachChild(n, go);
      };
      go(f.ast);
    }
    for (let round = 0; round < 2; round++) {
      for (const f of this.files.values()) {
        if (!f.ast || f.extra || KERNEL_FILES.has(f.base)) continue;
        visitFunctions(f.ast, (fn) => {
          const params = fn.params;
          if (!params.length || !fn.name) return;
          visitCalls(fn.body, (call) => {
            const ci = calleeInfo(call);
            if (!ci) return;
            for (const sk of this.sinksFor(ci, f)) {
              if (sk.template) continue;
              const a = strip(ci.args[sk.arg]);
              if (!a) continue;
              if (a.type !== 'Name') {
                // template wrapper: the key is computed only from parameters (screenId .. "." .. element)
                const names = namesIn(a);
                if (!names.length || !names.every((nm) => params.includes(nm))) continue;
                const tag = `${sk.contract}:${sk.side}:T`;
                if (!this.wrapperFns.has(fn)) this.wrapperFns.set(fn, new Set());
                if (this.wrapperFns.get(fn).has(tag)) continue;
                this.wrapperFns.get(fn).add(tag);
                if (!this.wrappers.has(fn.name)) this.wrappers.set(fn.name, []);
                this.wrappers.get(fn.name).push({ file: f.rel, paramIdx: -1, template: a, contract: sk.contract, side: sk.side, fn });
                continue;
              }
              const pi = params.indexOf(a.name);
              if (pi < 0) continue;
              const tag = `${sk.contract}:${sk.side}:${pi}`;
              if (!this.wrapperFns.has(fn)) this.wrapperFns.set(fn, new Set());
              if (this.wrapperFns.get(fn).has(tag)) continue;
              this.wrapperFns.get(fn).add(tag);
              if (!this.wrappers.has(fn.name)) this.wrappers.set(fn.name, []);
              this.wrappers.get(fn.name).push({ file: f.rel, paramIdx: pi, contract: sk.contract, side: sk.side, fn, keyPrefix: sk.keyPrefix });
            }
          });
          // verifier: a client helper that puts a parameter into a Kit prop table ({ hint = hint }) forwards a HintId
          if (f.isClient) {
            const visitTables = (n) => {
              if (!n || n.type === 'Function') return;
              if (n.type === 'Table') {
                for (const it of n.items) {
                  if (it.kind !== 'named' || (it.key !== 'hint' && it.key !== 'HintId')) continue;
                  const v = strip(it.value);
                  const pi = v && v.type === 'Name' ? params.indexOf(v.name) : -1;
                  if (pi < 0) continue;
                  const tag = `hints:supply:${pi}`;
                  if (!this.wrapperFns.has(fn)) this.wrapperFns.set(fn, new Set());
                  if (this.wrapperFns.get(fn).has(tag)) continue;
                  this.wrapperFns.get(fn).add(tag);
                  if (!this.wrappers.has(fn.name)) this.wrappers.set(fn.name, []);
                  this.wrappers.get(fn.name).push({ file: f.rel, paramIdx: pi, contract: 'hints', side: 'supply', fn });
                }
              }
              forEachChild(n, visitTables);
            };
            for (const st of fn.body) visitTables(st);
          }
          // a helper that reads the stat / unlock set with its parameter as the key (statOf(state, key) ->
          // stats[key]) forwards a stat / flag name from its call sites
          const visitIndex = (n) => {
            if (!n || n.type === 'Function') return;
            const kind = n.type === 'Index' ? indexSinkKind(n) : null;
            if (kind) {
              const k = strip(n.key);
              const pi = k.type === 'Name' ? params.indexOf(k.name) : -1;
              const tag = `${kind}:demand:${pi}`;
              if (pi >= 0 && !(this.wrapperFns.get(fn) || new Set()).has(tag)) {
                if (!this.wrapperFns.has(fn)) this.wrapperFns.set(fn, new Set());
                this.wrapperFns.get(fn).add(tag);
                if (!this.wrappers.has(fn.name)) this.wrappers.set(fn.name, []);
                this.wrappers.get(fn.name).push({ file: f.rel, paramIdx: pi, contract: kind, side: 'demand', fn });
              }
            }
            forEachChild(n, visitIndex);
          };
          for (const st of fn.body) visitIndex(st);
        });
      }
    }
    // verifier: a template wrapper that is never called by name (passed as a callback, e.g. a list's updateCell)
    // has no call sites to represent its keys: drop it so its inner sink records the key with unknown parameters.
    const called = new Set();
    for (const f of this.files.values()) {
      if (!f.ast) continue;
      const go = (n) => { if (n.type === 'Call' || n.type === 'MethodCall') { const ci = calleeInfo(n); if (ci) called.add(ci.fname); } forEachChild(n, go); };
      go(f.ast);
    }
    for (const [name, list] of [...this.wrappers]) {
      if (called.has(name)) continue;
      for (const w of list) { const tags = this.wrapperFns.get(w.fn); if (tags) tags.delete(w.template ? `${w.contract}:${w.side}:T` : `${w.contract}:${w.side}:${w.paramIdx}`); }
      this.wrappers.delete(name);
    }
  }
  // Built-in rules plus thin wrappers. A same-file wrapper called bare (local function emit(ctx, name) …) replaces
  // the built-in rule of the same name; a wrapper from another file applies only to Module.fn / obj:method calls
  // whose module name is the wrapper's file name (or to method calls of a method wrapper).
  sinksFor(ci, fc) {
    const ws = (this.wrappers.get(ci.fname) || []).filter((w) => {
      const same = w.file === fc.rel;
      if (ci.bare) return same;
      if (ci.method) return w.fn.params[0] === 'self' && (same || ci.fname.length >= 5);
      return ci.objName === basename(w.file).replace(/\.luau?$/, '') || (same && ci.objName === this.ownerOf.get(w.fn));
    });
    const builtin = builtinSinks(ci);
    if (!ws.length) return builtin;
    const out = (ci.bare && ws.some((w) => w.file === fc.rel)) ? [] : [...builtin];
    const seen = new Set(out.map((s) => `${s.contract}:${s.side}:${s.arg}`));
    for (const w of ws) {
      if (w.template) {
        const tag = `${w.contract}:${w.side}:T`;
        if (seen.has(tag)) continue;
        seen.add(tag);
        out.push({ contract: w.contract, side: w.side, arg: -1, template: w.template, wrapper: w, guess: w.file !== fc.rel });
        continue;
      }
      const arg = ci.method ? w.paramIdx - 1 : w.paramIdx;
      const keyPrefix = w.keyPrefix;
      const tag = `${w.contract}:${w.side}:${arg}`;
      if (arg < 0 || arg >= ci.args.length || seen.has(tag)) continue;
      seen.add(tag);
      out.push({ contract: w.contract, side: w.side, arg, wrapper: w, guess: w.file !== fc.rel, keyPrefix });
    }
    return out;
  }

  // ---------------------------------------------------------------- pass B: walk every file
  walkFile(f) {
    this.mode = 'B'; this.steps = 0; this.inlineStack = [];
    const sc = new Scope(null);
    sc.info = { fn: null, params: [], nameParams: new Set(), adders: new Set(), wrapperOf: null, derived: new Set(), guards: [] };
    this.queue = [];
    this.tableLog = f.isTest ? [] : null;
    this.walkBlock(f.ast.body, sc, f);
    for (const g of sc.info.guards) if (!g.consumed) this.record('events', 'demand', P(g.prefix), f, g.line, g.via, { noDynamic: true });
    while (this.queue.length) {
      const { fn, sc: psc } = this.queue.shift();
      this.walkFunction(fn, psc, f);
    }
    // fake systems built inside tests ({ name = "Counter", commands = {...} }) define test-only commands
    if (this.tableLog) {
      for (const t of this.tableLog) {
        const nm = strOf(t.get('name'));
        if (!nm) continue;
        for (const [field, server] of [['commands', false], ['serverCommands', true]]) {
          const c = t.get(field);
          if (c && c.k === 'tbl') for (const k of c.fields.keys()) this.items.push({ contract: 'commands', side: 'supply', key: `${nm}.${k}`, mode: 'exact', file: f.rel, line: c.lines.get(k) || c.line || t.line, via: 'test system', server, testOnly: true });
        }
      }
      this.tableLog = null;
    }
  }
  walkFunction(fn, psc, fc) {
    this.steps = Math.min(this.steps, this.limit / 2);
    const role = this.roleOf.get(fn);
    const sc = new Scope(psc);
    const params = fn.params;
    for (const p of params) sc.declare(p, U);
    const pi = psc.findInfo();
    const info = { fn, params, nameParams: new Set(pi.nameParams), adders: new Set(pi.adders), wrapperOf: this.wrapperFns.get(fn) || null, derived: new Set(params), guards: [] };
    const off = params[0] === 'self' ? 1 : 0;
    if (role === 'onEvent' || role === 'handler') {
      const np = params.includes('name') ? 'name' : params.includes('eventName') ? 'eventName' : params[1 + off];
      if (np) info.nameParams.add(np);
    }
    // Net.onEvent("*", function(payload, name)): the all-events subscription receives the name second
    if (role === 'wildcard') {
      const np = params.includes('name') ? 'name' : params.includes('eventName') ? 'eventName' : params[1];
      if (np) info.nameParams.add(np);
    }
    if (role === 'contribute' && params[1 + off]) info.adders.add(params[1 + off]);
    for (const p of params) if (p === 'add' || p === 'adder') info.adders.add(p);
    if (role !== 'onEvent' && role !== 'handler' && role !== 'wildcard') for (const p of params) info.nameParams.delete(p); // shadowed
    sc.info = info;
    if ((role === 'onEvent' || role === 'handler') && !fc.isTest) this.branchPayloadReads(fn, info, sc, fc);
    this.walkBlock(fn.body, sc, fc);
    // a prefix guard (string.sub(name, 1, 7) ~= "Global.") consumes the whole prefix unless the stripped name was
    // handed to a function whose own comparisons name the events it really handles
    for (const g of info.guards) if (!g.consumed) this.record('events', 'demand', P(g.prefix), fc, g.line, g.via, { noDynamic: true });
    if (role === 'wildcard' && !info.guards.length && !this.wildcardUsesName(fn, info)) this.catchAll.push(`${fc.rel}:${fn.line}`);
  }
  // onEvent(state, name, payload, ctx) / GameService.onEvent(player, name, payload, state): inside
  // "if name == X then ... end" the payload is X's payload
  branchPayloadReads(fn, info, sc, fc) {
    const np = [...info.nameParams].find((x) => fn.params.includes(x));
    const pp = np ? fn.params[fn.params.indexOf(np) + 1] : null;
    if (!pp) return;
    const go = (n) => {
      if (!n || n.type === 'Function') return;
      if (n.type === 'If') {
        for (const c of n.clauses) {
          const cond = strip(c.cond);
          if (cond.type !== 'Binary' || cond.op !== '==') continue;
          const [a, b] = strip(cond.left).type === 'Name' && strip(cond.left).name === np ? [cond.left, cond.right] : [cond.right, cond.left];
          if (strip(a).type !== 'Name' || strip(a).name !== np) continue;
          const v = this.ev(b, sc, fc, 0);
          if (v.k !== 'str' || !EVENT_RE.test(v.v)) continue;
          const reads = this.fieldReads({ type: 'Function', params: [pp], body: c.body, line: c.cond.line }, pp, fc.rel);
          this.payloadReads.push({ event: v.v, file: fc.rel, line: cond.line, handlerFile: fc.rel, reads });
          for (const k of reads.keys.keys()) this.items.push({ contract: 'payloads', side: 'demand', key: v.v + '.' + k, mode: 'exact', file: fc.rel, line: cond.line });
        }
      }
      forEachChild(n, go);
    };
    for (const st of fn.body) go(st);
  }
  assertsUnknownCommand(fn) {
    if (!this._negMemo) this._negMemo = new Map();
    if (this._negMemo.has(fn)) return this._negMemo.get(fn);
    let yes = false;
    const go = (n) => { if (yes || !n) return; if ((n.type === 'String' && n.value === 'UnknownCommand') || (n.type === 'Index' && n.key.type === 'String' && n.key.value === 'UnknownCommand')) { yes = true; return; } forEachChild(n, go); };
    for (const st of fn.body) go(st);
    this._negMemo.set(fn, yes);
    return yes;
  }
  // does a wildcard handler look at the event name at all (compare, index, pass on)? If not it consumes every event
  wildcardUsesName(fn, info) {
    let used = false;
    const go = (n) => { if (used || !n || n.type === 'Function') return; if (n.type === 'Name' && info.nameParams.has(n.name)) { used = true; return; } forEachChild(n, go); };
    for (const s of fn.body) go(s);
    return used;
  }
  // the comparisons a dispatcher function makes on its parameter pname: each names an event "<prefix><literal>"
  recordSubCompares(fv, pname, prefix) {
    const tf = this.files.get(fv.fc.rel) || fv.fc;
    let n = 0;
    const go = (x) => {
      if (!x || x.type === 'Function') return;
      if (x.type === 'Binary' && (x.op === '==' || x.op === '~=')) {
        const l = strip(x.left), r = strip(x.right);
        for (const [a, b] of [[l, r], [r, l]]) {
          if (a.type !== 'Name' || a.name !== pname) continue;
          const v = b.type === 'String' ? S(b.value) : this.ev(b, new Scope(fv.sc), tf, 0);
          for (const m of members(v)) if (m.k === 'str') { this.record('events', 'demand', S(prefix + m.v), tf, x.line, `${pname} ${x.op} ${exprText(b)} (after the "${prefix}" prefix)`, { noDynamic: true }); n++; }
        }
      }
      forEachChild(x, go);
    };
    for (const s of fv.node.body) go(s);
    return n;
  }
  queueFn(fn, sc, role) { if (role) this.roleOf.set(fn, role); this.queue.push({ fn, sc }); }
  roleForName(name) { return name === 'onEvent' ? 'onEvent' : name === 'contribute' ? 'contribute' : null; }
  walkBlock(body, sc, fc) { for (const s of body) this.walkStmt(s, sc, fc); }
  walkStmt(s, sc, fc) {
    switch (s.type) {
      case 'Local': {
        for (const v of s.values) this.walkExpr(v, sc, fc);
        const info = sc.findInfo();
        s.names.forEach((nm, i) => {
          const v = s.values[i];
          const ns = v ? namesIn(v) : [];
          if (ns.length && ns.every((x) => info.derived.has(x))) info.derived.add(nm); else info.derived.delete(nm);
        });
        const vals = this.evList(s.values, s.names.length, sc, fc, 0);
        s.names.forEach((nm, i) => sc.declare(nm, vals[i]));
        return;
      }
      case 'LocalFunction': sc.declare(s.name, { k: 'fn', node: s.func, sc, fc }); this.queueFn(s.func, sc, this.roleForName(s.name)); return;
      case 'FunctionStmt': this.bindTarget(s.target, { k: 'fn', node: s.func, sc, fc }, sc, fc, 0); this.queueFn(s.func, sc, this.roleForName(lastName(s.target))); return;
      case 'Assign': {
        s.targets.forEach((t, i) => { const v = s.values[i]; if (v && v.type === 'Function') this.roleOf.set(v, this.roleForName(lastName(t))); });
        for (const v of s.values) this.walkExpr(v, sc, fc);
        for (const t of s.targets) if (t.type === 'Index') { this.walkExpr(t.obj, sc, fc); this.walkExpr(t.key, sc, fc); }
        const vals = this.evList(s.values, s.targets.length, sc, fc, 0);
        s.targets.forEach((t, i) => this.bindTarget(t, vals[i], sc, fc, 0));
        return;
      }
      case 'CompoundAssign': this.walkExpr(s.target, sc, fc); this.walkExpr(s.value, sc, fc); return;
      case 'CallStmt': this.walkExpr(s.call, sc, fc); return;
      case 'Do': this.walkBlock(s.body, new Scope(sc), fc); return;
      case 'If': for (const c of s.clauses) { this.walkExpr(c.cond, sc, fc); this.walkBlock(c.body, new Scope(sc), fc); } if (s.orelse) this.walkBlock(s.orelse, new Scope(sc), fc); return;
      case 'While': this.walkExpr(s.cond, sc, fc); this.walkBlock(s.body, new Scope(sc), fc); return;
      case 'Repeat': { const inner = new Scope(sc); this.walkBlock(s.body, inner, fc); this.walkExpr(s.cond, inner, fc); return; }
      case 'NumericFor': { this.walkExpr(s.start, sc, fc); this.walkExpr(s.limit, sc, fc); if (s.step) this.walkExpr(s.step, sc, fc); const inner = new Scope(sc); inner.declare(s.name, U); this.walkBlock(s.body, inner, fc); return; }
      case 'GenericFor': {
        for (const e of s.exprs) this.walkExpr(e, sc, fc);
        const inner = new Scope(sc);
        const bind = this.loopBindings(s, sc, fc);
        s.names.forEach((nm, i) => inner.declare(nm, bind[i] || U));
        this.walkBlock(s.body, inner, fc);
        return;
      }
      case 'Return': for (const v of s.values) this.walkExpr(v, sc, fc); return;
      default: return;
    }
  }
  // `for _, key in ORGANIC_STATS do`: over a constant table the loop variables are the union of its keys / values
  loopBindings(s, sc, fc) {
    if (!s.exprs.length) return [];
    const x = strip(s.exprs[0]);
    const iterCall = x.type === 'Call' && strip(x.callee).type === 'Name' && ['pairs', 'ipairs'].includes(strip(x.callee).name);
    if (!(x.type === 'Name' || x.type === 'Index' || x.type === 'Table' || iterCall)) return [];
    const e0 = this.ev(x, sc, fc, 0);
    const it = e0.k === 'iter' ? e0 : { t: e0, arrOnly: false };
    const ms = members(it.t);
    if (!ms.length || !ms.every((m) => m.k === 'tbl' && !m.open)) return [];
    // only constant data: lists of names, or tables built by a Config module (a runtime registry such as
    // SIM.systems may hold entries the evaluator never saw)
    const constant = (t) => (t.file && /(^|\/)shared\/Config\//.test(t.file)) || [...t.arr, ...t.fields.values()].every((v) => members(v).every((m) => m.k === 'str' || m.k === 'num'));
    if (!ms.every(constant)) return [];
    const keys = [], vals = [];
    for (const t of ms) {
      t.arr.forEach((v, i) => { keys.push(N(i + 1)); vals.push(v); });
      if (!it.arrOnly) for (const [k, v] of t.fields) { keys.push(S(k)); vals.push(v); }
    }
    if (!vals.length || vals.length > 48 || vals.some((v) => members(v).some((m) => m.k === 'unknown'))) return [];
    return [union(keys), union(vals)];
  }
  walkExpr(e, sc, fc) {
    if (!e || typeof e !== 'object') return;
    switch (e.type) {
      case 'Function': this.queueFn(e, sc, this.roleOf.get(e) || null); return;
      case 'Call': case 'MethodCall': {
        const ci = calleeInfo(e);
        if (ci && ci.bare && ci.fname === 'require' && sc.lookup('require') === undefined) return;
        if (ci) this.checkCall(e, ci, sc, fc);
        if (e.type === 'Call') this.walkExpr(e.callee, sc, fc); else this.walkExpr(e.obj, sc, fc);
        for (const a of e.args) this.walkExpr(a, sc, fc);
        return;
      }
      case 'Binary':
        if (e.op === '==' || e.op === '~=') this.checkCompare(e, sc, fc);
        this.walkExpr(e.left, sc, fc); this.walkExpr(e.right, sc, fc); return;
      case 'Index': this.checkIndex(e, sc, fc); this.walkExpr(e.obj, sc, fc); if (e.key.type !== 'String') this.walkExpr(e.key, sc, fc); return;
      case 'Table': {
        for (const it of e.items) if (it.kind === 'named' && it.value.type === 'Function') { const r = this.roleForName(it.key); if (r) this.roleOf.set(it.value, r); }
        if (!fc.isTest) { const t = this.ev(e, sc, fc, 0); this.scanTbl(t, fc, e.line, false, new Set()); }
        for (const it of e.items) { if (it.kind === 'expr') this.walkExpr(it.key, sc, fc); this.walkExpr(it.value, sc, fc); }
        return;
      }
      case 'Unary': this.walkExpr(e.operand, sc, fc); return;
      case 'Paren': case 'TypeAssert': this.walkExpr(e.expr, sc, fc); return;
      case 'InterpString': for (const p of e.parts) if (typeof p !== 'string') this.walkExpr(p, sc, fc); return;
      case 'IfExpr': for (const c of e.clauses) { this.walkExpr(c.cond, sc, fc); this.walkExpr(c.value, sc, fc); } this.walkExpr(e.orelse, sc, fc); return;
      default: return;
    }
  }
  checkCall(e, ci, sc, fc) {
    const info = sc.findInfo();
    // handler registration: X.onEvent(function(player, name, ...) ... end)
    if (ci.fname === 'onEvent' && !ci.method && ci.args.length >= 1 && ci.args[0].type === 'Function') this.roleOf.set(ci.args[0], 'handler');
    // the all-events subscription: Net.onEvent("*", function(payload, name) ... end)
    if (ci.fname === 'onEvent' && !ci.method && ci.args.length >= 2 && strip(ci.args[0]).type === 'String' && strip(ci.args[0]).value === '*') {
      const h = strip(ci.args[1]);
      const hv = h.type === 'Function' ? { k: 'fn', node: h } : this.ev(h, sc, fc, 0);
      if (hv.k === 'fn') this.roleOf.set(hv.node, 'wildcard');
    }
    // a name with its guarded prefix cut off (string.sub(name, 8) after string.sub(name, 1, 7) ~= "Global.") handed
    // to a dispatcher: the dispatcher's comparisons are the events this subscription really handles
    for (let i = 0; i < ci.args.length && info.guards; i++) {
      const a = strip(ci.args[i]);
      if (!isStringSub(a) || a.args.length !== 2) continue;
      const a0 = strip(a.args[0]), a1 = strip(a.args[1]);
      if (a0.type !== 'Name' || !info.nameParams.has(a0.name) || a1.type !== 'Number') continue;
      const g = info.guards.find((x) => x.param === a0.name && x.prefix.length === a1.value - 1);
      if (!g || e.type !== 'Call') continue;
      const fv = this.ev(e.callee, sc, fc, 0);
      const pname = fv.k === 'fn' ? fv.node.params[i] : null;
      if (pname && this.recordSubCompares(fv, pname, g.prefix) > 0) g.consumed = true;
    }
    // field-level contracts: payload readers, client command arguments, server command handlers
    if (!fc.isTest && ci.fname === 'onEvent' && !ci.method && ci.args.length === 2 && strip(ci.args[0]).type !== 'Function') this.notePayloadReader(ci, sc, fc, e.line);
    if (fc.isClient && !fc.isTest && ci.fname === 'command' && !ci.method && ci.objName === 'Net' && ci.args.length >= 2) this.noteCommandSend(ci, sc, fc, e.line);
    if (!fc.isTest && ci.fname === 'registerCommand' && ci.args.length >= 2) {
      const nv = this.ev(ci.args[0], sc, fc, 0);
      const h = strip(ci.args[1]);
      const hv = h.type === 'Function' ? { k: 'fn', node: h, fc } : this.ev(h, sc, fc, 0);
      if (nv.k === 'str' && hv.k === 'fn') this.cmdHandlers.set(nv.v, { node: hv.node, file: (hv.fc || fc).rel, line: hv.node.line || e.line });
    }
    // end-to-end tests drive the UI by HintId: g:tap(p, "Market.TabAuto"), g:findHint(p, id), g:click(p, id)
    if (fc.isTest && ci.method && ['tap', 'click', 'findHint'].includes(ci.fname) && ci.args.length >= 2) {
      const v = this.ev(ci.args[1], sc, fc, 0);
      if (members(v).some((m) => m.k === 'str' && /^[A-Z]\w*\.[\w.]+$/.test(m.v))) this.record('hints', 'demand', v, fc, e.line, `${ci.objName || ''}:${ci.fname} ${exprText(ci.args[1])}`, { noDynamic: true, allowTest: true });
    }
    // the adder inside contribute(state, add, ctx)
    if (ci.bare && info.adders.has(ci.fname) && ci.args.length >= 2) {
      this.record('mods', 'supply', this.ev(ci.args[0], sc, fc, 0), fc, e.line, exprText(ci.args[0]));
      return;
    }
    if (ci.fname === 'hintFor' && ci.args.length >= 1) {
      const v = this.ev(ci.args[0], sc, fc, 0);
      if (v.k === 'str') this.record('hints', 'supply', P(v.v + '.'), fc, e.line, `hintFor(${exprText(ci.args[0])})`, { noDynamic: true });
    }
    // an expression built only from the enclosing function's parameters just forwards a key from that
    // function's callers: an unresolved value there is not reported as a dynamic key
    const paramDerived = (node) => { const ns = namesIn(node); return ns.length > 0 && ns.every((nm) => info.derived.has(nm)); };
    for (const sk of this.sinksFor(ci, fc)) {
      if (sk.template) {
        const w = sk.wrapper;
        const tsc = new Scope(null);
        const argVals = ci.method ? [U, ...ci.args.map((x) => this.ev(x, sc, fc, 0))] : ci.args.map((x) => this.ev(x, sc, fc, 0));
        w.fn.params.forEach((p, i) => tsc.declare(p, i < argVals.length ? argVals[i] : NIL));
        // forwarding when every call argument the template reads is itself built from our own parameters
        const used = [...new Set(namesIn(w.template))].map((nm) => w.fn.params.indexOf(nm) - (ci.method ? 1 : 0)).filter((i) => i >= 0 && i < ci.args.length);
        const fwd = used.length > 0 && used.every((i) => paramDerived(ci.args[i]));
        this.record(sk.contract, sk.side, this.ev(w.template, tsc, this.files.get(w.file), 0), fc, e.line, `${w.fn.name}() ${exprText(w.template)}`, { guess: sk.guess, noDynamic: fwd });
        continue;
      }
      // a bare local emit(self, rt, name, payload): use the parameter called name
      if (ci.bare && sk.contract === 'events' && !sk.wrapper) {
        const fv = sc.lookup(ci.fname);
        if (fv && fv.k === 'fn') { const pi = fv.node.params.findIndex((p) => p === 'name' || p === 'eventName'); if (pi >= 0 && pi < ci.args.length) sk.arg = pi; }
      }
      const a = ci.args[sk.arg];
      const sa = strip(a);
      // inside a template wrapper the computed key is represented by the wrapper's call sites
      if (info.wrapperOf && info.wrapperOf.has(`${sk.contract}:${sk.side}:T`) && namesIn(sa).length && namesIn(sa).every((nm) => info.params.includes(nm))) continue;
      // inside a wrapper, the forwarded parameter is represented by the wrapper's call sites
      if (sa.type === 'Name' && info.wrapperOf && info.params.includes(sa.name) && info.wrapperOf.has(`${sk.contract}:${sk.side}:${info.params.indexOf(sa.name)}`)) continue;
      const via = (sk.wrapper ? sk.wrapper.fn.name + '()' : (ci.objName ? ci.objName + (ci.method ? ':' : '.') : '') + ci.fname) + ' ' + exprText(a);
      // the kernel modules implementing a contract API forward their parameters: no dynamic noise from them
      const av = this.ev(a, sc, fc, 0);
      // where an emitted event goes next: into the sim's queue (Core code) or through a server entry point such as
      // GameService.notify; match() asks the detected forwarders whether that path reaches the client
      const forwardEntry = sk.contract === 'events' && sk.side === 'supply' && !sk.keyPrefix
        ? (/(^|\/)shared\/Core\//.test(fc.rel) ? 'sim' : `${ci.objName || ''}.${ci.fname}`) : null;
      // a spec that sends a name and asserts UnknownCommand in the same test is a deliberate negative test
      const negativeTest = fc.isTest && sk.contract === 'commands' && sk.side === 'demand' && !!info.fn && this.assertsUnknownCommand(info.fn);
      this.record(sk.contract, sk.side, sk.keyPrefix ? concat(S(sk.keyPrefix), av) : av, fc, e.line, via, { guess: sk.guess, noDynamic: KERNEL_FILES.has(fc.base) || paramDerived(sa), forwardEntry, negativeTest });
      if (sk.contract === 'events' && sk.side === 'supply' && !fc.isTest) this.notePayloadSite(sk.keyPrefix ? concat(S(sk.keyPrefix), av) : av, ci.args[sk.arg + 1], sc, fc, e.line);
    }
  }
  checkCompare(e, sc, fc) {
    const info = sc.findInfo();
    const l = strip(e.left), r = strip(e.right);
    for (const [x, y] of [[l, r], [r, l]]) {
      if (x.type === 'Name' && info.nameParams.has(x.name)) {
        const v = this.ev(y, sc, fc, 0);
        if (members(v).some((m) => m.k === 'str')) this.record('events', 'demand', v, fc, e.line, `${x.name} ${e.op} ${exprText(y)}`, { noDynamic: true });
        return;
      }
      if (isStringSub(x) && x.args.length >= 1) {
        const a0 = strip(x.args[0]);
        if (a0.type === 'Name' && info.nameParams.has(a0.name)) {
          const v = this.ev(y, sc, fc, 0);
          if (v.k === 'str') info.guards.push({ param: a0.name, prefix: v.v, line: e.line, via: `string.sub(${a0.name}) ${e.op} ${exprText(y)}`, consumed: false });
          return;
        }
      }
    }
    if (fc.isTest) return;
    for (const [x, y] of [[l, r], [r, l]]) {
      const isNameish = (x.type === 'Name' && (x.name === 'name' || x.name === 'eventName')) || (x.type === 'Index' && x.key.type === 'String' && (x.key.value === 'name' || x.key.value === 'n'));
      if (!isNameish) continue;
      // the event name may be a module constant or another module's export (ev.name == PRESTIGE_RESET)
      const yv = y.type === 'String' ? S(y.value) : (y.type === 'Name' || y.type === 'Index') ? this.ev(y, sc, fc, 0) : NIL;
      if (yv.k !== 'str' || !EVENT_RE.test(yv.v)) continue;
      this.record('events', 'demand', yv, fc, e.line, `${exprText(x)} ${e.op} ${exprText(y)}`, { noDynamic: true, weak: true });
      return;
    }
  }
  checkIndex(e, sc, fc) {
    const info = sc.findInfo();
    const k = strip(e.key);
    if (k.type === 'Name' && info.nameParams.has(k.name)) {
      const t = this.ev(e.obj, sc, fc, 0);
      if (t.k === 'tbl') for (const key of t.fields.keys()) this.record('events', 'demand', S(key), fc, t.lines.get(key) || e.line, `${exprText(e.obj)}[${k.name}]`, { noDynamic: true });
      return;
    }
    const kind = !fc.isTest && !KERNEL_FILES.has(fc.base) ? indexSinkKind(e) : null;
    if (kind) {
      const fwd = k.type === 'Name' && info.wrapperOf && info.params.includes(k.name) && info.wrapperOf.has(`${kind}:demand:${info.params.indexOf(k.name)}`);
      if (!fwd) {
        const v = k.type === 'String' ? S(k.value) : this.ev(k, sc, fc, 0);
        if (members(v).some((m) => m.k === 'str' || m.k === 'prefix')) this.record(kind, 'demand', v, fc, e.line, exprText(e), { noDynamic: true });
      }
    }
    if (!fc.isTest) this.checkCatalog(e, sc, fc);
    if (k.type === 'String' && /^[A-Z][a-z]/.test(k.value) && k.value !== 'Config' && !fc.isTest) {
      const o = this.ev(e.obj, sc, fc, 0);
      const agg = this.aggregatorRel ? this.exports.get(this.aggregatorRel) : null;
      if (o.k === 'cfgroot' || (agg && o === agg)) this.record('config', 'demand', S(k.value), fc, e.line, exprText(e), { noDynamic: true });
    }
  }

  // ---------------------------------------------------------------- field-level contracts (round D)
  fileFns(rel) {
    if (this.fileFnCache.has(rel)) return this.fileFnCache.get(rel);
    const m = new Map();
    const f = this.files.get(rel);
    const go = (n) => {
      if (n.type === 'LocalFunction') m.set(n.name, n.func);
      else if (n.type === 'Local') n.names.forEach((nm, i) => { const v = n.values[i]; if (v && strip(v).type === 'Function') m.set(nm, strip(v)); });
      forEachChild(n, go);
    };
    if (f && f.ast) go(f.ast);
    this.fileFnCache.set(rel, m);
    return m;
  }
  // The fields that function fnNode reads from the table held by its parameter pname (args, payload), following
  // local aliases (local a = args or {}) and same-file helpers the table is handed to. open = the table escapes
  // (stored, returned, iterated, indexed by a computed key, passed to code we cannot follow): reads are incomplete.
  fieldReads(fnNode, pname, rel, depth = 0, seen = new Set(), bind = new Map()) {
    const out = { keys: new Map(), open: null };
    if (!pname || !fnNode || (depth > 0 && seen.has(fnNode) && !bind.size)) return out;
    if (depth > 3) { out.open = 'helpers nested too deep'; return out; }
    seen.add(fnNode);
    const tracked = new Set([pname]);
    const SAFE = new Set(['type', 'typeof', 'tostring', 'assert', 'next', 'rawequal']);
    const fns = this.fileFns(rel);
    const isT = (x) => { const s = strip(x); return !!s && s.type === 'Name' && tracked.has(s.name); };
    const aliasOf = (v) => {
      const s = strip(v);
      if (!s) return false;
      if (isT(s)) return true;
      if (s.type === 'Binary' && (s.op === 'or' || s.op === 'and')) return isT(s.op === 'or' ? s.left : s.right) || (s.op === 'and' && isT(s.left) && isT(s.right));
      if (s.type === 'IfExpr') return [...s.clauses.map((c) => c.value), s.orelse].some((x) => isT(x));
      return false;
    };
    const open = (why) => { if (!out.open) out.open = why; };
    const go = (n) => {
      if (!n || typeof n !== 'object' || out.open) return;
      switch (n.type) {
        case 'Function': if (n.params.some((p) => tracked.has(p))) return; for (const s of n.body) go(s); return;
        case 'Index': {
          if (isT(n.obj)) {
            const kk = strip(n.key);
            const lit = n.key.type === 'String' ? n.key.value : kk.type === 'Name' && bind.has(kk.name) ? bind.get(kk.name) : null;
            if (lit !== null) { if (!out.keys.has(lit)) out.keys.set(lit, n.line); } else open('indexed by a computed key');
            return;
          }
          go(n.obj); if (n.key.type !== 'String') go(n.key); return;
        }
        case 'Local': n.values.forEach((v, i) => { if (i < n.names.length && aliasOf(v)) tracked.add(n.names[i]); else go(v); }); return;
        case 'Assign': for (const v of n.values) { if (isT(v) || aliasOf(v)) return open('stored elsewhere'); go(v); } for (const t of n.targets) { if (isT(t)) return open('reassigned'); go(t); } return;
        case 'Return': for (const v of n.values) { if (isT(v)) return open('returned'); go(v); } return;
        case 'Table': for (const it of n.items) { if (isT(it.value)) return open('stored in a table'); if (it.kind === 'expr') go(it.key); go(it.value); } return;
        case 'GenericFor': for (const e of n.exprs) { if (isT(e) || (strip(e).type === 'Call' && strip(e).args.some(isT))) return open('iterated'); go(e); } for (const s of n.body) go(s); return;
        case 'Call': case 'MethodCall': {
          if (n.type === 'MethodCall' && isT(n.obj)) return open('method called on it');
          const c = n.type === 'Call' ? strip(n.callee) : null;
          const bname = c ? (c.type === 'Name' ? c.name : c.type === 'Index' && strip(c.obj).type === 'Name' ? `${strip(c.obj).name}.${lastName(c)}` : null) : null;
          n.args.forEach((a, i) => {
            if (out.open) return;
            if (!isT(a)) { go(a); return; }
            if (bname && SAFE.has(bname)) return;
            const target = bname && fns.get(bname);
            if (target && depth < 3) {
              const b = new Map();
              n.args.forEach((x, j) => { const sx = strip(x); if (sx.type === 'String' && target.params[j]) b.set(target.params[j], sx.value); else if (sx.type === 'Name' && bind.has(sx.name) && target.params[j]) b.set(target.params[j], bind.get(sx.name)); });
              const sub = this.fieldReads(target, target.params[i], rel, depth + 1, seen, b);
              for (const [k, l] of sub.keys) if (!out.keys.has(k)) out.keys.set(k, l);
              if (sub.open) open(`${sub.open} (in ${bname})`);
              return;
            }
            open(`passed to ${n.type === 'Call' ? exprText(n.callee) : n.method}`);
          });
          if (n.type === 'Call') go(n.callee); else go(n.obj);
          return;
        }
        default: forEachChild(n, go);
      }
    };
    for (const s of fnNode.body) go(s);
    return out;
  }
  // event payloads: every emit site of an event says which fields it sends (null = not a table we can read)
  notePayloadSite(nameV, payloadNode, sc, fc, line) {
    let keys = null;
    if (!payloadNode) keys = new Set();
    else {
      const pv = this.ev(payloadNode, sc, fc, 0);
      if (pv.k === 'tbl' && !pv.open && !pv.arr.length) keys = new Set(pv.fields.keys());
      else if (pv.k === 'nil') keys = new Set();
    }
    for (const m of members(nameV)) {
      if (m.k === 'str') { if (!this.payloadSites.has(m.v)) this.payloadSites.set(m.v, []); this.payloadSites.get(m.v).push({ file: fc.rel, line, keys }); }
      else if (m.k === 'prefix') this.payloadPrefixes.push({ prefix: m.v, keys });
      else this.payloadPrefixes.push({ prefix: '', keys: null });
      if (keys) for (const k of keys) if (m.k === 'str') this.items.push({ contract: 'payloads', side: 'supply', key: `${m.v}.${k}`, mode: 'exact', file: fc.rel, line });
    }
  }
  notePayloadReader(ci, sc, fc, line) {
    const nv = this.ev(ci.args[0], sc, fc, 0);
    const h = strip(ci.args[1]);
    const hv = h.type === 'Function' ? { k: 'fn', node: h } : this.ev(h, sc, fc, 0);
    if (hv.k !== 'fn') return;
    const rel = hv.fc ? hv.fc.rel : fc.rel;
    const reads = this.fieldReads(hv.node, hv.node.params[0], rel);
    for (const m of members(nv)) {
      if (m.k !== 'str' || m.v === '*') continue;
      this.payloadReads.push({ event: m.v, file: fc.rel, line, handlerFile: rel, reads });
      for (const k of reads.keys.keys()) this.items.push({ contract: 'payloads', side: 'demand', key: `${m.v}.${k}`, mode: 'exact', file: rel, line });
    }
  }
  noteCommandSend(ci, sc, fc, line) {
    const nv = this.ev(ci.args[0], sc, fc, 0);
    if (nv.k !== 'str' || ci.args.length < 2) return;
    const av = this.ev(ci.args[1], sc, fc, 0);
    const ts = members(av);
    if (!ts.every((t) => t.k === 'tbl' && !t.open && !t.arr.length)) return;
    const keys = new Map();
    for (const t of ts) for (const k of t.fields.keys()) if (!keys.has(k)) keys.set(k, t.lines.get(k) || line);
    this.cmdSends.push({ name: nv.v, file: fc.rel, line, keys });
    for (const k of keys.keys()) this.items.push({ contract: 'cmdargs', side: 'supply', key: `${nv.v}.${k}`, mode: 'exact', file: fc.rel, line });
  }
  // config catalogs: a table in a Config module whose entries are all records (or all texts) is looked up by id;
  // a literal id it does not have is nil at run time (a missing icon, text or definition)
  checkCatalog(e, sc, fc) {
    const k = strip(e.key);
    let key = null;
    if (k.type === 'String') key = k.value;
    else if (k.type === 'Name' || k.type === 'Index') { const kv = this.ev(k, sc, fc, 0); if (kv.k === 'str') key = kv.v; }
    if (key === null) return;
    let hasCall = false;
    const scan = (n) => { if (hasCall || !n || n.type === 'Function') return; if (n.type === 'Call' || n.type === 'MethodCall') { hasCall = true; return; } forEachChild(n, scan); };
    scan(e.obj);
    if (hasCall) return;
    const o = this.ev(e.obj, sc, fc, 0);
    if (o.k !== 'tbl' || o.open || !o.file || !/(^|\/)shared\/Config\//.test(o.file) || this.truncated.has(o.file)) return;
    if (o.arr.length || o.fields.size < 3) return;
    const vals = [...o.fields.values()];
    const recs = vals.every((v) => v.k === 'tbl'), texts = vals.every((v) => v.k === 'str');
    if (!recs && !texts) return;
    if (recs && vals.some((v) => v.fields.size === 0 && v.arr.length === 0)) return; // an empty table among them: not a catalog of records
    if (!(this.catalogCounted ||= new WeakSet()).has(o)) { this.catalogCounted.add(o); for (const k2 of o.fields.keys()) this.items.push({ contract: 'catalog', side: 'supply', key: `${o.file}:${o.line}:${k2}`, mode: 'exact', file: o.file, line: o.line }); }
    this.items.push({ contract: 'catalog', side: 'demand', key: `${fc.rel}:${e.line}:${key}`, mode: 'exact', file: fc.rel, line: e.line });
    if (o.fields.has(key)) return;
    const sig = `${fc.rel}:${e.line}:${key}`;
    if ((this.catalogSeen ||= new Set()).has(sig)) return;
    this.catalogSeen.add(sig);
    let best = null, bd = 99;
    for (const c of o.fields.keys()) { const d = lev(key, c); if (d < bd) { bd = d; best = c; } }
    const hint = best && bd <= Math.max(2, Math.floor(key.length / 4)) ? `; did you mean "${best}"?` : '';
    const sample = [...o.fields.keys()].slice(0, 6).join(', ') + (o.fields.size > 6 ? ', …' : '');
    this.extraFindings.push({ contract: 'catalog', kind: 'CONFIG-KEY-MISSING', problem: true, conf: 'high', side: 'demand', file: fc.rel, line: e.line, key, message: `${exprText(e)} looks up "${key}" in a ${recs ? 'catalog of records' : 'table of texts'} built at ${o.file}:${o.line} that has no such entry (it has ${sample})${hint}` });
  }
  matchFields() {
    // payloads
    for (const r of this.payloadReads) {
      const sites = this.payloadSites.get(r.event);
      if (!sites || !sites.length || sites.some((s) => s.keys === null)) continue;
      if (this.payloadPrefixes.some((p) => r.event.startsWith(p.prefix) && p.keys === null)) continue;
      const sent = new Set();
      for (const s of sites) for (const k of s.keys) sent.add(k);
      for (const p of this.payloadPrefixes) if (r.event.startsWith(p.prefix)) for (const k of p.keys) sent.add(k);
      for (const [k, line] of r.reads.keys) {
        if (sent.has(k)) continue;
        let best = null, bd = 99;
        for (const c of sent) { const d = lev(k, c); if (d < bd) { bd = d; best = c; } }
        const hint = best && bd <= Math.max(2, Math.floor(k.length / 4)) ? `; did you mean "${best}"?` : '';
        this.extraFindings.push({ contract: 'payloads', kind: 'PAYLOAD-FIELD-UNSENT', problem: true, conf: 'high', side: 'demand', file: r.handlerFile, line, key: `${r.event}.${k}`, message: `the "${r.event}" subscriber (${r.file}:${r.line}) reads payload.${k} but no emit site sends it (sent: ${[...sent].sort().join(', ') || 'nothing'}; ${sites.map((s) => s.file.replace(/^src\//, '') + ':' + s.line).slice(0, 3).join(', ')})${hint}` });
      }
    }
    // command arguments
    for (const s of this.cmdSends) {
      const h = this.cmdHandlers.get(s.name);
      if (!h) continue;
      const reads = h.reads || (h.reads = this.fieldReads(h.node, h.node.params[1], h.file));
      for (const k of reads.keys.keys()) if (!(h.counted ||= new Set()).has(k)) { h.counted.add(k); this.items.push({ contract: 'cmdargs', side: 'demand', key: `${s.name}.${k}`, mode: 'exact', file: h.file, line: h.line }); }
      if (reads.open) continue;
      for (const [k, line] of s.keys) {
        if (reads.keys.has(k)) continue;
        let best = null, bd = 99;
        for (const c of reads.keys.keys()) { const d = lev(k, c); if (d < bd) { bd = d; best = c; } }
        const hint = best && bd <= Math.max(2, Math.floor(k.length / 3)) ? `; did you mean "${best}"?` : '';
        this.extraFindings.push({ contract: 'cmdargs', kind: 'CMDARG-UNREAD', problem: true, conf: 'high', side: 'supply', file: s.file, line, key: `${s.name}.${k}`, message: `"${s.name}" is sent args.${k} but its handler (${h.file}:${h.line}) never reads it (reads: ${[...reads.keys.keys()].sort().join(', ') || 'nothing'})${hint}` });
      }
    }
  }

  // ---------------------------------------------------------------- definitions from module exports
  collectDefinitions() {
    // systems: commands / serverCommands keyed by the module's name field
    this.mode = 'A';
    this.systems = [];
    const cand = new Set(this.systemFiles);
    for (const f of this.files.values()) if (!f.isTest && !f.extra && f.ast && /(^|\/)Core\//.test(f.rel)) cand.add(f);
    for (const f of cand) {
      const ex = this.exportOf(f);
      if (ex.k !== 'tbl') { if (this.systemFiles.includes(f)) this.notes.push(`could not evaluate the export of system ${f.rel}`); continue; }
      const nm = strOf(ex.get('name'));
      const cmds = ex.get('commands'), scmds = ex.get('serverCommands');
      const isSys = this.systemFiles.includes(f) || (nm && (cmds || scmds));
      if (!isSys) continue;
      const sys = nm || f.base;
      if (nm && nm !== f.base && this.systemFiles.includes(f)) this.notes.push(`${f.rel}: system name "${nm}" differs from its file name`);
      this.systems.push({ file: f.rel, name: sys });
      for (const [tblv, server] of [[cmds, false], [scmds, true]]) {
        if (!tblv) continue;
        if (tblv.k !== 'tbl') { this.items.push({ contract: 'commands', side: 'supply', key: `${sys}.*`, mode: 'dynamic', file: f.rel, line: 1, via: server ? 'serverCommands' : 'commands' }); continue; }
        for (const [k, hv] of tblv.fields) if (hv.k === 'fn') this.cmdHandlers.set(`${sys}.${k}`, { node: hv.node, file: hv.fc.rel, line: tblv.lines.get(k) || hv.node.line || 1 });
        for (const k of tblv.fields.keys()) this.items.push({ contract: 'commands', side: 'supply', key: `${sys}.${k}`, mode: 'exact', file: f.rel, line: tblv.lines.get(k) || tblv.line || 1, via: server ? 'serverCommands' : 'commands', server });
      }
    }
    // config modules: deep scan of their literal tables
    for (const f of this.configFiles) { const ex = this.exportOf(f); if (ex.k === 'tbl') this.scanTbl(ex, f, ex.line || 1, true, new Set()); }
    // aggregator
    if (this.aggregatorRel) {
      const af = this.files.get(this.aggregatorRel);
      const ex = this.exportOf(af);
      if (ex.k === 'tbl') {
        for (const k of ex.fields.keys()) this.items.push({ contract: 'config', side: 'supply', key: k, mode: 'exact', file: af.rel, line: ex.lines.get(k) || ex.line || 1, via: 'aggregator' });
        for (const cf of this.configFiles) if (!ex.fields.has(cf.base)) this.extraFindings.push({ contract: 'config', kind: 'CONFIG-UNAGGREGATED', problem: true, conf: 'high', file: cf.rel, line: 1, key: cf.base, message: `config module "${cf.base}" is not part of the aggregator ${af.rel}` });
      } else this.notes.push(`could not evaluate the aggregator ${af.rel}`);
    } else if (this.configFiles.length || this.items.some((i) => i.contract === 'config')) {
      for (const cf of this.configFiles) this.items.push({ contract: 'config', side: 'supply', key: cf.base, mode: 'exact', guess: true, file: cf.rel, line: 1, via: 'Config dir (no aggregator)' });
      this.extraFindings.push({ contract: 'config', kind: 'CONFIG-NOAGGREGATOR', problem: true, conf: 'high', file: 'src/shared/Config/Config.luau', line: 0, key: 'Config', message: 'the config aggregator src/shared/Config/Config.luau does not exist (ctx.config.<X> resolves against nothing); using the Config directory instead' });
    }
    // screens
    this.screens = [];
    for (const f of this.screenFiles) {
      const ex = this.exportOf(f);
      const id = ex.k === 'tbl' ? strOf(ex.get('id')) : null;
      const order = ex.k === 'tbl' && ex.get('order') && ex.get('order').k === 'num' ? ex.get('order').v : null;
      const sid = id || f.base;
      const line = ex.k === 'tbl' ? (ex.lines.get('id') || ex.line || 1) : 1;
      this.screens.push({ id: sid, file: f.rel, order, line });
      this.items.push({ contract: 'screens', side: 'supply', key: sid, mode: 'exact', file: f.rel, line, via: 'screen module', order });
      if (id && id !== f.base) this.extraFindings.push({ contract: 'screens', kind: 'SCREEN-IDMISMATCH', problem: true, conf: 'high', file: f.rel, line, key: id, message: `screen id "${id}" differs from its module name "${f.base}" (G9b requires them equal)` });
      // a screen module that declares autoOpen (true or a predicate) is opened by the screen manager's boot pass,
      // provided some client code outside the screens actually reads that field
      const ao = ex.k === 'tbl' ? ex.get('autoOpen') : null;
      if (ao && (ao.k === 'fn' || truthy(ao) === true)) {
        const reader = this.autoOpenReader();
        if (reader) this.items.push({ contract: 'screens', side: 'demand', key: sid, mode: 'exact', file: reader.file, line: reader.line, via: `autoOpen of ${f.rel}`, client: true });
      }
      if (ex.k === 'tbl') {
        const u = ex.get('unlock');
        if (u) this.record('unlocks', 'demand', u, f, ex.lines.get('unlock') || line, 'screen unlock', { noDynamic: true });
        this.items.push({ contract: 'hints', side: 'supply', key: `${sid}.Close`, mode: 'exact', guess: true, weak: true, file: f.rel, line, via: 'screen header (synthesized)' });
        if (order === null || order > 0) this.items.push({ contract: 'hints', side: 'supply', key: `Hud.${sid}`, mode: 'exact', guess: true, weak: true, file: f.rel, line, via: 'HUD button (synthesized)' });
      }
    }
  }

  looksUpHints(fc) {
    if (!this._hintLookup) this._hintLookup = new Map();
    if (this._hintLookup.has(fc.rel)) return this._hintLookup.get(fc.rel);
    let yes = false;
    const go = (n) => { if (yes || !n) return; if (n.type === 'Call' || n.type === 'MethodCall') { const ci = calleeInfo(n); if (ci && builtinSinks(ci).some((s) => s.contract === 'hints' && s.side === 'demand')) { yes = true; return; } } forEachChild(n, go); };
    if (fc.ast) go(fc.ast);
    this._hintLookup.set(fc.rel, yes);
    return yes;
  }
  autoOpenReader() {
    if (this._aoReader !== undefined) return this._aoReader;
    this._aoReader = null;
    for (const f of this.files.values()) {
      if (!f.ast || !f.isClient || f.isTest || this.screenFiles.includes(f)) continue;
      const go = (n) => {
        if (this._aoReader) return;
        if ((n.type === 'Index' && n.key.type === 'String' && n.key.value === 'autoOpen') || (n.type === 'String' && n.value === 'autoOpen')) { this._aoReader = { file: f.rel, line: n.line }; return; }
        forEachChild(n, go);
      };
      go(f.ast);
      if (this._aoReader) break;
    }
    return this._aoReader;
  }

  // ---------------------------------------------------------------- server-to-client forwarding (from the code)
  // A forwarder is server code that appends an event name to a field (s.queue) that another function of the same
  // file hands to RemoteEvent:FireClient / FireAllClients. Its entries are (a) a loop over the sim's drainEvents()
  // that passes <ev>.name to the appender: every event emitted inside src/shared/Core reaches the client, and
  // (b) module functions (GameService.notify) that pass one of their parameters to the appender.
  detectForwarders() {
    this.forwardEntries = new Map();
    for (const f of this.files.values()) {
      if (!f.ast || f.extra || f.isTest || f.isClient || /(^|\/)shared\//.test(f.rel)) continue;
      const fns = []; const byName = new Map();
      const collect = (n) => {
        if (n.type === 'LocalFunction') { byName.set(n.name, n.func); fns.push({ name: n.name, fn: n.func }); }
        else if (n.type === 'FunctionStmt') { const t = strip(n.target); const nm = t.type === 'Index' ? `${lastName(t.obj)}.${lastName(t)}` : lastName(t); byName.set(lastName(t), n.func); fns.push({ name: nm, fn: n.func }); }
        else if (n.type === 'Function' && !fns.some((x) => x.fn === n)) fns.push({ name: null, fn: n });
        forEachChild(n, collect);
      };
      collect(f.ast);
      const shallow = (fn, visit) => { const go = (n) => { if (!n || n.type === 'Function') return; visit(n); forEachChild(n, go); }; for (const s of fn.body) go(s); };
      const deep = (fn, visit) => { const go = (n) => { if (!n) return; visit(n); forEachChild(n, go); }; for (const s of fn.body) go(s); };
      const sentFields = new Set();
      for (const { fn } of fns) {
        let fires = false; const keys = [];
        deep(fn, (n) => { if (n.type === 'MethodCall' && (n.method === 'FireClient' || n.method === 'FireAllClients')) fires = true; if (n.type === 'Index' && n.key.type === 'String') keys.push(n.key.value); });
        if (fires) for (const k of keys) sentFields.add(k);
      }
      if (!sentFields.size) continue;
      const appendsMemo = new Map();
      const appends = (fn, depth) => {
        if (appendsMemo.has(fn)) return appendsMemo.get(fn);
        appendsMemo.set(fn, false);
        let yes = false;
        shallow(fn, (n) => {
          if (yes || n.type !== 'Call') return;
          const c = strip(n.callee);
          if (c.type === 'Index' && lastName(c) === 'insert' && lastName(strip(c.obj)) === 'table' && n.args.length >= 2) { const t = strip(n.args[0]); if (t.type === 'Index' && t.key.type === 'String' && sentFields.has(t.key.value)) yes = true; }
          else if (c.type === 'Name' && depth < 3 && byName.has(c.name) && appends(byName.get(c.name), depth + 1)) yes = true;
        });
        appendsMemo.set(fn, yes);
        return yes;
      };
      for (const { name, fn } of fns) {
        const mentionsDrain = (() => { let m = false; shallow(fn, (n) => { if ((n.type === 'Index' && n.key.type === 'String' && n.key.value === 'drainEvents') || (n.type === 'MethodCall' && n.method === 'drainEvents')) m = true; }); return m; })();
        shallow(fn, (n) => {
          if (n.type !== 'Call') return;
          const c = strip(n.callee);
          if (c.type !== 'Name' || !byName.has(c.name) || !appends(byName.get(c.name), 0)) return;
          for (const a0 of n.args) {
            const a = strip(a0);
            if (mentionsDrain && a.type === 'Index' && a.key.type === 'String' && a.key.value === 'name' && !this.forwardEntries.has('sim')) this.forwardEntries.set('sim', `${f.rel}:${n.line} (drainEvents -> ${c.name})`);
            if (name && name.includes('.') && a.type === 'Name' && fn.params.includes(a.name) && !this.forwardEntries.has(name)) this.forwardEntries.set(name, `${f.rel}:${n.line} (${name} -> ${c.name})`);
          }
        });
      }
    }
  }

  run() {
    this.notes = [];
    this.extraFindings = [];
    this.catchAll = [];
    this.detectForwarders();
    this.discoverWrappers();
    this.collectDefinitions();
    for (const f of [...this.files.values()]) if (f.ast && !f.extra) this.walkFile(f);
    this.matchFields();
    return this.match();
  }

  // ---------------------------------------------------------------- matching
  match() {
    const commandNames = new Set(this.items.filter((i) => i.contract === 'commands' && i.mode === 'exact').map((i) => i.key));
    // weak event comparisons that are really command names are not events
    this.items = this.items.filter((i) => !(i.contract === 'events' && i.weak && commandNames.has(i.key)));
    const result = {};
    for (const c of CONTRACTS) {
      const its = this.items.filter((i) => i.contract === c);
      const side = { supply: its.filter((i) => i.side === 'supply'), demand: its.filter((i) => i.side === 'demand') };
      const findings = [];
      for (const [mine, other] of (CUSTOM.has(c) ? [] : [['demand', 'supply'], ['supply', 'demand']])) {
        const otherStaticAll = side[other].filter((i) => i.mode !== 'dynamic');
        const otherDyn = side[other].filter((i) => i.mode === 'dynamic');
        const groups = new Map();
        for (const it of side[mine]) {
          if (it.mode === 'dynamic' || it.testOnly) continue;
          const gk = it.mode + ':' + it.key;
          if (!groups.has(gk)) groups.set(gk, []);
          groups.get(gk).push(it);
        }
        for (const [, g] of groups) {
          const it = g.find((x) => !x.guess && !x.weak) || g[0];
          // test-only definitions (fake systems in specs) satisfy only uses inside tests
          const allTest = g.every((x) => x.test);
          const otherStatic = allTest ? otherStaticAll : otherStaticAll.filter((i) => !i.testOnly);
          const exact = new Set(otherStatic.filter((i) => i.mode === 'exact').map((i) => i.key));
          const prefixes = otherStatic.filter((i) => i.mode === 'prefix').map((i) => i.key);
          const matched = it.mode === 'exact'
            ? exact.has(it.key) || prefixes.some((p) => it.key.startsWith(p))
            : [...exact].some((k) => k.startsWith(it.key)) || prefixes.some((p) => p.startsWith(it.key) || it.key.startsWith(p));
          if (matched) continue;
          // an emitted event that no handler names but whose every emit site feeds a detected forwarder reaches the
          // client by construction: it is part of the client protocol, not a dangling emit (summarised once below)
          if (c === 'events' && mine === 'supply' && g.every((x) => x.forwardEntry && this.forwardEntries.has(x.forwardEntry))) {
            (this.forwardedOnly ||= []).push({ key: it.key, file: it.file, line: it.line, entry: this.forwardEntries.get(it.forwardEntry), catchAll: this.catchAll.length > 0 });
            continue;
          }
          if (c === 'hints' && mine === 'supply' && g.every((x) => x.weak)) continue; // synthesized Hud.<id> / <id>.Close
          if (c === 'screens' && mine === 'supply') { const sc = this.screens.find((s) => s.id === it.key); if (!sc || sc.order === null || sc.order > 0) continue; }
          let [kind, problem, msg] = GAP[c][mine];
          // verifier: a spec calling a command of a namespace no system has ("Nope.Nothing", "Counter") is a
          // deliberate unknown-command test, not a broken contract: keep it as a note
          if (c === 'commands' && mine === 'demand' && g.every((x) => x.negativeTest)) continue; // asserted UnknownCommand
          if (c === 'commands' && mine === 'demand' && allTest && it.mode === 'exact') {
            const ns = it.key.includes('.') ? it.key.slice(0, it.key.indexOf('.') + 1) : null;
            if (ns === null || !otherStaticAll.some((i) => i.key.startsWith(ns))) { problem = false; msg += ' (test-only name in an unknown namespace: likely a deliberate negative test)'; }
          }
          let conf =it.mode === 'prefix' || g.every((x) => x.guess) ? 'medium' : 'high';
          if (g.every((x) => x.weak)) conf = lower(conf);
          if (otherDyn.length) conf = lower(conf);
          if (!otherStatic.length && !otherDyn.length) conf = 'low';
          let hint = '';
          if (it.mode === 'exact') {
            let best = null, bd = 99;
            for (const k of exact) { const d = lev(it.key, k); if (d < bd) { bd = d; best = k; } }
            if (best && bd <= Math.max(2, Math.floor(it.key.length / 6))) hint = `; did you mean "${best}"?`;
          }
          const label = it.mode === 'prefix' ? `"${it.key}*"` : `"${it.key}"`;
          const more = g.length > 1 ? ` (+${g.length - 1} more site${g.length > 2 ? 's' : ''})` : '';
          const dyn = otherDyn.length ? ` [${otherDyn.length} dynamic ${SIDE_NAMES[c][other === 'supply' ? 0 : 1]} key(s) could match]` : '';
          findings.push({ contract: c, kind, problem, conf, file: it.file, line: it.line, key: it.key, mode: it.mode, side: mine, message: `${label} ${msg}${hint}${more}${dyn}`, via: it.via, sites: g.map((x) => `${x.file}:${x.line}`) });
        }
      }
      if (c === 'commands') {
        const serverOnly = new Set(side.supply.filter((i) => i.server).map((i) => i.key));
        const seen = new Set();
        for (const it of side.demand) if (it.client && it.mode === 'exact' && serverOnly.has(it.key) && !seen.has(it.key)) {
          seen.add(it.key);
          findings.push({ contract: c, kind: 'COMMAND-SERVERONLY', problem: true, conf: 'high', file: it.file, line: it.line, key: it.key, mode: 'exact', side: 'demand', message: `"${it.key}" is a serverCommand but is called from client code (always answers Forbidden)` });
        }
      }
      for (const x of this.extraFindings) if (x.contract === c) findings.push({ ...x, mode: 'exact', side: x.side || 'supply' });
      findings.sort((a, b) => (b.problem - a.problem) || (CONF_RANK[a.conf] - CONF_RANK[b.conf]) || a.file.localeCompare(b.file) || a.line - b.line);
      const summarize = (arr) => ({
        exact: [...new Set(arr.filter((i) => i.mode === 'exact').map((i) => i.key))].sort(),
        prefix: [...new Set(arr.filter((i) => i.mode === 'prefix').map((i) => i.key))].sort(),
        dynamic: arr.filter((i) => i.mode === 'dynamic').map((i) => `${i.file}:${i.line} ${i.via}`),
      });
      result[c] = { supply: summarize(side.supply), demand: summarize(side.demand), findings };
      if (c === 'events') result[c].forwarded = this.forwardedOnly || [];
    }
    return result;
  }
}

// reads of the flag set / stat tables by key: <x>.unlocks[k], unlocks[k], <x>.stats[k], stats[k], runStats[k],
// state.stats.logins (dot access only straight off a .stats / .runStats field: flags always contain a dot)
function indexSinkKind(n) {
  const o = strip(n.obj);
  const ol = lastName(o);
  const dot = n.key.type === 'String' && n.key.dot;
  if (ol === 'unlocks') return dot ? null : 'unlocks';
  if (ol === 'stats' || ol === 'runStats') {
    if (!dot) return 'stats';
    return o.type === 'Index' && strip(o.obj).type === 'Name' && strip(o.obj).name === 'state' ? 'stats' : null;
  }
  return null;
}
function isStringSub(x) {
  return !!x && x.type === 'Call' && strip(x.callee).type === 'Index' && lastName(x.callee) === 'sub' && lastName(strip(x.callee).obj) === 'string';
}
function namesIn(node) {
  const out = [];
  const go = (n) => { if (!n || n.type === 'Function') return; if (n.type === 'Name') out.push(n.name); forEachChild(n, go); };
  go(node);
  return out;
}
function countStmts(body) {
  let n = 0;
  const visit = (b) => { for (const s of b) { n++; if (s.body) visit(s.body); if (s.clauses) for (const c of s.clauses) if (c.body) visit(c.body); if (s.orelse && Array.isArray(s.orelse)) visit(s.orelse); } };
  visit(body);
  return n;
}
function forEachChild(node, fn) {
  for (const key of Object.keys(node)) {
    if (key === 'line' || key === 'col' || key === 'type') continue;
    const v = node[key];
    if (Array.isArray(v)) { for (const x of v) { if (x && typeof x === 'object') { if (x.type) fn(x); else for (const y of Object.values(x)) if (y && typeof y === 'object' && y.type) fn(y); else if (Array.isArray(y)) for (const z of y) if (z && z.type) fn(z); } } }
    else if (v && typeof v === 'object' && v.type) fn(v);
  }
}
function visitFunctions(node, fn) {
  const go = (n) => { if (n.type === 'Function') fn(n); forEachChild(n, go); };
  go(node);
}
function visitCalls(body, fn) {
  const go = (n) => { if (n.type === 'Function') return; if (n.type === 'Call' || n.type === 'MethodCall') fn(n); forEachChild(n, go); };
  for (const s of body) go(s);
}

// ------------------------------------------------------------------------------------------------ CLI
function listFiles(root, paths) {
  const out = [];
  const walk = (rel) => {
    const abs = join(root, rel);
    if (!existsSync(abs)) return;
    const st = statSync(abs);
    if (st.isDirectory()) { for (const e of readdirSync(abs).sort()) walk(rel ? rel + '/' + e : e); }
    else if (/\.luau?$/.test(rel)) out.push(rel.replace(/\\/g, '/'));
  };
  for (const p of paths) walk(p.replace(/\\/g, '/').replace(/\/$/, ''));
  return [...new Set(out)];
}

export function analyze(root, paths = ['src', 'tests']) {
  const files = listFiles(root, paths);
  const an = new Analyzer(root, files);
  const contracts = an.run();
  let problems = 0;
  for (const c of CONTRACTS) problems += contracts[c].findings.filter((f) => f.problem).length;
  return { root, files: files.length, parseErrors: an.parseErrors, notes: an.notes, problems, contracts };
}

// Inventory notes (supply-side keys nobody asks for: HintIds that are free anchors, counters nobody reads) are
// listed once per file when a file has three or more of the same kind; problems and other notes stay one per key.
const GROUPABLE = { 'HINT-UNREFERENCED': ['HintIds set here are referenced by no quest, tutorial or test (free anchors)'], 'STAT-UNREFERENCED': ['stats bumped here are read by no requirement, quest, achievement, screen or service'] };
function groupNotes(findings) {
  const out = []; const groups = new Map();
  for (const f of findings) {
    if (f.problem || !GROUPABLE[f.kind]) { out.push(f); continue; }
    const k = f.kind + '|' + f.file;
    if (!groups.has(k)) { groups.set(k, []); out.push(k); }
    groups.get(k).push(f);
  }
  return out.map((x) => {
    if (typeof x !== 'string') return x;
    const g = groups.get(x);
    if (g.length < 3) return g;
    const first = g.reduce((a, b) => (b.line < a.line ? b : a));
    const keys = g.map((f) => (f.mode === 'prefix' ? f.key + '*' : f.key));
    return { ...first, conf: 'low', key: keys.join(','), message: `${g.length} ${GROUPABLE[first.kind][0]}: ${keys.join(', ')}` };
  }).flat();
}

function format(res, only, showNotes) {
  const lines = [];
  for (const e of res.parseErrors) lines.push(`PARSE-ERROR ${e.file}:${e.line}:${e.col} ${e.message}`);
  for (const n of res.notes) lines.push(`# note: ${n}`);
  let problems = 0;
  for (const c of CONTRACTS) {
    if (only && !only.includes(c)) continue;
    const r = res.contracts[c];
    const [sn, dn] = SIDE_NAMES[c];
    const grouped = groupNotes(r.findings);
    const fs = grouped.filter((f) => f.problem || showNotes);
    const np = grouped.filter((f) => f.problem).length;
    problems += np;
    lines.push(`## ${c}: ${sn} ${r.supply.exact.length} (+${r.supply.prefix.length} prefix, ${r.supply.dynamic.length} dynamic) · ${dn} ${r.demand.exact.length} (+${r.demand.prefix.length} prefix, ${r.demand.dynamic.length} dynamic) · problems ${np} · notes ${grouped.length - np}`);
    if (r.forwarded && r.forwarded.length) {
      const byEntry = new Map();
      for (const x of r.forwarded) { if (!byEntry.has(x.entry)) byEntry.set(x.entry, []); byEntry.get(x.entry).push(x.key); }
      for (const [entry, keys] of byEntry) lines.push(`#  forwarded to the client with no named subscriber (client protocol, not counted): ${keys.length} event(s) via ${entry}: ${keys.sort().join(', ')}`);
    }
    for (const side of ['demand', 'supply']) {
      const sf = fs.filter((f) => f.side === side);
      if (!sf.length) continue;
      lines.push(`#  unmatched ${SIDE_NAMES[c][side === 'supply' ? 0 : 1]}:`);
      for (const f of sf) lines.push(`${f.kind} ${f.problem ? f.conf : 'note/' + f.conf} ${f.file}:${f.line} ${f.message}`);
    }
  }
  lines.push(`RESULT files=${res.files} problems=${problems}`);
  return { text: lines.join('\n'), problems };
}

function selftest() {
  const root = join(HERE, 'fixtures', 'contracts', 'project');
  const expectedFile = join(HERE, 'fixtures', 'contracts', 'expected.txt');
  const res = analyze(root);
  const got = new Set();
  for (const c of CONTRACTS) for (const f of res.contracts[c].findings) got.add(`${f.kind} ${f.mode === 'prefix' ? f.key + '*' : f.key}`);
  let passed = 0, failed = 0;
  const lines = readFileSync(expectedFile, 'utf8').split(/\r?\n/).map((l) => l.trim()).filter((l) => l && !l.startsWith('#'));
  for (const l of lines) {
    const neg = l.startsWith('!');
    const want = neg ? l.slice(1).trim() : l;
    const ok = neg ? !got.has(want) : got.has(want);
    if (ok) passed++; else { failed++; console.log(`FAIL ${neg ? 'unexpected' : 'missing'}: ${want}`); }
  }
  if (res.parseErrors.length) { failed++; console.log('FAIL parse errors in fixture: ' + res.parseErrors.map((e) => e.file).join(', ')); }
  if (process.argv.includes('--verbose')) for (const g of [...got].sort()) console.log('got ' + g);
  console.log(`RESULT passed=${passed} failed=${failed}`);
  return failed === 0 ? 0 : 1;
}

function main(argv) {
  let root = process.cwd(), json = false, only = null, showNotes = true;
  const paths = [];
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--json') json = true;
    else if (a === '--root') root = resolve(argv[++i] || '.');
    else if (a.startsWith('--root=')) root = resolve(a.slice(7));
    else if (a === '--only') only = (argv[++i] || '').split(',').filter(Boolean);
    else if (a.startsWith('--only=')) only = a.slice(7).split(',').filter(Boolean);
    else if (a === '--notes=false' || a === '--no-notes') showNotes = false;
    else if (a === '--selftest') return selftest();
    else if (a === '--verbose') continue;
    else if (a === '--help' || a === '-h') { console.log('usage: node tools/analyze/check-contracts.mjs [--root <dir>] [--json] [--only <' + CONTRACTS.join('|') + '>[,…]] [--no-notes] [--selftest] [paths...]'); return 0; }
    else if (a.startsWith('--')) { console.error(`unknown option ${a}`); return 2; }
    else paths.push(a);
  }
  if (only) for (const o of only) if (!CONTRACTS.includes(o)) { console.error(`unknown contract "${o}" (expected one of ${CONTRACTS.join(', ')})`); return 2; }
  const res = analyze(root, paths.length ? paths : ['src', 'tests']);
  if (json) {
    const out = { ...res, contracts: {} };
    let problems = 0;
    for (const c of CONTRACTS) if (!only || only.includes(c)) { out.contracts[c] = res.contracts[c]; problems += res.contracts[c].findings.filter((f) => f.problem).length; }
    out.problems = problems;
    console.log(JSON.stringify(out, null, 2));
    return problems ? 1 : 0;
  }
  const { text, problems } = format(res, only, showNotes);
  console.log(text);
  return problems ? 1 : 0;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) process.exitCode = main(process.argv.slice(2));
