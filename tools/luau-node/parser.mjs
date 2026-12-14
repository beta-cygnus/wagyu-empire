// Luau parser (HEADLESS_FRAME 3.2). Zero dependencies.
// parse(source, chunkName) -> Chunk AST (see AST.md); throws LuauSyntaxError { message, line, col, chunkName }.
// Type annotations are parsed fully and discarded.
import { tokenize, LuauSyntaxError } from './lexer.mjs';

export { tokenize, LuauSyntaxError };

export function parse(source, chunkName = '?') {
  return new Parser(source, chunkName).parseChunk();
}

// Binary operator priorities [left, right] (Lua 5.1 / Luau).
const BINARY = {
  'or': [1, 1], 'and': [2, 2],
  '<': [3, 3], '>': [3, 3], '<=': [3, 3], '>=': [3, 3], '~=': [3, 3], '==': [3, 3],
  '..': [5, 4],
  '+': [6, 6], '-': [6, 6],
  '*': [7, 7], '/': [7, 7], '//': [7, 7], '%': [7, 7],
  '^': [10, 9],
};
const UNARY_PRIORITY = 8;
const COMPOUND = { '+=': '+', '-=': '-', '*=': '*', '/=': '/', '//=': '//', '%=': '%', '^=': '^', '..=': '..' };
const ATTRIBUTES = new Set(['native', 'checked', 'deprecated']);
const RECURSION_LIMIT = 1000;

class Parser {
  constructor(source, chunkName) {
    this.chunkName = chunkName;
    this.toks = tokenize(source, chunkName);
    this.p = 0;
    this.depth = 0;
    this.varargStack = [true];
  }

  // ---------------------------------------------------------------- token helpers
  get t() { return this.toks[this.p]; }
  peek(k = 1) { return this.toks[Math.min(this.p + k, this.toks.length - 1)]; }
  next() {
    const t = this.toks[this.p];
    if (t.k !== 'eof') this.p++;
    return t;
  }
  prev() { return this.toks[this.p - 1]; }
  is(v, t = this.t) { return (t.k === 'op' || t.k === 'kw') && t.v === v; }
  isName(v, t = this.t) { return t.k === 'name' && (v === undefined || t.v === v); }
  accept(v) { return this.is(v) ? this.next() : null; }

  desc(t) {
    switch (t.k) {
      case 'eof': return '<eof>';
      case 'str': return 'string';
      case 'num': return `'${t.v}'`;
      case 'istr_simple': case 'istr_begin': case 'istr_mid': case 'istr_end': return 'interpolated string';
      default: return `'${t.v}'`;
    }
  }
  fail(msg, at = this.t) {
    throw new LuauSyntaxError(msg, at.line, at.col, this.chunkName);
  }
  expect(v, context) {
    if (this.is(v)) return this.next();
    this.fail(`Expected '${v}'${context ? ` when parsing ${context}` : ''}, got ${this.desc(this.t)}`);
  }
  expectMatch(close, open, openTok) {
    if (this.is(close)) return this.next();
    const where = openTok.line === this.t.line ? `column ${openTok.col}` : `line ${openTok.line}`;
    this.fail(`Expected '${close}' (to close '${open}' at ${where}), got ${this.desc(this.t)}`);
  }
  expectName(context) {
    if (this.t.k === 'name') return this.next();
    this.fail(`Expected identifier${context ? ` when parsing ${context}` : ''}, got ${this.desc(this.t)}`);
  }
  enter() {
    if (++this.depth > RECURSION_LIMIT) {
      this.fail('Exceeded allowed recursion depth; simplify your expression to make the code compile');
    }
  }
  leave() { this.depth--; }
  node(type, at, props) {
    return { type, line: at.line, col: at.col, ...props };
  }

  // ---------------------------------------------------------------- blocks and statements
  parseChunk() {
    const body = this.parseBlock();
    if (this.t.k !== 'eof') this.fail(`Expected <eof>, got ${this.desc(this.t)}`);
    return { type: 'Chunk', line: 1, col: 1, body };
  }

  blockFollow() {
    const t = this.t;
    return t.k === 'eof' || (t.k === 'kw' && (t.v === 'end' || t.v === 'else' || t.v === 'elseif' || t.v === 'until'));
  }

  parseBlock() {
    this.enter();
    const body = [];
    while (!this.blockFollow()) {
      const st = this.parseStat();
      body.push(st);
      this.accept(';');
      if (st.type === 'Return' || st.type === 'Break' || st.type === 'Continue') break;
    }
    this.leave();
    return body;
  }

