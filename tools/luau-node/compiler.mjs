// compiler.mjs (E) — compiles the AST of HEADLESS_FRAME 3.2 to JavaScript.
//
// One emitter, two modes: sync (Lua functions -> plain JS functions) and co (Lua functions -> generator
// functions flagged $gen, every call through `yield*`). The emitted code keeps every Lua line on the same
// JS line, so V8 stack positions of a chunk compiled with filename "@@luau/<id>" are exact Lua lines.
//
// Output: { code, names } where code evaluates to `function($H) -> mainFunction` and names[i] is the Lua
// debug name of JS function `$f<i>` (names[0] = main chunk = null).

const HELPERS = '$ix,$si,$fs,$fn,$add,$sub,$mul,$div,$mod,$pow,$idiv,$unm,$cc,$eq,$lt,$le,$gt,$ge,$len,$not,$tr,$1,$r,$ta,$th,$tm,$P,$PM,$tos,$iter,$fornum,$S,$run,$G,$E,$gg,$gs';
const ARITH = { '+': '$add', '-': '$sub', '*': '$mul', '/': '$div', '//': '$idiv', '%': '$mod', '^': '$pow', '..': '$cc' };
const CMP = { '==': '$eq', '<': '$lt', '<=': '$le', '>': '$gt', '>=': '$ge' };

const stmtsOf = (b) => (Array.isArray(b) ? b : b && Array.isArray(b.body) ? b.body : []);
const isMulti = (n) => n && (n.type === 'Call' || n.type === 'MethodCall' || n.type === 'Vararg');
const js = (s) => JSON.stringify(s);

function numLit(v) {
  if (v !== v) return '(0/0)';
  if (v === Infinity) return 'Infinity';
  if (v === -Infinity) return '(-Infinity)';
  if (Object.is(v, -0)) return '(-0)';
  return v < 0 ? `(${v})` : String(v);
}

class FnCtx {
  constructor(isVararg) { this.isVararg = isVararg; this.temps = new Set(); this.mdepth = 0; this.loops = []; }
}

class Emitter {
  constructor(co) {
    this.co = co;
    this.parts = [];
    this.line = 1;
    this.names = [null];
    this.uid = 0;
    this.scope = null;
    this.fn = null;
  }
  w(s) { this.parts.push(s); }
  at(n) {
    if (n && typeof n.line === 'number' && n.line > this.line) {
      this.parts.push('\n'.repeat(n.line - this.line));
      this.line = n.line;
    }
  }
  newId(name) { return `${name}$${++this.uid}`; }
  push(hoist = null) { this.scope = { vars: new Map(), parent: this.scope, hoist }; }
  pop() { this.scope = this.scope.parent; }
  bind(name, jsName) { this.scope.vars.set(name, jsName); }
  lookup(name) {
    for (let s = this.scope; s; s = s.parent) { const v = s.vars.get(name); if (v !== undefined) return v; }
    return null;
  }
  temp(name) { this.fn.temps.add(name); return name; }
  /** wrap an op that may return $S (pending metamethod) in --co mode */
  pw(inner) {
    if (!this.co) { inner(); return; }
    this.temp('$x');
    this.w('(($x = ');
    inner();
    this.w(') === $S ? (yield* $run()) : $x)');
  }

  // ---------------------------------------------------------------- chunk / functions
  chunk(ast) {
    this.fn = new FnCtx(true);
    this.push();
    this.w(`(function($H){const {${HELPERS}} = $H; return ${this.co ? '$G(function*' : '(function'} $f0(...$va) {`);
    const slot = this.parts.length; this.w('');
    this.block(stmtsOf(ast.body));
    this.parts[slot] = this.tempDecl();
    this.w('\n});})');
    this.pop();
  }
  tempDecl() { return this.fn.temps.size ? `let ${[...this.fn.temps].join(', ')};` : ''; }
  func(f, hint) {
    const idx = this.names.length;
    this.names.push(f.name || hint || null);
    const savedFn = this.fn;
    this.fn = new FnCtx(!!f.isVararg);
    this.push();
    const params = (f.params || []).map((p) => { const j = this.newId(p); this.bind(p, j); return j; });
    if (f.isVararg) params.push('...$va');
    this.w(this.co ? `$G(function* $f${idx}(${params.join(', ')}) {` : `(function $f${idx}(${params.join(', ')}) {`);
    const slot = this.parts.length; this.w('');
    this.block(stmtsOf(f.body));
    this.parts[slot] = this.tempDecl();
    this.w('})');
    this.pop();
    this.fn = savedFn;
  }

