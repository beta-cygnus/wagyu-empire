export const meta = {
  name: 'wagyu-studio-real-saves',
  description: 'Real-save tests against the owner\'s private Roblox place (real DataStores in scripted Studio play tests), the launcher for the owner\'s review session, then an independent verification',
  phases: [
    { title: 'Build', detail: 'real-save suite with protection of the owner\'s own save; review-session launcher' },
    { title: 'Verify', detail: 'fresh runs, mutants, hygiene of ids and of the owner\'s save' },
  ],
}

const ROOT = args.root

const RULES = `You are an engineer on "Wagyu Empire", a Roblox business simulator written in Luau (server-authoritative; pure simulation core under src/shared, server under src/server, client under src/client; interface and world are built from code). The game runs in REAL Roblox Studio on this machine from the command line with no mouse or keyboard. Read design/STUDIO_FRAME.md completely before anything else (section 1: measured facts; section 3: the contract of the Studio test lane; section 5: the owner's PRIVATE published place and real DataStores, measured an hour ago), then tools/studio/README.md (the runner, the suite interface, pitfalls).
Project root (your working directory): ${ROOT}
HARD RULES, no exceptions:
- Another program on this machine is working on a different game and also runs Roblox Studio and Roblox Player. Never stop, read or touch any process, window, log or file that this project did not create. Never stop a process by name: only by the process id of something you started in this task, after checking its command line contains this project's path.
- One Studio at a time on this machine, serialised by the lock build/run/studio.lock (see run.mjs for the protocol). Start test runs only through  node tools/studio/run.mjs . Four other engineers are using the runner at this very moment for their own suites: your runs queue behind theirs (that is normal, wait), and you must never break the runner's command line or its default behaviour. Never use mouse, keyboard, screenshot, browser or computer-use tools.
- Studio runs are expensive (about 45 to 120 seconds, 3 GB of memory, a window on the owner's screen): think before each run, put several checks in one run, stay under about 20 runs.
- The place id and universe id of the owner's private place are in tools/studio/published.local.json (git-ignored). Read them from there at run time. Never write them, the signed-in user's id, or machine ids into any file that is not under build/ (which is git-ignored), nor into your report or a request: write <place>, <universe>, <id>.
- The private place's real DataStores hold the owner's own save under the owner's user key, and the owner will play with that key when reviewing the game. Nothing you do may change what the owner finds there (STUDIO_FRAME fact 26).
- Never publish, never save to Roblox, never change experience settings, no HttpService requests, no ports, no downloads or installs, nothing written under %LOCALAPPDATA%\\Roblox. No git.
- Never edit src/** or tests/specs/**. A game defect becomes one routed line appended to design/requests/STUDIO.md (never rewrite that file; others append too):   -> <Team> | <file:line or file:function> | STUDIO: <observed versus expected on the real engine, the evidence, a suggested fix>    with <Team> the owner from design/TECH_FRAME.md section 9. Report only what you reproduced in your latest run: the game teams are changing code at this moment.
Useful: node tools/luau-node/check-syntax.mjs <files> parses Luau without Studio (use it before every Studio run); node tools/studio/read-log.mjs prints the script output of a Studio log. Headless test runs (tools/luau-node) are limited machine-wide and may print that they wait for a slot: that is normal.
Timing evidence: your very first shell command must be  Get-Date -Format o  (report its output as startedAt) and your very last must be the same command (report as finishedAt).
Budget discipline: save every file the moment it is drafted; batch independent tool calls into one message; never re-read a file you just wrote. Write files as UTF-8 without a byte-order mark.
Keep the summary field of your report under 120 words.`

