export const meta = {
  name: 'wagyu-studio-lane',
  description: 'Automated full-stack tests in real Roblox Studio without mouse or keyboard: a locked, focus-safe runner, then unit specs on the real Luau VM, every screen, the first-session flow and multiplayer, then an independent verification',
  phases: [
    { title: 'Runner', detail: 'locked, focus-safe Studio launcher, driver, test place, boot suite' },
    { title: 'Suites', detail: 'unit specs on the real VM, client audit and tour, first-session flow, multiplayer' },
    { title: 'Verify', detail: 'fresh runs of every suite, mutation check, report' },
  ],
}

const ROOT = args.root

const SRULES = `You are an engineer on "Wagyu Empire", a Roblox business simulator written in Luau (server-authoritative; pure simulation core under src/shared, server under src/server, client under src/client; the whole interface and world are built from code). The game was built and tested headlessly so far (own Luau runtime tools/luau-node, engine stand-in tools/rbxmock). Since tonight it also runs in REAL Roblox Studio on this machine, started from the command line with no mouse or keyboard: read design/STUDIO_FRAME.md completely before anything else. Its section 1 lists measured facts, section 3 is the contract you implement (file names, owners, suites, report shape).
Project root (your working directory): ${ROOT}
Also read, in the same first batch: design/TECH_FRAME.md sections 6, 7 and 9 (how the game uses Roblox, security rules, which team owns which file) and the as-built summaries in design/specs/ that your task touches (G8_Server.md, G9b_App.md for the client shell and its public API, the screen summaries G10..G12b, G13a/G13b for the world). The code is ground truth.
HARD RULES, no exceptions:
- Another program on this machine is working on a different game and also runs Roblox Studio and Roblox Player. Never stop, read or touch any process, window, log or file that this project did not create. Never stop a process by name: only by the process id of something you started in this task, after checking its command line contains this project's build\\run path.
- Start Studio only through  node tools/studio/run.mjs  (it serialises launches with a lock, keeps Studio from taking the keyboard, and stops only its own process). One Studio run at a time; every run has a timeout. Never use mouse, keyboard, screenshot, browser or computer-use tools.
- Studio runs are expensive (40 to 120 seconds, about 3 GB of memory, a window on the owner's screen): think before each run, put several checks in one run, and stay under about 25 runs.
- No downloads, installs, network requests, ports opened by our code, publishing or saving to Roblox, and nothing written under %LOCALAPPDATA%\\Roblox (no plugins, no settings). No git.
- Studio's logs contain the signed-in user's id and machine ids: never copy them into any file, report or request (write <id>).
- Never edit src/** or tests/specs/**. A game defect becomes one routed line in design/requests/STUDIO.md (append, never rewrite the file; other engineers append too):   -> <Team> | <file:line or file:function> | STUDIO: <observed versus expected on the real engine, the evidence, a suggested fix>    where <Team> is the owner from TECH_FRAME section 9. Report only what you reproduced in your latest run: the game teams are changing code at the same time.
- In a normal play session (StudioTestService:GetTestArgs() returns nil) every test script must do nothing at all: the same test place is what the owner will play.
Useful: node tools/luau-node/check-syntax.mjs <files> parses Luau without Studio; node tools/studio/read-log.mjs prints the script output of a Studio log.
Timing evidence: your very first shell command must be  Get-Date -Format o  (report its output as startedAt) and your very last must be the same command (report as finishedAt).
Budget discipline: save every file the moment it is drafted; files you own may already exist from an interrupted attempt (keep what is good, finish what is missing); batch independent tool calls into one message; never re-read a file you just wrote. Write files as UTF-8 without a byte-order mark.
Keep the summary field of your report under 120 words.`

const S_RESULT = {
  type: 'object',
  properties: {
    role: { type: 'string' },
    summary: { type: 'string' },
    filesWritten: { type: 'array', items: { type: 'string' } },
    results: { type: 'string' },
    studioRuns: { type: 'number' },
    gameDefects: { type: 'array', items: { type: 'string' } },
    engineFacts: { type: 'array', items: { type: 'string' } },
    openIssues: { type: 'array', items: { type: 'string' } },
    startedAt: { type: 'string' },
    finishedAt: { type: 'string' },
  },
  required: ['role', 'summary', 'filesWritten', 'results', 'gameDefects', 'openIssues', 'startedAt', 'finishedAt'],
}