  // ---------------------------------------------------------------- statements
  block(stmts) { for (const s of stmts) this.stmt(s); }
  scoped(stmts) { this.push(); this.block(stmtsOf(stmts)); this.pop(); }
  hoistList() { return this.scope.hoist; }
  declLet(jsNames) {
    // `let a, b` normally; inside a repeat body top level the names are hoisted (declared by the loop)
    const h = this.hoistList();
    if (h) { h.push(...jsNames); return ''; }
    return 'let ';
  }

  stmt(s) {
    this.at(s);
    switch (s.type) {
      case 'Local': return this.local(s);
      case 'Assign': return this.assign(s);
      case 'CompoundAssign': return this.compound(s);
      case 'CallStmt': this.callMulti(s.call); this.w(';'); return;
      case 'Do': this.w('{'); this.scoped(s.body); this.w('}'); return;
      case 'While': {
        this.w('while ('); this.cond(s.cond); this.w(') {');
        this.fn.loops.push({ kind: 'while' });
        this.scoped(s.body);
        this.fn.loops.pop();
        this.w('}');
        return;
      }
      case 'Repeat': return this.repeat(s);
      case 'If': {
        s.clauses.forEach((c, i) => {
          if (i) { this.at(c.cond); this.w(' else if ('); } else this.w('if (');
          this.cond(c.cond);
          this.w(') {');
          this.scoped(c.body);
          this.w('}');
        });
        if (s.orelse) { this.w(' else {'); this.scoped(s.orelse); this.w('}'); }
        return;
      }
      case 'NumericFor': return this.numericFor(s);
      case 'GenericFor': return this.genericFor(s);
      case 'FunctionStmt': return this.functionStmt(s);
      case 'LocalFunction': {
        const j = this.newId(s.name);
        this.bind(s.name, j);
        this.w(`${this.declLet([j])}${j} = `);
        this.func(s.func, s.name);
        this.w(';');
        return;
      }
      case 'Return': return this.ret(s);
      case 'Break': this.w('break;'); return;
      case 'Continue': {
        const l = this.fn.loops[this.fn.loops.length - 1];
        if (l && l.kind === 'repeat') { l.used = true; this.w(`break ${l.label};`); } else this.w('continue;');
        return;
      }
      case 'TypeAlias': return;
      default: throw new Error(`compiler: unknown statement ${s.type}`);
    }
  }

  local(s) {
    const { names, values } = s;
    if (values.length === 0) {
      const jn = names.map((n) => this.newId(n));
      const kw = this.declLet(jn);
      this.w(kw ? `let ${jn.join(', ')};` : jn.map((j) => `${j} = undefined;`).join(' '));
      jn.forEach((j, i) => this.bind(names[i], j));
      return;
    }
    if (names.length === 1 && values.length === 1) {
      const j = this.newId(names[0]);
      this.w(`${this.declLet([j])}${j} = `);
      if (values[0].type === 'Function') this.func(values[0], names[0]); else this.expr1(values[0]);
      this.w(';');
      this.bind(names[0], j);
      return;
    }
    const tmps = this.evalList(values, names.length);
    const jn = names.map((n) => this.newId(n));
    const kw = this.declLet(jn);
    this.w(kw + jn.map((j, i) => `${j} = ${tmps.get(i)}`).join(', ') + ';');
    jn.forEach((j, i) => this.bind(names[i], j));
  }
  /** evaluates an expression list into `let` temps; returns an accessor for value i (i < want) */
  evalList(values, want) {
    const names = [];
    this.w('let ');
    values.forEach((v, i) => {
      if (i) this.w(', ');
      const t = `$T${++this.uid}`;
      names.push(t);
      this.w(`${t} = `);
      if (i === values.length - 1 && isMulti(v) && want > values.length) this.multiArr(v);
      else this.expr1(v);
    });
    this.w('; ');
    const last = values.length - 1;
    const multiLast = isMulti(values[last]) && want > values.length;
    return {
      get: (i) => {
        if (i < last || (i === last && !multiLast)) return names[i];
        if (multiLast && i >= last) return `${names[last]}[${i - last}]`;
        return 'undefined';
      },
    };
  }

