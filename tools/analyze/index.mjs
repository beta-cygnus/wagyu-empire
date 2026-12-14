// tools/analyze/index.mjs (S1) — module index: files, parse trees, lexical scope walk, requires, exports.
//
// buildIndex(root, { projectFile?, dirs? }) -> {
//   root, project, files: FileInfo[], byRel: Map<rel, FileInfo>,
//   shapeOf(rel) -> Shape   (follows re-exports)
// }
// FileInfo = { rel, lines, ast, parseError, node, scriptKind, realm, pure, coreKey, walk }
// Shape = { kind: 'table', open, fields: Map<name, Field> } | { kind: 'function', params, vararg, line }
//       | { kind: 'unknown' }
// Field = { name, line, callable, params, vararg, defLine }
import fs from 'node:fs';
import path from 'node:path';
import { parse, LuauSyntaxError } from '../luau-node/parser.mjs';
import { loadProject, toPosix, stepChild, instPath, resolveStringRequire, resolveStringInTree } from './resolve.mjs';

// ---------------------------------------------------------------- globals

export const STD_GLOBALS = new Set(('assert error getmetatable ipairs next newproxy pairs pcall print rawequal rawget ' +
  'rawlen rawset select setmetatable tonumber tostring type typeof unpack xpcall gcinfo require _G _VERSION ' +
  'string table math bit32 os utf8 coroutine debug buffer vector getfenv setfenv loadstring collectgarbage').split(' '));

// HEADLESS_FRAME 4.1 env list (minus the standard library) + real Roblox globals the mock may lack.
export const ROBLOX_GLOBALS = new Set(('game workspace script Instance Enum task warn tick time wait spawn delay ' +
  'elapsedTime Vector3 Vector2 CFrame Color3 UDim UDim2 Rect NumberRange NumberSequence NumberSequenceKeypoint ' +
  'ColorSequence ColorSequenceKeypoint TweenInfo BrickColor Font Random DateTime Ray Region3 RaycastParams ' +
  'OverlapParams PhysicalProperties shared UserSettings settings ' +
  'plugin Axes Faces Vector3int16 Vector2int16 Region3int16 PathWaypoint CatalogSearchParams SharedTable stats ' +
  'version Content FloatCurveKey RotationCurveKey DockWidgetPluginGuiInfo Path2DControlPoint ypcall printidentity').split(' '));

export const STD_LIBS = {
  string: 'byte char find format gmatch gsub len lower match rep reverse sub upper split pack packsize unpack',
  table: 'concat foreach foreachi getn insert maxn remove sort pack unpack move create find clear clone freeze isfrozen',
  math: 'abs acos asin atan atan2 ceil cos cosh deg exp floor fmod frexp ldexp log log10 max min modf pow rad random ' +
    'randomseed sin sinh sqrt tan tanh noise clamp sign round pi huge lerp map isnan isinf isfinite',
  bit32: 'arshift band bnot bor btest bxor extract lrotate lshift replace rrotate rshift countlz countrz byteswap',
  os: 'clock date difftime time',
  utf8: 'char charpattern codepoint codes len offset graphemes nfcnormalize nfdnormalize',
  coroutine: 'create isyieldable resume running status wrap yield close',
  debug: 'info traceback profilebegin profileend setmemorycategory resetmemorycategory dumpcodesize getmemorycategory',
  buffer: 'create fromstring tostring len readi8 readu8 readi16 readu16 readi32 readu32 readf32 readf64 writei8 ' +
    'writeu8 writei16 writeu16 writei32 writeu32 writef32 writef64 readstring writestring copy fill readbits writebits',
  task: 'spawn defer delay wait cancel desynchronize synchronize',
};
for (const k of Object.keys(STD_LIBS)) STD_LIBS[k] = new Set(STD_LIBS[k].split(' '));

// TECH_FRAME §1 pure-core rule: member forms.
export const PURE_MEMBERS = { os: new Set(['time', 'clock', 'date']), math: new Set(['random', 'randomseed']) };

