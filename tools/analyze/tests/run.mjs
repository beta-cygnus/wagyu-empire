#!/usr/bin/env node
// tools/analyze/tests/run.mjs — self-tests of the round-D analyzer checks (check-contracts.mjs).
//
//   node tools/analyze/tests/run.mjs [--verbose]
//
// Every case is a pair of tiny projects under fixtures/<case>/{good,bad}. The bad one carries the defect (or, for
// a recognised pattern, lacks it) and must produce the finding; the good one must not. Prints one line per check
// and "RESULT passed=<n> failed=<n>"; exit code 1 on any failure.
//
// New checks (classes of cross-team defects that happened in this project):
//   payload-field    PAYLOAD-FIELD-UNSENT  a subscriber reads payload.<f> that no emit site of the event sends
//   command-args     CMDARG-UNREAD         the client sends args.<f> that the command's handler never reads
//   config-key       CONFIG-KEY-MISSING    a literal id / text key looked up in a Config catalog that lacks it
// Recognised patterns (false positives of round C):
//   event-constant   ev.name == RESET where RESET is a module constant / another module's export
//   wildcard-global  Net.onEvent("*") + string.sub(name, 1, 7) ~= "Global." + a dispatcher over the stripped kind
//   forwarding       drainEvents -> enqueue -> s.queue -> RemoteEvent:FireClient (forwarded, not unhandled)
//   unlock-constant  unlocks[Products.FOUNDER_UNLOCK]
//   screen-autoopen  a screen with order 0 and autoOpen = true, read by the screen manager
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { analyze } from '../check-contracts.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const CASES = [
  { name: 'payload-field', kind: 'PAYLOAD-FIELD-UNSENT', keys: ['Herd.CalfBought.cowName'] },
  { name: 'command-args', kind: 'CMDARG-UNREAD', keys: ['Herd.BuyCalf.offerID', 'Herd.Release.id'] },
  { name: 'config-key', kind: 'CONFIG-KEY-MISSING', keys: ['premum', 'oats'] },
  { name: 'event-constant', kind: 'EVENT-UNHANDLED', keys: ['Kernel.PrestigeReset'] },
  { name: 'wildcard-global', kind: 'EVENT-UNHANDLED', keys: ['Global.Milestone'], quiet: ['Global.A5Landed'] },
  { name: 'forwarding', kind: 'EVENT-UNHANDLED', keys: ['Herd.CalfBought'] },
  { name: 'unlock-constant', kind: 'UNLOCK-UNCHECKED', keys: ['perm.founder'] },
  { name: 'screen-autoopen', kind: 'SCREEN-UNREACHABLE', keys: ['Tutorial'] },
];

function findings(root) {
  const res = analyze(root, ['src']);
  const out = [];
  for (const c of Object.values(res.contracts)) for (const f of c.findings) out.push(f);
  return { out, res };
}

const verbose = process.argv.includes('--verbose');
let passed = 0, failed = 0;
const check = (ok, label) => { if (ok) passed++; else failed++; console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}`); };
const t0 = Date.now();
for (const c of CASES) {
  const bad = findings(join(HERE, 'fixtures', c.name, 'bad'));
  const good = findings(join(HERE, 'fixtures', c.name, 'good'));
  if (verbose) for (const [side, r] of [['bad', bad], ['good', good]]) for (const f of r.out) console.log(`   ${c.name}/${side}: ${f.kind} ${f.key} ${f.message}`);
  for (const k of c.keys) {
    check(bad.out.some((f) => f.kind === c.kind && f.key === k), `${c.name}: bad sample reports ${c.kind} ${k}`);
    check(!good.out.some((f) => f.kind === c.kind && f.key === k), `${c.name}: good sample is quiet about ${k}`);
  }
  for (const k of c.quiet || []) check(!bad.out.some((f) => f.kind === c.kind && f.key === k), `${c.name}: bad sample is still quiet about ${k}`);
  check(!bad.res.parseErrors.length && !good.res.parseErrors.length, `${c.name}: fixtures parse`);
}
// the forwarded events are listed (not lost) on the good forwarding sample
{
  const { res } = findings(join(HERE, 'fixtures', 'forwarding', 'good'));
  check((res.contracts.events.forwarded || []).some((x) => x.key === 'Herd.CalfBought'), 'forwarding: good sample lists Herd.CalfBought as forwarded to the client');
}
console.log(`RESULT passed=${passed} failed=${failed} (${Date.now() - t0} ms)`);
process.exitCode = failed ? 1 : 0;
