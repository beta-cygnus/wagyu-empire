// ---------------------------------------------------------------------------------------------
// Reconciliation round: every team closes the seams on its own side. Inputs per team: the requests
// other teams addressed to it (design/inbox/<Team>.md, routed by tools/route-requests.mjs), the
// mechanical checks on its files, and (when a runtime exists) the spec results.
//   args = { root, groups: [team keys], note?: string }
// ---------------------------------------------------------------------------------------------
const EXTRA_SPEC = {
  K: 'design/specs/K_Kernel.md', G7: 'design/specs/G7_Data.md',
  G10: 'design/specs/G10_ScreensA.md', G11: 'design/specs/G11_ScreensB.md',
  G12a: 'design/specs/G12a_ScreensC.md', G12b: 'design/specs/G12b_ScreensD.md',
}
const specOf = g => g.specFile || EXTRA_SPEC[g.key]
const WANT = args.groups || GROUPS.map(g => g.key)
const NOTE = args.note || ''

const recPrompt = g => `${RULES}

${g.charter}

THIS RUN IS A RECONCILIATION ROUND. It overrides anything above about a "spec stage", an "audit", or building from scratch. You are the team that owns the files in the charter above. They exist: they were built in parallel with every other team's files, each team coding against the frames only, so the seams between teams have never been checked. Your job is to close the seams on YOUR side and to leave your files mechanically clean.
${NOTE}
Inputs. Read them first, in one batch:
1. design/inbox/${g.key}.md: requests other teams addressed to you, routed mechanically from design/requests/*.md. Each line says who asks, which of your files, and what they need. Lines marked "seen" were routed in an earlier round: check design/inbox/${g.key}.resolved.md for your earlier decision and skip them unless that decision was never carried out. If the inbox file does not exist, nobody asked you for anything.
2. ${specOf(g)}: your own as-built summary. The summaries of the teams that asked are in design/specs/ when you need to see what they assumed.
3. Mechanical checks. Run  node tools/luau-node/check-syntax.mjs  (every file must parse). If they exist, also run  node tools/analyze/check-names.mjs  and  node tools/analyze/check-contracts.mjs  (see the header comment of each for options) and look at the findings in files you own. These analyzers are brand new: confirm each finding in the source before changing code, and report analyzer mistakes under openIssues with the prefix "ANALYZER:".
For every NEW request decide one of:
- ACCEPT: implement it completely. Pure modules get or extend a spec under tests/specs.
- ALREADY: your code does it. Name the function.
- DECLINE: one line why.
The frames outrank requests: decline what contradicts GAME_FRAME or TECH_FRAME. Interfaces that other teams already call stay compatible: additive changes only. If a request can only be met by a breaking change, decline it and say what the asker should do instead.
Write design/inbox/${g.key}.resolved.md (append to it if it exists), one line per request: ACCEPT | ALREADY | DECLINE, then who asked, the request in a few words, and what you did or why not.
Then make ${specOf(g)} match the code again (edit only the lines that changed) and append anything you now need from another team to design/requests/${g.key}.md (never delete earlier lines there).
Tests: if .tools/lune/lune.exe exists run  .tools/lune/lune.exe run tests/run.luau ; otherwise, if tools/luau-node/run.mjs exists, try  node tools/luau-node/run.mjs tests/run.luau  (that runtime is still being integrated: if it crashes inside tools/luau-node rather than in game code, say so and move on). Fix failures that are in your own files; report failures caused by other teams' files under openIssues with file and line. If nothing can run the specs, say "not executed" and desk-check what you changed.
Report: summary; filesWritten = the files you changed; openIssues; requests = requests you declined or could not finish; testsRun = the final RESULT line or "not executed"; linesOfCode = lines you added or changed.`

const picked = GROUPS.filter(g => WANT.indexOf(g.key) >= 0)
phase('Reconcile')
log('Reconciliation round for: ' + picked.map(g => g.key).join(' '))
const out = await parallel(picked.map(g => () =>
  agent(recPrompt(g), { label: 'reconcile:' + g.key, phase: 'Reconcile', schema: RESULT, model: 'opus', effort: 'high' })))
return out.map((r, i) => r
  ? { key: picked[i].key, summary: r.summary, files: (r.filesWritten || []).length, loc: r.linesOfCode, openIssues: r.openIssues, requests: r.requests, tests: r.testsRun, startedAt: r.startedAt, finishedAt: r.finishedAt }
  : { key: picked[i].key, failed: true })
