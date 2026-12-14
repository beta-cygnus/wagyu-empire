// Conformance runner for the Luau-on-Node runtime (HEADLESS_FRAME 3.6).
//
//   node tools/luau-node/conformance/run.mjs [--filter <s>] [--co] [--uncertain] [--verbose]
//
// * Every case is cases/<area>-<nnn>-<slug>.luau with a sibling .expected (exact stdout).
//   Multi-file cases keep their helper modules in a sibling folder named like the case.
// * Each case runs in a FRESH runtime (createRuntime({ co, root, stdout, stderr })) via rt.runFile.
// * Default: every case whose name does not start with "co-" runs in sync mode.
//   --co    : additionally runs EVERY case (co-* included) in coroutine (generator) mode.
//   --filter: substring of the case name (several --filter flags are OR-ed).
//   --uncertain: runs uncertain/ cases for information only; they never count toward RESULT.
// * Output: one "FAIL ..." line per failing case with a compact diff, then
//   "RESULT passed=<n> failed=<n>". Exit code 0 only when failed=0.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { relaunchOnBigStack } from '../bigstack.mjs';

// Runs on a worker thread with a big stack (deep-recursion cases in --co mode); output via fs.writeSync.
const log = (s) => fs.writeSync(1, s + '\n');
if (!relaunchOnBigStack(import.meta.url)) await main();
async function main() {

const here = path.dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const filters = [];
let withCo = false, withUncertain = false, verbose = false, shuffle;
for (let i = 0; i < args.length; i++) {
  const a = args[i];
  if (a === '--co') withCo = true;
  else if (a === '--uncertain') withUncertain = true;
  else if (a === '--verbose' || a === '-v') verbose = true;
  else if (a.startsWith('--shuffle=')) shuffle = Number(a.slice(10));
  else if (a === '--filter') filters.push(args[++i] ?? '');
  else if (a.startsWith('--filter=')) filters.push(a.slice(9));
  else { log(`unknown argument: ${a}`); process.exit(2); }
}

let createRuntime;
try {
  ({ createRuntime } = await import(pathToFileURL(path.join(here, '..', 'runtime.mjs')).href));
} catch (e) {
  log(`FAIL <runtime>: cannot load tools/luau-node/runtime.mjs: ${e && e.message}`);
  log('RESULT passed=0 failed=1');
  process.exitCode = 1; return;
}

function listCases(dir) {
  if (!fs.existsSync(dir)) return [];
  return fs.readdirSync(dir)
    .filter((f) => f.endsWith('.luau'))
    .map((f) => f.slice(0, -5))
    .sort();
}

function show(s, max = 90) {
  let t = JSON.stringify(s);
  if (t.length > max) t = t.slice(0, max - 3) + '..."';
  return t;
}

// Compact diff: first differing line (1-based) with expected/actual, plus a line-count note.
function diff(expected, actual) {
  const e = expected.split('\n'), a = actual.split('\n');
  const n = Math.max(e.length, a.length);
  for (let i = 0; i < n; i++) {
    if (e[i] !== a[i]) {
      const extra = e.length !== a.length ? ` (expected ${e.length - 1} lines, got ${a.length - 1})` : '';
      return `line ${i + 1}: expected ${e[i] === undefined ? '<end>' : show(e[i])} got ${a[i] === undefined ? '<end>' : show(a[i])}${extra}`;
    }
  }
  return 'outputs differ';
}

async function runOne(dir, name, co) {
  const file = path.join(dir, name + '.luau');
  const expFile = path.join(dir, name + '.expected');
  if (!fs.existsSync(expFile)) return { ok: false, msg: 'missing .expected file' };
  const expected = fs.readFileSync(expFile, 'latin1');
  const out = [], err = [];
  let thrown = null;
  try {
    const rt = createRuntime({
      co,
      shuffle,
      root: here,
      args: [],
      stdout: (s) => { out.push(s); },
      stderr: (s) => { err.push(s); },
    });
    await rt.runFile(file);
  } catch (e) {
    thrown = e;
  }
  const actual = out.join('');
  if (thrown) {
    let m = thrown && thrown.value !== undefined ? thrown.value : thrown && thrown.message ? thrown.message : String(thrown);
    if (typeof m !== 'string') m = String(m);
    const partial = actual === expected ? '' : ` (stdout so far: ${diff(expected, actual)})`;
    return { ok: false, msg: `uncaught error: ${m.split('\n')[0].slice(0, 160)}${partial}` };
  }
  if (actual !== expected) return { ok: false, msg: diff(expected, actual) };
  return { ok: true };
}

const matches = (name) => filters.length === 0 || filters.some((f) => name.includes(f));

const casesDir = path.join(here, 'cases');
const jobs = [];
for (const name of listCases(casesDir)) {
  if (!matches(name)) continue;
  const isCo = name.startsWith('co-');
  if (!isCo) jobs.push({ dir: casesDir, name, co: false });
  if (withCo) jobs.push({ dir: casesDir, name, co: true });
}

let passed = 0, failed = 0;
for (const job of jobs) {
  const r = await runOne(job.dir, job.name, job.co);
  const tag = job.co ? 'co' : 'sync';
  if (r.ok) { passed++; if (verbose) log(`ok   ${job.name} [${tag}]`); }
  else { failed++; log(`FAIL ${job.name} [${tag}]: ${r.msg}`); }
}

if (withUncertain) {
  const uncDir = path.join(here, 'uncertain');
  let up = 0, uf = 0;
  for (const name of listCases(uncDir)) {
    if (!matches(name)) continue;
    const co = name.startsWith('co-');
    if (co && !withCo) continue;
    const r = await runOne(uncDir, name, co);
    if (r.ok) up++;
    else { uf++; log(`INFO uncertain/${name} [${co ? 'co' : 'sync'}]: ${r.msg}`); }
  }
  log(`UNCERTAIN (not gating) agreed=${up} differed=${uf}`);
}

log(`RESULT passed=${passed} failed=${failed}`);
process.exitCode = failed === 0 ? 0 : 1;
}
