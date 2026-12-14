export const meta = {
  name: 'wagyu-test-maintenance',
  description: 'Adjudicate the six disputed red-team failures and make the red-team suites fast; remove the analyzers\' known false positives',
  phases: [{ title: 'Maintain', detail: 'red-team suites; static analyzers' }],
}

const ROOT = args.root

const RULES = `You are an engineer on "Wagyu Empire", a Roblox business simulator written in Luau: a pure, deterministic simulation core under src/shared (Core, Config), a server under src/server, a client under src/client; 18 game teams own the files (design/TECH_FRAME.md section 9) and are changing code at this very moment in fix round D.
Project root (your working directory): ${ROOT}
Tests run without Roblox on the project's own Luau runtime:  node tools/luau-node/run.mjs --co tests/run.luau <SpecName ...>  (always pass spec names). Runs are limited machine-wide (8 at a time) and may print that they wait for a slot: that is normal, never start runs in parallel.
HARD RULES: never edit src/**. Edit only the files your role owns. No git, no downloads, no network, never start Roblox Studio. Another program on this machine works on a different game: never touch any process or file this project did not create.
A game defect becomes one routed line appended to design/requests/MAINT.md:   -> <Team> | <file:line or file:function> | <observed versus expected, the evidence, a suggested fix>
Timing evidence: your very first shell command must be  Get-Date -Format o  (report as startedAt) and your very last the same (finishedAt).
Budget discipline: save every file the moment it is drafted; batch independent tool calls; never re-read a file you just wrote. Write files as UTF-8 without a byte-order mark. Keep the summary field under 120 words.`

const RESULT = {
  type: 'object',
  properties: {
    role: { type: 'string' },
    summary: { type: 'string' },
    filesWritten: { type: 'array', items: { type: 'string' } },
    results: { type: 'string' },
    verdicts: { type: 'array', items: { type: 'string' } },
    gameDefects: { type: 'array', items: { type: 'string' } },
    openIssues: { type: 'array', items: { type: 'string' } },
    startedAt: { type: 'string' },
    finishedAt: { type: 'string' },
  },
  required: ['role', 'summary', 'filesWritten', 'results', 'gameDefects', 'openIssues', 'startedAt', 'finishedAt'],
}

const RTM = `${RULES}

Role RTM: maintainer of the red-team suites. You own tests/specs/RT_Money.spec.luau, RT_Time.spec.luau, RT_Gates.spec.luau, RT_Saves.spec.luau (their authors are gone) and nothing else. These suites attack the simulation as a cheating or unlucky player would (money exploits, clocks and cooldowns, gates and validation, corrupted saves). After three fix rounds 437 of 443 tests pass. The orchestrator's run on the current code at 22:11:
  RT_Money 98 passed, 1 failed: "the free starter calf stays free only for a player who is really broke (no refundable-spend dodge)": setup: Herd.BuyCalf failed: InsufficientFunds
  RT_Time 96 passed, 4 failed: "a clock wobble across midnight does not reopen today's claimed daily quests": expected 20415600 to be 10215600; "care done on a fast-clock server cannot lock that care action for days": expected {actionId = "brush", cowId = "c5", readyAt = 1700000106} to be nil; "a fast server clock cannot lock the VIP daily gift for days": expected {yen = 9000} to be nil; "rejoining does not refresh the calf offers early (the refresh timer and paid reroll stand)": expected 1 to be 0
  RT_Gates 114 passed, 0 failed
  RT_Saves 129 passed, 1 failed: "a queued research item with a corrupted 'paid' (1e12) does not refund more than its cost": Research.Cancel refunded 47,000,000 for a 5,000,000 tech
The owning teams say five or six of these are mistakes in the tests, not in the game (a successful command returns (true, resultTable), so checking the second value with toBeNil is wrong; a setup that stops at "Full" with pen capacity 2; a refusal that IS the fix counted as a setup failure; Research.Cancel also cancels and refunds every queued dependant; a daily quest drawn by the seed that pays on the wobble day). Their arguments are in design/reports/reconcile-C.result.txt (search for "Mistake in the test", "test artifact", "RT_") and in design/inbox/G1.resolved.md, G5.resolved.md, G6b.resolved.md, G8.resolved.md.
Task 1, adjudicate each of the six independently of what the teams claim. Read the test, read the game code it exercises, reproduce. Verdict per test, with the evidence: TEST WRONG (fix the test so that it still attacks the same exploit and still fails if the exploit comes back) or GAME WRONG (keep the test, route the defect). For every test you change, PROVE it can still fail: copy src/shared and tests into build/run/rt-mutant/ (same relative layout, so the specs' relative requires resolve), undo the game-side fix in the copy with a minimal edit, run the spec from the copy and show the test fails there; then show it passes on the real tree. A teams' claim you cannot confirm stays a GAME WRONG.
Task 2, make the suites cheap. Alone on an idle machine the four files took 7.4 minutes in parallel; last round seven teams ran RT_Saves at once and each run took 10 to 25 minutes, which starved the machine. Measure where the time goes (per describe block and per test; the runtime is an interpreter written in JavaScript, so allocation-heavy setup is the usual cost) and cut it without weakening any assertion: share an expensive prepared state through a deep copy instead of rebuilding it, shorten simulated spans that do not matter to the assertion, split a file if that lets teams run only their part. Target: every RT file under 90 seconds alone. Report before and after per file, and confirm the pass/fail set is identical before and after the speed-up (apart from your Task 1 fixes).
Task 3, one more attack pass while you are in there: for each of the four themes add the three strongest attacks that the suites do not yet contain and that the fixes of the last rounds might have opened (for example: the new clamps on load used to launder a value into the legal range and then multiply it; the new income caps bypassed by splitting or by prestige; the lock and cooldown clamps used to skip a cooldown). A new test that fails is a GAME WRONG: route it and keep it.
results = the four RESULT lines before and after, and seconds per file before and after. verdicts = one line per adjudicated test. gameDefects = routed defects.`