  parseStat() {
    const t = this.t;
    if (t.k === 'kw') {
      switch (t.v) {
        case 'if': return this.parseIf();
        case 'while': {
          this.next();
          const cond = this.parseExpr();
          this.expect('do', 'while loop');
          const body = this.parseBlock();
          this.expectMatch('end', 'while', t);
          return this.node('While', t, { cond, body });
        }
        case 'do': {
          this.next();
          const body = this.parseBlock();
          this.expectMatch('end', 'do', t);
          return this.node('Do', t, { body });
        }
        case 'for': return this.parseFor();
        case 'repeat': {
          this.next();
          const body = this.parseBlock();
          this.expectMatch('until', 'repeat', t);
          const cond = this.parseExpr();
          return this.node('Repeat', t, { body, cond });
        }
        case 'function': return this.parseFunctionStat(t, []);
        case 'local': return this.parseLocal(t, []);
        case 'return': {
          this.next();
          const values = this.blockFollow() || this.is(';') ? [] : this.parseExprList();
          return this.node('Return', t, { values });
        }
        case 'break':
          this.next();
          return this.node('Break', t, {});
        default:
          break;
      }
    }
    if (this.is('@')) {
      const attributes = this.parseAttributes();
      if (this.is('function')) return this.parseFunctionStat(t, attributes);
      if (this.is('local') && this.is('function', this.peek())) return this.parseLocal(t, attributes);
      this.fail(`Expected 'function' declaration after attribute, got ${this.desc(this.t)}`);
    }
    // expression statement: call, assignment, compound assignment or contextual keyword
    const expr = this.parsePrimaryExpr();
    if (this.is(',') || this.is('=')) return this.parseAssignment(expr, t);
    const cur = this.t;
    if (cur.k === 'op' && COMPOUND[cur.v]) {
      this.checkAssignable(expr);
      this.next();
      const value = this.parseExpr();
      return this.node('CompoundAssign', t, { op: COMPOUND[cur.v], target: expr, value });
    }
    if (expr.type === 'Call' || expr.type === 'MethodCall') return this.node('CallStmt', t, { call: expr });
    if (expr.type === 'Name' && t === this.prev()) {
      if (expr.name === 'type' && (this.t.k === 'name' || this.is('function'))) return this.parseTypeAlias(t, false);
      if (expr.name === 'export' && this.isName('type')
        && (this.peek().k === 'name' || this.is('function', this.peek()))) {
        this.next();
        return this.parseTypeAlias(t, true);
      }
      if (expr.name === 'continue') return this.node('Continue', t, {});
    }
    this.fail('Incomplete statement: expected assignment or a function call', t);
  }

  parseIf() {
    const ifTok = this.next();
    const clauses = [];
    let cond = this.parseExpr();
    this.expect('then', 'if statement');
    clauses.push({ cond, body: this.parseBlock() });
    let orelse = null;
    for (;;) {
      if (this.accept('elseif')) {
        cond = this.parseExpr();
        this.expect('then', 'if statement');
        clauses.push({ cond, body: this.parseBlock() });
        continue;
      }
      if (this.accept('else')) orelse = this.parseBlock();
      break;
    }
    this.expectMatch('end', 'if', ifTok);
    return this.node('If', ifTok, { clauses, orelse });
  }

  parseFor() {
    const forTok = this.next();
    const first = this.expectName('for loop').v;
    if (this.accept(':')) this.parseType();
    if (this.accept('=')) {
      const start = this.parseExpr();
      this.expect(',', 'index range');
      const limit = this.parseExpr();
      const step = this.accept(',') ? this.parseExpr() : null;
      this.expect('do', 'for loop');
      const body = this.parseBlock();
      this.expectMatch('end', 'for', forTok);
      return this.node('NumericFor', forTok, { name: first, start, limit, step, body });
    }
    const names = [first];
    while (this.accept(',')) {
      names.push(this.expectName('for loop').v);
      if (this.accept(':')) this.parseType();
    }
    this.expect('in', 'for loop');
    const exprs = this.parseExprList();
    this.expect('do', 'for loop');
    const body = this.parseBlock();
    this.expectMatch('end', 'for', forTok);
    return this.node('GenericFor', forTok, { names, exprs, body });
  }