// TECH_FRAME §1 dependency layers (path under src/shared/Core without extension).
export const LAYERS = {};
[
  'Types Util Errors Rng Mods Wallet Unlocks Stats Ids Requirements Lib/Signal Lib/Format',
  'Lib/Genetics Systems/Reputation Systems/Boosts Systems/Settings Systems/Monetization',
  'Lib/Cattle Lib/Rewards Systems/Facilities Systems/Staff Systems/Research',
  'Systems/Herd',
  'Lib/Grading Systems/Breeding Systems/Collection Systems/Inventory Lib/PlotSummary',
  'Systems/Market',
  'Systems/Processing Systems/Contracts Systems/Retail',
  'Systems/Quests Systems/Achievements Systems/Daily Systems/Prestige',
].forEach((line, i) => line.split(' ').forEach((n) => { LAYERS[n] = i; }));

// Functions that never add named fields to a table argument (passing a module table to them is not an escape).
const SAFE_FUNCS = new Set(('pairs ipairs next type typeof tostring tonumber print warn assert error select rawget ' +
  'rawequal rawlen getmetatable unpack table.freeze table.isfrozen table.clone table.find table.concat table.unpack ' +
  'table.sort table.insert table.remove table.getn table.maxn table.foreachi string.format').split(' '));

// ---------------------------------------------------------------- helpers

export function unwrap(e) {
  while (e && (e.type === 'Paren' || e.type === 'TypeAssert')) e = e.expr;
  return e;
}

function containsCast(e) {
  while (e && (e.type === 'Paren' || e.type === 'TypeAssert')) {
    if (e.type === 'TypeAssert') return true;
    e = e.expr;
  }
  return false;
}

function isMulti(e) {
  return !!e && (e.type === 'Call' || e.type === 'MethodCall' || e.type === 'Vararg');
}

class Scope {
  constructor(parent) { this.parent = parent; this.vars = new Map(); }
  lookup(name) {
    for (let s = this; s; s = s.parent) {
      const b = s.vars.get(name);
      if (b) return b;
    }
    return null;
  }
}

export function exprText(e, depth = 0) {
  e = unwrap(e);
  if (!e || depth > 6) return '?';
  switch (e.type) {
    case 'Name': return e.name;
    case 'Index': return e.key.type === 'String' && /^[A-Za-z_]\w*$/.test(e.key.value)
      ? `${exprText(e.obj, depth + 1)}.${e.key.value}` : `${exprText(e.obj, depth + 1)}[…]`;
    case 'Call': return `${exprText(e.callee, depth + 1)}(…)`;
    case 'MethodCall': return `${exprText(e.obj, depth + 1)}:${e.method}(…)`;
    case 'String': return JSON.stringify(e.value);
    default: return e.type;
  }
}

// ---------------------------------------------------------------- walker

class Walker {
  constructor(info, ctx) {
    this.info = info;
    this.ctx = ctx; // { root, project }
    this.fnDepth = 0;
    this.globalReads = new Map(); // name -> [{line, col}]
    this.globalWrites = new Map(); // name -> [{line, col}]
    this.pure = []; // {line, col, text}
    this.libMisses = []; // {line, col, text, lib, member}
    this.requires = []; // {line, col, topLevel, target, error, builtin, text}
    this.reqByNode = new Map();
    this.refs = []; // {kind: 'index'|'method', target, via, member, line, col, text}
    this.calls = []; // {target, via, member, argc, multret, line, col, text}
    this.extAssigns = []; // {target, member|null}
    this.dups = []; // {line, message}
    this.returns = []; // chunk-level Return statements
    this.localNames = new Set();
    this.probes = new Set(); // Index nodes used as existence probes (conditions, type(), == nil, and/or)
    this.chunkScope = null;
  }

  run(ast) {
    this.chunkScope = new Scope(null);
    const body = ast.body;
    for (let i = 0; i < body.length; i++) this.stmt(body[i], this.chunkScope, i === body.length - 1, true);
  }