const SR_PROMPT = `${SRULES}

Role SR: the Studio runner. You go first and alone; four engineers build their suites on your work immediately after you, so the contract in STUDIO_FRAME section 3 must hold exactly. Because the runner does not exist yet, you (and only you) may start RobloxStudioBeta.exe directly while you build it: one process at a time, always keep its process id, always stop it yourself.
Deliver, in this order:
1. tools/studio/run.mjs as specified in STUDIO_FRAME section 3, plus  --project <file>  (default tests/studio/studio.project.json) and  --hold <seconds> . Details that matter: the lock file holds the runner's and Studio's process ids and is reclaimed when its holder is dead (a Studio left over from a dead runner is stopped only if its command line contains this project's build\\run path); the log is chosen by creation time AND by the run's place path in its command line; quoted output has long digit runs and GUIDs replaced by <id>; exit code 0 only when the suite passed; on timeout the runner stops its own Studio process id and its child processes (multiplayer mode starts children) and nothing else.
2. Keeping Studio out of the way (fact 10): a small helper (PowerShell with user32 calls is fine, tools/studio/win.ps1) that remembers the foreground window before launch and, unless --show is given, as soon as Studio's main window exists minimises it WITHOUT activating it (or, if a minimised Studio turns out not to run the play session at normal speed, sends it to the bottom of the window order without activating) and gives the foreground back; repeat when the play test starts if Studio activates itself again. Measure it: a boot run that counts Heartbeat per second on server and client while minimised, and report the numbers. --show leaves the window alone (the orchestrator uses it to take screenshots).
3. tools/studio/driver.template.luau, tests/studio/studio.project.json (extend tools/build-rbxlx.mjs only if the project file needs something it lacks, and keep its self-verification passing), tests/studio/shared/Bus.luau and Report.luau, and the boot suite: tests/studio/server/StudioTest.server.luau (dispatches on GetTestArgs().suite to ModuleScripts under tests/studio/server/suites/, always ends with EndTest(report), also when a suite throws or exceeds its own time limit) and tests/studio/client/StudioTest.client.luau (same dispatch for client-side suites under tests/studio/client/suites/, reports through the Bus). Suite boot: wait until the game's client reports ready (find the real signal in the client shell; do not guess), keep the session running for the hold time (default 20 s), collect every error and warning on both sides (LogService.MessageOut, ScriptContext.Error), and report. The four suites after you are added as ModuleScripts under those two suites folders by other engineers: make adding one need no edit to your files, and document the suite interface (what a suite module returns, what it receives, how a client suite and a server suite talk).
4. tools/studio/README.md: usage, the suite interface, how results are read, the pitfalls from STUDIO_FRAME plus the ones you hit.
Acceptance, all run by you at the end: three consecutive  node tools/studio/run.mjs --suite boot  runs end with errors=0 ended=clean; a run with  --args {"selfCheckFail":true}  reports failed=1 and exits 1; a run with a 20 second timeout against a suite that never ends is stopped and reports ended=timeout with no Studio process of ours left; two runners started at the same moment run one after the other.
results = those RESULT lines and the Heartbeat numbers. engineFacts = every new fact about Studio you measured (they go into STUDIO_FRAME). gameDefects = what you routed.`

const SUITE_COMMON = `The runner exists now: read tools/studio/README.md first (usage, the suite interface, pitfalls) and copy the shape of the boot suite. Iterate cheaply: parse your files with check-syntax before every Studio run, and never start a run just to find a typo.
When a check fails, find out why before moving on and decide: GAME defect (real Roblox shows the game is wrong: route it, and keep the failing check, it is the owner's proof and later the regression guard), a wrong expectation of yours (fix the test), or a runner problem (fix tools/studio minimally with a targeted edit if it is small, otherwise note it under openIssues; other engineers use the runner at the same moment, so never break its command line).
Before you finish, every remaining failure must correspond to a routed GAME defect.
results = the final RESULT line(s) of your suite. engineFacts = facts about the real engine that differ from what the headless mock assumes. gameDefects = the routed defects, most serious first.`