  parseFunctionStat(startTok, attributes) {
    const fnTok = this.expect('function');
    const n0 = this.expectName('function name');
    let target = this.node('Name', n0, { name: n0.v });
    let last = n0.v;
    let isMethod = false;
    for (;;) {
      if (this.accept('.')) {
        const k = this.expectName('function name');
        target = this.node('Index', target, { obj: target, key: this.node('String', k, { value: k.v, dot: true }) });
        last = k.v;
        continue;
      }
      if (this.accept(':')) {
        const k = this.expectName('method name');
        target = this.node('Index', target, { obj: target, key: this.node('String', k, { value: k.v, dot: true }) });
        last = k.v;
        isMethod = true;
      }
      break;
    }
    const func = this.parseFunctionBody(fnTok, last, attributes, isMethod);
    return this.node('FunctionStmt', startTok, { target, isMethod, func });
  }

  parseLocal(startTok, attributes) {
    this.expect('local');
    if (this.is('function')) {
      const fnTok = this.next();
      const name = this.expectName('local function').v;
      const func = this.parseFunctionBody(fnTok, name, attributes, false);
      return this.node('LocalFunction', startTok, { name, func });
    }
    const names = [];
    do {
      names.push(this.expectName('local').v);
      if (this.accept(':')) this.parseType();
    } while (this.accept(','));
    const values = this.accept('=') ? this.parseExprList() : [];
    values.forEach((v, i) => {
      if (v.type === 'Function' && v.name === null && i < names.length) v.name = names[i];
    });
    return this.node('Local', startTok, { names, values });
  }

  checkAssignable(e) {
    if (e.type !== 'Name' && e.type !== 'Index') this.fail('Assigned expression must be a variable or a field', e);
  }

  parseAssignment(first, startTok) {
    this.checkAssignable(first);
    const targets = [first];
    while (this.accept(',')) {
      const e = this.parsePrimaryExpr();
      this.checkAssignable(e);
      targets.push(e);
    }
    this.expect('=', 'assignment');
    const values = this.parseExprList();
    values.forEach((v, i) => {
      const tg = targets[i];
      if (v.type === 'Function' && v.name === null && tg) {
        if (tg.type === 'Name') v.name = tg.name;
        else if (tg.key.type === 'String' && tg.key.dot) v.name = tg.key.value;
      }
    });
    return this.node('Assign', startTok, { targets, values });
  }

  parseTypeAlias(startTok, exported) {
    if (this.is('function')) {
      const fnTok = this.next();
      const name = this.expectName('type function').v;
      this.parseFunctionBody(fnTok, name, [], false);
      return this.node('TypeAlias', startTok, { name, exported, typeFunction: true });
    }
    const name = this.expectName('type name').v;
    if (this.is('<')) this.parseGenericList(true);
    this.expect('=', 'type alias');
    this.parseType();
    return this.node('TypeAlias', startTok, { name, exported, typeFunction: false });
  }

  parseAttributes() {
    const attrs = [];
    while (this.is('@')) {
      const at = this.next();
      if (this.is('[')) {
        // parameterized attribute list: @[name, name(args), name{...}]
        const open = this.next();
        do {
          const nm = this.expectName('attribute');
          if (!ATTRIBUTES.has(nm.v)) this.fail(`Invalid attribute '@${nm.v}'`, nm);
          attrs.push(nm.v);
          if (this.is('(') || this.is('{') || this.t.k === 'str') this.parseCallArgs();
        } while (this.accept(','));
        this.expectMatch(']', '[', open);
        continue;
      }
      const nm = this.t;
      if (nm.k !== 'name' || nm.pos !== at.end) this.fail(`Expected attribute name after '@', got ${this.desc(nm)}`);
      this.next();
      if (!ATTRIBUTES.has(nm.v)) this.fail(`Invalid attribute '@${nm.v}'`, at);
      attrs.push(nm.v);
    }
    return attrs;
  }

  // fnTok: the 'function' token. Parses [generics] (params) [: ret] block end.
  parseFunctionBody(fnTok, name, attributes, isMethod) {
    if (this.is('<')) this.parseGenericList(false);
    const open = this.expect('(', 'function');
    const params = isMethod ? ['self'] : [];
    let isVararg = false;
    if (!this.is(')')) {
      for (;;) {
        if (this.accept('...')) {
          isVararg = true;
          if (this.accept(':')) this.parseVariadicAnnotation();
          break;
        }
        params.push(this.expectName('function parameter').v);
        if (this.accept(':')) this.parseType();
        if (!this.accept(',')) break;
      }
    }
    this.expectMatch(')', '(', open);
    if (this.accept(':')) this.parseTypeOrPack();
    this.varargStack.push(isVararg);
    const body = this.parseBlock();
    this.varargStack.pop();
    const endTok = this.expectMatch('end', 'function', fnTok);
    return this.node('Function', fnTok, { params, isVararg, body, name, attributes, endLine: endTok.line });
  }