  declare(scope, name, node, kind) {
    const b = { name, kind, line: node.line, value: null, init: null, func: null, reassigned: false,
      escapes: false, open: false, fieldDefs: [] };
    scope.vars.set(name, b);
    this.localNames.add(name);
    return b;
  }

  block(body, scope) {
    for (const s of body) this.stmt(s, scope, false, false);
  }

  func(f, scope) {
    this.fnDepth++;
    const sc = new Scope(scope);
    for (const p of f.params) this.declare(sc, p, f, 'param');
    this.block(f.body, sc);
    this.fnDepth--;
  }

  globalRead(e) {
    let l = this.globalReads.get(e.name);
    if (!l) this.globalReads.set(e.name, (l = []));
    l.push({ line: e.line, col: e.col });
  }

  globalWrite(e) {
    let l = this.globalWrites.get(e.name);
    if (!l) this.globalWrites.set(e.name, (l = []));
    l.push({ line: e.line, col: e.col });
  }

  // `M.x = value` / `function M.x()` / `M[k] = v`
  fieldWrite(target, scope, valueExpr, func, topStmt) {
    const base = unwrap(target.obj);
    const key = target.key;
    if (base.type === 'Name') {
      const b = scope.lookup(base.name);
      if (b) {
        if (key.type === 'String') {
          let fn = func;
          const v = unwrap(valueExpr);
          if (!fn && v && v.type === 'Function') fn = v;
          if (!fn && v && v.type === 'Name') {
            const vb = scope.lookup(v.name);
            if (vb && vb.func && !vb.reassigned) fn = vb.func;
          }
          b.fieldDefs.push({ name: key.value, line: target.line, func: fn || null, topStmt: !!topStmt && !!func });
        } else {
          b.open = true;
        }
      }
    }
    const v = this.evalValue(target.obj, scope);
    if (v && v.kind === 'module') {
      this.extAssigns.push({ target: v.target, member: key.type === 'String' ? key.value : null });
    }
  }

