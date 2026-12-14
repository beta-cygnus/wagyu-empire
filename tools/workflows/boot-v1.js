export const meta = {
  name: 'wagyu-headless-boot',
  description: 'Wire the class database and services into the Roblox mock, boot the whole game headlessly, then four end-to-end test writers drive it through real remotes and the real interface',
  phases: [
    { title: 'Integrate', detail: 'mock integration, standard boot check, end-to-end test kit' },
    { title: 'End to end', detail: 'first session, every screen, persistence and purchases, multiplayer and world' },
  ],
}

const ROOT = args.root

const ERULES = `You are an engineer on "Wagyu Empire", a Roblox business simulator written in Luau (server-authoritative; pure simulation core under src/shared, server under src/server, client under src/client; the whole interface and world are built from code). There is no Roblox engine on this machine. Instead the project has its own Luau runtime (tools/luau-node) and a headless stand-in for the engine (tools/rbxmock) on which the real, unmodified game code runs: server, several clients, remotes, DataStores, purchases, GUI, on a virtual clock.
Project root (your working directory): ${ROOT}
Read first, in one batch: tools/rbxmock/README.md, design/HEADLESS_FRAME.md section 4 (the mock's contract: world API, realms, report), design/TECH_FRAME.md sections 6, 7 and 9 (how the game uses Roblox, security rules, which team owns which file), design/GAME_FRAME.md sections 1 to 4 and 10 (what the player should experience; monetization rules). The teams' as-built summaries are in design/specs/ (G8_Server.md, G9a_UIKit.md, G9b_App.md and the four screen summaries G10..G12b, G13a_World.md, G13b_WorldClient.md): read the ones your task touches; the code is ground truth.
How to run Luau here: node tools/luau-node/run.mjs --co <script.luau> [args]. Mock tests: node tools/luau-node/run.mjs --co tools/rbxmock/tests/run.luau [filter]. Product unit specs: node tools/luau-node/run.mjs --co tests/run.luau <SpecName ...> (always pass names; files called RT_* there are slow red-team specs).
Hard rules: work only inside the project root; no downloads, installs or network; one short process at a time (give every run a timeout), no servers, no ports, no background processes; never launch Roblox Studio; never stop a process you did not start; no git. NEVER edit anything under src/ or tests/specs/: game defects go to the owning team as routed request lines, and the owners fix them in the next round.
Routed request format, one line each, in design/requests/<YourRole>.md:   -> <Team> | <file:line or file:function> | <what is wrong, the evidence (error text or observed versus expected), and a suggested fix>     where <Team> is the owner from TECH_FRAME section 9.
Deciding MOCK versus GAME: when something fails, ask whether real Roblox would fail or misbehave the same way. If yes it is a GAME defect (route it). If the mock is wrong or incomplete it is a MOCK defect.
The game teams are fixing their code at this same moment, so behaviour can change under you: re-run before you report, and never report a defect you have not just reproduced.
Timing evidence: your very first shell command must be  Get-Date -Format o  (report its output as startedAt) and your very last must be the same command (report as finishedAt).
Budget discipline: save every file the moment it is drafted; files you own may already exist from an interrupted attempt (keep what is good, finish what is missing); batch independent tool calls into one message; never re-read a file you just wrote.
Keep the summary field of your report under 120 words.`

const E_RESULT = {
  type: 'object',
  properties: {
    role: { type: 'string' },
    summary: { type: 'string' },
    filesWritten: { type: 'array', items: { type: 'string' } },
    results: { type: 'string' },
    gameDefects: { type: 'array', items: { type: 'string' } },
    mockDefects: { type: 'array', items: { type: 'string' } },
    openIssues: { type: 'array', items: { type: 'string' } },
    startedAt: { type: 'string' },
    finishedAt: { type: 'string' },
  },
  required: ['role', 'summary', 'filesWritten', 'gameDefects', 'openIssues', 'startedAt', 'finishedAt'],
}

