// tools/analyze/resolve.mjs (S1) — Rojo instance tree + require resolution.
//
// loadProject(root, projectFile?) -> { root: InstNode, byFile: Map<rel, InstNode>, error: string|null }
// InstNode = { name, cls, parent, children: Map<string, InstNode>, file: rel|null, json: bool, definite: bool }
//   `definite` = every child of this node is known from the file system (a $path directory or a script
//   file), so a missing child is a real "no such instance" rather than something created at runtime.
// resolveStringRequire(root, fromRel, spec) -> { kind: 'file', target } | { kind: 'builtin' } | { kind: 'error', message }
// resolveStringInTree(fromNode, spec)         -> { node } | { error }
// stepChild(node, name)                       -> InstNode | { missing: true, parent, name } | null
// instPath(node) -> "game.ReplicatedStorage.Shared.Core"
import fs from 'node:fs';
import path from 'node:path';

export function toPosix(p) {
  return p.split(path.sep).join('/');
}

function makeNode(name, cls) {
  return { name, cls, parent: null, children: new Map(), file: null, json: false, definite: false };
}

function setChild(parent, node) {
  node.parent = parent;
  parent.children.set(node.name, node);
}

const SCRIPT_RE = /^(.*?)(\.server|\.client)?\.(luau|lua)$/;

function scriptClass(suffix) {
  if (suffix === '.server') return 'Script';
  if (suffix === '.client') return 'LocalScript';
  return 'ModuleScript';
}

// Build the node for a file-system path mapped by Rojo.
function buildFromFs(root, abs, name, byFile) {
  let st;
  try { st = fs.statSync(abs); } catch { return null; }
  const rel = toPosix(path.relative(root, abs));
  if (st.isFile()) {
    const base = path.basename(abs);
    const m = SCRIPT_RE.exec(base);
    if (m) {
      const node = makeNode(name, scriptClass(m[2]));
      node.file = rel;
      node.definite = true;
      byFile.set(rel, node);
      return node;
    }
    if (/\.json$/.test(base)) {
      const node = makeNode(name, 'ModuleScript');
      node.json = true;
      node.definite = true;
      return node;
    }
    const node = makeNode(name, /\.txt$/.test(base) ? 'StringValue' : 'Unknown');
    return node;
  }
  if (!st.isDirectory()) return null;
  const node = makeNode(name, 'Folder');
  node.definite = true;
  let entries = [];
  try { entries = fs.readdirSync(abs).sort(); } catch { /* unreadable */ }
  for (const e of entries) {
    const m = SCRIPT_RE.exec(e);
    if (m && m[1] === 'init') {
      node.cls = scriptClass(m[2]);
      node.file = toPosix(path.relative(root, path.join(abs, e)));
      byFile.set(node.file, node);
    }
  }
  for (const e of entries) {
    if (e === 'node_modules' || e.startsWith('.')) continue;
    const full = path.join(abs, e);
    let cst;
    try { cst = fs.statSync(full); } catch { continue; }
    let childName;
    if (cst.isDirectory()) {
      childName = e;
    } else {
      const m = SCRIPT_RE.exec(e);
      if (m) {
        if (m[1] === 'init') continue;
        childName = m[1];
      } else if (/\.(meta|project)\.json$/.test(e)) {
        continue;
      } else if (/\.model\.json$/.test(e)) {
        const opaque = makeNode(e.replace(/\.model\.json$/, ''), 'Unknown');
        setChild(node, opaque);
        continue;
      } else if (/\.(json|txt|rbxm|rbxmx|csv|toml)$/.test(e)) {
        childName = e.replace(/\.[^.]+$/, '');
      } else {
        continue;
      }
    }
    const child = buildFromFs(root, full, childName, byFile);
    if (child) setChild(node, child);
  }
  return node;
}

function buildFromProject(root, pnode, name, byFile) {
  let node = null;
  const p = pnode && pnode.$path;
  const pathStr = typeof p === 'string' ? p : p && typeof p.optional === 'string' ? p.optional : null;
  if (pathStr) node = buildFromFs(root, path.resolve(root, pathStr), name, byFile);
  if (!node) node = makeNode(name, (pnode && pnode.$className) || 'Folder');
  else if (pnode.$className) node.cls = pnode.$className;
  if (pnode && typeof pnode === 'object') {
    for (const key of Object.keys(pnode)) {
      if (key.startsWith('$')) continue;
      const child = buildFromProject(root, pnode[key], key, byFile);
      setChild(node, child);
    }
  }
  return node;
}

export function loadProject(root, projectFile = 'default.project.json') {
  const byFile = new Map();
  let json;
  try {
    json = JSON.parse(fs.readFileSync(path.join(root, projectFile), 'utf8'));
  } catch (e) {
    const r = makeNode('game', 'DataModel');
    return { root: r, byFile, error: `cannot read ${projectFile}: ${e.message}` };
  }
  const r = buildFromProject(root, json.tree || {}, 'game', byFile);
  r.name = 'game';
  r.cls = 'DataModel';
  r.definite = false;
  return { root: r, byFile, error: null };
}

export function instPath(node) {
  const parts = [];
  for (let n = node; n; n = n.parent) parts.unshift(n.name);
  return parts.join('.');
}

// One step down (or up with "Parent") the instance tree.
export function stepChild(node, name) {
  if (name === 'Parent') return node.parent || null;
  const c = node.children.get(name);
  if (c) return c;
  if (node.definite) return { missing: true, parent: node, name };
  return null;
}

const EXTS = ['.luau', '.lua', '/init.luau', '/init.lua'];

export function resolveStringRequire(root, fromRel, spec) {
  if (spec.startsWith('@')) return { kind: 'builtin' };
  if (!(spec.startsWith('./') || spec.startsWith('../'))) {
    return { kind: 'error', message: `string require "${spec}" must start with ./, ../ or @` };
  }
  const joined = path.posix.normalize(path.posix.join(path.posix.dirname(fromRel), spec));
  if (joined.startsWith('..')) return { kind: 'error', message: `require "${spec}" leaves the project root` };
  const cands = [];
  if (/\.luau?$/.test(joined)) cands.push(joined);
  for (const e of EXTS) cands.push(joined + e);
  for (const c of cands) {
    try {
      if (fs.statSync(path.join(root, c)).isFile()) return { kind: 'file', target: c };
    } catch { /* next */ }
  }
  return { kind: 'error', message: `cannot find module "${spec}" (no ${joined}.luau)` };
}

// Roblox require-by-string: "./X" = script.Parent.X, "../X" = script.Parent.Parent.X.
export function resolveStringInTree(fromNode, spec) {
  if (spec.startsWith('@')) return { node: null };
  const segs = spec.split('/').filter((s) => s !== '');
  let cur = fromNode.parent;
  let i = 0;
  if (segs[0] === '.') i = 1;
  else {
    while (segs[i] === '..') {
      if (!cur || !cur.parent) return { error: `"${spec}" climbs above ${instPath(fromNode)}'s ancestors` };
      cur = cur.parent;
      i++;
    }
  }
  for (; i < segs.length; i++) {
    const s = segs[i];
    if (!cur) return { error: `cannot follow "${spec}"` };
    if (s === '..') { cur = cur.parent; continue; }
    if (s === '.') continue;
    const name = s.replace(/\.luau?$/, '');
    const c = cur.children.get(name);
    if (!c) return { error: `${instPath(cur)} has no child "${name}"` };
    cur = c;
  }
  return { node: cur };
}