  stmt(s, scope, isFinal, isTop) {
    switch (s.type) {
      case 'Local': {
        for (const v of s.values) this.expr(v, scope, 'escape');
        const vals = s.names.map((_, i) => (i < s.values.length ? s.values[i] : null));
        const evals = vals.map((v) => (v ? this.evalValue(v, scope) : null));
        s.names.forEach((n, i) => {
          const b = this.declare(scope, n, s, 'local');
          b.value = evals[i];
          const u = unwrap(vals[i]);
          if (u && u.type === 'Table') b.init = u;
          if (u && u.type === 'Function') b.func = u;
          if (u && u.type === 'Call' && this.staticName(u.callee, scope) === 'table.freeze') {
            const a = unwrap(u.args[0]);
            if (a && a.type === 'Table') b.init = a;
          }
        });
        return;
      }
      case 'Assign': {
        s.values.forEach((v, i) => {
          // `M.__index = M`: storing a table in its own field does not let it escape
          const t = s.targets[i];
          const u = unwrap(v);
          const selfStore = t && t.type === 'Index' && u && u.type === 'Name' && unwrap(t.obj).type === 'Name' && unwrap(t.obj).name === u.name;
          this.expr(v, scope, selfStore ? 'use' : 'escape');
        });
        s.targets.forEach((t, i) => {
          if (t.type === 'Name') {
            const b = scope.lookup(t.name);
            if (b) b.reassigned = true;
            else this.globalWrite(t);
          } else if (t.type === 'Index') {
            this.expr(t.obj, scope, 'use');
            if (t.key.type !== 'String') this.expr(t.key, scope, 'use');
            this.fieldWrite(t, scope, i < s.values.length ? s.values[i] : null, null, false);
          } else {
            this.expr(t, scope, 'use');
          }
        });
        return;
      }
      case 'CompoundAssign': {
        this.expr(s.value, scope, 'use');
        this.expr(s.target, scope, 'use');
        if (s.target.type === 'Name') {
          // a compound assignment to an unknown global is reported as the undefined read it performs
          const b = scope.lookup(s.target.name);
          if (b) b.reassigned = true;
        }
        return;
      }
      case 'CallStmt': this.expr(s.call, scope, 'use'); return;
      case 'Do': this.block(s.body, new Scope(scope)); return;
      case 'While': this.markProbe(s.cond); this.expr(s.cond, scope, 'use'); this.block(s.body, new Scope(scope)); return;
      case 'Repeat': {
        const sc = new Scope(scope);
        this.block(s.body, sc);
        this.expr(s.cond, sc, 'use');
        return;
      }
      case 'If': {
        for (const c of s.clauses) {
          this.markProbe(c.cond);
          this.expr(c.cond, scope, 'use');
          this.block(c.body, new Scope(scope));
        }
        if (s.orelse) this.block(s.orelse, new Scope(scope));
        return;
      }
      case 'NumericFor': {
        this.expr(s.start, scope, 'use');
        this.expr(s.limit, scope, 'use');
        if (s.step) this.expr(s.step, scope, 'use');
        const sc = new Scope(scope);
        this.declare(sc, s.name, s, 'for');
        this.block(s.body, sc);
        return;
      }
      case 'GenericFor': {
        for (const e of s.exprs) this.expr(e, scope, 'use');
        const sc = new Scope(scope);
        for (const n of s.names) this.declare(sc, n, s, 'for');
        this.block(s.body, sc);
        return;
      }
      case 'FunctionStmt': {
        const t = s.target;
        if (t.type === 'Name') {
          const b = scope.lookup(t.name);
          if (b) b.reassigned = true;
          else this.globalWrite(t);
        } else if (t.type === 'Index') {
          this.expr(t.obj, scope, 'use');
          this.fieldWrite(t, scope, null, s.func, isTop);
        }
        this.func(s.func, scope);
        return;
      }
      case 'LocalFunction': {
        const b = this.declare(scope, s.name, s, 'func');
        b.func = s.func;
        this.func(s.func, scope);
        return;
      }
      case 'Return': {
        const chunkFinal = this.fnDepth === 0 && isFinal && isTop;
        for (const v of s.values) this.expr(v, scope, chunkFinal ? 'use' : 'escape');
        if (this.fnDepth === 0) this.returns.push(s);
        return;
      }
      default: return; // Break, Continue, TypeAlias
    }
  }

  // "setmetatable", "table.freeze", ... for callees that are (members of) unshadowed globals.
  staticName(callee, scope) {
    const c = unwrap(callee);
    if (!c) return null;
    if (c.type === 'Name') return scope.lookup(c.name) ? null : c.name;
    if (c.type === 'Index' && c.key.type === 'String') {
      const o = unwrap(c.obj);
      if (o.type === 'Name' && !scope.lookup(o.name)) return `${o.name}.${c.key.value}`;
    }
    return null;
  }

  markProbe(e) {
    const u = unwrap(e);
    if (u && u.type === 'Index') this.probes.add(u);
  }

  markOpen(e, scope) {
    const u = unwrap(e);
    if (u && u.type === 'Name') {
      const b = scope.lookup(u.name);
      if (b) b.open = true;
    }
  }

