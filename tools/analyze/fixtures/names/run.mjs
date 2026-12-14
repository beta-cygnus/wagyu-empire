#!/usr/bin/env node
// tools/analyze/fixtures/names/run.mjs — fixture tests for check-names.mjs (S1).
// Every sub-directory is a mini project (default.project.json + src + tests) with an expected.txt listing
// the findings it must produce as "KIND file:line" lines ('#' comments allowed; empty = must be clean).
// Prints "ok <case>" / "FAIL <case>" (+ diff) per case, then "RESULT passed=<n> failed=<n>".
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { analyzeProject } from '../../check-names.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const filter = process.argv[2];
let passed = 0;
let failed = 0;
for (const name of fs.readdirSync(HERE).sort()) {
  const dir = path.join(HERE, name);
  const expFile = path.join(dir, 'expected.txt');
  if (!fs.statSync(dir).isDirectory() || !fs.existsSync(expFile)) continue;
  if (filter && !name.includes(filter)) continue;
  const expected = fs.readFileSync(expFile, 'utf8').split(/\r?\n/).map((l) => l.trim()).filter((l) => l && !l.startsWith('#'));
  let got;
  let res;
  try {
    res = analyzeProject(dir);
    got = res.findings.map((f) => `${f.kind} ${f.file}:${f.line}`);
  } catch (e) {
    failed++;
    process.stdout.write(`FAIL ${name}: internal error ${e && e.stack}\n`);
    continue;
  }
  const rest = [...got];
  const missing = [];
  for (const e of expected) {
    const i = rest.indexOf(e);
    if (i >= 0) rest.splice(i, 1);
    else missing.push(e);
  }
  if (missing.length === 0 && rest.length === 0) {
    passed++;
    process.stdout.write(`ok ${name} (${got.length} findings, ${res.files} files)\n`);
  } else {
    failed++;
    process.stdout.write(`FAIL ${name}\n`);
    for (const m of missing) process.stdout.write(`  missing:    ${m}\n`);
    for (const r of rest) {
      const f = res.findings.find((x) => `${x.kind} ${x.file}:${x.line}` === r);
      process.stdout.write(`  unexpected: ${r} ${f ? f.message : ''}\n`);
    }
  }
}
process.stdout.write(`RESULT passed=${passed} failed=${failed}\n`);
process.exitCode = failed > 0 ? 1 : 0;