const SUITES = [
  {
    key: 'ST', name: 'unit specs on the real Luau VM', files: 'tests/studio/server/suites/Unit.luau (and helpers beside it)',
    task: `suite "unit": run the project's product unit specs on the real Luau VM. The test place carries a mirror of the repository layout under ServerStorage.Repo (src/shared and tests), so the specs' relative string requires resolve unchanged. Read tests/run.luau and tests/TestKit.luau to learn exactly how spec files register and run tests and how results are counted (the Lune-only parts of run.luau, file discovery and process arguments, are what you replace: enumerate the ModuleScripts under Repo.tests.specs). Skip files named RT_* unless args.rt is true. Yield between tests so no script-timeout fires; a test that itself runs too long is a finding. Report per-file passed/failed and the totals, and each failure's name and message.
The same specs pass on the project's own runtime: node tools/luau-node/run.mjs --co tests/run.luau <SpecName ...> (always pass the names; the latest total was 902 passed, 0 failed in 43 files, and game teams keep adding tests). Every difference between the two runtimes is the point of this suite. For each one decide and act: RUNTIME (tools/luau-node behaves unlike real Luau: describe the semantic difference precisely under engineFacts and add a failing-then-fixed conformance case if the fix is small), GAME (real Luau reveals a defect the home-built runtime hid: route it), or SPEC (the test depends on behaviour that is not portable: route it to the spec's owner). Also report wall-clock seconds for the whole suite on the real VM against the home-built runtime, and whether require-by-string in the mirror behaved exactly like the file layout (any surprise is an engineFact).`,
  },
  {
    key: 'SC', name: 'client audit and screen tour', files: 'tests/studio/client/suites/Client.luau and Tour.luau (and helpers beside them)',
    task: `suites "client" and "tour", inside a real play session, on the real client.
client: once the game's client is ready, (1) audit the HUD, then for every registered screen id open it through the client shell's own public API the way the HUD buttons do, wait until it has settled, audit it, close it. Audit = visible GuiObjects with zero size; visible elements lying outside the viewport; visible text that is empty, "nil", a raw key or placeholder, or does not fit its box (TextFits false, or TextBounds beyond AbsoluteSize when it is neither scaled nor wrapped: the first real run showed nav labels cut to "Achievem..." and "Leaderboa..."); visible HUD elements that intersect Roblox's own top-bar buttons (use GuiService.TopbarInset: in the first real run the HUD's top-left pill sat under the Roblox buttons); every distinct non-ASCII character used in visible text with the screens that use it (the first real run showed a missing-glyph box before the tutorial step title "A Gentle Brush": find which character that is). (2) Two harmless command round trips through the client's real network layer with the reply and the replicated state checked. (3) Open and close every screen ten times and compare instance counts and memory before and after (a steady climb is a leak). (4) Errors and warnings on the client during all of it.
tour: five seconds of plain HUD, then each screen in turn: open it, print  TOUR screen=<id> index=<i>/<n> , keep it open for args.hold seconds (default 4), close it; end the test afterwards. The orchestrator takes screenshots of the window during a tour, so nothing else may cover the screen (close tutorial pop-ups only if the shell offers a way a player has too).
A screen that is locked for a new player must say why and what unlocks it; to audit the unlocked versions ask the server side for a rich save: add a server suite helper that builds a late-game state through the server's own services and the simulation's commands (read how tests/Helpers.luau builds states), never by writing raw state.`,
  },
  {
    key: 'SF', name: 'first-session flow', files: 'tests/studio/client/suites/Flow.luau and tests/studio/server/suites/Flow.luau',
    task: `suite "flow": the first session on the real engine, driven by scripts inside the play session through the real remotes (the client suite uses the same client network API the screens use; the server suite may advance the simulation through the server's own services where a step needs waiting). Follow the tutorial in order as far as scripts can take it: starter calf, three care actions, feeding, growing (advance time), selling, the grade reveal, the money arriving, claiming the quest rewards, the first facility upgrade, the first unlock of a new system. After every step assert that the client's replicated state equals the server's authoritative state, that the HUD shows it (money text, quest tracker text, tutorial step text), and that no error or warning appeared. Then the second session inside the same run if the server offers a way to simulate it (leave and rejoin is not possible in play solo: say so and cover what can be covered, for example the offline summary through the server's own catch-up path).
Record for each tutorial step how it was completed, how long it took in real seconds, and every step that cannot be completed, with the reason: those are the most valuable findings. If tests/e2e/E1_*.e2e.luau exists (the same flow on the headless mock, written tonight), read it first and reuse what it learned; where the real engine behaves differently from the mock, say exactly how under engineFacts.`,
  },
  {
    key: 'SM', name: 'multiplayer', files: 'tests/studio/server/suites/Multi.luau, tests/studio/client/suites/Multi.luau, and the multi mode of tools/studio (coordinate through small targeted edits to run.mjs and the driver template)',
    task: `multiplayer on the real engine. First find out how StudioTestService:ExecuteMultiplayerTestAsync is called (probe argument shapes inside pcall from a driver and read the error texts; a probe driver may be a separate file under tools/studio/probes/) and make  node tools/studio/run.mjs --suite multi --mode multi --players 3  work: one server and three clients are separate Studio processes with separate logs, so the runner must find them (children of its own Studio process, logs by creation time and command line), collect all of them, and stop all of them and only them on timeout. Never more than 3 players (each process takes about 3 GB). If the method cannot be made to work in six runs, document exactly what happens and fall back to the -task StartServer / -task StartClient launch flags (STUDIO_FRAME facts 3 and 11; mind the case of the flags; if a port is needed check it is free first and do not use Studio's default), inside the same lock and process-id discipline.
suite "multi": every player gets a plot and a character; each client sees the other players' ranch headline and it updates when its owner progresses (make one player buy the starter calf through the real remotes); a server-wide announcement reaches every client exactly once; a player who leaves (if the test mode offers a way; otherwise say so) releases the plot; errors and warnings of the server and of every client. Report the join time per player and the server's Heartbeat rate with three players.`,
  },
]