  expr(e, scope, mode) {
    if (!e) return;
    switch (e.type) {
      case 'Name': {
        const b = scope.lookup(e.name);
        if (b) { if (mode === 'escape') b.escapes = true; } else this.globalRead(e);
        return;
      }
      case 'Index': {
        this.expr(e.obj, scope, 'use');
        if (e.key.type !== 'String') { this.expr(e.key, scope, 'use'); return; }
        this.memberRead(e, scope);
        return;
      }
      case 'Call': this.call(e, scope); return;
      case 'MethodCall': {
        this.expr(e.obj, scope, 'use');
        for (const a of e.args) this.expr(a, scope, 'escape');
        const v = this.evalValue(e.obj, scope);
        if (v && v.kind === 'module') {
          const text = `${exprText(e.obj)}:${e.method}`;
          this.refs.push({ kind: 'method', target: v.target, via: v.via, member: e.method, line: e.line, col: e.col, text });
          this.calls.push({ target: v.target, via: v.via, member: e.method, argc: e.args.length + 1,
            multret: isMulti(e.args[e.args.length - 1]), line: e.line, col: e.col, text });
        }
        return;
      }
      case 'Function': this.func(e, scope); return;
      case 'Table': this.table(e, scope); return;
      case 'Binary':
        if (e.op === 'and' || e.op === 'or') { this.markProbe(e.left); this.markProbe(e.right); }
        if ((e.op === '==' || e.op === '~=') && (unwrap(e.left).type === 'Nil' || unwrap(e.right).type === 'Nil')) {
          this.markProbe(e.left); this.markProbe(e.right);
        }
        this.expr(e.left, scope, 'use'); this.expr(e.right, scope, 'use'); return;
      case 'Unary': if (e.op === 'not') this.markProbe(e.operand); this.expr(e.operand, scope, 'use'); return;
      case 'Paren': case 'TypeAssert': this.expr(e.expr, scope, mode); return;
      case 'IfExpr':
        for (const c of e.clauses) { this.markProbe(c.cond); this.expr(c.cond, scope, 'use'); this.expr(c.value, scope, mode); }
        this.expr(e.orelse, scope, mode);
        return;
      case 'InterpString':
        for (const p of e.parts) if (typeof p !== 'string') this.expr(p, scope, 'use');
        return;
      default: return;
    }
  }

  memberRead(e, scope) {
    const base = unwrap(e.obj);
    const key = e.key.value;
    if (base.type === 'Name' && !scope.lookup(base.name)) {
      const lib = STD_LIBS[base.name];
      const libKnown = base.name === 'task' ? !this.info.pure : STD_GLOBALS.has(base.name);
      if (lib && libKnown && e.key.dot && !lib.has(key)) {
        this.libMisses.push({ line: e.line, col: e.col, text: `${base.name}.${key}`, lib: base.name, member: key });
      }
      if (this.info.pure && PURE_MEMBERS[base.name] && PURE_MEMBERS[base.name].has(key)) {
        this.pure.push({ line: e.line, col: e.col, text: `${base.name}.${key}` });
      }
    }
    const v = this.evalValue(e.obj, scope);
    if (v && v.kind === 'module') {
      this.refs.push({ kind: 'index', target: v.target, via: v.via, member: key, line: e.line, col: e.col,
        text: `${exprText(e.obj)}.${key}`, probe: this.probes.has(e) || e.obj.type === 'TypeAssert' || unwrap(e.obj) !== e.obj && containsCast(e.obj) });
    }
  }

  call(e, scope) {
    const callee = unwrap(e.callee);
    if (callee.type === 'Name' && callee.name === 'require' && !scope.lookup('require')) {
      for (const a of e.args) this.expr(a, scope, 'use');
      this.requireCall(e, scope);
      return;
    }
    const fname = this.staticName(callee, scope);
    if (fname === 'type' || fname === 'typeof' || fname === 'rawget') for (const a of e.args) this.markProbe(a);
    const argMode = fname && SAFE_FUNCS.has(fname) ? 'use' : 'escape';
    this.expr(e.callee, scope, 'use');
    e.args.forEach((a, i) => {
      if (i === 0 && (fname === 'setmetatable' || fname === 'rawset')) {
        this.markOpen(a, scope);
        this.expr(a, scope, 'use');
      } else if (i === 1 && fname === 'setmetatable') {
        this.expr(a, scope, 'use');
      } else {
        this.expr(a, scope, argMode);
      }
    });
    const multret = isMulti(e.args[e.args.length - 1]);
    if (callee.type === 'Index' && callee.key.type === 'String') {
      const v = this.evalValue(callee.obj, scope);
      if (v && v.kind === 'module') {
        this.calls.push({ target: v.target, via: v.via, member: callee.key.value, argc: e.args.length, multret,
          line: e.line, col: e.col, text: `${exprText(callee.obj)}.${callee.key.value}` });
      }
    } else {
      const v = this.evalValue(callee, scope);
      if (v && v.kind === 'module') {
        this.calls.push({ target: v.target, via: v.via, member: null, argc: e.args.length, multret,
          line: e.line, col: e.col, text: exprText(callee) });
      }
    }
  }

