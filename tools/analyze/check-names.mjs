#!/usr/bin/env node
// tools/analyze/check-names.mjs (S1) — name and module analysis (HEADLESS_FRAME §5 S1).
//
//   node tools/analyze/check-names.mjs [--json] [--root <dir>] [--project <file>] [paths...]
//
// Indexes default.project.json + src + tests under the root (default: the project root), then prints one
// line per finding "KIND file:line message", then "RESULT files=<n> problems=<n>". Optional paths restrict
// which files are reported on (everything is still indexed). --json prints one JSON object instead:
//   { "result": { "files": n, "problems": n }, "findings": [ { kind, file, line, col, message } ] }
// Exit code: 0 when problems=0, 1 when there are problems, 2 on an internal error.
//
// Finding kinds:
//   PARSE        syntax error (the file could not be analysed)
//   UNDEFINED    read of a global that is neither a local, the Luau standard library, a Roblox global
//                (outside the pure core) nor assigned in the same file; also `string.trim`-style reads of
//                members a standard library does not have
//   GLOBAL_WRITE assignment to an undeclared global (TECH_FRAME §4 "No globals")
//   PURE         Roblox / clock / randomness access under src/shared/Core or src/shared/Config (TECH_FRAME §1)
//   UNRESOLVED   require that resolves to no ModuleScript (string or instance path), or that resolves on
//                disk but not in the Roblox instance tree built from default.project.json
//   CYCLE        top-level require cycle (requires inside functions are lazy and not counted)
//   LAYER        TECH_FRAME §1 layer violation (upward/sideways Core require, pure module requiring
//                non-pure code, shared->server/client, client<->server, shipped code requiring tests)
//   MEMBER       reference to a member a required module does not export
//   ARITY        call passing more arguments than a non-variadic exported function accepts
//   RETURN       module without exactly one return value (missing, empty, several values, guard returns)
//   DUPLICATE    repeated key in a table constructor, or a module function defined twice at top level
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { buildIndex, STD_GLOBALS, ROBLOX_GLOBALS, LAYERS } from './index.mjs';

const PROJECT_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');

function lev(a, b) {
  if (Math.abs(a.length - b.length) > 2) return 99;
  const d = Array.from({ length: a.length + 1 }, (_, i) => [i]);
  for (let j = 1; j <= b.length; j++) d[0][j] = j;
  for (let i = 1; i <= a.length; i++) {
    for (let j = 1; j <= b.length; j++) {
      d[i][j] = Math.min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
    }
  }
  return d[a.length][b.length];
}

function suggest(name, candidates) {
  let best = null;
  let bd = 3;
  for (const c of candidates) {
    if (c === name) continue;
    const d = c.toLowerCase() === name.toLowerCase() ? 0.5 : lev(name, c);
    if (d < bd && (d <= 1 || name.length > 4)) { bd = d; best = c; }
  }
  return best;
}

function isModuleFile(info, requiredSet) {
  if (info.scriptKind !== 'ModuleScript') return false;
  if (info.node) return info.node.cls === 'ModuleScript';
  return /\.spec\.luau?$/.test(info.rel) || requiredSet.has(info.rel);
}

function layerProblem(src, tgt) {
  if (src.pure && !tgt.pure) {
    return `pure module requires ${tgt.rel}, which is outside src/shared/Core and src/shared/Config`;
  }
  if (src.coreKey && tgt.coreKey && src.coreKey in LAYERS && tgt.coreKey in LAYERS) {
    const ls = LAYERS[src.coreKey];
    const lt = LAYERS[tgt.coreKey];
    if (lt > ls || (lt === ls && ls > 0)) {
      return `${src.coreKey} (L${ls}) requires ${tgt.coreKey} (L${lt}); only strictly lower layers are allowed (TECH_FRAME §1)`;
    }
  }
  const r1 = src.realm;
  const r2 = tgt.realm;
  if (r1 === 'shared' && (r2 === 'server' || r2 === 'client')) return `shared module requires ${r2} module ${tgt.rel}`;
  if (r1 === 'client' && r2 === 'server') return `client code requires server module ${tgt.rel} (never replicated to clients)`;
  if (r1 === 'server' && r2 === 'client') return `server code requires client module ${tgt.rel}`;
  if (src.rel.startsWith('src/') && !tgt.rel.startsWith('src/')) return `shipped code requires ${tgt.rel}`;
  return null;
}