  // ---------------------------------------------------------------- expressions
  parseExprList() {
    const list = [this.parseExpr()];
    while (this.accept(',')) list.push(this.parseExpr());
    return list;
  }

  parseExpr(limit = 0) {
    this.enter();
    const t = this.t;
    let left;
    if (this.is('not') || this.is('-') || this.is('#')) {
      this.next();
      const operand = this.parseExpr(UNARY_PRIORITY);
      left = this.node('Unary', t, { op: t.v, operand });
    } else {
      left = this.parseAssertionExpr();
    }
    for (;;) {
      const op = this.t;
      if (op.k !== 'op' && op.k !== 'kw') break;
      const pri = BINARY[op.v];
      if (!pri || pri[0] <= limit) break;
      this.next();
      const right = this.parseExpr(pri[1]);
      left = this.node('Binary', left, { op: op.v, left, right });
    }
    this.leave();
    return left;
  }

  parseAssertionExpr() {
    const e = this.parseSimpleExpr();
    if (this.accept('::')) {
      this.parseType();
      return this.node('TypeAssert', e, { expr: e });
    }
    return e;
  }

  parseSimpleExpr() {
    const t = this.t;
    switch (t.k) {
      case 'num': this.next(); return this.node('Number', t, { value: t.v });
      case 'str': this.next(); return this.node('String', t, { value: t.v });
      case 'istr_simple': this.next(); return this.node('InterpString', t, { parts: [t.v] });
      case 'istr_begin': return this.parseInterpString();
      case 'kw':
        switch (t.v) {
          case 'nil': this.next(); return this.node('Nil', t, {});
          case 'true': this.next(); return this.node('True', t, {});
          case 'false': this.next(); return this.node('False', t, {});
          case 'function': return this.parseFunctionBody(this.next(), null, [], false);
          case 'if': return this.parseIfExpr();
          default: break;
        }
        break;
      case 'op':
        if (t.v === '...') {
          if (!this.varargStack[this.varargStack.length - 1]) this.fail("Cannot use '...' outside of a vararg function");
          this.next();
          return this.node('Vararg', t, {});
        }
        if (t.v === '{') return this.parseTable();
        if (t.v === '@') {
          const attributes = this.parseAttributes();
          const fnTok = this.expect('function', 'attributed function');
          return this.parseFunctionBody(fnTok, null, attributes, false);
        }
        break;
      default: break;
    }
    return this.parsePrimaryExpr();
  }

  parseInterpString() {
    const t = this.next();
    const parts = [t.v];
    for (;;) {
      if (this.t.k === 'istr_mid' || this.t.k === 'istr_end') {
        this.fail("Malformed interpolated string, expected expression inside '{}'");
      }
      parts.push(this.parseExpr());
      const s = this.t;
      if (s.k === 'istr_mid') { this.next(); parts.push(s.v); continue; }
      if (s.k === 'istr_end') { this.next(); parts.push(s.v); break; }
      if (s.k === 'eof') this.fail("Malformed interpolated string; did you forget to add a '`'?");
      this.fail(`Malformed interpolated string; did you forget to add a '}'? got ${this.desc(s)}`);
    }
    return this.node('InterpString', t, { parts });
  }

  parseIfExpr() {
    const ifTok = this.next();
    const clauses = [];
    let cond = this.parseExpr();
    this.expect('then', 'if then else expression');
    clauses.push({ cond, value: this.parseExpr() });
    while (this.accept('elseif')) {
      cond = this.parseExpr();
      this.expect('then', 'if then else expression');
      clauses.push({ cond, value: this.parseExpr() });
    }
    this.expect('else', 'if then else expression');
    const orelse = this.parseExpr();
    return this.node('IfExpr', ifTok, { clauses, orelse });
  }