const RESULT = {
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

const SD_PROMPT = `${RULES}

Role SD: real saves. You own tests/studio/server/suites/Saves.luau, tests/studio/client/suites/Saves.luau (if needed), helpers beside them, and one small, targeted addition to tools/studio/run.mjs and tools/studio/driver.template.luau (default behaviour unchanged).
Also read before you start: src/server/Services/DataService.luau, SessionLock.luau, DataStoreMock.luau (the stand-in the game uses when DataStores are unavailable), GameService.luau (load, autosave cadence, save on leave and on shutdown, the lock-lost path), LeaderboardService.luau, src/server/Main.server.luau (which options the services get), design/specs/G8_Server.md, and tools/studio/probes/datastore-probe.luau (the probe that proved real DataStores work).
Deliver:
1. Runner option  --real-saves : the generated driver (build/run/<runId>/driver.luau, git-ignored) gets the two ids from tools/studio/published.local.json and calls game:SetPlaceId / game:SetUniverseId before the play test starts. Without the option nothing changes. With it, the run must refuse to start when the ids file is missing. The masked output must never show the ids.
2. Protection of the owner's own save, automatic for every --real-saves run and robust against a crashed or timed-out run: either (a) back up the owner's profile value and the leaderboard entries the game writes for that user before the first session, and restore them after the last one (keep the backup in a dedicated key until the restore is confirmed, so the next run repairs what a crashed run left); find out whether the driver itself can call DataStores in edit mode once the ids are set (fewer moving parts) or whether it has to happen inside play sessions; or (b) if the game already offers a supported way to point its services at other store names during a Studio test, use test-only store names. If neither is clean, do (a) and request the hook for (b) from the owning team in design/requests/STUDIO.md. Prove the protection: read the owner's key before and after a full run and compare (sizes and a hash, never the content).
3. Several sessions in one Studio process: find out whether the driver can call ExecutePlayModeAsync again after the first play test has ended (each call a fresh session with its own args). If yes, a persistence test costs one run; if not, the suite spans runs.
4. Suite "saves" (run with  node tools/studio/run.mjs --suite saves --real-saves ), each check with the evidence in its failure message:
   - a first session of a fresh key creates a profile; progress made through the game's real remotes or server services (starter calf, a care action, a purchase: enough to change several systems) is in the stored value after the session ended (the save on leave and on shutdown), and a second session loads exactly that state (compare a digest of the state the server holds, not just one field);
   - the autosave: its real cadence, that the stored sequence number advances, that nothing is written when nothing changed if the design says so;
   - the session lock on the real store: a value locked by another live server (write the envelope the way SessionLock defines it) makes the game do what GameService promises (wait, refuse or take over after the timeout: read the code, then check the real behaviour and the message the player sees); a lock that has expired is taken over; the lock is released at the end of a session;
   - the stored size of a new profile and of a late-game profile (build a rich state through the server's own services and the simulation's commands, never by writing raw state) against the 4 MB per-key limit, and the request budget (DataStoreService:GetRequestBudgetForRequestType) before and after a session with autosaves;
   - the leaderboards on real OrderedDataStores: a value written for the player is read back in the next session and shown by the leaderboard service;
   - a corrupted stored value on the real store (wrong type, missing fields, a schema number from the future): the game must not overwrite it with a fresh profile and must not crash; say exactly what it does.
   - what the real engine does that the game's DataStoreMock does not (throttling, errors, value copies, metadata, key info): each difference is an engineFact, and one that would have hidden a defect is a request to the mock's owner.
5. A short section "Real saves" appended to tools/studio/README.md: usage, the protection, the pitfalls you hit.
When a check fails decide: GAME defect (route it and keep the failing check as the proof), wrong expectation (fix the test), or runner problem (fix minimally). Before you finish every remaining failure corresponds to a routed GAME defect, and the owner's key is as you found it.
results = the final RESULT line(s) and the before/after comparison of the owner's key. engineFacts = measured facts about real DataStores in Studio. gameDefects = the routed defects, most serious first.`

const SO_PROMPT = `${RULES}

Role SO: the owner's review session. The owner wants to play the game in Studio and direct feature additions. You build the one command that opens that session, and prove it works without any input from you. You own tools/studio/review.mjs, tools/studio/review-driver.template.luau and a section "Review session" appended to tools/studio/README.md. Do not edit run.mjs or the test suites.
What  node tools/studio/review.mjs  must do:
- build the game from default.project.json (the plain game: no test scripts at all) into build/review/<stamp>/WagyuEmpire.rbxlx with tools/build-rbxlx.mjs; refuse to open a build whose headless boot check fails ( node tools/luau-node/run.mjs --co tools/rbxmock/tests/smoke-boot.luau  must end with errors=0), unless --force;
- open Studio on that file with a driver (launch mode RunScript WITHOUT -quitAfterExecution) that sets the private place's ids (STUDIO_FRAME fact 20) so that the owner's progress is really saved, unless --no-saves; then either leaves Studio in edit mode (default: the owner presses Play) or with --play starts a play session at once. Find out and document, by measuring: does Studio stay open and usable after the driver ends; do the ids survive Stop and Play again; what does a play session started by the driver look like compared with one started by the Play button (StudioTestService:GetTestArgs(), the top bar, the Stop button, what happens when it ends); does the window come up normally and in front (here that is wanted);
- take the Studio lock only while it starts Studio, record the process id in build/review/review.pid, print one line telling the owner what is open and how to stop it;  node tools/studio/review.mjs --stop  stops that process id (after checking the command line is ours) and nothing else;  --status  says whether it is running. A second start while one is running must refuse and say so.
- Because the test runner allows one Studio at a time, say in the README what running tests while the review session is open means (memory: about 3 GB per Studio; the lock is free; decide nothing for the owner).
You cannot see the window: verify through the log (tools/studio/read-log.mjs) and through what the driver and a temporary probe script print. For your own tests use --no-saves except for ONE run that proves real saves are active in the review session; in that one run the game's normal save of the owner's key is the wanted behaviour (the owner's key must end up a valid save written by the game itself; write nothing to it yourself). Stop every Studio you started before you finish, and check that none is left.
results = the commands you ran and what each proved, one line each. engineFacts = the measured answers to the questions above.`

const SV_PROMPT = `${RULES}

Role SDV: independent verifier of the real-save suite and of the review launcher, written in the last hour by two other engineers. Find out what is actually true; do not confirm their reports.
1. Run  node tools/studio/run.mjs --suite saves --real-saves  twice. Record the RESULT lines and whether the runs agree. Before the first and after the second, read the owner's profile key through a small probe of your own (size and hash only) and confirm it is unchanged.
2. Prove the suite can fail, without touching src/**: copy src to build/run/mutant-<n>/src, break exactly one thing, point a copy of the project file at it (--project), run the suite. At least four mutants: the save on shutdown removed; the session lock never released; the loaded state replaced by a fresh profile on every join; the autosave disabled. A suite that stays green on its mutant is a finding: fix the suite if the fix is small, otherwise report it. After the mutants, confirm the owner's key again.
3. Simulate a crashed run (start a --real-saves run with a timeout too short to finish) and confirm the next run repairs the owner's key.
4. Hygiene: search the whole repository except build/ for the place id, the universe id and the user id (read the first two from tools/studio/published.local.json; take the user id from a log of your own run) and report the files that contain any of them; none may.
5. Review launcher:  node tools/studio/review.mjs --no-saves , then --status, a second start (must refuse), then --stop; confirm from the log that the game booted with no script errors, that no test script ran, and that no Studio of ours is left. Then the same once with --play.
6. Append to design/studio/REPORT.md (create it if the other verifier has not yet; never rewrite what is there) a section "Real saves and the review session": what is covered and what is NOT, the RESULT lines, the mutant table, and the ranked game defects with "verified <time>" for those you reproduced yourself.
results = the RESULT lines, the mutant table and the hygiene result in one compact block. gameDefects = the ranked defects. openIssues = what is still weak.`

phase('Build')
const built = await parallel([
  () => agent(SD_PROMPT, { label: 'SD real saves', phase: 'Build', schema: RESULT, model: 'opus', effort: 'high' }),
  () => agent(SO_PROMPT, { label: 'SO review launcher', phase: 'Build', schema: RESULT, model: 'opus', effort: 'high' }),
])
log(`Build: ${built.filter(Boolean).map((r) => `${r.role}: ${r.results}`).join(' | ').slice(0, 600)}`)

phase('Verify')
const sv = await agent(SV_PROMPT, { label: 'SDV verifier', phase: 'Verify', schema: RESULT, model: 'opus', effort: 'high' })

return { built: built.filter(Boolean), verify: sv }