function findCycles(files, byRel, add) {
  const edges = new Map();
  for (const f of files) {
    if (!f.walk) continue;
    const out = [];
    for (const r of f.walk.requires) if (r.topLevel && r.target && byRel.has(r.target)) out.push(r);
    edges.set(f.rel, out);
  }
  // Tarjan SCC
  let idx = 0;
  const index = new Map();
  const low = new Map();
  const stack = [];
  const on = new Set();
  const sccs = [];
  function strong(v) {
    index.set(v, idx); low.set(v, idx); idx++;
    stack.push(v); on.add(v);
    for (const r of edges.get(v) || []) {
      const w = r.target;
      if (!index.has(w)) { strong(w); low.set(v, Math.min(low.get(v), low.get(w))); }
      else if (on.has(w)) low.set(v, Math.min(low.get(v), index.get(w)));
    }
    if (low.get(v) === index.get(v)) {
      const comp = [];
      let w;
      do { w = stack.pop(); on.delete(w); comp.push(w); } while (w !== v);
      sccs.push(comp);
    }
  }
  for (const v of [...edges.keys()].sort()) if (!index.has(v)) strong(v);
  for (const comp of sccs) {
    const set = new Set(comp);
    const self = comp.length === 1 && (edges.get(comp[0]) || []).some((r) => r.target === comp[0]);
    if (comp.length < 2 && !self) continue;
    const start = [...comp].sort()[0];
    // shortest path back to start inside the component (BFS)
    const prev = new Map();
    const q = [start];
    let firstReq = null;
    let found = false;
    const seen = new Set([start]);
    while (q.length && !found) {
      const v = q.shift();
      for (const r of edges.get(v) || []) {
        if (!set.has(r.target)) continue;
        if (r.target === start) { prev.set('$end', v); if (v === start) firstReq = r; found = true; break; }
        if (!seen.has(r.target)) { seen.add(r.target); prev.set(r.target, v); q.push(r.target); }
      }
    }
    const chain = [start];
    let cur = prev.get('$end');
    const back = [];
    while (cur && cur !== start) { back.unshift(cur); cur = prev.get(cur); }
    chain.push(...back, start);
    const next = chain[1];
    const req = firstReq || (edges.get(start) || []).find((r) => r.target === next);
    add('CYCLE', start, req ? req.line : 1, req ? req.col : 1, `require cycle: ${chain.join(' -> ')}`);
  }
}