  requireCall(e, scope) {
    const { root } = this.ctx;
    const rec = { line: e.line, col: e.col, topLevel: this.fnDepth === 0, target: null, error: null,
      builtin: false, text: e.args[0] ? exprText(e.args[0]) : '' };
    this.reqByNode.set(e, rec);
    this.requires.push(rec);
    const a = unwrap(e.args[0]);
    if (!a) { rec.error = 'require() without an argument'; return; }
    if (a.type === 'String') {
      const r = resolveStringRequire(root, this.info.rel, a.value);
      if (r.kind === 'builtin') { rec.builtin = true; return; }
      if (r.kind === 'error') { rec.error = r.message; return; }
      rec.target = r.target;
      if (this.info.node) {
        const t = resolveStringInTree(this.info.node, a.value);
        if (t.error) rec.error = `"${a.value}" resolves on disk to ${r.target} but not in the Roblox instance tree: ${t.error}`;
        else if (t.node && t.node.file && t.node.file !== r.target) {
          rec.error = `"${a.value}" resolves on disk to ${r.target} but in the instance tree to ${t.node.file}`;
        }
      }
      return;
    }
    const v = this.evalValue(a, scope);
    if (!v) return; // dynamic: skipped
    if (v.kind === 'missing') {
      rec.error = `${instPath(v.parent)} has no child "${v.name}" (${v.parent.file || 'folder'})`;
      return;
    }
    if (v.kind === 'inst') {
      const n = v.node;
      if (n.cls === 'ModuleScript' && n.file) { rec.target = n.file; return; }
      if (n.cls === 'ModuleScript' && n.json) { rec.builtin = true; return; }
      if (n.cls === 'Script' || n.cls === 'LocalScript') { rec.error = `${instPath(n)} is a ${n.cls}, not a ModuleScript`; return; }
      if (n.definite && n.cls === 'Folder') { rec.error = `${instPath(n)} is a Folder, not a ModuleScript`; return; }
    }
  }

  table(e, scope) {
    const seen = new Map();
    for (const it of e.items) {
      let key = null;
      if (it.kind === 'named') key = it.key;
      else if (it.kind === 'expr') {
        const k = unwrap(it.key);
        if (k.type === 'String') key = k.value;
        else if (k.type === 'Number') key = `[${k.value}]`;
        this.expr(it.key, scope, 'use');
      }
      if (key !== null) {
        const line = (it.value && it.value.line) || e.line;
        if (seen.has(key)) this.dups.push({ line, message: `table constructor repeats key '${key}' (first at line ${seen.get(key)}); the earlier value is lost` });
        else seen.set(key, line);
      }
      this.expr(it.value, scope, 'escape');
    }
  }