  parseTable() {
    this.enter();
    const open = this.next();
    const items = [];
    while (!this.is('}')) {
      if (this.is('[')) {
        const lb = this.next();
        const key = this.parseExpr();
        this.expectMatch(']', '[', lb);
        this.expect('=', 'table constructor');
        const value = this.parseExpr();
        items.push({ kind: 'expr', key, value });
      } else if (this.t.k === 'name' && this.is('=', this.peek())) {
        const key = this.next().v;
        this.next();
        const value = this.parseExpr();
        if (value.type === 'Function' && value.name === null) value.name = key;
        items.push({ kind: 'named', key, value });
      } else {
        if (this.t.k === 'eof') break;
        items.push({ kind: 'pos', value: this.parseExpr() });
      }
      if (!this.accept(',') && !this.accept(';')) break;
    }
    this.expectMatch('}', '{', open);
    this.leave();
    return this.node('Table', open, { items });
  }

  parsePrimaryExpr() {
    const t = this.t;
    let e;
    if (t.k === 'name') {
      this.next();
      e = this.node('Name', t, { name: t.v });
    } else if (this.is('(')) {
      this.next();
      const inner = this.parseExpr();
      this.expectMatch(')', '(', t);
      e = this.node('Paren', t, { expr: inner });
    } else {
      this.fail(`Expected identifier when parsing expression, got ${this.desc(t)}`);
    }
    for (;;) {
      const s = this.t;
      if (this.is('.')) {
        this.next();
        const k = this.expectName();
        e = this.node('Index', e, { obj: e, key: this.node('String', k, { value: k.v, dot: true }) });
      } else if (this.is('[')) {
        this.next();
        const key = this.parseExpr();
        this.expectMatch(']', '[', s);
        e = this.node('Index', e, { obj: e, key });
      } else if (this.is(':')) {
        this.next();
        const m = this.expectName('method name');
        this.maybeTypeInstantiation();
        if (!(this.is('(') || this.is('{') || this.t.k === 'str')) {
          this.fail(`Expected function call arguments after '(', got ${this.desc(this.t)}`);
        }
        const args = this.parseCallArgs();
        e = this.node('MethodCall', e, { obj: e, method: m.v, args });
      } else if (this.is('(') || this.is('{') || s.k === 'str') {
        const args = this.parseCallArgs();
        e = this.node('Call', e, { callee: e, args });
      } else if (this.is('<') && this.is('<', this.peek())) {
        this.maybeTypeInstantiation();
      } else {
        break;
      }
    }
    return e;
  }

  // f<<T, U>>(...) explicit type instantiation (discarded)
  maybeTypeInstantiation() {
    if (!(this.is('<') && this.is('<', this.peek()))) return;
    this.next();
    this.next();
    if (!this.isCloseAngle()) {
      do { this.parseTypeOrPack(); } while (this.accept(','));
    }
    this.expectCloseAngle();
    this.expectCloseAngle();
  }

  parseCallArgs() {
    const t = this.t;
    if (t.k === 'str') {
      this.next();
      return [this.node('String', t, { value: t.v })];
    }
    if (this.is('{')) return [this.parseTable()];
    const prev = this.prev();
    if (prev && prev.endLine !== t.line) {
      this.fail("Ambiguous syntax: this looks like an argument list for a function call, but could also be a start of new statement; use ';' to separate statements");
    }
    this.next();
    const args = this.is(')') ? [] : this.parseExprList();
    this.expectMatch(')', '(', t);
    return args;
  }

  // ---------------------------------------------------------------- types (parsed and discarded)
  isCloseAngle() { return this.is('>') || this.is('>='); }
  expectCloseAngle() {
    if (this.is('>')) return this.next();
    if (this.is('>=')) {
      // split '>=' into '>' '=' (e.g. `local x: Array<number>= {}`)
      const t = this.t;
      this.toks[this.p] = { ...t, v: '=', col: t.col + 1, pos: t.pos + 1 };
      return t;
    }
    this.fail(`Expected '>' when parsing type arguments, got ${this.desc(this.t)}`);
  }

  parseGenericList(allowDefaults) {
    const open = this.next(); // '<'
    if (!this.isCloseAngle()) {
      do {
        this.expectName('generic type name');
        const pack = !!this.accept('...');
        if (this.is('=')) {
          if (!allowDefaults) this.fail('Default type parameters are only allowed in type alias declarations');
          this.next();
          if (pack) this.parseTypeOrPack(); else this.parseType();
        }
      } while (this.accept(','));
    }
    if (!this.isCloseAngle()) this.fail(`Expected '>' (to close '<' at line ${open.line}), got ${this.desc(this.t)}`);
    this.expectCloseAngle();
  }

  // Annotation after `...:` : a type or a generic pack `T...`
  parseVariadicAnnotation() {
    if (this.t.k === 'name' && this.is('...', this.peek())) { this.next(); this.next(); return; }
    this.parseType();
  }