const SV_PROMPT = `${SRULES}

Role SV: independent verifier of the Studio lane. The runner and five suites (boot, unit, client, tour, flow, multi) were written in the last hour by other engineers; your job is to find out what is actually true, not to confirm their reports. Read tools/studio/README.md, then:
1. Run every suite fresh, twice each (the unit suite once): record the RESULT lines, the durations and whether the two runs agree. A suite that passes once and fails once is flaky: find the cause.
2. Prove the suites can fail. Build mutant places without touching src/**: copy src to build/run/mutant-<n>/src, break exactly one thing per mutant, point a copy of the project file at it and run the suite that should catch it with --project. At least six mutants: a screen whose build function throws; a HUD label that no longer fits; a server service whose init throws; a simulation formula changed so a product spec must fail; a remote handler that stops replying; a client module with a syntax error. A suite that stays green on its mutant is a finding: fix the suite if the fix is small, otherwise report it.
3. Check the discipline: no Studio process of ours left running after each run; the lock is released; test scripts do nothing in a normal play session (run a session with no args for 20 seconds through a driver that passes nil and compare its output with a place built from default.project.json); no user id or machine id in any file under the repository (search build/run is excluded, it is not committed).
4. Check design/requests/STUDIO.md: every line has the routed format and a real owner; remove exact duplicates; for the five most serious defects, reproduce them once more yourself and note "verified <time>" at the end of the line.
5. Write design/studio/REPORT.md: what each suite covers and does NOT cover, the RESULT lines, the mutant table (mutant, suite, caught or not), flakiness, measured engine facts worth adding to STUDIO_FRAME, and the ranked list of game defects found on the real engine tonight.
results = the RESULT lines and the mutant table in one compact block. gameDefects = the ranked defects. openIssues = what in the lane itself is still weak.`

function suitePrompt(s) {
  return `${SRULES}

Role ${s.key}: ${s.name}. You own ${s.files}.
${SUITE_COMMON}

Your task: ${s.task}`
}

phase('Runner')
const sr = await agent(SR_PROMPT, { label: 'SR runner', phase: 'Runner', schema: S_RESULT, model: 'opus', effort: 'high' })
log(`Runner: ${sr ? sr.results : 'no result'}`)

phase('Suites')
const suites = await parallel(
  SUITES.map((s) => () => agent(suitePrompt(s), { label: `${s.key} ${s.name}`, phase: 'Suites', schema: S_RESULT, model: 'opus', effort: 'high' })),
)

phase('Verify')
const sv = await agent(SV_PROMPT, { label: 'SV verifier', phase: 'Verify', schema: S_RESULT, model: 'opus', effort: 'high' })

return { runner: sr, suites: suites.filter(Boolean), verify: sv }
