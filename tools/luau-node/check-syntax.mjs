#!/usr/bin/env node
// node tools/luau-node/check-syntax.mjs [paths...]
// Parses every .luau / .lua file under the given paths (default: src tests tools, relative to the project
// root). Prints "FAIL <file>:<line>:<col>: <msg>" per error, then "RESULT parsed=<n> failed=<n> lines=<n>".
// Exit code 0 only when nothing failed.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { parse, LuauSyntaxError } from './parser.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');

// Directories named `fixtures` may hold deliberately invalid inputs for other tools' tests (e.g.
// tools/analyze/fixtures/**/Bad.luau). When scanning the default paths, a syntax error inside a
// `fixtures` directory prints a "NOTE" line and does not count as a failure; pass a fixture path
// explicitly to make it gate.
export const FIXTURE_DIR = 'fixtures';
export const isFixture = (file) => file.split(/[\\/]/).includes(FIXTURE_DIR);
export function collectFiles(target, out = [], skipFixtures = false) {
  let st;
  try { st = fs.statSync(target); } catch { return out; }
  if (st.isDirectory()) {
    const names = fs.readdirSync(target).sort();
    for (const name of names) {
      if (name === 'node_modules' || name === '.git') continue;
      collectFiles(path.join(target, name), out, skipFixtures);
    }
  } else if (/\.luau?$/.test(target)) {
    out.push(target);
  }
  return out;
}

export function checkFile(file) {
  const source = fs.readFileSync(file, 'latin1');
  const lines = source.split('\n').length;
  const rel = path.relative(ROOT, path.resolve(file)).split(path.sep).join('/');
  const display = rel.startsWith('..') ? file.split(path.sep).join('/') : rel;
  try {
    parse(source, display);
    return { file: display, lines, ok: true };
  } catch (e) {
    if (e instanceof LuauSyntaxError) return { file: display, lines, ok: false, line: e.line, col: e.col, message: e.message };
    return { file: display, lines, ok: false, line: 0, col: 0, message: `internal parser error: ${e && e.stack || e}` };
  }
}

function main(argv) {
  let targets = argv.filter((a) => a !== '--');
  const defaults = targets.length === 0;
  if (defaults) targets = ['src', 'tests', 'tools'].map((d) => path.join(ROOT, d));
  const files = [];
  for (const t of targets) {
    if (!fs.existsSync(t)) {
      process.stdout.write(`FAIL ${t}:0:0: path not found\n`);
      process.exitCode = 1;
      continue;
    }
    collectFiles(t, files, defaults);
  }
  let parsed = 0;
  let failed = 0;
  let lines = 0;
  for (const f of files) {
    const r = checkFile(f);
    lines += r.lines;
    if (r.ok) parsed++;
    else if (defaults && isFixture(r.file)) {
      parsed++;
      process.stdout.write(`NOTE ${r.file}:${r.line}:${r.col}: ${r.message} (fixture; not counted)\n`);
    } else {
      failed++;
      process.stdout.write(`FAIL ${r.file}:${r.line}:${r.col}: ${r.message}\n`);
    }
  }
  process.stdout.write(`RESULT parsed=${parsed} failed=${failed} lines=${lines}\n`);
  if (failed > 0) process.exitCode = 1;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main(process.argv.slice(2));
}