const AN = `${RULES}

Role AN: maintainer of the static analyzers. You own tools/analyze/** (check-names.mjs, check-contracts.mjs, their helpers and tests) and nothing else. They cross-check the code base without running it (names of commands, events, stats, hints, screens, unlock flags, modifiers used on both sides of a contract). Current state on the tree:  node tools/analyze/check-names.mjs  ->  RESULT files=243 problems=0 ;  node tools/analyze/check-contracts.mjs  ->  RESULT files=243 problems=0 . The teams reported these false positives and blind spots in round C (details in design/reports/reconcile-C.result.txt, search for "ANALYZER", and in design/inbox/_unrouted.md):
- EVENT-UNHANDLED for "Kernel.PrestigeReset": Sim.dispatch handles it by comparing with a constant (ev.name == PRESTIGE_RESET).
- EVENT-UNHANDLED / EVENT-UNEMITTED around the client: Net.onEvent("*") is the all-events wildcard, and "Global.<kind>" handlers match GameService.broadcast(kind, ...) (the client prefixes "Global."). Events that the server forwards to the client by design are reported as unhandled notes for a dozen systems.
- UNLOCK-UNCHECKED "perm.founder": read through a constant (unlocks[Products.FOUNDER_UNLOCK]).
- STAT-UNREFERENCED / HINT-UNREFERENCED notes that are intended (display stats, tutorial anchors); SCREEN-UNREACHABLE for a screen opened at boot (autoOpen).
Task: make the analyzers understand these patterns for real (resolve simple constants within a module and across a require; treat the wildcard subscription and the Global prefix as what they are; model server-to-client forwarding from the code that does it, not from a list of names), so that what remains printed is worth a human's time. Do not silence a category wholesale and do not add an allow-list of names where the pattern can be recognised. Then go the other way: find three classes of real cross-team defects that the analyzers still cannot see and that have actually occurred in this project (read design/requests/*.md and design/inbox/*.resolved.md for what went wrong between teams: a field read under a name nobody writes, a command the client sends that no handler validates, an icon or text key missing from a config) and add the check for each, with a self-test under tools/analyze/tests that shows the check fires on a small bad sample and stays quiet on a good one.
Every finding that the improved analyzers print on the real tree and that you verified by reading the code is a game defect: route it. Keep the output format and the final RESULT line stable (other tools parse it), and keep both analyzers under 20 seconds.
results = the RESULT lines before and after, with the number of notes per category before and after. gameDefects = routed defects.`

phase('Maintain')
const out = await parallel([
  () => agent(RTM, { label: 'RTM red-team suites', phase: 'Maintain', schema: RESULT, model: 'opus', effort: 'high' }),
  () => agent(AN, { label: 'AN analyzers', phase: 'Maintain', schema: RESULT, model: 'opus', effort: 'high' }),
])
return out.filter(Boolean)