  // Abstract value of an expression: instance in the project tree, missing child, required module, or null.
  evalValue(e, scope, depth = 0) {
    e = unwrap(e);
    if (!e || depth > 40) return null;
    const { project } = this.ctx;
    switch (e.type) {
      case 'Name': {
        const b = scope.lookup(e.name);
        if (b) {
          const v = b.value;
          if (v && v.kind === 'module') return { kind: 'module', target: v.target, via: b };
          return v;
        }
        if (e.name === 'game') return { kind: 'inst', node: project.root };
        if (e.name === 'workspace') {
          const w = project.root.children.get('Workspace');
          return w ? { kind: 'inst', node: w } : null;
        }
        if (e.name === 'script') return this.info.node ? { kind: 'inst', node: this.info.node } : null;
        return null;
      }
      case 'Index': {
        if (e.key.type !== 'String') return null;
        const base = this.evalValue(e.obj, scope, depth + 1);
        if (!base) return null;
        if (base.kind === 'missing') return base;
        if (base.kind !== 'inst') return null;
        return this.step(base.node, e.key.value);
      }
      case 'MethodCall': {
        const base = this.evalValue(e.obj, scope, depth + 1);
        if (!base || base.kind === 'module') return null;
        if (base.kind === 'missing') return base;
        const arg = unwrap(e.args[0]);
        if (!arg || arg.type !== 'String') return null;
        if (e.method === 'GetService' && base.node === project.root) {
          const c = project.root.children.get(arg.value);
          return c ? { kind: 'inst', node: c } : null;
        }
        if (e.method === 'WaitForChild' || (e.method === 'FindFirstChild' && e.args.length === 1)) {
          if (arg.value === 'Parent') return null;
          return this.step(base.node, arg.value);
        }
        return null;
      }
      case 'Call': {
        const rec = this.reqByNode.get(e);
        if (rec && rec.target) return { kind: 'module', target: rec.target, via: null };
        return null;
      }
      default: return null;
    }
  }

  step(node, name) {
    const r = stepChild(node, name);
    if (!r) return null;
    if (r.missing) return { kind: 'missing', parent: r.parent, name: r.name };
    return { kind: 'inst', node: r };
  }
}

// ---------------------------------------------------------------- shapes

function funcInfo(f) {
  return { params: f.params.length, vararg: !!f.isVararg, line: f.line };
}

function addField(fields, name, line, func) {
  let f = fields.get(name);
  if (!f) fields.set(name, (f = { name, line, defs: [] }));
  f.defs.push(func ? funcInfo(func) : null);
}

function finishFields(fields) {
  for (const f of fields.values()) {
    f.callable = f.defs.every((d) => d !== null);
    f.params = f.callable ? Math.max(...f.defs.map((d) => d.params)) : 0;
    f.vararg = f.callable && f.defs.some((d) => d.vararg);
    f.defLine = f.callable ? f.defs[0].line : f.line;
  }
  return fields;
}

function tableShape(items, fieldDefs, scope) {
  const fields = new Map();
  let open = false;
  for (const it of items) {
    let key = null;
    if (it.kind === 'named') key = it.key;
    else if (it.kind === 'expr') {
      const k = unwrap(it.key);
      if (k.type === 'String') key = k.value;
      else if (k.type !== 'Number' && k.type !== 'True' && k.type !== 'False') open = true;
    }
    if (key === null) continue;
    const v = unwrap(it.value);
    let fn = v && v.type === 'Function' ? v : null;
    if (!fn && v && v.type === 'Name') {
      const b = scope.lookup(v.name);
      if (b && b.func && !b.reassigned) fn = b.func;
    }
    addField(fields, key, (it.value && it.value.line) || 0, fn);
  }
  for (const d of fieldDefs) addField(fields, d.name, d.line, d.func);
  return { kind: 'table', open, fields: finishFields(fields) };
}

function shapeOfExpr(e, info, scope) {
  e = unwrap(e);
  if (!e) return { kind: 'unknown' };
  const w = info.walk;
  if (e.type === 'Table') return tableShape(e.items, [], scope);
  if (e.type === 'Function') return { kind: 'function', ...funcInfo(e) };
  if (e.type === 'Call') {
    const rec = w.reqByNode.get(e);
    if (rec) return rec.target ? { kind: 'alias', target: rec.target } : { kind: 'unknown' };
    const callee = unwrap(e.callee);
    if (callee.type === 'Index' && callee.key.type === 'String' && callee.key.value === 'freeze') {
      const o = unwrap(callee.obj);
      if (o.type === 'Name' && o.name === 'table' && !scope.lookup('table')) return shapeOfExpr(e.args[0], info, scope);
    }
    return { kind: 'unknown' };
  }
  if (e.type === 'Name') {
    const b = scope.lookup(e.name);
    if (!b) return { kind: 'unknown' };
    if (b.value && b.value.kind === 'module' && !b.reassigned) return { kind: 'alias', target: b.value.target };
    if (b.reassigned || b.open || b.escapes) return { kind: 'unknown' };
    if (b.init) return tableShape(b.init.items, b.fieldDefs, scope);
    if (b.func) return { kind: 'function', ...funcInfo(b.func) };
  }
  return { kind: 'unknown' };
}