export function analyzeProject(root, opts = {}) {
  const index = buildIndex(root, opts);
  const { files, byRel, shapeOf } = index;
  const findings = [];
  const add = (kind, file, line, col, message) => findings.push({ kind, file, line: line || 1, col: col || 1, message });

  if (index.project.error) add('UNRESOLVED', opts.projectFile || 'default.project.json', 1, 1, index.project.error);

  // module-wide facts
  const requiredSet = new Set();
  const extAssigned = new Map();
  const extOpen = new Set();
  for (const f of files) {
    if (!f.walk) continue;
    for (const r of f.walk.requires) if (r.target) requiredSet.add(r.target);
    for (const a of f.walk.extAssigns) {
      if (a.member === null) { extOpen.add(a.target); continue; }
      if (!extAssigned.has(a.target)) extAssigned.set(a.target, new Set());
      extAssigned.get(a.target).add(a.member);
    }
  }

  for (const f of files) {
    if (f.parseError) {
      add('PARSE', f.rel, f.parseError.line, f.parseError.col, f.parseError.message);
      continue;
    }
    const w = f.walk;
    const names = [...w.localNames];

    // globals
    for (const [name, uses] of w.globalReads) {
      if (w.globalWrites.has(name)) continue;
      const n = uses.length > 1 ? ` (${uses.length} uses)` : '';
      if (STD_GLOBALS.has(name)) continue;
      if (ROBLOX_GLOBALS.has(name)) {
        if (f.pure) add('PURE', f.rel, uses[0].line, uses[0].col, `Roblox global '${name}' used in pure ${f.rel.startsWith('src/shared/Config') ? 'config' : 'core'} code${n}`);
        continue;
      }
      const s = suggest(name, names);
      add('UNDEFINED', f.rel, uses[0].line, uses[0].col, `read of undefined global '${name}'${n}${s ? ` (did you mean '${s}'?)` : ''}`);
    }
    for (const [name, uses] of w.globalWrites) {
      const n = uses.length > 1 ? ` (${uses.length} assignments)` : '';
      const s = suggest(name, names);
      add('GLOBAL_WRITE', f.rel, uses[0].line, uses[0].col, `assignment to global '${name}'${n}; declare it local${s ? ` (did you mean '${s}'?)` : ''}`);
    }
    const pureSeen = new Map();
    for (const p of w.pure) {
      if (!pureSeen.has(p.text)) pureSeen.set(p.text, { ...p, count: 0 });
      pureSeen.get(p.text).count++;
    }
    for (const p of pureSeen.values()) {
      add('PURE', f.rel, p.line, p.col, `${p.text} used in pure code; time comes from ctx.now/dt, randomness from ctx.rng${p.count > 1 ? ` (${p.count} uses)` : ''}`);
    }
    for (const m of w.libMisses) add('UNDEFINED', f.rel, m.line, m.col, `${m.text} is not a member of the ${m.lib} library`);
    for (const d of w.dups) add('DUPLICATE', f.rel, d.line, 1, d.message);
    for (const b of w.chunkScope.vars.values()) {
      const byName = new Map();
      for (const d of b.fieldDefs) {
        if (!d.topStmt) continue;
        if (byName.has(d.name)) add('DUPLICATE', f.rel, d.line, 1, `function ${b.name}.${d.name} is defined again (first at line ${byName.get(d.name)}); the first definition is dead`);
        else byName.set(d.name, d.line);
      }
    }

    // requires + layers
    for (const r of w.requires) {
      if (r.error) add('UNRESOLVED', f.rel, r.line, r.col, `require(${r.text}): ${r.error}`);
      if (r.target && byRel.has(r.target)) {
        const lp = layerProblem(f, byRel.get(r.target));
        if (lp) add('LAYER', f.rel, r.line, r.col, lp);
      }
    }

    // module returns
    if (isModuleFile(f, requiredSet)) {
      const body = f.ast.body;
      const last = body[body.length - 1];
      const rets = w.returns;
      if (rets.length === 0) add('RETURN', f.rel, last ? last.line : 1, 1, 'module has no top-level return (a ModuleScript must return exactly one value)');
      else {
        if (!last || last.type !== 'Return') add('RETURN', f.rel, rets[0].line, 1, 'module returns only conditionally; the chunk can finish without returning a value');
        else if (rets.length > 1) add('RETURN', f.rel, rets[0].line, 1, `module has ${rets.length} top-level return statements (early return at line ${rets[0].line})`);
        for (const r of rets) {
          if (r.values.length === 0) add('RETURN', f.rel, r.line, 1, 'module return statement returns no value');
          else if (r.values.length > 1) add('RETURN', f.rel, r.line, 1, `module returns ${r.values.length} values; a module must return exactly one`);
          else if (r.values[0].type === 'Nil') add('RETURN', f.rel, r.line, 1, 'module returns nil');
        }
      }
    }

    // members and arity
    const memberSeen = new Set();
    const probed = new Set(w.refs.filter((r) => r.probe).map((r) => `${r.target}|${r.member}`));
    for (const ref of w.refs) {
      if (probed.has(`${ref.target}|${ref.member}`)) continue;
      if (ref.via && ref.via.reassigned) continue;
      if (extOpen.has(ref.target)) continue;
      const sh = shapeOf(ref.target);
      const key = `${ref.line}:${ref.text}`;
      if (memberSeen.has(key)) continue;
      if (sh.kind === 'table' && !sh.open && !sh.fields.has(ref.member)) {
        const ext = extAssigned.get(ref.target);
        if (ext && ext.has(ref.member)) continue;
        memberSeen.add(key);
        add('MEMBER', f.rel, ref.line, ref.col, `${ref.text}: ${ref.target} does not export '${ref.member}'`);
      } else if (sh.kind === 'function') {
        memberSeen.add(key);
        add('MEMBER', f.rel, ref.line, ref.col, `${ref.text}: ${ref.target} returns a function, which has no member '${ref.member}'`);
      }
    }
    for (const c of w.calls) {
      if (c.via && c.via.reassigned) continue;
      if (extOpen.has(c.target)) continue;
      const sh = shapeOf(c.target);
      let fn = null;
      let where = '';
      if (c.member === null) {
        if (sh.kind === 'function') { fn = sh; where = `the function returned by ${c.target}`; }
      } else if (sh.kind === 'table') {
        const fld = sh.fields.get(c.member);
        const ext = extAssigned.get(c.target);
        if (fld && fld.callable && !(ext && ext.has(c.member))) {
          fn = fld;
          where = `${c.target}:${fld.defLine} '${c.member}'`;
        }
      }
      if (!fn || fn.vararg) continue;
      const minArgs = c.multret ? c.argc - 1 : c.argc;
      if (minArgs > fn.params) {
        add('ARITY', f.rel, c.line, c.col, `${c.text} called with ${c.multret ? 'at least ' : ''}${minArgs} argument${minArgs === 1 ? '' : 's'}${c.text.includes(':') ? ' (counting self)' : ''}; ${where} accepts ${fn.params}`);
      }
    }
  }

  findCycles(files, byRel, add);

  let scope = files;
  let out = findings;
  if (opts.paths && opts.paths.length) {
    const pre = opts.paths.map((p) => p.replace(/\\/g, '/').replace(/^\.\//, '').replace(/\/$/, ''));
    const keep = (rel) => pre.some((p) => rel === p || rel.startsWith(p + '/'));
    scope = files.filter((f) => keep(f.rel));
    out = findings.filter((x) => keep(x.file));
  }
  out.sort((a, b) => (a.file < b.file ? -1 : a.file > b.file ? 1 : a.line - b.line || a.col - b.col || (a.kind < b.kind ? -1 : a.kind > b.kind ? 1 : 0)));
  return { files: scope.length, problems: out.length, findings: out, index };
}

function main(argv) {
  let json = false;
  let root = PROJECT_ROOT;
  let projectFile;
  const paths = [];
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--json') json = true;
    else if (a === '--root') root = path.resolve(argv[++i]);
    else if (a === '--project') projectFile = argv[++i];
    else if (a === '--') continue;
    else paths.push(a);
  }
  const res = analyzeProject(root, { projectFile, paths });
  if (json) {
    const findings = res.findings.map(({ kind, file, line, col, message }) => ({ kind, file, line, col, message }));
    process.stdout.write(JSON.stringify({ result: { files: res.files, problems: res.problems }, findings }, null, 1) + '\n');
  } else {
    let s = '';
    for (const x of res.findings) s += `${x.kind} ${x.file}:${x.line} ${x.message}\n`;
    s += `RESULT files=${res.files} problems=${res.problems}\n`;
    process.stdout.write(s);
  }
  process.exitCode = res.problems > 0 ? 1 : 0;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    main(process.argv.slice(2));
  } catch (e) {
    process.stderr.write(`check-names internal error: ${e && e.stack || e}\n`);
    process.exitCode = 2;
  }
}