const MI_PROMPT = `${ERULES}

Role MI: mock integrator. You own every file under tools/rbxmock/ and tests/e2e/{run.luau,Example.e2e.luau}; the engineers who wrote the pieces are done.
State: the core passes its specs and runs on the runtime (README.md and tests/smoke-boot.luau exist). The class database (Classes*.luau, Enums.luau), the platform services (Services/* with InstallPlatform.luau) and the interaction and visual services (Services/* with InstallVisual.luau) were written afterwards and are NOT yet part of what Mock.new builds by default. Their authors left integration notes in tools/rbxmock/requests/M2.md, M3a.md and M3b.md: read them first, they say exactly what the core must change. All 166 mock tests pass today.
Do the following in order, re-running the mock tests after each step:
1. Make Mock.new install the class database (validation according to the strict option, default "warn"), InstallPlatform and InstallVisual by default, with options to leave each out for the core's own unit tests. Apply the core changes the three request notes ask for (including the enum type prefix and the wrong seed enum values the class-database author reported). world:click, world:type, world:key and world:trigger must end up in the interaction services' implementations.
2. Re-run node tools/rbxmock/tools/survey.mjs (the game's client is complete now, it was not when the survey first ran) and close every gap between surface.json and the mock: every service, class, member, enum item and datatype member the game uses must exist. Report what is still missing.
3. Turn tests/smoke-boot.luau into the project's standard boot check: server start; two players joining, each with a client; 30 virtual seconds; one player leaving; a rejoin; shutdown through BindToClose with saves. Per phase it prints the errors with tracebacks (realm, file:line), warnings, unknown members, unimplemented methods that were hit (with counts) and marshalling losses, and it ends with one line  RESULT errors=<n> unknown=<n> unimplemented=<n> marshal=<n> warnings=<n>  (exit code 0 always: it is a report). Add  --json <file>.
4. Run it and triage every entry as MOCK (fix it now and add a mock spec) or GAME (route it in design/requests/BOOT.md, with the prefix BOOT: in the text). Repeat until every remaining entry is a routed GAME defect or is listed in openIssues.
5. Four engineers will write end-to-end tests on your work immediately after you. Give them tools/rbxmock/E2EKit.luau and a one-page guide tools/rbxmock/E2E.md: world setup for this game (project file, viewport and touch options, shared storage for two servers), joining a player and waiting until the client is ready, finding interface elements (by the HintId attribute the screens set, by name, by text), opening a screen the way a player does (through the HUD) and directly, clicking and typing, waitFor(predicate, timeoutSeconds) on the virtual clock, serverState(player) (the authoritative state) and clientState(player) (what replication delivered), the DataStore contents, simulating purchases and DataStore failures, expectNoErrors(), and the five most common pitfalls. Prove it with tests/e2e/Example.e2e.luau (a player joins, the HUD appears, one screen opens and closes, no errors) and the runner tests/e2e/run.luau [filter], which discovers tests/e2e/*.e2e.luau and prints ok / FAIL lines and RESULT passed=<n> failed=<n> files=<n>. Each test must get a fresh world.
If a defect in the runtime (tools/luau-node) blocks you, fix it minimally and add a conformance case; another engineer is verifying that directory at this moment, so re-read a file right before you edit it, and use targeted edits, never whole-file rewrites.
results = the final RESULT lines of the mock tests, the boot check and the example test. gameDefects = what you routed. mockDefects = what you fixed in the mock.`

const E2E_COMMON = `The mock integrator has just finished: read tools/rbxmock/E2E.md and tools/rbxmock/E2EKit.luau, and copy the shape of tests/e2e/Example.e2e.luau. Run your tests with  node tools/luau-node/run.mjs --co tests/e2e/run.luau <filter> .
Drive the game the way a player and the platform do: through the real interface (clicks on real buttons, typed text), real remotes and the mock's platform hooks. Reach into server state only to set up a scenario (for example a late-game save) or to assert. A test that passes while the screen shows nothing sensible is worthless: assert on what the player would see (text of labels, visibility, counts) as well as on state.
When a test fails, find out why before you move on, and reproduce it once more. GAME defect: write the routed request line (shortest reproduction, observed versus expected, suggested fix) and keep the failing test: it is the owner's proof and later the regression guard. MOCK defect: fix it in tools/rbxmock with a small, additive, targeted edit (use edits, never whole-file rewrites: three other engineers are working on the same directory; re-read a file right before editing it) and add a mock spec for it; if the fix is large, note it in tools/rbxmock/requests/<YourRole>.md and work around it. A wrong expectation of yours: correct the test.
Before you finish, every remaining failing test must correspond to a routed GAME defect.
results = the RESULT line of your files. gameDefects = the routed defects, most serious first. mockDefects = what you fixed or noted in the mock.`