function computeShape(info) {
  if (!info.ast) return { kind: 'unknown' };
  const body = info.ast.body;
  const last = body[body.length - 1];
  if (!last || last.type !== 'Return' || last.values.length !== 1) return { kind: 'unknown' };
  return shapeOfExpr(last.values[0], info, info.walk.chunkScope);
}

// ---------------------------------------------------------------- files

function collect(dir, out) {
  let entries;
  try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { return out; }
  entries.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
  for (const e of entries) {
    if (e.name === 'node_modules' || e.name.startsWith('.')) continue;
    const full = path.join(dir, e.name);
    if (e.isDirectory()) collect(full, out);
    else if (/\.luau?$/.test(e.name)) out.push(full);
  }
  return out;
}

function realmOf(rel) {
  if (rel.startsWith('src/shared/')) return 'shared';
  if (rel.startsWith('src/server/')) return 'server';
  if (rel.startsWith('src/client/')) return 'client';
  if (rel.startsWith('tests/')) return 'test';
  return 'other';
}

export function coreKeyOf(rel) {
  const m = /^src\/shared\/Core\/(.+)\.luau?$/.exec(rel);
  return m ? m[1] : null;
}

export function isPureRel(rel) {
  return rel.startsWith('src/shared/Core/') || rel.startsWith('src/shared/Config/');
}

export function buildIndex(root, opts = {}) {
  const project = loadProject(root, opts.projectFile || 'default.project.json');
  const dirs = opts.dirs || ['src', 'tests'];
  const abs = [];
  for (const d of dirs) collect(path.join(root, d), abs);
  const files = [];
  const byRel = new Map();
  for (const a of abs) {
    const rel = toPosix(path.relative(root, a));
    const source = fs.readFileSync(a, 'latin1');
    const m = /(\.server|\.client)?\.luau?$/.exec(rel);
    const info = {
      rel,
      lines: source.split('\n').length,
      ast: null,
      parseError: null,
      node: project.byFile.get(rel) || null,
      scriptKind: m && m[1] === '.server' ? 'Script' : m && m[1] === '.client' ? 'LocalScript' : 'ModuleScript',
      realm: realmOf(rel),
      pure: isPureRel(rel),
      coreKey: coreKeyOf(rel),
      walk: null,
      shape: null,
    };
    try {
      info.ast = parse(source, rel);
    } catch (e) {
      if (e instanceof LuauSyntaxError) info.parseError = { line: e.line, col: e.col, message: e.message };
      else info.parseError = { line: 0, col: 0, message: `internal parser error: ${e && e.message}` };
    }
    files.push(info);
    byRel.set(rel, info);
  }
  const ctx = { root, project };
  for (const info of files) {
    if (!info.ast) continue;
    const w = new Walker(info, ctx);
    w.run(info.ast);
    info.walk = w;
  }
  for (const info of files) info.shape = info.walk ? computeShape(info) : { kind: 'unknown' };

  function shapeOf(rel) {
    const seen = new Set();
    let cur = rel;
    while (cur && !seen.has(cur)) {
      seen.add(cur);
      const f = byRel.get(cur);
      if (!f || !f.shape) return { kind: 'unknown' };
      if (f.shape.kind !== 'alias') return f.shape;
      cur = f.shape.target;
    }
    return { kind: 'unknown' };
  }

  return { root, project, files, byRel, shapeOf };
}