  // Type or type pack: `...T`, `T...`, `(A, B)`, `()`, or any type. Used for return types and type arguments.
  parseTypeOrPack() {
    this.enter();
    if (this.accept('...')) {
      this.parseType();
    } else if (this.t.k === 'name' && this.is('...', this.peek())) {
      this.next();
      this.next();
    } else if (this.is('(')) {
      const r = this.parseFunctionOrParenType(true);
      if (r === 'type') this.parseTypeTail();
    } else {
      this.parseType();
    }
    this.leave();
  }

  parseType() {
    this.enter();
    if (this.is('|') || this.is('&')) this.next();
    this.parseSimpleType();
    this.parseTypeTail();
    this.leave();
  }

  parseTypeTail() {
    while (this.is('?')) this.next();
    while (this.is('|') || this.is('&')) {
      this.next();
      this.parseSimpleType();
      while (this.is('?')) this.next();
    }
  }

  parseSimpleType() {
    const t = this.t;
    if (t.k === 'kw' && (t.v === 'nil' || t.v === 'true' || t.v === 'false')) { this.next(); return; }
    if (t.k === 'str') { this.next(); return; }
    if (t.k === 'name') {
      if (t.v === 'typeof' && this.is('(', this.peek())) {
        this.next();
        const open = this.next();
        this.parseExpr();
        this.expectMatch(')', '(', open);
        return;
      }
      this.next();
      if (this.accept('.')) this.expectName('qualified type name');
      if (this.is('<')) {
        const open = this.next();
        if (!this.isCloseAngle()) {
          do { this.parseTypeOrPack(); } while (this.accept(','));
        }
        if (!this.isCloseAngle()) this.fail(`Expected '>' (to close '<' at line ${open.line}), got ${this.desc(this.t)}`);
        this.expectCloseAngle();
      }
      return;
    }
    if (this.is('{')) { this.parseTableType(); return; }
    if (this.is('(') || this.is('<')) {
      if (this.parseFunctionOrParenType(false) !== 'type') this.fail('Expected type, got type pack');
      return;
    }
    this.fail(`Expected type, got ${this.desc(t)}`);
  }

  // Parses `[<generics>] ( list ) [-> ret]`. Returns 'type' or 'pack'.
  parseFunctionOrParenType(allowPack) {
    let generic = false;
    if (this.is('<')) { this.parseGenericList(false); generic = true; }
    const open = this.expect('(', 'function type');
    let count = 0;
    let named = false;
    let variadic = false;
    if (!this.is(')')) {
      for (;;) {
        if (this.accept('...')) {
          this.parseType();
          variadic = true;
        } else if (this.t.k === 'name' && this.is(':', this.peek())) {
          this.next();
          this.next();
          this.parseType();
          named = true;
        } else if (this.t.k === 'name' && this.is('...', this.peek())) {
          this.next();
          this.next();
          variadic = true;
        } else {
          this.parseType();
        }
        count++;
        if (!this.accept(',')) break;
      }
    }
    this.expectMatch(')', '(', open);
    if (this.accept('->')) {
      this.parseTypeOrPack();
      return 'type';
    }
    if (!generic && !named) {
      if (count === 1 && !variadic) return 'type';
      if (allowPack) return 'pack';
    }
    this.fail(`Expected '->' when parsing function type, got ${this.desc(this.t)}`);
  }

  parseTableType() {
    this.enter();
    const open = this.next(); // '{'
    let first = true;
    while (!this.is('}')) {
      const t = this.t;
      if (t.k === 'name' && (t.v === 'read' || t.v === 'write')
        && (this.peek().k === 'name' || this.is('[', this.peek()))) {
        this.next(); // access modifier
      }
      if (this.is('[')) {
        const lb = this.next();
        this.parseType();
        this.expectMatch(']', '[', lb);
        this.expect(':', 'table type indexer');
        this.parseType();
      } else if (this.t.k === 'name' && this.is(':', this.peek())) {
        this.next();
        this.next();
        this.parseType();
      } else if (first) {
        // array shorthand {T}
        this.parseType();
        if (!this.is('}')) this.fail(`Expected '}' after array type, got ${this.desc(this.t)}`);
        break;
      } else {
        this.fail(`Expected identifier when parsing table field, got ${this.desc(this.t)}`);
      }
      first = false;
      if (!this.accept(',') && !this.accept(';')) break;
    }
    this.expectMatch('}', '{', open);
    this.leave();
  }
}