  target(t) { // returns a writer for assigning value code; evaluates obj/key into temps now
    if (t.type === 'Name') {
      const j = this.lookup(t.name);
      if (j) return (val) => { this.w(`${j} = `); val(); this.w(';'); };
      return (val) => { this.w(`$gs(${js(t.name)}, `); val(); this.w(');'); };
    }
    if (t.type === 'Index') {
      const o = `$T${++this.uid}`, k = `$T${++this.uid}`;
      this.w(`const ${o} = `); this.expr1(t.obj); this.w(`, ${k} = `); this.expr1(t.key); this.w('; ');
      return (val) => this.setIndexStmt(() => this.w(o), () => this.w(k), val);
    }
    throw new Error(`compiler: cannot assign to ${t.type}`);
  }
  setIndexStmt(obj, key, val) {
    if (this.co) this.w('if ($si(');
    else this.w('$si(');
    obj(); this.w(', '); key(); this.w(', '); val();
    this.w(this.co ? ') === $S) yield* $run();' : ');');
  }
  assign(s) {
    const { targets, values } = s;
    if (targets.length === 1 && values.length === 1) {
      const t = targets[0];
      const val = () => (values[0].type === 'Function' ? this.func(values[0], t.type === 'Name' ? t.name : null) : this.expr1(values[0]));
      if (t.type === 'Name') {
        const j = this.lookup(t.name);
        if (j) { this.w(`${j} = `); val(); this.w(';'); } else { this.w(`$gs(${js(t.name)}, `); val(); this.w(');'); }
        return;
      }
      this.setIndexStmt(() => this.expr1(t.obj), () => this.expr1(t.key), val);
      return;
    }
    this.w('{ ');
    const writers = targets.map((t) => this.target(t));
    const tmps = this.evalList(values, targets.length);
    writers.forEach((wr, i) => wr(() => this.w(tmps.get(i))));
    this.w(' }');
  }
  compound(s) {
    const op = ARITH[s.op];
    if (!op) throw new Error(`compiler: bad compound op ${s.op}`);
    const t = s.target;
    const apply = (get) => this.pw(() => { this.w(`${op}(`); get(); this.w(', '); this.expr1(s.value); this.w(')'); });
    if (t.type === 'Name') {
      const j = this.lookup(t.name);
      if (j) { this.w(`${j} = `); apply(() => this.w(j)); this.w(';'); return; }
      this.w(`$gs(${js(t.name)}, `); apply(() => this.w(`$gg(${js(t.name)})`)); this.w(');');
      return;
    }
    const o = `$T${++this.uid}`, k = `$T${++this.uid}`;
    this.w(`{ const ${o} = `); this.expr1(t.obj); this.w(`, ${k} = `); this.expr1(t.key); this.w('; ');
    this.setIndexStmt(() => this.w(o), () => this.w(k), () => apply(() => this.pw(() => this.w(`$ix(${o}, ${k})`))));
    this.w(' }');
  }
  repeat(s) {
    const label = `$c${++this.uid}`;
    const loop = { kind: 'repeat', label, used: false };
    this.w('for (;;) {');
    const declSlot = this.parts.length; this.w('');
    const labelSlot = this.parts.length; this.w(`${label}: {`);
    const hoist = [];
    this.fn.loops.push(loop);
    this.push(hoist);
    this.block(stmtsOf(s.body));
    this.fn.loops.pop();
    this.w('} if (');
    this.cond(s.cond);
    this.w(') break; }');
    this.pop();
    this.parts[declSlot] = hoist.length ? `let ${hoist.join(', ')}; ` : '';
    if (!loop.used) this.parts[labelSlot] = '{';
  }
  numericFor(s) {
    const n = ++this.uid;
    const i = `$n${n}`, l = `$l${n}`, st = `$s${n}`;
    this.w(`for (let ${i} = $fornum(`); this.expr1(s.start); this.w(`, 1), ${l} = $fornum(`); this.expr1(s.limit); this.w(', 2)');
    let cond, inc;
    const step = s.step;
    if (!step) { cond = `${i} <= ${l}`; inc = `${i}++`; }
    else if (step.type === 'Number' && step.value > 0) { this.w(`, ${st} = ${numLit(step.value)}`); cond = `${i} <= ${l}`; inc = `${i} += ${st}`; }
    else if (step.type === 'Unary' && step.op === '-' && step.operand.type === 'Number' && step.operand.value > 0) {
      this.w(`, ${st} = ${numLit(-step.operand.value)}`); cond = `${i} >= ${l}`; inc = `${i} += ${st}`;
    } else {
      this.w(`, ${st} = $fornum(`); this.expr1(step); this.w(', 3)');
      cond = `(${st} > 0 ? ${i} <= ${l} : ${i} >= ${l})`; inc = `${i} += ${st}`;
    }
    this.w(`; ${cond}; ${inc}) {`);
    this.fn.loops.push({ kind: 'for' });
    this.push();
    const v = this.newId(s.name);
    this.bind(s.name, v);
    this.w(`let ${v} = ${i};`);
    this.block(stmtsOf(s.body));
    this.pop();
    this.fn.loops.pop();
    this.w('}');
  }
  genericFor(s) {
    const I = `$I${++this.uid}`;
    this.w(`for (const ${I} = $iter(`);
    this.args(s.exprs);
    this.w(this.co ? `);;) { if (!(${I}.g ? (yield* ${I}.nextg()) : ${I}.next())) break; ` : `);;) { if (!${I}.next()) break; `);
    this.fn.loops.push({ kind: 'for' });
    this.push();
    const jn = s.names.map((nm, k) => {
      const j = this.newId(nm);
      return `${j} = ${k === 0 ? `${I}.k` : k === 1 ? `${I}.v` : `${I}.r[${k}]`}`;
    });
    this.w(`let ${jn.join(', ')};`);
    s.names.forEach((nm, k) => this.bind(nm, jn[k].split(' = ')[0]));
    this.block(stmtsOf(s.body));
    this.pop();
    this.fn.loops.pop();
    this.w('}');
  }
  functionStmt(s) {
    const t = s.target;
    if (t.type === 'Name') {
      const j = this.lookup(t.name);
      if (j) { this.w(`${j} = `); this.func(s.func, t.name); this.w(';'); }
      else { this.w(`$gs(${js(t.name)}, `); this.func(s.func, t.name); this.w(');'); }
      return;
    }
    const hint = t.key && t.key.type === 'String' ? t.key.value : null;
    this.setIndexStmt(() => this.expr1(t.obj), () => this.expr1(t.key), () => this.func(s.func, hint));
  }
  ret(s) {
    const vs = s.values;
    if (vs.length) this.at(vs[0]);
    if (vs.length === 0) { this.w('return;'); return; }
    if (vs.length === 1 && isMulti(vs[0])) {
      this.w('return ');
      if (vs[0].type === 'Vararg') this.w('$va'); else this.callMulti(vs[0]);
      this.w(';');
      return;
    }
    this.w('return [');
    this.args(vs);
    this.w('];');
  }