const E2E = [
  {
    key: 'E1', name: 'first-session', files: 'tests/e2e/E1_*.e2e.luau',
    task: `the first session, start to finish. A brand-new player joins: loading screen, HUD, the tutorial. Follow the tutorial exactly as it instructs (it points at interface elements through HintIds): open the calf shop, take the starter calf, feed it, care for it, let it grow (advance virtual time; use the same time-skip the game sells only if a step demands it), sell it, watch the grade reveal, receive the money, and continue through every tutorial step to the end, then the first quests, the first facility upgrade and the first unlock of a new system. At every step assert what the player sees (the hint points at an element that exists and is visible, texts are not empty, numbers are formatted, the quest tracker advances) and that the client's replicated state equals the server's. Record how many virtual seconds each tutorial step takes and compare with the session targets of GAME_FRAME: a step that needs waiting with nothing to do is a design defect to route (to G6b for quests and tutorial, or to the system's owner). Then the second session: leave, come back after eight virtual hours, check the offline summary screen and that the numbers on it match the server's.`,
  },
  {
    key: 'E2', name: 'every-screen', files: 'tests/e2e/E2_*.e2e.luau',
    task: `every screen and every button. For each registered screen, on three devices (phone 390x844 with touch, tablet 1024x768 with touch, desktop 1920x1080 with mouse and keyboard) and with two saves (brand new, and a rich late-game save that you build through server commands and time skips so that every system is unlocked and populated): open it, check it built without errors, check the layout (the main panel lies inside the viewport, no visible element has zero size, no visible text label is empty or shows a raw key, placeholder or "nil", scrolling lists have a canvas at least as large as their content, touch targets on phone are at least 44 pixels), press every visible button once (the harmless ones first; for buttons that spend or destroy, assert the confirmation or the result instead), close it, and check that nothing leaks: open and close each screen 30 times and compare the instance count and the number of live connections before and after. A screen that is locked for the save must say why and what unlocks it. Also check keyboard and gamepad paths the client shell documents (close with Escape or B, tab switching).`,
  },
  {
    key: 'E3', name: 'persistence-and-money', files: 'tests/e2e/E3_*.e2e.luau',
    task: `persistence, purchases and hostile clients. Persistence: progress survives leave and rejoin exactly; autosave cadence; saves on shutdown through BindToClose with eight players inside the time limit; two servers on shared storage (the same player joining a second server while the first still holds the session: no duplication, no lost progress, the player is told); DataStore failures (failNext / failWhen on reads and on writes, long outages): retries, no data loss, no overwrite of a good save by an empty one, the player is informed, the server never crashes; a save written by a newer schema is refused without being overwritten. Purchases: each game pass changes exactly what GAME_FRAME section 10 says once owned, also when bought mid-session; each developer product is granted exactly once through ProcessReceipt, a receipt arriving while the player's data is not loaded or a save fails is answered NotProcessedYet and granted on redelivery after rejoin, never twice; a restricted-policy player (paid random items restricted, external links not allowed) is shown nothing that violates policy. Hostile clients: from a client realm fire the game's remotes directly with garbage (wrong types, huge tables, NaN, unknown command names, server-only command names, another player's ids), flood them past the rate limit, call before Ready, and assert the server rejects with the documented error codes, stays up, never mutates state, and that one player's flood does not slow another player's commands.`,
  },
  {
    key: 'E4', name: 'multiplayer-and-world', files: 'tests/e2e/E4_*.e2e.luau',
    task: `multiplayer and the world. Eight players join one server: each gets a plot, the ninth case is handled as designed, plots show their owner's ranch summary and update when the owner progresses, a leaving player's plot is released and reusable. Social: visiting another ranch, praise with its cooldowns and limits (try to farm it between two accounts), leaderboards filling and refreshing, the server-wide announcement when someone grades an A5 reaching every client exactly once. World interactions: every proximity prompt and world interactable the world client documents opens the right screen for the right player only; distance and enabled rules hold; the world client builds cow models that follow the herd state. Load and stability over thirty virtual minutes with eight scripted players doing the core loop: count state patches and remote traffic per player per second (flag anything that grows with time or with herd size faster than linearly), instance count in the world over time (a steady climb is a leak), errors and warnings. Finally the shutdown sequence with all eight online.`,
  },
]

const e2ePrompt = e => `${ERULES}

Role ${e.key}: end-to-end tests, area "${e.name}". You own ${e.files} and design/requests/${e.key}.md.
Your area: ${e.task}
${E2E_COMMON}`

const run = (label, prompt, phaseName) =>
  agent(prompt, { label, phase: phaseName, schema: E_RESULT, model: 'opus', effort: 'high' }).then(r => r, e => null)
const slim = (r, name) => r
  ? { role: name, summary: r.summary, files: (r.filesWritten || []).length, results: r.results, gameDefects: r.gameDefects, mockDefects: r.mockDefects, openIssues: r.openIssues, startedAt: r.startedAt, finishedAt: r.finishedAt }
  : { role: name, failed: true }

phase('Integrate')
const MI = await run('MI:mock-integration', MI_PROMPT, 'Integrate')
if (!MI) {
  log('Mock integration failed: end-to-end writers not started. Resume this run to retry.')
  return { integrate: slim(MI, 'MI'), e2e: 'not started' }
}

phase('End to end')
log('Four end-to-end test writers start on the integrated mock')
const R = await parallel(E2E.map(e => () => run(e.key + ':' + e.name, e2ePrompt(e), 'End to end')))
return { integrate: slim(MI, 'MI'), e2e: R.map((r, i) => slim(r, E2E[i].key)) }