  // ---------------------------------------------------------------- expressions
  /** comma-separated JS values; a final multi-value expression is spread */
  args(list) {
    list.forEach((a, i) => {
      if (i) this.w(', ');
      if (i === list.length - 1 && isMulti(a)) {
        if (a.type === 'Vararg') this.w('...$va');
        else { this.w('...$r('); this.callMulti(a); this.w(')'); }
      } else this.expr1(a);
    });
  }
  /** multi-value expression as an array (never undefined) */
  multiArr(n) {
    if (n.type === 'Vararg') this.w('$va');
    else { this.w('$r('); this.callMulti(n); this.w(')'); }
  }
  callMulti(n) {
    this.at(n);
    if (n.type === 'Call') {
      this.w(this.co ? '(yield* $fn(' : '$fs(');
      this.expr1(n.callee);
      this.w(')(');
      this.args(n.args);
      this.w(this.co ? '))' : ')');
      return;
    }
    if (n.type !== 'MethodCall') throw new Error(`compiler: not a call: ${n.type}`);
    const m = this.temp(`$m${this.fn.mdepth}`);
    this.fn.mdepth++;
    const mname = js(n.method);
    if (this.co) {
      this.w('(yield* $fn(');
      this.pw(() => { this.w(`$ix(${m} = `); this.expr1(n.obj); this.w(`, ${mname})`); });
      this.w(`, ${mname}, ${m})(${m}`);
    } else {
      this.w(`$fs($ix(${m} = `); this.expr1(n.obj); this.w(`, ${mname}), ${mname}, ${m})(${m}`);
    }
    if (n.args.length) { this.w(', '); this.args(n.args); }
    this.w(this.co ? '))' : ')');
    this.fn.mdepth--;
  }
  /** boolean JS condition */
  cond(n) {
    this.at(n);
    switch (n.type) {
      case 'True': this.w('true'); return;
      case 'False': case 'Nil': this.w('false'); return;
      case 'Paren': case 'TypeAssert': if (!isMulti(n.expr)) { this.cond(n.expr); return; } break;
      case 'Unary': if (n.op === 'not') { this.w('!('); this.cond(n.operand); this.w(')'); return; } break;
      case 'Binary':
        if (n.op === 'and' || n.op === 'or') {
          this.w('('); this.cond(n.left); this.w(n.op === 'and' ? ' && ' : ' || '); this.cond(n.right); this.w(')');
          return;
        }
        if (CMP[n.op] || n.op === '~=') { this.expr1(n); return; }
        break;
    }
    this.w('$tr('); this.expr1(n); this.w(')');
  }
  expr1(n) {
    this.at(n);
    switch (n.type) {
      case 'Nil': this.w('undefined'); return;
      case 'True': this.w('true'); return;
      case 'False': this.w('false'); return;
      case 'Number': this.w(numLit(n.value)); return;
      case 'String': this.w(js(n.value)); return;
      case 'Vararg': this.w('$va[0]'); return;
      case 'Function': this.func(n, null); return;
      case 'Paren': case 'TypeAssert': this.expr1(n.expr); return;
      case 'Name': {
        const j = this.lookup(n.name);
        this.w(j ? j : `$gg(${js(n.name)})`);
        return;
      }
      case 'Index':
        this.pw(() => { this.w('$ix('); this.expr1(n.obj); this.w(', '); this.expr1(n.key); this.w(')'); });
        return;
      case 'Call': case 'MethodCall':
        this.w('$1('); this.callMulti(n); this.w(')');
        return;
      case 'InterpString': {
        this.w('(""');
        for (const p of n.parts) {
          if (typeof p === 'string') { if (p !== '') this.w(` + ${js(p)}`); continue; }
          this.w(' + ');
          this.pw(() => { this.w('$tos('); this.expr1(p); this.w(')'); });
        }
        this.w(')');
        return;
      }
      case 'Table': return this.table(n);
      case 'IfExpr': {
        this.w('(');
        for (const c of n.clauses) { this.cond(c.cond); this.w(' ? '); this.expr1(c.value); this.w(' : '); }
        this.expr1(n.orelse);
        this.w(')');
        return;
      }
      case 'Unary': {
        if (n.op === 'not') { this.w('$not('); this.expr1(n.operand); this.w(')'); return; }
        if (n.op === '-') {
          if (n.operand.type === 'Number') { this.w(numLit(-n.operand.value)); return; }
          this.pw(() => { this.w('$unm('); this.expr1(n.operand); this.w(')'); });
          return;
        }
        if (n.op === '#') { this.pw(() => { this.w('$len('); this.expr1(n.operand); this.w(')'); }); return; }
        throw new Error(`compiler: bad unary ${n.op}`);
      }
      case 'Binary': {
        const op = n.op;
        if (op === 'and' || op === 'or') {
          this.temp('$t');
          this.w('(($t = '); this.expr1(n.left);
          this.w(op === 'and' ? ') === undefined || $t === false ? $t : ' : ') === undefined || $t === false ? ');
          this.expr1(n.right);
          this.w(op === 'and' ? ')' : ' : $t)');
          return;
        }
        const f = ARITH[op] || CMP[op] || (op === '~=' ? '$eq' : null);
        if (!f) throw new Error(`compiler: bad binary ${op}`);
        if (op === '~=') this.w('!');
        this.pw(() => { this.w(`${f}(`); this.expr1(n.left); this.w(', '); this.expr1(n.right); this.w(')'); });
        return;
      }
      default: throw new Error(`compiler: unknown expression ${n.type}`);
    }
  }
  table(n) {
    const items = n.items || [];
    if (items.length === 0) { this.w('$ta([])'); return; }
    const allPos = items.every((it) => it.kind === 'pos');
    const nonePos = items.every((it) => it.kind !== 'pos');
    const keyOf = (it) => { if (it.kind === 'named') this.w(js(it.key)); else this.expr1(it.key); };
    const val = (it) => {
      if (it.value.type === 'Function') this.func(it.value, it.kind === 'named' ? it.key : null); else this.expr1(it.value);
    };
    if (allPos) { this.w('$ta(['); this.args(items.map((it) => it.value)); this.w('])'); return; }
    if (nonePos) {
      this.w('$th([');
      items.forEach((it, i) => { if (i) this.w(', '); keyOf(it); this.w(', '); val(it); });
      this.w('])');
      return;
    }
    this.w('$tm([');
    items.forEach((it, i) => {
      if (i) this.w(', ');
      if (it.kind === 'pos') {
        if (i === items.length - 1 && isMulti(it.value)) { this.w('$PM, '); this.multiArr(it.value); }
        else { this.w('$P, '); val(it); }
      } else { keyOf(it); this.w(', '); val(it); }
    });
    this.w('])');
  }
}

/** Compiles a Chunk AST. Returns { code, names }. */
export function compileAst(ast, { co = false } = {}) {
  const e = new Emitter(!!co);
  e.chunk(ast);
  return { code: e.parts.join(''), names: e.names };
}
